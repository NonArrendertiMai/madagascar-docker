#!/usr/bin/env bash
# Madagascar Docker 宿主辅助函数。
# 用法: 不要直接执行，source 到当前 shell。
# 依赖: bash、docker；图形显示还需要 X11。
# 约定: $PWD -> /root/RSFRUN；$DATAPATH 挂载到容器内相同绝对路径。
# 可用 RSF_IMAGE 指定镜像；未设置时自动选择已加载的 slim/full。

# 末尾斜杠是 Madagascar 的 DATAPATH 约定。
export DATAPATH="${DATAPATH:-$HOME/RSFDATA/}"

# 可用 RSF_IMAGE 指定镜像；未设置时自动选择已加载的 slim/full。
export RSF_IMAGE="${RSF_IMAGE:-}"

export RSF_CONTAINER="${RSF_CONTAINER:-madagascar}"

# 额外 docker 参数（bash 数组），例如：
#   RSF_EXTRA=(-v /mnt/segy:/segy:ro --cpus=4)
if ! declare -p RSF_EXTRA >/dev/null 2>&1; then
    RSF_EXTRA=()
fi


# 选择镜像：显式 RSF_IMAGE 优先；否则 slim > full。
_rsf_image() {
    local image="${RSF_IMAGE:-}"
    if [ -z "$image" ]; then
        if docker image inspect madagascar-slim:latest >/dev/null 2>&1; then
            image=madagascar-slim:latest
        elif docker image inspect madagascar-full:latest >/dev/null 2>&1; then
            image=madagascar-full:latest
        else
            echo "未找到 madagascar-slim:latest 或 madagascar-full:latest，请先 docker load 镜像" >&2
            return 1
        fi
    fi
    printf '%s\n' "$image"
}

