# Madagascar Docker

将 [Madagascar](https://ahay.org/)（地震/信号处理软件，简称 RSF）打包成 Docker 镜像，
以 **GitHub Release 资产**方式分发，无需容器 registry。

镜像由 GitHub Actions 从 [ahay/src](https://github.com/ahay/src) 的 master 分支自动构建，
版本号为**上游提交日期 + 7 位短 SHA**（形如 `20261210-0e2229d`）。

| | full | slim |
|---|---|---|
| 镜像标签 | `madagascar-full:YYYYMMDD-<短SHA>`<br>`madagascar-full:latest` | `madagascar-slim:YYYYMMDD-<短SHA>`<br>`madagascar-slim:latest` |
| 压缩包大小 | 约 980 MB | 约 380 MB |
| 源码 | ✅ `/root/RSFSRC` | ❌ |
| 编译器及工具 | ✅ gcc / gfortran / make / swig | ❌ |
| scons | ✅ | ✅ |
| 可改源码重编 | ✅ | ❌ |

两个镜像的**程序完全相同**，差异在于是否包含源码和工具链。
最新版本见 [Releases](https://github.com/NonArrendertiMai/madagascar-docker/releases)。

---

## 下载与安装

### 1. 下载

在 [Releases](https://github.com/NonArrendertiMai/madagascar-docker/releases) 页选择版本，
或直接下载最新版：

full 版

```bash
curl -fLO https://github.com/NonArrendertiMai/madagascar-docker/releases/latest/download/madagascar-full.tar.gz
```

slim 版

```bash
curl -fLO https://github.com/NonArrendertiMai/madagascar-docker/releases/latest/download/madagascar-slim.tar.gz
```

下载指定版本时，把 `latest/download` 换成 `download/<版本>`，例如 `20261210-0e2229d`：

full 版

```bash
curl -fLO https://github.com/NonArrendertiMai/madagascar-docker/releases/download/20261210-0e2229d/madagascar-full.tar.gz
```

slim 版

```bash
curl -fLO https://github.com/NonArrendertiMai/madagascar-docker/releases/download/20261210-0e2229d/madagascar-slim.tar.gz
```

### 2. 导入

full 版

```bash
docker load -i madagascar-full.tar.gz
```

slim 版

```bash
docker load -i madagascar-slim.tar.gz
```

导入后得到两个 tag：
`madagascar-full:<版本>` 和 `madagascar-full:latest`，或 `madagascar-slim:<版本>` 和 `madagascar-slim:latest`。
Release 中的压缩包文件名不带版本号，可用 `docker images | grep madagascar` 查看 tag。

**离线分发**：目标机器不能上网时，将 `.tar.gz` 拷贝，执行以上命令即可。

### 3. 验证

full 版

```bash
docker images | grep madagascar
docker run --rm madagascar-full:latest bash -c 'sfspike n1=10 | sfin'
```

slim 版

```bash
docker images | grep madagascar
docker run --rm madagascar-slim:latest bash -c 'sfspike n1=10 | sfin'
```

打印出 `sfspike` 的 RSF 头信息说明镜像可用。

---

## 使用

### 目录约定

| 宿主机路径 | 用途 | 容器路径 |
|---|---|---|
| | 安装目录 | `/root/RSFAPP` |
| | 源码目录 | `/root/RSFSRC` |
| `$PWD` | 工作目录 | `/root/RSFRUN` |
| `$DATAPATH` | 二进制数据目录 | `$DATAPATH` |

辅助脚本会将宿主机 `$DATAPATH`（例如 `/home/user/RSFDATA`）挂载到容器内**相同绝对路径**，
并将容器内 `DATAPATH` / `RSFDATA` 设为该路径。这样 RSF 头文件中的 `in=...`
在宿主机和容器内都能解析。
直接 `docker run` 时镜像默认以 root 运行，生成的文件归属为 `root:root`。
要避免这一点并保持路径一致，先创建数据目录，再加上 `--user`、`HOME=/tmp`、
`-e DATAPATH` 和同路径挂载：

```bash
mkdir -p ~/RSFDATA

# 在含 SConstruct 的目录中运行 scons
docker run --rm \
  --user "$(id -u):$(id -g)" -e HOME=/tmp \
  -e "DATAPATH=$HOME/RSFDATA/" -e "RSFDATA=$HOME/RSFDATA/" \
  -v "$PWD:/root/RSFRUN" -v "$HOME/RSFDATA:$HOME/RSFDATA" \
  -w /root/RSFRUN \
  madagascar-slim:latest scons

# 可将最后的 scons 替换为其他命令，如 sfin data.rsf
```

使用 full 版镜像时，将示例中的 `madagascar-slim:latest` 替换为 `madagascar-full:latest`。

### 辅助脚本（推荐）

仓库中的 [`madagascar-docker.sh`](madagascar-docker.sh) 把常用操作封装成 shell 函数。
将其保存至宿主机，并在 `~/.bashrc` 中加载：

```bash
curl -fsSL https://raw.githubusercontent.com/NonArrendertiMai/madagascar-docker/main/madagascar-docker.sh \
  -o ~/.madagascar-docker.sh

echo '[ -f ~/.madagascar-docker.sh ] && source ~/.madagascar-docker.sh' >> ~/.bashrc
source ~/.bashrc
```

脚本只定义函数，不包含在镜像和 Release 的压缩包中。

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

`dstart` 在启动时把当前目录挂载至 `/root/RSFRUN`；
一次性命令（`drun`、`dscons` 等）按执行时的当前目录挂载；
`d` / `droot` 只进入已有容器，不会改变挂载目录。
宿主机 `$DATAPATH` 挂载到容器内相同绝对路径，并设置容器内 `DATAPATH` 为该路径。
镜像可用 `RSF_IMAGE` 指定，未指定时自动选择本地已加载的镜像。优先
`madagascar-slim:latest`，slim 版镜像不存在则选择 `madagascar-full:latest`，两者都不存在会报错并提示先
`docker load`。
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

**权限与归属**：`droot` 只用于修改容器内的 `/root/RSFSRC` 等，不要用它往挂载目录写文件；
修改保存在容器可写层，`dstop` 删除容器后丢失，长期保留需复制到宿主机或重新构建镜像。

**切换镜像**：`RSF_IMAGE=madagascar-full:latest dscons`，或添加至 `.bashrc` 长期生效。

**额外挂载**：数据不在当前目录或 `$DATAPATH` 时，用 `RSF_EXTRA` 追加 docker 参数。
它是 bash 数组，每个元素是一个独立参数，需要**单独一行**赋值：

```bash
RSF_EXTRA=(-v /mnt/segy:/segy:ro --cpus=4)
dsf 'sfsegyread tape=/segy/line.sgy tfile=line.h > line.rsf'
```

### X11 前置配置

使用 `scons view` / `sfpen` 显示图形，需要做X11转发配置：

允许本机用户访问 X11（脚本会挂载 ~/.Xauthority，通常不需要）

```bash
xhost +si:localuser:"$USER"
```

修改 `/etc/ssh/sshd_config`，去除以下几行的注释并确认配置相同

```bash
X11Forwarding yes
X11DisplayOffset 10
X11UseLocalhost no
```

然后执行

```bash
sudo systemctl restart sshd
```

辅助脚本检测到 `DISPLAY` 时会自动加 `--net=host`，并挂载
`/tmp/.X11-unix` 与 `~/.Xauthority`（文件不存在就不挂），同时设置
`XAUTHORITY=/root/.Xauthority`。本地桌面和 SSH X11 转发都适用；SSH 转发时
`DISPLAY` 可能是 `主机名:10.0`，这时 `--net=host` 是必需的（去掉会报
`Can't open display`）。常驻容器在 `dstart` 时固定了当时的 `DISPLAY`，
换会话后请先 `dstop` 再 `dstart`。

脚本不挂载 `/tmp` 和 `/var/tmp`。若遇到容器内临时文件相关的报错，再按需添加挂载。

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