#!/bin/bash

# ============================================================
#  Madagascar 统一构建脚本
#
#  用法：
#    ./build.sh              构建 full + slim（跟随 master 最新）
#    ./build.sh slim         只构建 slim
#    ./build.sh full         只构建 full
#
#  环境变量：
#    RSF_COMMIT_PIN=<sha>   构建指定 commit 而不跟随 master（CI 用，保证确定性）
#    SKIP_SMOKE=1           跳过构建后自检
#
#  两个目标共用同一个 Dockerfile 的 builder 阶段，
#  因此 compile 只执行一次：先构建的目标产出缓存，
#  第二个目标直接命中 builder 层，不会重复 make。
# ============================================================

set -o pipefail

# ==================== 配置参数 ====================
DOCKER_BUILD_DIR="$(pwd)"
SOURCE_DIR="${DOCKER_BUILD_DIR}/RSFSRC"
RSF_REPO="https://github.com/ahay/src"
RSF_BRANCH="master"

# 固定平台，保证本地与 CI 产出的架构一致
# （在 x86 主机上构建；arm 主机需额外配置 binfmt 模拟）
DOCKER_BUILD_ARGS=(--platform "${DOCKER_PLATFORM:-linux/amd64}")

DOCKERFILE="Dockerfile"
ALL_VARIANTS=("full" "slim")

# 命令行参数：可选地只构建部分变体
if [ $# -gt 0 ]; then
    VARIANTS=("$@")
else
    VARIANTS=("${ALL_VARIANTS[@]}")
fi

# 拼错目标名时不报错的话，循环会一次也不跑，然后"成功"退出
for _v in "${VARIANTS[@]}"; do
    case " ${ALL_VARIANTS[*]} " in
        *" $_v "*) ;;
        *) echo "❌ 未知目标: $_v（可选: ${ALL_VARIANTS[*]}）"; exit 1 ;;
    esac
done
# =================================================

print_msg() {
    local msg="$1"
    local color="$2"
    local width=$(echo -n "$msg" | awk '{
        n = 0;
        for (i=1; i<=length($0); i++) {
            c = substr($0, i, 1);
            if (c ~ /[^ -~]/) n += 2;
            else n += 1;
        }
        print n;
    }')
    local line=$(printf "%*s" "$width" | tr ' ' '=')
    printf "\033[${color}m%s\033[0m\n" "$line"
    printf "\033[${color}m%s\033[0m\n" "$msg"
    printf "\033[${color}m%s\033[0m\n" "$line"
}

# ==================== 前置检查 ====================
# 目的：构建前确认构建机上这份 Dockerfile 是最新的。
# 针对的是「改了但没同步」这类失败——现象是构建成功、镜像却缺能力，
# 事后从日志里反推极难定位。
# 项目稳定后可把本函数连同第 1 步调用一并删除。
check_dockerfile() {
    local failed=0
    local item key desc

    local required=(
        "python3-setuptools|Python 3.12 移除了 stdlib distutils，缺它 make 直接失败"
        "libnetpbm-dev|noble 上 libnetpbm10-dev 只是虚拟包，只有它带头文件"
        "readlink|运行时依赖推导靠 readlink -f 规范化 usrmerge 路径，缺它清单为空"
        "libgomp1|多阶段镜像不保留编译层依赖，必须显式声明 libgomp1"
        "lib/python3/site-packages|PYTHONPATH 必须走不写死 Python 版本的 lib/python3 路径"
        "AS full|缺少 full 目标阶段"
        "AS slim|缺少 slim 目标阶段"
    )
    for item in "${required[@]}"; do
        key="${item%%|*}"
        desc="${item#*|}"
        if ! grep -qF -- "$key" "$DOCKERFILE"; then
            echo "❌ $DOCKERFILE 缺少 [$key] —— $desc"
            failed=1
        fi
    done

    # 不变式：configure 的 --prefix 必须与 ENV RSFROOT 指向同一目录。
    # 两者不一致时二进制装在一个地方、PATH 却指向另一个，
    # 所有命令都 command not found（历史踩坑 P0-1）。
    local prefix rsfroot
    # 用 sed 而非 grep -o：sed 逐行处理，不可能跨行误匹配
    prefix=$(sed -n 's/.*--prefix=\([^ \\]*\).*/\1/p' "$DOCKERFILE" | head -1)
    rsfroot=$(sed -n 's/^ENV RSFROOT=\([^ ]*\).*/\1/p' "$DOCKERFILE" | head -1 | sed 's:/$::')
    if [ -z "$prefix" ] || [ "$prefix" != "$rsfroot" ]; then
        echo "❌ $DOCKERFILE 路径不一致："
        echo "     configure --prefix = [$prefix]"
        echo "     ENV RSFROOT        = [$rsfroot]"
        echo "     二者必须相同，否则 PATH / PYTHONPATH 指向不存在的目录"
        failed=1
    fi

    # 不变式：PYTHONPATH 不能写死 Python 小版本（如 python3.12），
    # 否则基础镜像升级 Python 后会静默找不到 rsf/m8r 模块。
    if grep -qE '^ENV PYTHONPATH=.*python3\.[0-9]+' "$DOCKERFILE"; then
        echo "❌ ENV PYTHONPATH 写死了 Python 版本，应使用 lib/python3 符号链接"
        failed=1
    fi

    if [ "$failed" -ne 0 ]; then
        echo "请先把最新的 $DOCKERFILE 同步到 $(pwd) 后再重试"
        exit 1
    fi
    echo "✅ $DOCKERFILE 关键内容、目标阶段与路径不变式校验通过"
}

