# ============================================================
#  Madagascar 统一 Dockerfile（多阶段，单文件双目标）
#
#  阶段/目标：
#    builder : 编译阶段，full 与 slim 共用，只编译一次
#    full    : 完整镜像，保留源码树与全部编译工具链，可改可重编
#    slim    : 精简镜像，只保留运行时所需（默认目标，放在最后）
#
#  构建：
#    ./build.sh                       # 一次编译，产出 full + slim 两个镜像（推荐）
#    ./build.sh slim                  # 只要 slim
#    手工构建：docker build --target slim -t madagascar-slim:<日期>-<短SHA> .
#    版本号由 build.sh 生成（形如 20261210-0e2229d），手工构建时需自己填。
#
#  两个目标共用同一个 builder 阶段，compile 只执行一次：
#  后构建的目标直接命中 builder 层缓存，不会重复 make。
# ============================================================


# ---------- 阶段 1：编译层（两个目标共用） ----------
FROM ubuntu:24.04 AS builder
ENV DEBIAN_FRONTEND=noninteractive

# 安装依赖
# 刻意放在 COPY 源码之前：这样源码更新不会让这一层失效，
# 日常重建只需重编译，不必重新下载并安装全部依赖。
# python3-setuptools 必须显式安装：Python 3.12 移除了标准库 distutils，
# 而 build/api/python/SConstruct 仍 import distutils.sysconfig。
# 靠 python3-pip 间接带入 setuptools 不可靠，slim 就没有 pip。
# 这里的 apt 列表同时也是 full 镜像的运行时列表（full 继承本阶段）。
# apt 默认不重试：源抖动一次，整步失败，前面几十行全白做。给个重试。
RUN printf 'Acquire::Retries "3";\n' > /etc/apt/apt.conf.d/80-retries \
    && apt-get update && apt-get install -y --no-install-recommends \
    build-essential gcc gfortran make cmake scons swig \
    libx11-dev libxt-dev libxext-dev libxaw7-dev \
    libpng-dev libjpeg-dev libtiff-dev \
    libgd-dev libcairo2-dev libnetpbm-dev libplplot-dev freeglut3-dev \
    libfftw3-dev libsuitesparse-dev libopenmpi-dev \
    python3 python-is-python3 python3-dev python-dev-is-python3 \
    python3-numpy python3-pip python3-setuptools \
    git wget curl man-db ca-certificates \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# 复制本地源码
COPY RSFSRC /root/RSFSRC
WORKDIR /root/RSFSRC

# 编译安装
# .o 清理必须放在这条 RUN 内部：跨层删除不会释放前一层的磁盘占用，
# 只有在同一层内生成又删除，该层才不会记录这些文件。
# 并行度上限 8：CI runner 4 核无所谓，但本地几十核的机器上
# 无上限的 make 会把内存打爆（gfortran 单进程峰值可达数百 MB）。
RUN JOBS=$(nproc); [ "$JOBS" -gt 8 ] && JOBS=8; \
    ./configure --prefix=/root/RSFAPP \
    && make -j"$JOBS" \
    && make install \
    && find /root/RSFSRC -name "*.o" -delete

# 不把 Python 小版本写死：探测实际的 pythonX.Y，建 lib/python3 -> pythonX.Y 链接，
# 后面 ENV PYTHONPATH 统一走 lib/python3/site-packages。基础镜像升级 Python 版本后
# （例如 3.12 -> 3.13）重新构建即可，PYTHONPATH 仍指向有效目录。
# 若安装产物不在预期位置，在这里显式失败，而不是留到运行时静默找不到模块。
RUN set -e; \
    root=/root/RSFAPP; \
    pyver=$(python3 -c 'import sys; print("python%d.%d" % sys.version_info[:2])'); \
    [ -d "$root/lib/$pyver/site-packages" ] || { echo "❌ 找不到 $root/lib/$pyver/site-packages"; exit 1; }; \
    rm -rf "$root/lib/python3"; \
    ln -s "$pyver" "$root/lib/python3"

# 从已编译的二进制反查运行时依赖，产出精确的 deb 包清单。
# readlink -f 不可省：ldd 报 /lib/... ，但 usrmerge 后 dpkg 记录的是 /usr/lib/... ，
# 不做规范化 dpkg -S 会 100% 查不到，导致清单为空。
# 顺带在编译层先装一遍：若清单里有解析不了的包名，构建会在此失败而非留到运行时。
RUN mkdir -p /runtime && \
    ldd /root/RSFAPP/bin/* /root/RSFAPP/lib/*.so* 2>/dev/null \
      | awk '/=>/{print $3}' | grep '^/' | sort -u \
      | xargs -r -n1 readlink -f | grep '^/' | sort -u \
      | xargs -r dpkg -S 2>/dev/null | cut -d: -f1 | sed 's/:.*//' | sort -u \
      > /runtime/pkgs.txt && \
    apt-get update && apt-get install -y --no-install-recommends $(cat /runtime/pkgs.txt) && \
    apt-get clean && rm -rf /var/lib/apt/lists/*

RUN mkdir -p /root/RSFDATA /root/RSFRUN

# GPL v2 要求分发二进制时附带许可证条文。放在安装目录里，
# 这样 slim 的 COPY --from=builder /root/RSFAPP 会把它一起带过去；
# slim 内没有源码树，这份 COPYING.txt 就是镜像内唯一的许可依据。
COPY COPYING.txt /root/RSFAPP/share/doc/madagascar/COPYING.txt

