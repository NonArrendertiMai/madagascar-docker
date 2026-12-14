# Madagascar Docker

把 [Madagascar](https://ahay.org/)（地震/信号处理软件，简称 RSF）打包成 Docker 镜像，
以 **GitHub Release 资产**方式分发，无需容器 registry。

镜像由 GitHub Actions 从 [ahay/src](https://github.com/ahay/src) 的 master 分支自动构建，
版本号为**上游提交日期 + 7 位短 SHA**（形如 `20261210-0e2229d`）。

| | full | slim |
|---|---|---|
| 镜像 | `madagascar-full:YYYYMMDD-<短SHA>`<br>`madagascar-full:latest` | `madagascar-slim:YYYYMMDD-<短SHA>`<br>`madagascar-slim:latest` |
| 压缩包大小 | 约 986 MB | 约 375 MB |
| 源码树 | ✅ `/root/RSFSRC` | ❌ |
| 编译器与 SWIG | ✅ gcc / gfortran / make / swig | ❌ |
| scons | ✅ | ✅ 跑 SConstruct 流程必需 |
| 可改源码重编 | ✅ | ❌ |
| 程序数量 | 2023 | 2023 |
| 适用场景 | 改 Madagascar 源码、加自己的模块 | 日常跑 `scons` 处理流程 |

两个镜像的**程序完全相同**（同一份构建产物），差异只在源码树和工具链。
最新版本见 [Releases](https://github.com/NonArrendertiMai/madagascar-docker/releases)。

---

## 下载与安装

### 1. 下载

在 [Releases](https://github.com/NonArrendertiMai/madagascar-docker/releases) 页选择版本，
下载所需的两个文件：

- `madagascar-slim-<版本>.tar.gz` 或 `madagascar-full-<版本>.tar.gz`
- 同名的 `.sha256` 校验文件

以 `20261210-0e2229d` 为例：

```bash
VERSION=20261210-0e2229d
BASE=https://github.com/NonArrendertiMai/madagascar-docker/releases/download/$VERSION

curl -L --fail -O "$BASE/madagascar-slim-$VERSION.tar.gz"
curl -L --fail -O "$BASE/madagascar-slim-$VERSION.tar.gz.sha256"
```

要 full 就把文件名里的 `slim` 换成 `full`。

### 2. 校验并导入

```bash
sha256sum -c madagascar-slim-$VERSION.tar.gz.sha256
docker load -i madagascar-slim-$VERSION.tar.gz
```

`docker load` 能直接读取 gzip 压缩包，不必先解压（等价于
`gunzip -c ... | docker load`）。导入后得到两个 tag：
`madagascar-slim:$VERSION` 和 `madagascar-slim:latest`。

**离线分发**：目标机器不能上网时，提前把 `.tar.gz` 与 `.sha256` 拷过去，
在目标机器上执行上面两条命令即可。

### 3. 验证

```bash
docker images | grep madagascar
docker run --rm madagascar-slim:latest bash -c 'sfspike n1=10 | sfin'
```

能画出 `sfspike` 的内容就说明镜像可用。

---

## 使用

### 目录约定

```
/root/RSFAPP     安装产物（bin / lib / share）  → RSFROOT
/root/RSFSRC     源码树（仅 full）               → RSFSRC
/root/RSFDATA    DATAPATH，二进制数据
/root/RSFRUN     工作目录，WORKDIR
```

镜像默认以 root 运行。使用时把宿主的项目目录和数据目录挂载进去：

```bash
# 在含 SConstruct 的项目目录里跑 scons
docker run --rm \
  -v "$PWD:/root/RSFRUN" -v ~/RSFDATA:/root/RSFDATA \
  -w /root/RSFRUN \
  madagascar-slim:latest scons

# 直接运行 Madagascar 命令
docker run --rm \
  -v "$PWD:/root/RSFRUN" -v ~/RSFDATA:/root/RSFDATA \
  -w /root/RSFRUN \
  madagascar-slim:latest sfin data.rsf

# 进交互 shell
docker run --rm -it \
  -v "$PWD:/root/RSFRUN" -v ~/RSFDATA:/root/RSFDATA \
  -w /root/RSFRUN \
  madagascar-slim:latest bash
```

镜像包含 `sfpen` / `scons view` 图形显示、Python 3.12 + numpy + SWIG
（`import m8r, rsf.proj`）、FFTW 多线程、TIFF / JPEG / PPM 输出与 MPI（`mpirun`）。

> **注意**：当前版本已移除 `sfftw` 与 `mwfft` / `mwfft3d`，分别改用
> `sffft`（`sffft1` / `sffft2` / `sffft3`）与 `sffft3d`；
> SConstruct 里的 `Flow(..., 'fftw forward')` 相应改成 `'fft forward'`。

### 宿主辅助函数

把下面内容加入宿主机 `~/.bashrc`。作用是把 `scons` 和常用命令包进容器里跑，
不用切换环境。

```bash
# ============ Madagascar Docker ============
export DATAPATH=~/RSFDATA/

# 要用的镜像。按需改这里切换版本 / 变体。
RSF_IMAGE="${RSF_IMAGE:-madagascar-slim:latest}"

# 免常驻：跑 scons 类命令
dscons() {
    local x11=()
    if [ -n "${DISPLAY:-}" ] && [ -d /tmp/.X11-unix ]; then
        x11+=(--net=host -e "DISPLAY=$DISPLAY" -v /tmp/.X11-unix:/tmp/.X11-unix)
    fi
    if [ -f "$HOME/.Xauthority" ]; then
        x11+=(-v "$HOME/.Xauthority:/root/.Xauthority")
    fi
    docker run -it --rm \
        "${x11[@]}" \
        -v "$PWD:/root/RSFRUN" \
        -v "$DATAPATH:/root/RSFDATA" \
        -w /root/RSFRUN \
        "$RSF_IMAGE" \
        scons "$@"
}

# 启动常驻容器（跑完记得 dstop）
dstart() {
    local x11=()
    if [ -n "${DISPLAY:-}" ] && [ -d /tmp/.X11-unix ]; then
        x11+=(--net=host -e "DISPLAY=$DISPLAY" -v /tmp/.X11-unix:/tmp/.X11-unix)
    fi
    if [ -f "$HOME/.Xauthority" ]; then
        x11+=(-v "$HOME/.Xauthority:/root/.Xauthority")
    fi
    docker rm -f madagascar >/dev/null 2>&1
    docker run -d \
        --name madagascar \
        --restart unless-stopped \
        "${x11[@]}" \
        -v "$PWD:/root/RSFRUN" \
        -v "$DATAPATH:/root/RSFDATA" \
        "$RSF_IMAGE" \
        sleep infinity
}

# 在常驻容器里执行命令。不带参数则进交互 shell。
d() {
    if ! docker ps --filter "name=^/madagascar$" --format '{{.Names}}' | grep -q .; then
        echo -e "\033[31m没有找到运行中的 madagascar 容器，请先执行 dstart\033[0m" >&2
        return 1
    fi
    if [ $# -eq 0 ]; then
        docker exec -it madagascar bash
    else
        docker exec -it madagascar "$@"
    fi
}

dstop() {
    docker stop madagascar >/dev/null 2>&1 && echo "已停止 madagascar 容器"
    docker rm madagascar >/dev/null 2>&1
}
```

保存后 `source ~/.bashrc`。

#### 用法

```bash
cd 你的项目目录          # 含 SConstruct 的目录

dscons                  # 等价于容器内 scons
dscons -c               # 清理
dscons view             # 查看图形结果（需要 X11）
dscons -Q               # 交互式 scons

dstart                  # 启动常驻容器
d ls -a                 # 在容器里跑任意命令
d sfin data.rsf
dstop                   # 用完关闭
```

**建议优先用 `dscons`**：它免常驻，用完即走，不占内存。

### X11 前置配置

要用 `scons view` 或 `sfpen` 显示图形：

```bash
# 允许容器访问 X11
xhost +local:docker
xhost +local:root

# 若通过 SSH 连接，需要开启 X11 转发（/etc/ssh/sshd_config）
#   X11Forwarding yes
#   X11DisplayOffset 10
#   X11UseLocalhost no
# 然后 sudo systemctl restart sshd
```

### 镜像溯源

每个镜像都带 LABEL，可回溯到确切的源码 commit：

```bash
docker inspect --format '{{index .Config.Labels "org.ahay.src-commit"}}' madagascar-slim:latest
# → 0e2229d7894e9d1340755b1d397def04cef338aa

docker inspect --format '{{index .Config.Labels "org.ahay.src-date"}}' madagascar-slim:latest
# → 2026-12-10
```

版本号里的日期与短 SHA 来自上游提交，完整的 40 位 commit 以上述 LABEL 和
Release 说明为准。

---

## 许可

打出来的镜像里是 [Madagascar](https://github.com/ahay/src) 的二进制，
而 Madagascar 以 **GNU GPL v2** 发布，完整条文见本仓库的 [`COPYING.txt`](COPYING.txt)。

- 镜像可以自由使用、修改、再分发，但再分发时须同样遵循 GPL v2；
- **对应源码**即 Release 说明里记录的那个上游 commit
  （`https://github.com/ahay/src/tree/<commit>`），镜像的
  `org.ahay.src-commit` 标签与之对应；
- 本仓库贡献的构建脚本、Dockerfile 与文档本身也不设额外限制，随上游一并按 GPL v2 分发。

两个镜像内也各带一份许可条文：`/root/RSFAPP/share/doc/madagascar/COPYING.txt`。

---

## 参考

- 官网：<https://ahay.org/wiki/Main_Page>
- 安装指南：<https://ahay.org/wiki/Installation>
- 高级安装（含依赖清单）：<https://ahay.org/wiki/Advanced_Installation>
- 源码：<https://github.com/ahay/src>