# ------------------------------------------------------------
# 内部：组装公共 docker 参数（选项...镜像）。
# ------------------------------------------------------------
_rsf_common() {
    _RSF_COMMON=()

    local image
    image=$(_rsf_image) || return 1
    _RSF_IMAGE="$image"

    # 与宿主机同 UID/GID 运行，避免挂载目录生成 root 文件。
    # 挂载 passwd/group 让容器内能解析用户名（OpenMPI 需要）；HOME 指向可写目录。
    _RSF_COMMON+=(
        --user "$(id -u):$(id -g)"
        -e HOME=/tmp
        -v /etc/passwd:/etc/passwd:ro
        -v /etc/group:/etc/group:ro
    )

    # 有 DISPLAY 时启用 X11；--net=host 用于 SSH TCP 转发。
    if [ -n "${DISPLAY:-}" ]; then
        _RSF_COMMON+=(--net=host -e "DISPLAY=$DISPLAY")

        if [ -d /tmp/.X11-unix ]; then
            _RSF_COMMON+=(-v /tmp/.X11-unix:/tmp/.X11-unix)
        fi

        # 文件不存在时不能挂载，否则 Docker 会创建同名目录。
        if [ -f "$HOME/.Xauthority" ]; then
            _RSF_COMMON+=(-e XAUTHORITY=/root/.Xauthority -v "$HOME/.Xauthority:/root/.Xauthority")
        fi
    fi

    if [ "${#RSF_EXTRA[@]}" -eq 1 ] && [ "${RSF_EXTRA[0]:0:1}" = "(" ]; then
        echo "警告：RSF_EXTRA 被设置成了一个字符串。请单独一行写：" >&2
        echo "    RSF_EXTRA=(-v /mnt/segy:/segy:ro)" >&2
        echo "    dsf '...'" >&2
    fi

    _RSF_COMMON+=("${RSF_EXTRA[@]}")

    # 先创建数据目录，避免被 Docker 以 root 创建。
    # 容器内 DATAPATH 与宿主机同路径，RSF 头文件在两边都能解析。
    local datapath="${DATAPATH%/}"
    [ -n "$datapath" ] || datapath="$HOME/RSFDATA"
    case "$datapath" in
        /*) ;;
        *) datapath="$PWD/$datapath" ;;
    esac
    mkdir -p "$datapath"
    datapath=$(cd "$datapath" && pwd -P)

    _RSF_COMMON+=(
        -e "DATAPATH=$datapath/"
        -e "RSFDATA=$datapath/"
        -v "$datapath:$datapath"
        -v "$PWD:/root/RSFRUN"
        -w /root/RSFRUN
        "$_RSF_IMAGE"
    )
}


# ------------------------------------------------------------
# 内部：容器状态查询（按名字精确匹配）。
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

# 执行一条命令；不分配 TTY，stdin 为 /dev/null。
drun() {
    _rsf_common || return 1
    docker run --rm "${_RSF_COMMON[@]}" "$@"
}

# 在容器内执行整条命令或管道（由容器内 sh 解析）。
# 例：dsf 'sfspike n1=1000 k1=300 | sfbandpass fhi=2 | sfwiggle | sfpen'
dsf() {
    if [ $# -eq 0 ]; then
        echo "用法: dsf 'Madagascar 命令或管道'" >&2
        return 2
    fi
    _rsf_common || return 1
    docker run --rm "${_RSF_COMMON[@]}" sh -c "$*"
}

# 运行 Python 脚本（m8r / rsf.proj 等），例：dpy flow.py。
dpy() {
    if [ $# -eq 0 ]; then
        echo "用法: dpy <脚本.py> [参数...]" >&2
        return 2
    fi
    _rsf_common || return 1
    docker run --rm "${_RSF_COMMON[@]}" python3 "$@"
}

# 一次性交互 shell，退出即销毁。
dsh() {
    if ! [ -t 0 ] || ! [ -t 1 ]; then
        echo "dsh 需要交互终端；非交互场景请用 drun / dsf" >&2
        return 1
    fi
    _rsf_common || return 1
    docker run --rm -it "${_RSF_COMMON[@]}" bash
}

# 查看 RSF 头与数据统计（sfin + sfattr）。
dinfo() {
    if [ $# -eq 0 ]; then
        echo "用法: dinfo file.rsf [file2.rsf ...]" >&2
        return 2
    fi
    _rsf_common || return 1
    docker run --rm "${_RSF_COMMON[@]}" sh -c '
        for f in "$@"; do
            echo "===== $f ====="
            sfin "$f" || continue
            sfattr < "$f"
        done
    ' _ "$@"
}

# 用 sfpen 依次显示 vplot 文件。
dview() {
    if [ $# -eq 0 ]; then
        echo "用法: dview Fig/plot.vpl [更多.vpl ...]" >&2
        return 2
    fi
    if [ -z "${DISPLAY:-}" ]; then
        echo "dview: 没有 DISPLAY，无法显示图形；请先配置 X11（见 README）。" >&2
        return 1
    fi
    _rsf_common || return 1
    docker run --rm "${_RSF_COMMON[@]}" sh -c '
        for f in "$@"; do sfpen "$f"; done
    ' _ "$@"
}

# 若以 root 运行 mpirun，需要显式许可。
dmpi() {
    _rsf_common || return 1
    docker run --rm "${_RSF_COMMON[@]}" \
        env OMPI_ALLOW_RUN_AS_ROOT=1 OMPI_ALLOW_RUN_AS_ROOT_CONFIRM=1 \
        mpirun "$@"
}


# ------------------------------------------------------------
# SCons
# ------------------------------------------------------------

# 在当前目录运行 scons；不分配 TTY。
dscons() {
    _rsf_common || return 1
    docker run --rm "${_RSF_COMMON[@]}" scons "$@"
}


# ------------------------------------------------------------
# 常驻容器
# ------------------------------------------------------------

# 启动常驻容器，挂载当前目录。
dstart() {
    if _rsf_container_exists; then
        echo "容器 $RSF_CONTAINER 已存在，请先 dstop（或换一个 RSF_CONTAINER）" >&2
        return 1
    fi

    _rsf_common || return 1
    docker run -d \
        --name "$RSF_CONTAINER" \
        --restart unless-stopped \
        "${_RSF_COMMON[@]}" \
        sleep infinity >/dev/null \
        && echo "已启动 $RSF_CONTAINER：$PWD → /root/RSFRUN（镜像 $_RSF_IMAGE）"
}

# 在常驻容器里执行命令；不带参数则进入交互 shell。
d() {
    local container="" tty=()

    if _rsf_container_running; then
        container="$RSF_CONTAINER"
    else
        # 按镜像 LABEL 查找容器。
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

# 以容器内 root 进入/执行常驻容器，用于修改 /root/RSFSRC 等；
# 不要用它往挂载目录写文件（宿主机上会归 root）。
droot() {
    local container="" tty=()

    if _rsf_container_running; then
        container="$RSF_CONTAINER"
    else
        container=$(docker ps --filter "label=org.madagascar.variant" \
            --format '{{.Names}}' | head -1)
    fi

    if [ -z "$container" ]; then
        echo "没有运行中的 madagascar 容器，请先执行 dstart" >&2
        return 1
    fi

    if [ $# -eq 0 ]; then
        docker exec -u 0 -e HOME=/root -it "$container" bash
    else
        if [ -t 0 ] && [ -t 1 ]; then
            tty=(-it)
        fi
        docker exec -u 0 -e HOME=/root "${tty[@]}" "$container" "$@"
    fi
}

dstop() {
    docker stop "$RSF_CONTAINER" >/dev/null 2>&1 \
        && echo "已停止 $RSF_CONTAINER"
    docker rm "$RSF_CONTAINER" >/dev/null 2>&1
}