# 溯源：由 build 脚本通过 --build-arg 注入。
# 镜像 tag 里只带 7 位短 SHA，这里写完整的 40 位，作为唯一依据。
ARG RSF_COMMIT=unknown
ARG RSF_DATE=unknown
LABEL org.ahay.src-commit="${RSF_COMMIT}" \
      org.ahay.src-date="${RSF_DATE}" \
      org.madagascar.variant="builder"

# 环境变量（full 直接继承本段）。注意必须逐条 ENV 写成独立指令：
# 同一条 ENV 内部无法引用该条自己刚定义的变量。
ENV RSFSRC=/root/RSFSRC/
ENV RSFROOT=/root/RSFAPP/
ENV RSFDATA=/root/RSFDATA/
ENV DATAPATH=/root/RSFDATA/
ENV PATH=$RSFROOT/bin:$PATH
ENV MANPATH=$RSFROOT/share/man:/usr/share/man
# 不要写成 "$RSFROOT/lib:$LD_LIBRARY_PATH"：变量为空时会留下尾部冒号，
# 而 LD_LIBRARY_PATH / PYTHONPATH 里的空项含义是「当前目录」，
# 于是任意工作目录下的同名库/模块都会盖住镜像自带的。
ENV LD_LIBRARY_PATH=$RSFROOT/lib
# 经 lib/python3 链接进入实际的 pythonX.Y/site-packages（见构建阶段），不写死版本。
ENV PYTHONPATH=$RSFROOT/lib/python3/site-packages
# Julia 的尾部冒号是刻意保留的：空项表示追加默认加载路径。
ENV JULIA_LOAD_PATH=$RSFROOT/lib:${JULIA_LOAD_PATH}:

WORKDIR /root/RSFRUN
CMD ["bash"]


# ---------- 目标 1：完整镜像 ----------
# 直接继承 builder：源码树、编译工具链、已装依赖全部保留。
# 代价只是比 slim 多占磁盘，换来"能改源码、能重编、能装东西"的能力。
FROM builder AS full

LABEL org.madagascar.variant="full"


# ---------- 目标 2：精简镜像（默认目标） ----------
# 干净的 ubuntu 基础，只装运行时依赖，不含任何编译工具与源码。
FROM ubuntu:24.04 AS slim
ENV DEBIAN_FRONTEND=noninteractive

ARG RSF_COMMIT=unknown
ARG RSF_DATE=unknown
LABEL org.ahay.src-commit="${RSF_COMMIT}" \
      org.ahay.src-date="${RSF_DATE}" \
      org.madagascar.variant="slim"

# 运行库：主体来自编译层推导的清单，其余为 ldd 看不到但运行时必需的。
# libgomp1 必须显式声明：多阶段镜像不保留编译层依赖。
# openmpi-bin 同理：mpirun 是程序不是共享库，ldd 推导不到。
# scons 必须留：slim 的用途就是跑 SConstruct 流程。
# python3-pip / python3-setuptools 不装：只在编译期需要（builder 已装），
# 运行时 import rsf.proj 用不到，缺了它们 slim 反而少几十 MB。
COPY --from=builder /runtime/pkgs.txt /runtime/pkgs.txt
RUN printf 'Acquire::Retries "3";\n' > /etc/apt/apt.conf.d/80-retries \
    && apt-get update && apt-get install -y --no-install-recommends \
    $(cat /runtime/pkgs.txt) \
    libgomp1 \
    libx11-6 libxt6 libxext6 libxaw7 \
    libpng16-16 libjpeg-turbo8 libtiff6 \
    python3 python-is-python3 python3-numpy scons man-db \
    openmpi-bin \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/* /runtime/pkgs.txt \
    && mkdir -p /root/RSFDATA /root/RSFRUN

# 只搬安装产物，不搬源码树与编译工具
COPY --from=builder /root/RSFAPP /root/RSFAPP

# 重新确保 lib/python3 链接指向当前 Python 版本的 site-packages。
# 不依赖 COPY --from 对符号链接的处理方式；目标目录缺失则显式失败。
RUN set -e; \
    root=/root/RSFAPP; \
    pyver=$(python3 -c 'import sys; print("python%d.%d" % sys.version_info[:2])'); \
    [ -d "$root/lib/$pyver/site-packages" ] || { echo "❌ 找不到 $root/lib/$pyver/site-packages"; exit 1; }; \
    rm -rf "$root/lib/python3"; \
    ln -s "$pyver" "$root/lib/python3"

# 与 builder 阶段同名同值。刻意不设 RSFSRC：slim 内没有源码树。
ENV RSFROOT=/root/RSFAPP/
ENV RSFDATA=/root/RSFDATA/
ENV DATAPATH=/root/RSFDATA/
ENV PATH=$RSFROOT/bin:$PATH
ENV MANPATH=$RSFROOT/share/man:/usr/share/man
# 同 builder 阶段：不带尾部冒号，避免把当前目录塞进库/模块搜索路径；
# PYTHONPATH 同样经 lib/python3 链接，不写死 Python 小版本。
ENV LD_LIBRARY_PATH=$RSFROOT/lib
ENV PYTHONPATH=$RSFROOT/lib/python3/site-packages
ENV JULIA_LOAD_PATH=$RSFROOT/lib:${JULIA_LOAD_PATH}:

WORKDIR /root/RSFRUN
CMD ["bash"]