# 版本号 = 提交日期（去横线） + 上游短 SHA（7 位），例如 20261210-0e2229d。
# 只用日期会在同一天多次提交、或强制重建时撞名；带上 SHA 后既唯一又能一眼看出
# 对应的上游提交。完整的 40 位 SHA 仍写进 org.ahay.src-commit 标签。
print_version() {
    local full short date subject version
    # 显式 -C 指定源码目录：不依赖"调用时正好在 RSFSRC 里"这种隐式前提。
    # 依赖 cwd 的话，在仓库根目录误调一次就会静默用错 commit 生成版本号。
    full=$(git -C "$SOURCE_DIR" rev-parse HEAD) || exit 1
    short=$(git -C "$SOURCE_DIR" rev-parse --short=12 HEAD) || exit 1
    date=$(git -C "$SOURCE_DIR" log -1 --format=%cd --date=short) || exit 1
    subject=$(git -C "$SOURCE_DIR" log -1 --format=%s) || exit 1
    version="${date//-/}-${short:0:7}"

    RSF_COMMIT="$full"
    RSF_SHORT="$short"
    RSF_DATE="$date"
    RSF_VERSION="$version"

    echo "  分支    : $RSF_BRANCH"
    echo "  commit  : $RSF_SHORT"
    echo "  日期    : $RSF_DATE"
    echo "  提交说明: $subject"
    echo "  版本    : $RSF_VERSION"
}

# 在 GitHub Actions 中把结果写进 step output，供后续步骤引用。
# 输出键名不能用横线，所以 slim_image 而非 slim-image。
emit_outputs() {
    [ -n "${GITHUB_OUTPUT:-}" ] || return 0
    {
        echo "commit=$RSF_COMMIT"
        echo "short=$RSF_SHORT"
        echo "date=$RSF_DATE"
        echo "version=$RSF_VERSION"
        for v in "${BUILT_VARIANTS[@]}"; do
            echo "${v}_image=$(image_name "$v")"
            echo "${v}_latest=madagascar-$v:latest"
        done
    } >> "$GITHUB_OUTPUT"
}

image_name() { echo "madagascar-$1:$RSF_VERSION"; }

# 溯源标签断言：镜像里记的 commit 必须就是本次决策的 commit。
# 这是"构建的和检查的不是同一份代码"的最后一道闸——只靠 build 日志看不出来。
assert_label() {
    local image="$1" got
    got=$(docker image inspect "$image" \
          --format '{{index .Config.Labels "org.ahay.src-commit"}}' 2>/dev/null)
    if [ "$got" != "$RSF_COMMIT" ]; then
        echo "  ❌ $image 的 org.ahay.src-commit=[$got]，期望 [$RSF_COMMIT]"
        return 1
    fi
    echo "  ✅ 溯源标签一致: $got"
}

