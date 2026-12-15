#!/usr/bin/env bash
# ============================================================
#  Madagascar Docker 宿主辅助函数
#
#  用法（不要直接执行，source 进当前 shell）：
#      [ -f ~/.madagascar-docker.sh ] && source ~/.madagascar-docker.sh
#
#  依赖：bash、docker。图形显示还需要 X11。
#
#  约定：
#      $PWD        → /root/RSFRUN    （工作目录）
#      $DATAPATH   → /root/RSFDATA   （RSF 二进制数据）
#
#  镜像默认 madagascar-slim:latest，可用 RSF_IMAGE 覆盖。
# ============================================================

# 宿主机上的 RSF 数据目录。末尾斜杠是 Madagascar 的 DATAPATH 约定。
export DATAPATH="${DATAPATH:-$HOME/RSFDATA/}"

# 默认镜像。可临时覆盖，例如：
#   RSF_IMAGE=madagascar-full:latest dscons
export RSF_IMAGE="${RSF_IMAGE:-madagascar-slim:latest}"

# dstart / d / dstop 使用的常驻容器名。
export RSF_CONTAINER="${RSF_CONTAINER:-madagascar}"

# 额外 docker 参数（bash 数组）。需要挂数据盘或限制资源时设置，例如：
#   RSF_EXTRA=(-v /mnt/segy:/segy:ro --cpus=4)
# 括号里每个元素是一个独立参数；不设置时为空，不影响日常使用。
if ! declare -p RSF_EXTRA >/dev/null 2>&1; then
    RSF_EXTRA=()
fi


# ------------------------------------------------------------
# 内部：把公共 docker 参数拼进 _RSF_COMMON
#   顺序为「docker run 的选项... 镜像」，后面直接接容器内命令。
# ------------------------------------------------------------
_rsf_common() {
    _RSF_COMMON=()

    # 只有存在 DISPLAY 才接图形。
    # --net=host 是为了 SSH 的 TCP 转发（DISPLAY=localhost:10.0）；
    # 本地桌面走 Unix socket 时同样可用。
    if [ -n "${DISPLAY:-}" ]; then
        _RSF_COMMON+=(--net=host -e "DISPLAY=$DISPLAY")

        if [ -d /tmp/.X11-unix ]; then
            _RSF_COMMON+=(-v /tmp/.X11-unix:/tmp/.X11-unix)
        fi

        # 文件不存在时不能挂：Docker 会在宿主机建一个同名目录，
        # 之后 X11 认证会莫名其妙失败。
        if [ -f "$HOME/.Xauthority" ]; then
            _RSF_COMMON+=(-v "$HOME/.Xauthority:/root/.Xauthority")
        fi

        # 整个 /tmp 与 /var/tmp 一般不需要挂，而且会覆盖容器自己的 /tmp。
        # 如果 sfpen 在容器里报临时文件相关的错误，再取消下面这行注释：
        # _RSF_COMMON+=(-v /tmp:/tmp -v /var/tmp:/var/tmp)
    fi

    # 常见误用：把数组写成命令前缀（RSF_EXTRA=(...) dsf '...'），
    # bash 会把整个括号内容当成一个字符串。给出明确提示。
    if [ "${#RSF_EXTRA[@]}" -eq 1 ] && [ "${RSF_EXTRA[0]:0:1}" = "(" ]; then
        echo "警告：RSF_EXTRA 被设置成了一个字符串。请单独一行写：" >&2
        echo "    RSF_EXTRA=(-v /mnt/segy:/segy:ro)" >&2
        echo "    dsf '...'" >&2
    fi

    _RSF_COMMON+=("${RSF_EXTRA[@]}")

    # 先建数据目录：否则 Docker 会以 root 身份创建，
    # 宿主机普通用户之后写不进去。
    mkdir -p "${DATAPATH%/}"

    _RSF_COMMON+=(
        -v "$PWD:/root/RSFRUN"
        -v "${DATAPATH%/}:/root/RSFDATA"
        -w /root/RSFRUN
        "$RSF_IMAGE"
    )
}


# ------------------------------------------------------------
# 内部：容器状态查询（按名字精确匹配，避免 filter 正则的歧义）
# ------------------------------------------------------------
_rsf_container_exists() {
    docker ps -a --format '{{.Names}}' | grep -qx "$RSF_CONTAINER"
}

_rsf_container_running() {
    docker ps --format '{{.Names}}' | grep -qx "$RSF_CONTAINER"
}


# ------------------------------------------------------------
# 一次性容器
# ------------------------------------------------------------

# 执行一条命令。不分配 TTY，容器内 stdin 为 /dev/null，
# 可以避免 sfspike 这类生成程序等待输入。
drun() {
    _rsf_common
    docker run --rm "${_RSF_COMMON[@]}" "$@"
}

