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
每个镜像需要下载两个文件（只下载 slim 或 full 其中一个即可）：

- `madagascar-slim-<版本>.tar.gz` 或 `madagascar-full-<版本>.tar.gz`
- 同名的 `.sha256` 校验文件

以 `20261210-0e2229d` 为例：

```bash
VERSION=20261210-0e2229d
BASE=https://github.com/NonArrendertiMai/madagascar-docker/releases/download/$VERSION

curl -L --fail -O "$BASE/madagascar-slim-$VERSION.tar.gz"
curl -L --fail -O "$BASE/madagascar-slim-$VERSION.tar.gz.sha256"
```

要 full 就把文件名里的 `slim` 换成 `full`。只下载其中一个镜像时，辅助脚本会自动使用已加载的那个。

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
# 只下载了 full 时把 madagascar-slim 换成 madagascar-full
```

能画出 `sfspike` 的内容就说明镜像可用。

---

## 使用

### 目录约定

```
/root/RSFAPP     安装产物（bin / lib / share）  → RSFROOT
/root/RSFSRC     源码树（仅 full）               → RSFSRC
/root/RSFRUN     工作目录，WORKDIR
$DATAPATH        二进制数据，容器内使用相同绝对路径
```

辅助脚本会把宿主机 `$DATAPATH`（默认 `~/RSFDATA`）挂载到容器内**相同绝对路径**，
并把容器内 `DATAPATH` / `RSFDATA` 设为该路径。这样 RSF 头文件里的 `in=...`
在宿主机和容器内都能解析。此前用旧脚本生成的 `.rsf` 仍写着 `/root/RSFDATA/...`，
需重新生成，或把头文件里的该前缀替换成宿主机 `$DATAPATH`。

直接 `docker run` 时镜像默认以 root 运行，生成的文件属 `root:root`。
要避免这一点并保持路径一致，先建好数据目录，再加上 `--user`、`HOME=/tmp`、
`-e DATAPATH` 和同路径挂载：

```bash
mkdir -p ~/RSFDATA

# 在含 SConstruct 的项目目录里跑 scons
docker run --rm \
  --user "$(id -u):$(id -g)" -e HOME=/tmp \
  -e "DATAPATH=$HOME/RSFDATA/" -e "RSFDATA=$HOME/RSFDATA/" \
  -v "$PWD:/root/RSFRUN" -v "$HOME/RSFDATA:$HOME/RSFDATA" \
  -w /root/RSFRUN \
  madagascar-slim:latest scons

# 直接运行 Madagascar 命令
docker run --rm \
  --user "$(id -u):$(id -g)" -e HOME=/tmp \
  -e "DATAPATH=$HOME/RSFDATA/" -e "RSFDATA=$HOME/RSFDATA/" \
  -v "$PWD:/root/RSFRUN" -v "$HOME/RSFDATA:$HOME/RSFDATA" \
  -w /root/RSFRUN \
  madagascar-slim:latest sfin data.rsf
```

只下载了 full 时，把示例里的 `madagascar-slim:latest` 换成 `madagascar-full:latest`。

### 辅助脚本（推荐）

仓库根目录的 [`madagascar-docker.sh`](madagascar-docker.sh) 把常用操作封装成 shell 函数。
把它放到本地并在 `~/.bashrc` 中加载：

```bash
curl -fsSL https://raw.githubusercontent.com/NonArrendertiMai/madagascar-docker/main/madagascar-docker.sh \
  -o ~/.madagascar-docker.sh

echo '[ -f ~/.madagascar-docker.sh ] && source ~/.madagascar-docker.sh' >> ~/.bashrc
source ~/.bashrc
```

脚本只定义函数，加载时不会启动容器；它不包含在镜像和 Release 的 tar 包里，
从本仓库获取（不能直连 GitHub 时，可先走代理或直接复制文件内容）。

| 函数 | 作用 |
|---|---|
| `drun <命令> [参数...]` | 在一次性容器里执行任意命令，如 `drun sfin data.rsf` |
| `dsf '<命令或管道>'` | 在容器内执行整条命令 / 管道 |
| `dpy <脚本> [参数...]` | 运行 Python 脚本（`m8r` / `rsf.proj`） |
| `dinfo <文件>...` | 打印 RSF 头与数据统计（`sfin` + `sfattr`） |
| `dview <文件.vpl>...` | 用 `sfpen` 显示图形（需要 X11） |
| `dscons [参数...]` | 在当前目录跑 `scons` |
| `dmpi <参数...>` | 跑 `mpirun`（已处理 root 运行限制） |
| `dsh` | 一次性交互 shell |
| `dstart` / `d` / `dstop` | 启动 / 进入 / 停止常驻容器 |
| `droot [命令...]` | 以容器内 root 进入 / 执行常驻容器（改 `/root/RSFSRC` 用） |

`dstart` 在启动时把当前目录挂到 `/root/RSFRUN`；一次性命令（`drun`、`dscons` 等）
按执行时的当前目录挂载。`d` / `droot` 只进入已有容器，不会改变挂载目录。
宿主机 `$DATAPATH` 挂载到容器内相同绝对路径，并设置容器内 `DATAPATH` 为该路径。
镜像可用 `RSF_IMAGE` 指定；未指定时自动选择本地已加载的镜像：优先
`madagascar-slim:latest`，没有则用 `madagascar-full:latest`，两者都没有会报错提示先
`docker load`。只下载 full 也能直接用；同时存在时默认 slim。

除 `droot` 外，容器都以宿主机当前 UID/GID 运行（`--user "$(id -u):$(id -g)"`），
容器内 `HOME=/tmp`，因此生成的 `.rsf`、`.rsf@`、SCons 产物在宿主机上归当前用户。
脚本还会只读挂载宿主机的 `/etc/passwd` 和 `/etc/group`，让容器内能解析用户名。

#### 常见用法

```bash
# 单条命令 / 查看头信息
drun sfin data.rsf
dinfo data.rsf other.rsf

