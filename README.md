# Madagascar Docker

把 [Madagascar](https://ahay.org/)（地震/信号处理软件，简称 RSF）打包成 Docker 镜像，
提供两种变体：**full**（含源码树与编译工具链，可改可重编）和 **slim**（仅运行时，下载约 375 MB）。

镜像由 GitHub Actions 从 [ahay/src](https://github.com/ahay/src) 的 master 分支自动构建，
以**提交日期 + 上游短 SHA** 作为版本号（形如 `20261210-0e2229d`），
并以 **GitHub Release 资产**方式分发（无需容器 registry）。

---

## 目录

- [快速开始](#快速开始)
- [镜像说明](#镜像说明)
- [能力清单](#能力清单)
- [本地构建](#本地构建)
- [自动构建与分发](#自动构建与分发)
- [宿主辅助函数](#宿主辅助函数)
- [设计决策与踩坑记录](#设计决策与踩坑记录)
- [未验证与已知限制](#未验证与已知限制)
- [文件清单](#文件清单)

---

## 快速开始

### 方式一：从 GitHub Release 导入（离线可用）

```bash
# 1. 下载 madagascar-slim-<日期>-<短SHA>.tar.gz（及其 .sha256）
#    例如 madagascar-slim-20261210-0e2229d.tar.gz
sha256sum -c madagascar-slim-20261210-0e2229d.tar.gz.sha256

# 2. 导入镜像
gunzip -c madagascar-slim-20261210-0e2229d.tar.gz | docker load

# 3. 验证
docker images | grep madagascar
docker run --rm madagascar-slim:latest bash -c 'sfspike n1=10 | sfin'
```

**如果目标机器不能上网，这是唯一可行的分发方式。** 需要提前把 `.tar.gz` 拷过去。

### 方式二：从源码构建

见[本地构建](#本地构建)。

---

## 镜像说明

| | full | slim |
|---|---|---|
| 镜像 | `madagascar-full:YYYYMMDD-<短SHA>`<br>`madagascar-full:latest` | `madagascar-slim:YYYYMMDD-<短SHA>`<br>`madagascar-slim:latest` |
| 体积（tar.gz） | 986 MB | 375 MB |
| 源码树 | ✅ `/root/RSFSRC` | ❌ 不含 |
| 编译器与 SWIG | ✅ gcc / gfortran / make / swig | ❌ |
| scons | ✅ | ✅ 跑 SConstruct 流程必需 |
| 可改源码重编 | ✅ | ❌ |
| 程序数量 | 2023 | 2023 |
| 适用场景 | 改 Madagascar 源码、加自己的模块 | 日常跑 `scons` 处理流程 |

两个镜像的**程序完全相同**（都来自同一份构建产物），差异只在源码树和工具链。

### 目录约定

```
/root/RSFAPP     安装产物（bin / lib / share）  → RSFROOT
/root/RSFSRC     源码树（仅 full）               → RSFSRC
/root/RSFDATA    DATAPATH，二进制数据
/root/RSFRUN     工作目录，WORKDIR
```

### 溯源信息

每个镜像都带 LABEL，可回溯到确切的源码 commit：

```bash
docker inspect --format '{{index .Config.Labels "org.ahay.src-commit"}}' madagascar-slim:latest
# → 0e2229d7894e9d1340755b1d397def04cef338aa

docker inspect --format '{{index .Config.Labels "org.ahay.src-date"}}' madagascar-slim:latest
# → 2026-12-10
```

版本号由**提交日期 + 上游短 SHA** 组成（如 `20261210-0e2229d`）：
日期部分便于排序和人读，短 SHA 保证唯一——同一天 master 被推多次也不会撞名。
完整的 40 位 commit 仍写在这两个 LABEL 和 Release 说明里，是最终依据。

---

## 能力清单

依据 `config.py`（configure 的检测结果）与实际程序列表。

### 已开启并验证

| 能力 | 状态 | 说明 |
|---|---|---|
| X11 / `sfpen` / `scons view` | ✅ | X11 图形显示 |
| `scons` + `rsf.proj` | ✅ | 端到端验证通过 |
| numpy | ✅ 1.26.4 | 可用 `fft1()` 等元编程 |
| Python 3.12 + SWIG | ✅ | SWIG 扩展随构建安装；自检覆盖 `rsf.proj`（见「未验证」中关于 `m8r` 的说明） |
| Madagascar FFT | ✅ | `sffft` `sffft1` `sffft2` `sffft3` `sffft3d` `sffftwave1/2/3` `sffftxcor` `sffftexpa` 等 48 个 |
| FFTW 加速 | ✅ | `FFTW='fftw3f'` `FFTWOMP='fftw3f_threads'` —— 多线程 FFTW 后端 |
| TIFF / JPEG / PPM 输出 | ✅ | |
| BLAS / LAPACK | ✅ 已检测 | 具体启用哪些程序未逐项确认 |

### ⚠️ 重要：`sfftw` 和 `mwfft` 在当前 master 中不存在

这是 4.x 的重大变化，**旧教程和习惯用法会失效**：

| 命令 | 状态 | 替代 |
|---|---|---|
| `sfftw` | ❌ 已不存在 | `sffft` / `sffft1` / `sffft2` / `sffft3` |
| `mwfft` / `mwfft3d` | ❌ 已不存在 | `sffft3d` |

在 SConstruct 中引用时去掉 `sf` 前缀（沿用 Madagascar 惯例，如 `sfmvo.c` → `mvo`）：

```python
from rsf.proj import *

# ❌ 旧写法，当前版本无效
Flow('out', 'in', 'fftw forward')

# ✅ 现在这样写
Flow('out', 'in', 'fft forward')
```

参数是否一一对应请以 `sffft` 不带参数时打印的自带文档为准。

### 源码树结构也变了

4.x 把功能目录从 `user/` 合并进了 `system/`，后者只有三个子目录：

```
system/generic    通用程序
system/main       基础库与通用命令
system/seismic    地震处理程序
```

`user/` 下现在以作者贡献目录为主（`aklokov` `browaeys` …），另有少数功能目录如 `sparse` `cuda` `cwp` `petsc`。

---

## 本地构建

### 环境要求

构建机需要 Linux + Docker。实测环境：Ubuntu 24.04.4 LTS (noble)。

> **在 WSL2 上构建**：WSL 默认不启用 systemd，而 Docker 需要它。在 `/etc/wsl.conf` 中加入：
> ```ini
> [boot]
> systemd=true
> ```
> 另外，**不要把构建目录放在 `/mnt/c` 下**（Windows 挂载盘），I/O 太慢会严重拖慢构建。
> 建议放在 WSL 原生文件系统，如 `~/madabuild`。

### 用法

```bash
./build.sh              # 构建 full + slim
./build.sh slim         # 只构建 slim
./build.sh full         # 只构建 full
```

### 环境变量

| 变量 | 作用 |
|---|---|
| `RSF_COMMIT_PIN=<sha>` | 构建指定 commit 而不跟随 master（CI 用，保证确定性） |
| `SKIP_SMOKE=1` | 跳过构建后自检 |
| `DOCKER_PLATFORM` | 默认 `linux/amd64` |

### 构建脚本做了什么

```
1. 校验 Dockerfile          ← 断言，见「设计决策」第 4、5 条
2. 同步源码                ← 跟随 master 或 checkout 指定 commit，失败即中止
3. 构建 full               ← 两者共用 builder 阶段，compile 只执行一次
   构建后自检
4. 构建 slim               ← 命中 builder 层缓存，不重复 make
5. 汇总
```

**builder 阶段缓存是这里的关键**：两个目标共用同一份构建产物，所以两次 `docker build`
之间不会重复编译。改 Dockerfile 的 apt 列表才会让两层都失效。

### 构建后自检

每次构建后自动执行，不通过则构建失败：

```
--- 自检 madagascar-slim:20261210-0e2229d ---
  程序 2023 个, 损坏 0 个
  ✅ sfin 可用
  ✅ mpirun 可用
  ✅ numpy 1.26.4
  ✅ rsf.proj 可用
```

自检内容：扫描全部 2023 个二进制的动态链接、实跑 `sfin`、检查 `mpirun`、
导入 `numpy` 与 `rsf.proj`，并核对镜像的 `org.ahay.src-commit` 标签与本次构建的 commit 一致。

**为什么必须自动做**——见「设计决策」第 2 条：曾经发生过 `docker build` 退出码为 0、
但镜像里 205 个程序一运行就崩的情况。没有自检，这种失败会直接变成一个发布出去的坏镜像。

---

## 自动构建与自动分发

### 触发条件

- 每周一定时（周一 05:00 UTC+8）
- 手动触发（Actions 页面 → Run workflow）

### 按需构建

定时任务每周跑，但 **master 没更新就跳过构建**：

脚本会读取最近一个 Release 的说明，从里面提取上一版的 commit，与当前 master 对比。
相同则跳过，省下一次约 13 分钟的编译和相应的磁盘峰值。
只有 tag 形如 `日期-短SHA` 的 Release 参与比较——手工创建的 Release 不会影响判断。
若说明里的 commit 行被删掉或改坏，还会退回用 tag 判断（tag 就是 `日期-短SHA`，
与本次算出的版本号逐字相同即视为同一提交），不会因为一段文字失修就每周白跑一次。

### 强制重建（`force` 输入）

手动触发时勾选 `force`，跳过上面的比对，无条件重建。

**什么时候必须勾**：

- 改了 `Dockerfile` 或 `build.sh`，但上游 master 没动 —— 按需构建只看上游 commit，
  这种情况会判定 `NO UPDATE` 直接跳过，改动作废；
- 想把某个上游提交重新打包（补资产、修文案）。

不勾时看到 `NO UPDATE -> skip` 是常态，不是故障。

### Release 资产

构建成功后创建 GitHub Release，tag 为 `YYYYMMDD-<短SHA>`（如 `20261210-0e2229d`），附带：

| 文件 | 说明 |
|---|---|
| `madagascar-full-YYYYMMDD-<短SHA>.tar.gz` | 含版本 tag 与 `latest` tag |
| `madagascar-full-YYYYMMDD-<短SHA>.tar.gz.sha256` | 校验文件 |
| `madagascar-slim-YYYYMMDD-<短SHA>.tar.gz` | |
| `madagascar-slim-YYYYMMDD-<短SHA>.tar.gz.sha256` | |

强制重建同一个上游提交（例如改了 Dockerfile）时会复用同名 tag，
此时资产被就地覆盖，不会产生第二个 Release。

**只保留最近 4 个 release**。更早的连同 tag 一起删除——每版资产合计约 1.3 GB，
不清理会无上限增长。想长期保存某个版本，请在它被清理前自行存下 tar.gz。

### CI 上的关键设计

**锁定 commit**。CI 先解析出 master 的 commit，再以 `RSF_COMMIT_PIN` 传给 `build.sh`。
即使构建期间 master 又被推了新提交，CI 仍然构建决策时看到的那一个版本——
不会出现"构建的和检查的不是同一份代码"。

**并发串行化**。`concurrency` 组保证定时任务与手动触发不会同时跑，避免抢磁盘和 release tag。

**磁盘预检**。构建前先看 `df`：可用空间不足 20 GB 时才删 runner 上预装但用不到的
SDK（Android / dotnet / ghc / CodeQL / Swift）。实测在 145 GB 盘上清理前就有 91 GB 可用，
删完到 120 GB——但删 30 GB 文件本身要几分钟，所以盘够大时直接跳过，
只在真正吃紧时才付这个时间。导出前再 `docker builder prune -af` 清构建缓存
（已打 tag 的镜像不受影响），导出前后都打印 `df -h`。

磁盘耗尽的典型表现是"编译成功后导出失败"，是代价最高的那种失败，所以这两道都要留。

**旧 release 自动清理**。发布成功后只保留最近 4 个 release，更早的连同 tag 一起删除。
判断只对形如 `YYYYMMDD-<7 位 SHA>` 的 tag 生效，不会误伤手工创建的 release；
清理失败不影响本次发布结果。

---

## 宿主辅助函数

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

### 用法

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

---

## 设计决策与踩坑记录

以下是本项目开发过程中实际踩到并解决的问题。每一条都对应一次真实的构建失败或功能缺失。

### 1. Python 3.12 移除了 `distutils`，必须装 `python3-setuptools`

**现象**：`make` 失败，报
```
ModuleNotFoundError: No module named 'distutils':
  File "/root/RSFSRC/build/api/python/SConstruct", line 66:
    import distutils.sysconfig
```

**原因**：Python 3.12 删除了标准库的 `distutils`，而 Madagascar 的 Python API 构建脚本仍在用它。
装了 `swig` 和 `numpy` 之后才会走到这条分支 —— 也就是说，**补齐能力反而会引爆这个雷**。

**解决**：显式安装 `python3-setuptools`。它提供的 shim 会让 `import distutils`
解析到 `setuptools._distutils`。

> **注意**：Ubuntu 24.04 **没有** `python3-distutils` 包（只有不相干的 `python3-distutils-extra`）。
> 而 `full` 镜像当时"碰巧"能构建成功，是因为它装了 `python3-pip`，而 pip 的依赖链带进了 setuptools。
> slim 没有 pip，所以炸了。**不要依赖这种间接依赖。**
>
> 现状：`slim` 不参与编译，只 `COPY` 编译产物，因此运行时不需要 pip / setuptools，
> 这两个包已从 slim 中移除；`full` / `builder` 仍然保留（要能重编）。

### 2. 多阶段镜像必须显式声明 `libgomp1`

**现象**：构建成功，但 `ls bin | wc -l` 显示 2015 个程序，实际有 **205 个一运行就崩**：
```
$ sfwei
bash: sfwei: command not found        # 其实在，但……
$ /root/RSFSRC/bin/sfwei
error while loading shared libraries: libgomp.so.1: cannot open shared object file
```

**原因**：`libgomp.so.1` 是 GCC 的 OpenMP 运行时（Ubuntu 包名 `libgomp1`）。
单阶段的 full 保留了 `build-essential` 所以没事；多阶段的 slim 只 `COPY` 安装产物，
**不搬 apt 装的库**，于是没人提供 `libgomp`。

**受害程序**包括 `sfwei`（Wiener 滤波）、`sfrtm2d`/`sfsrtm2d`（逆偏移）、`sfxcor2d/3d`（互相关）——
都是地震处理主力。**而 `docker build` 的退出码是 0。**

**解决**：slim 运行时显式装 `libgomp1`；并加了构建后自检兜底。

### 3. 推导运行时依赖必须先 `readlink -f`

slim 需要知道装了哪些运行时库。本项目的做法是**从已编译的二进制反查**，
而不是手写包名：

```dockerfile
ldd /root/RSFAPP/bin/* 2>/dev/null \
  | awk '/=>/{print $3}' | grep '^/' | sort -u \
  | xargs -r -n1 readlink -f | grep '^/' | sort -u \
  | xargs -r dpkg -S 2>/dev/null | cut -d: -f1 | sed 's/:.*//' | sort -u \
  > /runtime/pkgs.txt
```

**`readlink -f` 不可省。** Ubuntu 做了 usrmerge（`/lib` → `/usr/lib` 符号链接），
`ldd` 报的是 `/lib/x86_64-linux-gnu/libcairo.so.2`，而 dpkg 数据库里记录的是
`/usr/lib/...`。不做规范化，`dpkg -S` **100% 查不到**：

```
$ dpkg -S /lib/x86_64-linux-gnu/libcairo.so.2
dpkg-query: no path found matching pattern /lib/x86_64-linux-gnu/libcairo.so.2
$ dpkg -S /usr/lib/x86_64-linux-gnu/libcairo.so.2      # readlink -f 之后
libcairo2:amd64: /usr/lib/x86_64-linux-gnu/libcairo.so.2
```

不规范化的话清单会是空的，而**构建依然成功**，运行时才炸 —— 同样属于第 2 条那类静默失败。

顺带一提，这个推导会自动带出 `libgfortran5`（Fortran 运行时），一批 Fortran 程序
（`sffourvc` `sffpocs2d` 等）也靠它才能运行。

### 4. `--prefix` 必须与 `ENV RSFROOT` 一致

**现象**：镜像构建成功，但 `which sfin` 什么都找不到。

**原因**：`configure --prefix=/root/RSFSRC` 把二进制装到了 `/root/RSFSRC/bin`，
而 `ENV RSFROOT=/root/RSFAPP/` 让 `PATH` 指向了不存在的 `/root/RSFAPP//bin`。

**解决**：两处改成同一个目录，并由 `build.sh` 断言守护：

```bash
prefix=$(sed -n 's/.*--prefix=\([^ \\]*\).*/\1/p' "$DOCKERFILE" | head -1)
rsfroot=$(sed -n 's/^ENV RSFROOT=\([^ ]*\).*/\1/p' "$DOCKERFILE" | head -1 | sed 's:/$::')
[ "$prefix" = "$rsfroot" ] || { echo "路径不一致"; exit 1; }
```

> 用 `sed` 而不是 `grep -oE`：sed 逐行处理，不可能跨行误匹配。

### 5. `.dockerignore` 里 `.git` 匹配不到子目录

**现象**：full 镜像比预期大 374 MB。

**原因**：`.dockerignore` 里的 `.git` **只匹配 context 根目录的那个**。
克隆下来的源码自带的 `.git` 在 `RSFSRC/.git`，不受影响，会被 `COPY` 进镜像。

**解决**：加 `**/.git`。体积从 1367 MB 降到 993 MB（−27%）。

### 6. `libnetpbm10-dev` 是虚拟包，不带头文件

**现象**：`checking for ppm ... no`，但 apt 步骤没报错。

**原因**：Ubuntu 24.04 上 `libnetpbm10-dev` 是 virtual package，指向 `libnetpbm11t64`
（纯共享库，**无头文件**）。Madagascar 的 ppm 检测要 `#include <ppm.h>` 做编译测试，
没有头文件必然失败。

**解决**：用真正的开发包 `libnetpbm-dev`。

> 这是最难发现的一类问题：**apt 能解析、构建不报错、只在 configure 输出里留一个 `no`**。
> 官网 Installation 页的原话是 "Most of them are optional" —— 而 optional 意味着
> 缺了也不会阻止你构建，只会在几个月后以"某个命令找不到"的形式浮现。

### 7. 编译依赖必须放在 `COPY` 源码之前

**原因**：`COPY` 层一变，后面所有层失效。原本 `COPY RSFSRC` 在 apt 之前，
导致 master 每次更新都要重新下载安装全部 21 个包。

**解决**：调整顺序后，源码更新只需重编译，apt 命中缓存。

### 8. `.o` 清理必须在同一条 `RUN` 内

```dockerfile
RUN ./configure ... && make ... && make install \
    && find /root/RSFSRC -name "*.o" -delete
```

**原因**：跨层删除不会释放前一层的磁盘占用 —— Docker 层是叠加的，
文件写进第 N 层、第 N+1 层删掉，空间不还回来。**同一层内生成又删除，该层才不记录它们。**

### 9. Ubuntu 24.04 的包名改名（t64 迁移）

| 包 | 24.04 实际名称 |
|---|---|
| OpenMP 运行时 | `libgomp1` |
| Xt | `libxt6t64` |
| PNG | `libpng16-16t64`（`libpng16-16` 作为虚拟名仍可解析） |
| netpbm 开发包 | `libnetpbm-dev` |
| OpenMPI | `libopenmpi3t64` |
| libevent | `libevent-core-2.1-7t64` |

**但要注意**：某些包虽然改名了，旧名仍作为虚拟包存在并可正常安装
（`libpng16-16` 就是如此）。所以"包名变了"不等于"必须改"，
最终以 configure 的检测结果和 `ldd` 为准，不要靠猜。

### 10. 单文件双目标

`Dockerfile` 三个阶段：

```
builder  apt 依赖 → COPY 源码 → configure/make/install → 推导运行时清单
full  =  FROM builder
slim  =  FROM ubuntu + 推导清单 + COPY RSFAPP
```

`--target` 指定目标。**两个目标共用 builder 层，所以 compile 只执行一次。**
`slim` 放在文件最后，成为 `docker build .` 的默认目标（更常用、更小）。

### 11. 版本号只用日期会撞名，tag 也会悬空

**现象**：同一上游提交连续跑了三次，三次都在最后一步 `Create GitHub Release` 失败；
另外 10 个 tag 全部指向同一个提交，而那个提交在重建历史后已经不在任何分支上。

**原因**：

- tag 只取 `YYYYMMDD`。同一天 master 推了两次 → 第二次撞名；
  强制重建（改了 Dockerfile 但上游没动）→ 必然撞名。
- `gh release create` 不幂等，撞名就整步失败——而它排在 40 分钟构建之后，
  构建成果全部作废。
- `gh release create` 不带 `--target` 时，tag 指向默认分支的当前 HEAD，
  而不是产出这批资产的提交。

**解决**：

- 版本号 = `YYYYMMDD-<上游短SHA>`，唯一且可读。
- release 步骤先 `gh release view`：已存在就 `upload --clobber` + `edit`，
  不存在才 `create --target`。同一天重跑只是覆盖资产，不再失败。
- 强推历史后，旧 tag 会变成指向孤儿提交。要么不动（靠 release body 溯源），
  要么一并删除；本仓库选择删除。

---

## 未验证与已知限制

诚实起见，以下内容**尚未实测**：

- **Python 的 `m8r` / SWIG 扩展未纳入自检**。构建时装了 `swig`，理论上
  `python3 -c "import m8r, c_m8r"` 可用，但自检目前只验证 `rsf.proj`（SCons 框架）。
  `m8r` 在 `c_m8r` 导入失败时会**静默退回纯 Python 实现**，所以"没报错"不等于 SWIG 可用。
  建议在镜像里手动确认一次，确认后再把 `import c_m8r` 加进 `build.sh` 的自检。
- **SuiteSparse 程序未逐一验证**。configure 检测到 `SuiteSparse` 可用，
  但没有确认哪些稀疏求解程序真正安装并可运行。
- **BLAS / LAPACK 具体启用了哪些程序未确认**。两者均检测通过，
  但"检测到"不等于"所有依赖它的程序都验证过"。
- **MPI 未在多节点下验证**。`MPICC`/`MPIRUN` 检测正常，
  但分布式运行（`pscons`、`sfomp` 的 MPI 路径）没有实测。
- **图形输出格式未逐一测试**。GD / cairo / plplot / ppm 均已检测，
  但未逐个验证 `sfpen`/`pngpen`/`ppmpen` 的实际出图效果。
- **`scons view` 图形显示未在 X11 下实测**。需要真实 X server 与 `.Xauthority`。
- **基础镜像 `ubuntu:24.04` 未锁 digest**。上游更新可能带来行为变化。
- **源码跟随 master 浮动**。虽然镜像记录了 commit，但**同一 commit 未必可复现**——
  apt 源在两次构建之间可能变化。若需严格可复现，请用 `RSF_COMMIT_PIN` 并锁定基础镜像 digest。

### 已知会踩的坑

- **`ENV PYTHONPATH` 硬编码了 `python3.12`**（Ubuntu 24.04 的默认 Python）。
  基础镜像升级到 25.04（Python 3.13）后会静默失效。
- **`openmpi-bin` 必须显式装**。`mpirun` 是程序而不是共享库，`ldd` 推导出的清单里
  永远不会有它；缺了它 MPI 程序只能单进程跑（`slim` 曾经就是如此）。
  现在 slim 显式装了 `openmpi-bin`，自检里也有 `command -v mpirun` 这条断言。
- **`--depth=1` 的克隆没有历史**。`git log` 只有一条提交，无法 `blame` 或 `bisect`。
  查历史请另做克隆：`git clone --filter=blob:none https://github.com/ahay/src /tmp/hist`
  （注意：`-S` 内容搜索会触发全部 blob 下载，很占磁盘）。
- **`--filter=blob:none` 不能做内容搜索**。它只省 blob，
  而 `git log -S` 需要读文件内容，会把 blob 全部拉回来。
  查"某文件/目录是否存在"用 tree 层面的命令即可，不触发下载。

---

## 文件清单

| 文件 | 说明 |
|---|---|
| `Dockerfile` | 三阶段多目标，构建 full 与 slim |
| `build.sh` | 统一构建脚本，含断言与自检 |
| `.dockerignore` | 排除 `.git`（含 `RSFSRC/.git`）与构建产物 |
| `.gitignore` / `.gitattributes` | 源码与产物不入库；强制 LF（Windows 上防 `build.sh` 变成 CRLF） |
| `.github/workflows/build.yml` | 定时/手动构建，按需触发，发 Release |
| `COPYING.txt` | 上游许可证原文（GPL v2），逐字复制 |

旧的 `Dockerfile.full` / `Dockerfile.slim` / `fullbuild.sh` / `slimbuild.sh` 已合并删除。

---

## 许可

打出来的镜像里是 [Madagascar](https://github.com/ahay/src) 的二进制，
而 Madagascar 以 **GNU GPL v2** 发布，完整条文见本仓库的 [`COPYING.txt`](COPYING.txt)。

因此：

- **镜像可以自由使用、修改、再分发**，但再分发时须同样遵循 GPL v2；
- **对应源码**即 Release 说明里记录的那个上游 commit
  （`https://github.com/ahay/src/tree/<commit>`），镜像的
  `org.ahay.src-commit` 标签与之对应；
- 本仓库贡献的构建脚本、Dockerfile 与文档本身也不设额外限制，随上游一并按 GPL v2 分发。

`COPYING.txt` 是从上游仓库逐字复制的，未做任何改动，便于核对。
两个镜像内也各带一份：`/root/RSFAPP/share/doc/madagascar/COPYING.txt`
（slim 内没有源码树，这是镜像里唯一的许可条文）。

---

## 参考

- 官网：<https://ahay.org/wiki/Main_Page>
- 安装指南：<https://ahay.org/wiki/Installation>
- 高级安装（含依赖清单）：<https://ahay.org/wiki/Advanced_Installation>
- 源码：<https://github.com/ahay/src>

### 关于官网依赖清单的两点提醒

1. 官网最新只更新到 **Ubuntu 22.04**，没有 24.04 条目。包名可能已变（见上文第 9 条）。
2. 官网把依赖分 essential / all 两档，并说明"most of them are optional"。
   实际含义是：**缺了不报错，只是对应功能静默消失**。
   本项目的做法是把两档全部装上，并在 `build.sh` 里用断言守住几个关键的包名。

---

## 致谢与来源

本项目的踩坑记录主要来自一次完整的排障过程，其中若干条目的根因分析可复现：

- `config.py` 揭示了 configure 实际检测结果，是定位"能力缺失"的第一手依据
- `ldd` 扫描全部二进制揭示了运行时依赖缺失
- `scons -h` 可列出所有可配置变量及其默认值