# 在容器内执行一整条命令或管道（由容器内的 sh 解析引号与重定向）。
# 例：dsf 'sfspike n1=1000 k1=300 | sfbandpass fhi=2 | sfwiggle | sfpen'
dsf() {
    if [ $# -eq 0 ]; then
        echo "用法: dsf 'Madagascar 命令或管道'" >&2
        return 2
    fi
    _rsf_common
    docker run --rm "${_RSF_COMMON[@]}" sh -c "$*"
}

# 运行 Python 脚本（m8r / rsf.proj 等）。
# 例：dpy flow.py / dpy -c 'import m8r'
dpy() {
    if [ $# -eq 0 ]; then
        echo "用法: dpy <脚本.py> [参数...]" >&2
        return 2
    fi
    _rsf_common
    docker run --rm "${_RSF_COMMON[@]}" python3 "$@"
}

# 一次性交互 shell：进去后直接敲 Madagascar 命令，退出即销毁。
dsh() {
    if ! [ -t 0 ] || ! [ -t 1 ]; then
        echo "dsh 需要交互终端；非交互场景请用 drun / dsf" >&2
        return 1
    fi
    _rsf_common
    docker run --rm -it "${_RSF_COMMON[@]}" bash
}

# 查看 RSF 头与数据统计（sfin + sfattr），可一次传多个文件。
dinfo() {
    if [ $# -eq 0 ]; then
        echo "用法: dinfo file.rsf [file2.rsf ...]" >&2
        return 2
    fi
    _rsf_common
    docker run --rm "${_RSF_COMMON[@]}" sh -c '
        for f in "$@"; do
            echo "===== $f ====="
            sfin "$f" || continue
            sfattr < "$f"
        done
    ' _ "$@"
}

# 用 sfpen 显示 vplot 图形，可一次传多个文件（依次显示）。
dview() {
    if [ $# -eq 0 ]; then
        echo "用法: dview Fig/plot.vpl [更多.vpl ...]" >&2
        return 2
    fi
    if [ -z "${DISPLAY:-}" ]; then
        echo "dview: 没有 DISPLAY，无法显示图形；请先配置 X11（见 README）。" >&2
        return 1
    fi
    _rsf_common
    docker run --rm "${_RSF_COMMON[@]}" sh -c '
        for f in "$@"; do sfpen "$f"; done
    ' _ "$@"
}

# 在容器内跑 mpirun。OpenMPI 默认拒绝以 root 运行，
# 这里显式给出许可（容器内就是 root）。已在镜像内实测：
# dmpi -n 2 hostname 输出两行；不设变量时 mpirun 按预期拒绝 root。
dmpi() {
    _rsf_common
    docker run --rm "${_RSF_COMMON[@]}" \
        env OMPI_ALLOW_RUN_AS_ROOT=1 OMPI_ALLOW_RUN_AS_ROOT_CONFIRM=1 \
        mpirun "$@"
}


# ------------------------------------------------------------
# SCons
# ------------------------------------------------------------

# 在当前目录（含 SConstruct）跑 scons。
# 不分配 TTY，因此可以在脚本、cron、CI 里调用。
dscons() {
    _rsf_common
    docker run --rm "${_RSF_COMMON[@]}" scons "$@"
}


# ------------------------------------------------------------
# 常驻容器
# ------------------------------------------------------------

# 启动常驻容器。挂载的是执行 dstart 时所在的目录。
dstart() {
    if _rsf_container_exists; then
        echo "容器 $RSF_CONTAINER 已存在，请先 dstop（或换一个 RSF_CONTAINER）" >&2
        return 1
    fi

    _rsf_common
    docker run -d \
        --name "$RSF_CONTAINER" \
        --restart unless-stopped \
        "${_RSF_COMMON[@]}" \
        sleep infinity >/dev/null \
        && echo "已启动 $RSF_CONTAINER：$PWD → /root/RSFRUN（镜像 $RSF_IMAGE）"
}

# 在常驻容器里执行命令；不带参数则进入交互 shell。
d() {
    local container="" tty=()

    if _rsf_container_running; then
        container="$RSF_CONTAINER"
    else
        # 兜底：按镜像 LABEL 查找，容器被改名也能找到。
        container=$(docker ps --filter "label=org.madagascar.variant" \
            --format '{{.Names}}' | head -1)
    fi

    if [ -z "$container" ]; then
        echo "没有运行中的 madagascar 容器，请先执行 dstart" >&2
        return 1
    fi

    if [ $# -eq 0 ]; then
        docker exec -it "$container" bash
    else
        if [ -t 0 ] && [ -t 1 ]; then
            tty=(-it)
        fi
        docker exec "${tty[@]}" "$container" "$@"
    fi
}

# 停止并删除常驻容器。
dstop() {
    docker stop "$RSF_CONTAINER" >/dev/null 2>&1 \
        && echo "已停止 $RSF_CONTAINER"
    docker rm "$RSF_CONTAINER" >/dev/null 2>&1
}
