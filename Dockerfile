# Madagascar 镜像：builder 编译，full 保留源码与工具链，slim 仅运行时。
# 构建入口见 build.sh，使用说明见 README.md。


# ---------- 阶段 1：编译层（两个目标共用） ----------
FROM ubuntu:24.04 AS builder
ENV DEBIAN_FRONTEND=noninteractive

# 依赖层放在源码之前，源码更新不触发重装。
# Python 3.12 无 distutils，setuptools 供构建脚本使用。
# apt 重试，避免源抖动导致整步失败。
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

COPY RSFSRC /root/RSFSRC
WORKDIR /root/RSFSRC

# .o 必须在同一 RUN 内删除，跨层删除不释放空间。
# 并行度上限 8，避免 gfortran 占用过多内存。
# 非 root 用户需要读取并执行 /root/RSFAPP。
RUN JOBS=$(nproc); [ "$JOBS" -gt 8 ] && JOBS=8; \
    ./configure --prefix=/root/RSFAPP \
    && make -j"$JOBS" \
    && make install \
    && chmod -R o+rX /root/RSFAPP \
    && find /root/RSFSRC -name "*.o" -delete

# 探测实际 pythonX.Y，建立 lib/python3 链接，供 PYTHONPATH 使用。
# 目录缺失时构建失败。
RUN set -e; \
    root=/root/RSFAPP; \
    pyver=$(python3 -c 'import sys; print("python%d.%d" % sys.version_info[:2])'); \
    [ -d "$root/lib/$pyver/site-packages" ] || { echo "❌ 找不到 $root/lib/$pyver/site-packages"; exit 1; }; \
    rm -rf "$root/lib/python3"; \
    ln -s "$pyver" "$root/lib/python3"

# 从已编译二进制反查运行时 deb 包；readlink -f 用于 usrmerge 路径规范化。
# 在编译层先装一遍，清单无法解析时立即失败。
RUN mkdir -p /runtime && \
    ldd /root/RSFAPP/bin/* /root/RSFAPP/lib/*.so* 2>/dev/null \
      | awk '/=>/{print $3}' | grep '^/' | sort -u \
      | xargs -r -n1 readlink -f | grep '^/' | sort -u \
      | xargs -r dpkg -S 2>/dev/null | cut -d: -f1 | sed 's/:.*//' | sort -u \
      > /runtime/pkgs.txt && \
    apt-get update && apt-get install -y --no-install-recommends $(cat /runtime/pkgs.txt) && \
    apt-get clean && rm -rf /var/lib/apt/lists/*

RUN mkdir -p /root/RSFDATA /root/RSFRUN

# 镜像内附 GPL v2 许可证；slim 也会随 RSFAPP 一起带上。
COPY COPYING.txt /root/RSFAPP/share/doc/madagascar/COPYING.txt

# 非 root 用户需要遍历 /root 才能访问 RSFAPP，且许可证文件需可读。
RUN chmod o+x /root \
    && chmod o+r /root/RSFAPP/share/doc/madagascar/COPYING.txt

# 由 build.sh 注入；完整 SHA 写入镜像标签。
ARG RSF_COMMIT=unknown
ARG RSF_DATE=unknown
LABEL org.ahay.src-commit="${RSF_COMMIT}" \
      org.ahay.src-date="${RSF_DATE}" \
      org.madagascar.variant="builder"

# 每条 ENV 独立声明；同一条 ENV 内不能引用刚定义的变量。
ENV RSFSRC=/root/RSFSRC/
ENV RSFROOT=/root/RSFAPP/
ENV RSFDATA=/root/RSFDATA/
ENV DATAPATH=/root/RSFDATA/
ENV PATH=$RSFROOT/bin:$PATH
ENV MANPATH=$RSFROOT/share/man:/usr/share/man
# 库/模块路径不加尾部冒号：空项表示当前目录，会覆盖镜像自带内容。
ENV LD_LIBRARY_PATH=$RSFROOT/lib
ENV PYTHONPATH=$RSFROOT/lib/python3/site-packages
# 尾部冒号表示保留 Julia 默认加载路径。
ENV JULIA_LOAD_PATH=$RSFROOT/lib:${JULIA_LOAD_PATH}:

WORKDIR /root/RSFRUN
CMD ["bash"]


# ---------- 目标 1：完整镜像 ----------
# 保留源码树、编译工具链和已装依赖。
FROM builder AS full

LABEL org.madagascar.variant="full"


# ---------- 目标 2：精简镜像（默认目标） ----------
# 仅运行时依赖和安装产物，不含编译工具与源码。
FROM ubuntu:24.04 AS slim
ENV DEBIAN_FRONTEND=noninteractive

ARG RSF_COMMIT=unknown
ARG RSF_DATE=unknown
LABEL org.ahay.src-commit="${RSF_COMMIT}" \
      org.ahay.src-date="${RSF_DATE}" \
      org.madagascar.variant="slim"

# 运行时依赖来自 builder 推导的清单；以下为 ldd 推导不到的补充。
# libgomp1、openmpi-bin、scons 需显式安装。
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
    && mkdir -p /root/RSFDATA /root/RSFRUN \
    && chmod o+x /root

COPY --from=builder /root/RSFAPP /root/RSFAPP

# 重新建立 lib/python3 链接，不依赖 COPY 对符号链接的处理。
RUN set -e; \
    root=/root/RSFAPP; \
    pyver=$(python3 -c 'import sys; print("python%d.%d" % sys.version_info[:2])'); \
    [ -d "$root/lib/$pyver/site-packages" ] || { echo "❌ 找不到 $root/lib/$pyver/site-packages"; exit 1; }; \
    rm -rf "$root/lib/python3"; \
    ln -s "$pyver" "$root/lib/python3"

# 与 builder 阶段同名同值；slim 无源码树，不设 RSFSRC。
ENV RSFROOT=/root/RSFAPP/
ENV RSFDATA=/root/RSFDATA/
ENV DATAPATH=/root/RSFDATA/
ENV PATH=$RSFROOT/bin:$PATH
ENV MANPATH=$RSFROOT/share/man:/usr/share/man
# 同 builder 阶段：库/模块路径不加尾部冒号。
ENV LD_LIBRARY_PATH=$RSFROOT/lib
ENV PYTHONPATH=$RSFROOT/lib/python3/site-packages
ENV JULIA_LOAD_PATH=$RSFROOT/lib:${JULIA_LOAD_PATH}:

WORKDIR /root/RSFRUN
CMD ["bash"]