# ============================================================
#  Madagascar 统一 Dockerfile（多阶段，单文件双目标）
#
#  阶段/目标：
#    builder : 编译阶段，full 与 slim 共用，只编译一次
#    full    : 完整镜像，保留源码树与全部编译工具链，可改可重编
#    slim    : 精简镜像，只保留运行时所需（默认目标，放在最后）
#
#  构建：
#    docker build --target full -t madagascar.full.<date> .
#    docker build --target slim -t madagascar.slim.<date> .
#    build.sh 会依次构建两者，第二次命中 builder 层缓存，不会重复编译。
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
RUN apt-get update && apt-get install -y --no-install-recommends \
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
RUN ./configure --prefix=/root/RSFAPP \
    && make -j$(nproc) \
    && make install \
    && find /root/RSFSRC -name "*.o" -delete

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

# 溯源：由 build 脚本通过 --build-arg 注入。
# 日期版本号无法唯一标识一次构建（同一天 master 可能被推多次），
# 真正定位代码版本的是这个 commit。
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
ENV LD_LIBRARY_PATH=$RSFROOT/lib:$LD_LIBRARY_PATH
ENV PYTHONPATH=$RSFROOT/lib/python3.12/site-packages:$PYTHONPATH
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
COPY --from=builder /runtime/pkgs.txt /runtime/pkgs.txt
RUN apt-get update && apt-get install -y --no-install-recommends \
    $(cat /runtime/pkgs.txt) \
    libgomp1 \
    libx11-6 libxt6 libxext6 libxaw7 \
    libpng16-16 libjpeg-turbo8 libtiff6 \
    python3 python-is-python3 python3-numpy python3-pip scons \
    python3-setuptools man-db \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/* /runtime/pkgs.txt \
    && mkdir -p /root/RSFDATA /root/RSFRUN

# 只搬安装产物，不搬源码树与编译工具
COPY --from=builder /root/RSFAPP /root/RSFAPP

# 与 builder 阶段同名同值。刻意不设 RSFSRC：slim 内没有源码树。
ENV RSFROOT=/root/RSFAPP/
ENV RSFDATA=/root/RSFDATA/
ENV DATAPATH=/root/RSFDATA/
ENV PATH=$RSFROOT/bin:$PATH
ENV MANPATH=$RSFROOT/share/man:/usr/share/man
ENV LD_LIBRARY_PATH=$RSFROOT/lib:$LD_LIBRARY_PATH
ENV PYTHONPATH=$RSFROOT/lib/python3.12/site-packages:$PYTHONPATH
ENV JULIA_LOAD_PATH=$RSFROOT/lib:${JULIA_LOAD_PATH}:

WORKDIR /root/RSFRUN
CMD ["bash"]