# ==================== 构建后自检 ====================
# 这次会话里出现过「构建成功但镜像缺能力」：多阶段镜像没带 libgomp1，
# 结果 2018 个程序里有 205 个一运行就崩，但 build 退出码是 0。
# 所以把「能不能用」变成构建的验收条件。
smoke_test() {
    local image="$1"
    echo "--- 自检 $image ---"
    # 用镜像内的 $RSFROOT，不写死 /root/RSFAPP：
    # 目录一旦调整，写死的路径会让循环空转、0 个程序也判通过。
    docker run --rm "$image" bash -c '
        root="${RSFROOT:-/root/RSFAPP}"
        n=0; bad=0
        for f in "$root"/bin/*; do
            ldd "$f" 2>/dev/null | grep -q "not found" && bad=$((bad+1))
            n=$((n+1))
        done
        echo "  程序 $n 个, 损坏 $bad 个"
        [ "$bad" -eq 0 ] || { echo "  ❌ 有程序缺失运行时依赖"; exit 1; }
        [ "$n" -ge 1900 ] || { echo "  ❌ 程序数量异常：只有 $n 个"; exit 1; }

        sfspike n1=100 k1=20 > /tmp/x.rsf \
            && sfin /tmp/x.rsf > /dev/null \
            && echo "  ✅ sfin 可用" \
            || { echo "  ❌ sfin 不可用"; exit 1; }

        # mpirun 是程序不是库，ldd 扫不出来；缺了它 MPI 程序只能单进程跑
        command -v mpirun > /dev/null \
            && echo "  ✅ mpirun 可用" \
            || { echo "  ❌ mpirun 缺失（slim 需要 openmpi-bin）"; exit 1; }

        python3 -c "import numpy; print(\"  ✅ numpy\", numpy.__version__)" \
            || { echo "  ❌ numpy 不可用"; exit 1; }

        # import rsf.proj 会连带拉起 SCons 与整个流程机制，
        # 挂了等于 scons 流程不可用，而 ldd 查不出这类问题。
        python3 -c "import rsf.proj" \
            && echo "  ✅ rsf.proj 可用" \
            || { echo "  ❌ rsf.proj 不可用（SCons / PYTHONPATH 有问题）"; exit 1; }

        # SWIG 扩展必须单独断言：m8r 在 c_m8r 导入失败时会静默退回纯 Python，
        # 所以"import m8r 没报错"并不代表 SWIG 可用。
        # c_m8r.py 在导入时会无条件 import _c_m8r，能过就说明原生扩展真的加载了；
        # 再用 _swig_ 确认 m8r 确实在用它，而不是走了回退分支。
        python3 -c "import c_m8r, m8r; assert getattr(m8r, \"_swig_\", False), \"m8r 退回了纯 Python\"" \
            && echo "  ✅ SWIG 扩展可用（c_m8r + m8r）" \
            || { echo "  ❌ SWIG 扩展不可用（c_m8r 导入失败，或 m8r 未启用 SWIG）"; exit 1; }
    '
}
# =================================================

# ---------- 1. 校验 Dockerfile ----------
# 先确认工具在，否则后面会以"两个目标都失败"的形式结束，
# 真正的根因（docker 守护进程没起 / git 未安装）埋在几十行输出里。
for bin in git docker; do
    command -v "$bin" >/dev/null 2>&1 || {
        echo "❌ 缺少命令: $bin"; exit 1;
    }
done
docker version >/dev/null 2>&1 || {
    echo "❌ docker 不可用：守护进程未运行，或当前用户无权限访问 socket"; exit 1;
}

print_msg "1. 校验 $DOCKERFILE" "32"
check_dockerfile

# ---------- 2. 准备源码 ----------
print_msg "2. 同步源码" "32"
if [ -n "${RSF_COMMIT_PIN:-}" ]; then
    # CI 模式：锁定指定 commit，保证构建内容与决策时一致
    echo "🔒 锁定 commit: $RSF_COMMIT_PIN"
    if [ ! -d "$SOURCE_DIR" ]; then
        git clone --depth=1 --branch "$RSF_BRANCH" "$RSF_REPO" RSFSRC || {
            echo "❌ git clone 失败"; exit 1;
        }
    fi
    cd "$SOURCE_DIR" || exit 1
    git fetch --depth=1 origin "$RSF_COMMIT_PIN" || {
        echo "❌ fetch 指定的 commit 失败：$RSF_COMMIT_PIN"; exit 1;
    }
    git checkout -q "$RSF_COMMIT_PIN" || {
        echo "❌ checkout 失败"; exit 1;
    }
    actual=$(git rev-parse HEAD)
    if [ "$actual" != "$RSF_COMMIT_PIN" ]; then
        echo "❌ commit 校验失败：期望 $RSF_COMMIT_PIN，实际 $actual"; exit 1
    fi
else
    # 本地模式：始终对齐 master 最新，失败即中止
    echo "🔄 跟随 origin/$RSF_BRANCH"
    if [ ! -d "$SOURCE_DIR" ]; then
        echo "🆕 未找到源码，执行 git clone..."
        git clone --depth=1 --branch "$RSF_BRANCH" "$RSF_REPO" RSFSRC || {
            echo "❌ git clone 失败"; exit 1;
        }
    fi
    cd "$SOURCE_DIR" || exit 1
    git fetch --depth=1 origin "$RSF_BRANCH" || {
        echo "❌ git fetch 失败，已中止（不会用旧代码继续构建）"; exit 1;
    }
    # 用 FETCH_HEAD 而不是 origin/$RSF_BRANCH：后者依赖 remote-tracking ref
    # 是否被这次 fetch 更新（仓库配置不同则可能停留在旧位置），
    # 那样会"静默用旧代码构建"，正是要避免的情况。
    git reset --hard FETCH_HEAD || {
        echo "❌ git reset --hard 失败，已中止"; exit 1;
    }
    # 再核对一次：reset 之后 HEAD 必须就是刚才 fetch 到的那个提交
    fetched=$(git rev-parse FETCH_HEAD)
    head=$(git rev-parse HEAD)
    if [ "$fetched" != "$head" ]; then
        echo "❌ 源码对齐失败：FETCH_HEAD=$fetched，HEAD=$head"; exit 1
    fi
    # 清掉上一次构建留下的 .o、以及任何未跟踪的临时文件：
    # 否则本地连续构建时，旧产物会让"这次到底编了什么"变得不可知。
    git clean -xdfq || {
        echo "❌ git clean 失败，已中止"; exit 1;
    }
fi

echo "🔄 读取版本信息"
# 先回到构建根目录再读版本：print_version 用 git -C 指定源码目录，不依赖 cwd
cd "$DOCKER_BUILD_DIR" || exit 1
print_version

# ---------- 3. 逐个构建目标 ----------
BUILT_IMAGES=()
BUILT_VARIANTS=()
FAILED_VARIANTS=()

for variant in "${VARIANTS[@]}"; do
    img="$(image_name "$variant")"
    print_msg "3. 构建 $variant -> $img" "32"

    # 构建时只打版本 tag；latest 等自检通过再移动（见下方）
    docker build \
        "${DOCKER_BUILD_ARGS[@]}" \
        --target "$variant" \
        --build-arg RSF_COMMIT="$RSF_COMMIT" \
        --build-arg RSF_DATE="$RSF_DATE" \
        -f "$DOCKERFILE" \
        -t "$img" \
        .

    if [ $? -ne 0 ]; then
        echo "  ❌ docker build 失败：$variant"
        FAILED_VARIANTS+=("$variant")
        continue
    fi

    # 溯源断言放在自检之前：便宜，而且能挡住"编的是另一份源码"这种最难查的错
    if ! assert_label "$img"; then
        FAILED_VARIANTS+=("$variant")
        continue
    fi

    # ---------- 4. 构建后自检 ----------
    if [ "${SKIP_SMOKE:-0}" = "1" ]; then
        echo "⏭  跳过自检（SKIP_SMOKE=1）"
    else
        if smoke_test "$img"; then
            echo "✅ 自检通过"
        else
            echo "❌ 自检失败：$img 构建出来但不可用"
            FAILED_VARIANTS+=("$variant")
            continue
        fi
    fi

    # 自检通过才把 latest 指过来：坏镜像不该顶掉已有的 latest
    docker tag "$img" "madagascar-$variant:latest"

    BUILT_IMAGES+=("$img")
    BUILT_VARIANTS+=("$variant")
done

# ---------- 5. 汇总 ----------
print_msg "5. 构建结果" "32"
for img in "${BUILT_IMAGES[@]}"; do
    size=$(docker image inspect "$img" --format '{{.Size}}' 2>/dev/null \
           | awk '{printf "%.0f", $1/1024/1024}')
    echo "✅ $img  (~${size} MB)"
done
for v in "${FAILED_VARIANTS[@]}"; do
    echo "❌ $v 构建或自检失败"
done

emit_outputs

if [ ${#FAILED_VARIANTS[@]} -gt 0 ]; then
    print_msg "❌ 有目标未通过" "31"
    exit 1
fi

print_msg "✅ 全部目标构建并通过自检" "32"
echo
echo "溯源："
for img in "${BUILT_IMAGES[@]}"; do
    echo "  docker inspect --format '{{index .Config.Labels \"org.ahay.src-commit\"}}' $img"
done