# 一行管道（引号内按容器内的 shell 解析，可用 | 和 >）
dsf 'sfspike n1=1000 k1=300 | sfbandpass fhi=2 phase=y | sfwiggle | sfpen'

# 运行 Python 脚本
dpy flow.py

# SCons 流程
dscons -Q
dscons -j4
dscons -n            # 只打印将要执行的命令
dscons view          # 依次显示图形（需要 X11）
dscons -c            # 清理

# SEGY / SU 与 RSF 互转（文件放在当前目录）
dsf 'sfsegyread tape=line.sgy tfile=line.h > line.rsf'
dsf 'sfsegywrite < line.rsf tape=out.sgy'

# 交互 shell：连续执行多条命令，避免反复启动容器
dsh

# 常驻容器（适合边改边跑）
dstart
d sfin data.rsf
dstop

# full 镜像：平时以当前用户运行，改源码时用 droot
RSF_IMAGE=madagascar-full:latest dstart
droot            # 容器内 root shell；cd /root/RSFSRC 后 make / make install
dstop
```

**权限与属主**：旧版本脚本以 root 运行，可能已在 `~/test`、`~/RSFDATA`
留下 `root:root` 文件，可一次性修正：

```bash
sudo chown -R "$USER:$USER" ~/test ~/RSFDATA
```

`droot` 只用于修改容器内的 `/root/RSFSRC` 等，不要用它往挂载目录写文件；
修改保存在容器可写层，`dstop` 删除容器后丢失，长期保留需复制到宿主机或重新构建镜像。

**切换镜像**：`RSF_IMAGE=madagascar-full:latest dscons`，或写进 `~/.bashrc` 长期生效。

**额外挂载**：数据不在当前目录或 `$DATAPATH` 时，用 `RSF_EXTRA` 追加 docker 参数。
它是 bash 数组，每个元素是一个独立参数，需要**单独一行**赋值：

```bash
RSF_EXTRA=(-v /mnt/segy:/segy:ro --cpus=4)
dsf 'sfsegyread tape=/segy/line.sgy tfile=line.h > line.rsf'
```

### 常用 Madagascar 命令速查

| 用途 | 命令 |
|---|---|
| 生成测试数据 | `sfspike` `sfmath` `sfnoise` |
| 查看 / 修改头 | `sfin` `sfattr` `sfget` `sfput` `sfheadermath` |
| 窗口与轴操作 | `sfwindow` `sftransp` `sfcat` `sfstack` |
| 滤波与变换 | `sfbandpass` `sffft1` `sffft3` `sfscale` `sfadd` |
| SEGY / SU | `sfsegyread` `sfsegywrite` |
| 绘图 | `sfwiggle` `sfgrey` `sfcontour` `sfbox` `sfgraph` `sfpen` |
| 查文档 | 命令不带参数；或 `drun sfdoc -k <关键词>` |

几点说明：

- `sfget` 是**读头里的参数值**，不是下载工具；`sfdd` 用于数据类型转换。
- `dmpi` 以当前 UID 运行；若宿主机本身是 root，脚本会设置 OpenMPI 以 root
  运行所需的许可变量（`dmpi -n 2 hostname` 输出两行）。
- 绘图程序输出 `.vpl`，显示需要 X11（`dview` 或 `scons view`）；也可以不显示直接导出：
  `dsf 'vpconvert format=png fig.vpl'` 生成 `fig.png`。支持
  `ps` / `eps` / `png` / `svg` / `ppm` / `jpeg` / `tiff` / `gif`；
  PDF 用 `dsf 'vpconvert pen=pdf format=pdf fig.vpl'`（默认 `format=pdf` 依赖外部
  `epstopdf`，镜像未装）。
- `sfwiggle` / `sfgrey` / `sfcontour` 等既可以写成管道，也可以放进
  SConstruct 的 `Flow` / `Result`。

### X11 前置配置

要用 `scons view` / `sfpen` 显示图形：

```bash
# 允许本机用户访问 X11（脚本会挂载 ~/.Xauthority，通常不需要）
xhost +si:localuser:"$USER"

# 若通过 SSH 连接，需要开启 X11 转发（/etc/ssh/sshd_config）
#   X11Forwarding yes
#   X11DisplayOffset 10
#   X11UseLocalhost no
# 然后 sudo systemctl restart sshd
```

辅助脚本检测到 `DISPLAY` 时会自动加 `--net=host`，并挂载
`/tmp/.X11-unix` 与 `~/.Xauthority`（文件不存在就不挂），同时设置
`XAUTHORITY=/root/.Xauthority`。本地桌面和 SSH X11 转发都适用；SSH 转发时
`DISPLAY` 常是 `主机名:10.0`，这时 `--net=host` 是必需的（去掉会报
`Can't open display`）。常驻容器在 `dstart` 时固定了当时的 `DISPLAY`，
换会话后请先 `dstop` 再 `dstart`。

脚本不挂载整个 `/tmp` 和 `/var/tmp`（实测出图不需要，挂载反而会覆盖容器
自己的 `/tmp`）。万一遇到容器内临时文件相关的报错，可在脚本里取消对应注释后重试。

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
