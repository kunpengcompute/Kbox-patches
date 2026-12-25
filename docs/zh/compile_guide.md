# 编译指南

本文说明如何从AOSP源码编译Cuttlefish的安卓镜像与Host工具包，包括guest内的`envd` daemon。Host环境部署与实例启动请参见《[用户指南](user_guide.md)》。

## 硬件环境要求

安卓镜像的编译仅支持在x86服务器下进行，服务器要求的操作系统为Ubuntu 22.04 LTS，编译前请确保您的硬件环境满足要求。服务器需有访问外网权限，以方便下载OS镜像。

## 软件环境要求

安装编译环境所需依赖包：

```shell
sudo apt-get install libgl1-mesa-dev g++-multilib git flex bison gperf build-essential
sudo apt-get install tofrodos python3-markdown xsltproc dpkg-dev libsdl1.2-dev
sudo apt-get install git-core gnupg zip curl zlib1g-dev gcc-multilib glslang-tools
sudo apt-get install libc6-dev-i386 libx11-dev libncurses5-dev lib32ncurses5-dev x11proto-core-dev
sudo apt-get install libxml2-utils unzip m4 lib32z-dev ccache libssl-dev gettext python3-mako libncurses5
sudo apt-get install python3-chardet python3-markupsafe python3-packaging python3-pkg-resources python3-pygments
sudo apt-get install python3-pyparsing python3-six python3-yaml python2 python2.7
sudo apt-get install python3 python3-apport python3-apt python3-attr python3-automat
sudo apt-get install python3-blinker python3-certifi python3-cffi-backend
sudo apt-get install python3-click python3-colorama python3-commandnotfound
sudo apt-get install python3-configobj python3-constantly
sudo apt-get install python3-cryptography python3-dbus python3-debconf
sudo apt-get install python3-debian python3-dev python3-distro python3-distro-info
sudo apt-get install python3-distupgrade python3-distutils python3-entrypoints
sudo apt-get install python3-gdbm python3-gi python3-hamcrest python3-httplib2
sudo apt-get install python3-hyperlink python3-idna python3-importlib-metadata
sudo apt-get install python3-incremental python3-jinja2 python3-json-pointer
sudo apt-get install python3-jsonpatch python3-jsonschema python3-jwt
sudo apt-get install python3-keyring python3-launchpadlib python3-lazr.restfulclient
sudo apt-get install python3-lazr.uri python3-lib2to3
sudo apt-get install python3-more-itertools python3-nacl python3-netifaces python3-newt
sudo apt-get install python3-oauthlib python3-openssl python3-pip
sudo apt-get install python3-problem-report python3-pyasn1
sudo apt-get install python3-pyasn1-modules python3-pymacaroons python3-pyrsistent
sudo apt-get install python3-requests python3-requests-unixsocket python3-secretstorage
sudo apt-get install python3-serial python3-service-identity
sudo apt-get install python3-setuptools python3-simplejson
sudo apt-get install python3-software-properties python3-systemd python3-twisted
sudo apt-get install python3-update-manager python3-urllib3 python3-wadllib
sudo apt-get install python3-wheel python3-zipp python3-zope.interface
sudo apt-get install python-is-python3 ninja-build autoconf
```

编译`envd`需要Go版本不低于1.25.4（由`packages/envd/go.mod`中的`go 1.25.4`指定），`CGO_ENABLED=0`纯Go交叉编译，无需Android NDK或C工具链。若系统自带或`apt`安装的Go版本过低，可按以下步骤安装新版Go（以x86_64构建机、Go 1.26.10为例，可按需替换版本号）：

```shell
go version    # 确认版本，需不低于 1.25.4
curl -fsSL https://go.dev/dl/go1.26.10.linux-amd64.tar.gz -o /tmp/go1.26.10.linux-amd64.tar.gz
sudo rm -rf /usr/local/go
sudo tar -C /usr/local -xzf /tmp/go1.26.10.linux-amd64.tar.gz
export PATH=/usr/local/go/bin:$PATH
go version
```

首次编译`envd`需能访问Go模块代理下载依赖；如网络受限可配置`GOPROXY`（例如`export GOPROXY=https://goproxy.cn,direct`）。

## 源码准备

>![](public_sys-resources/icon-note.gif) **说明：** 
>
>本节及后续章节以`/home/cuttlefish-workspace`作为工作根目录示例，`aosp14`、`aosp15`、`aosp16`、`Kbox-patches`和`KASandbox`均平铺在该目录下，实际操作时请按实际路径替换：
>
>```text
>/home/cuttlefish-workspace/
>├── aosp14/            # 安卓14 AOSP 源码
>├── aosp15/            # 安卓15 AOSP 源码
>├── aosp16/            # 安卓16 AOSP 源码
>├── Kbox-patches/      # 本仓库
>└── KASandbox/         # envd 源码仓库（android 分支）
>```

### 安装repo（Ubuntu）

Ubuntu下通过清华源下载repo启动脚本并加入`PATH`：

```shell
mkdir -p ~/bin
curl -s https://mirrors.tuna.tsinghua.edu.cn/git/git-repo -o ~/bin/repo
chmod a+rx ~/bin/repo
export PATH=~/bin:$PATH
# repo 启动脚本默认会从 gerrit.googlesource.com 下载自身源码，网络受限时会超时；改为清华源
export REPO_URL=https://mirrors.tuna.tsinghua.edu.cn/git/git-repo
```

如需永久生效，可将上述`export PATH=~/bin:$PATH`和`export REPO_URL=https://mirrors.tuna.tsinghua.edu.cn/git/git-repo`追加到`~/.bashrc`。首次使用repo前需配置Git用户名与邮箱：

```shell
git config --global user.name "your-name"
git config --global user.email "your-email@example.com"
repo --version
```

### 下载AOSP源码

1. 从清华源下载AOSP源码，分别初始化并同步各版本源码树：

   ```shell
   # 安卓14
   mkdir -p /home/cuttlefish-workspace/aosp14
   cd /home/cuttlefish-workspace/aosp14
   repo init -u https://mirrors.tuna.tsinghua.edu.cn/git/AOSP/platform/manifest -b android-14.0.0_r28 --depth=1 --no-repo-verify
   repo sync -j$(nproc)

   # 安卓15
   mkdir -p /home/cuttlefish-workspace/aosp15
   cd /home/cuttlefish-workspace/aosp15
   repo init -u https://mirrors.tuna.tsinghua.edu.cn/git/AOSP/platform/manifest -b android-15.0.0_r17 --depth=1 --no-repo-verify
   repo sync -j$(nproc)

   # 安卓16
   mkdir -p /home/cuttlefish-workspace/aosp16
   cd /home/cuttlefish-workspace/aosp16
   repo init -u https://mirrors.tuna.tsinghua.edu.cn/git/AOSP/platform/manifest -b android-16.0.0_r4 --depth=1 --no-repo-verify
   repo sync -j$(nproc)
   ```

2. 拉取BoostCPH相关代码：

   ```shell
   cd /home/cuttlefish-workspace
   git clone https://gitcode.com/boostkit/Kbox-patches.git -b dev_Cuttlefish
   ```

3. 编译guest daemon二进制`envd-android-arm64`：从KASandbox仓库（<https://gitcode.com/openeuler/KASandbox/tree/android/packages/envd>）的`android`分支获取`packages/envd`源码后交叉编译，并将产物放入`/home/cuttlefish-workspace/Kbox-patches/patchForCuttlefish/`下：

   ```shell
   cd /home/cuttlefish-workspace
   git clone -b android https://gitcode.com/openeuler/KASandbox.git
   cd /home/cuttlefish-workspace/KASandbox/packages/envd
   mkdir -p bin
   CGO_ENABLED=0 GOOS=android GOARCH=arm64 go build -o bin/envd-android-arm64 .
   cp bin/envd-android-arm64 /home/cuttlefish-workspace/Kbox-patches/patchForCuttlefish/envd-android-arm64
   chmod +x /home/cuttlefish-workspace/Kbox-patches/patchForCuttlefish/envd-android-arm64
   ```

## 编译安卓镜像

**自动编译脚本**

在`/home/cuttlefish-workspace/Kbox-patches/patchForCuttlefish/`目录下运行（`/home/cuttlefish-workspace/aosp14`等为示例路径，对应各版本源码树）：

```shell
cd /home/cuttlefish-workspace/Kbox-patches/patchForCuttlefish

# 安卓14（默认）
./build_cf.sh /home/cuttlefish-workspace/aosp14

# 安卓15
./build_cf.sh /home/cuttlefish-workspace/aosp15 a15

# 安卓16
./build_cf.sh /home/cuttlefish-workspace/aosp16 a16
```

脚本会自动准备固定版本的U-Boot源码到`<AOSP_PATH>/u-boot/`（例如`/home/cuttlefish-workspace/aosp14/u-boot/`），应用对应版本的patch，从源码编译bootloader、拷贝envd，并执行`make dist`生成完整镜像和Host工具包。

- 安卓14：编译StratoVirt bootloader。
- 安卓15/16：编译StratoVirt bootloader；当`--trim-host-processes=true`时，还会重新编译qemu/crosvm两个bootloader，替换`device/google/cuttlefish_prebuilts/bootloader/`下的预编译`u-boot.bin`（不再对预编译二进制做patch）。

`u-boot/`由脚本管理，重复构建会清理并重新应用补丁。

U-Boot默认使用AOSP自带的Clang；可通过`UBOOT_CLANG_BIN=/path/to/clang/bin`指定工具链，通过`UBOOT_REPO_URL=<源码仓地址>`指定源码镜像。

**编译产物与落位**

产物生成在各版本源码树的`out/dist/`目录下，即示例中的`/home/cuttlefish-workspace/aosp14/out/dist/`、`/home/cuttlefish-workspace/aosp15/out/dist/`、`/home/cuttlefish-workspace/aosp16/out/dist/`。安卓14与安卓15/16的产物存在差异，如**表 1**所示。

**表 1** 各版本编译产物差异

|安卓版本|镜像包|Host工具包|说明|
|---|---|---|---|
|14|`aosp_cf_arm64_only_phone-img-eng.android-build.zip`|`cvd-host_package.tar.gz`|lunch目标为`aosp_cf_arm64_only_phone-eng`；Host包包含本次源码编译的`etc/bootloader_aarch64/bootloader.stratovirt`，不含qemu/crosvm bootloader|
|15/16|`aosp_cf_arm64_only_phone-img-android-build.zip`|`cvd-host_package.tar.gz`|lunch目标为`aosp_cf_arm64_only_phone-trunk_staging-eng`；Host包包含`bootloader.stratovirt`，且`--trim-host-processes=true`时还包含`bootloader.qemu`和`bootloader.crosvm`|

>![](public_sys-resources/icon-note.gif) **说明：** 
>
>安卓15/16镜像包文件名中的后缀为`android-build`（而非安卓14的`eng`），拷贝产物时请按上表选择对应文件名。

把产物按部署根目录`<base>`放好，以`<base>=/home/cuttlefish-workspace`、安卓14为例（安卓15/16替换为对应路径及上表中的镜像包文件名）：

```shell
mkdir -p /home/cuttlefish-workspace/hosts /home/cuttlefish-workspace/images/a14
cp /home/cuttlefish-workspace/aosp14/out/dist/cvd-host_package.tar.gz /home/cuttlefish-workspace/hosts/a14.tar.gz
cp /home/cuttlefish-workspace/aosp14/out/dist/aosp_cf_arm64_only_phone-img-eng.android-build.zip /home/cuttlefish-workspace/images/a14/
```

即host包重命名为`<ver>.tar.gz`放入`<base>/hosts/`，镜像zip放入`<base>/images/<ver>/`。`deploy/cvdctl.sh`会从这两个位置自动取用产物，启动方式请参见《[用户指南](user_guide.md)》：

```shell
cd /home/cuttlefish-workspace/Kbox-patches
sudo deploy/cvdctl.sh start a14
```

## 可选编译参数

以下参数可追加在`build_cf.sh`命令末尾，可组合使用，参数说明如**表 2**所示。

**表 2** build_cf.sh可选编译参数

|参数|作用|默认|
|---|---|---|
|`--damon`|构建DAMON自定义内核（见“DAMON内核构建”）|不开启|
|`--trim-host-processes=true` / `--trim-host-processes=false`|是否裁剪host侧可选进程（见“host进程裁剪”）|`false`（保留）|

### DAMON内核构建（`--damon`）

在编译安卓镜像时加`--damon`参数，自动构建带`CONFIG_DAMON_RECLAIM=y`的自定义内核并替换预编译内核，实现guest内存主动回收。支持安卓14/15/16。

在`/home/cuttlefish-workspace/Kbox-patches/patchForCuttlefish/`目录下运行：

```shell
cd /home/cuttlefish-workspace/Kbox-patches/patchForCuttlefish
./build_cf.sh /home/cuttlefish-workspace/aosp15 a15 --damon
```

不加`--damon`时行为与原版完全一致。

内核构建脚本目录：

```text
Kbox-patches/
├── patchForCuttlefish/                 # Cuttlefish 侧 patch 与 build_cf.sh
│   ├── patchForCuttlefish-a14/a15/a16/
│   └── build_cf.sh
└── kernelForCuttlefish/                # guest 内核构建
    ├── apply_patches.sh                # 幂等应用源码补丁
    ├── extract_config.sh               # 从预编译内核提取基准 config
    ├── kernelForCuttlefish-a14/
    │   ├── build.sh                    # 改 config、编译并替换内核
    │   ├── modules.sh                  # 编译并替换模块
    │   └── patches/                    # 内核源码改动
    ├── kernelForCuttlefish-a15/
    └── kernelForCuttlefish-a16/
```

`build_cf.sh --damon`默认使用同级目录`../kernelForCuttlefish`，可用`KERNEL_ROOT`覆盖。内核源码与编译产物分别生成在`kernelForCuttlefish/src/`、`kernelForCuttlefish/out/`（已gitignore）。

DAMON内核构建涉及的Android版本、内核版本与kernel_common分支配套关系如**表 3**所示。

**表 3** DAMON内核配套版本

|Android版本|内核版本|kernel_common分支|`damon_reclaim.skip_anon`|
|---|---|---|---|
|14|6.1.23|android14-6.1-2023-05-exp|不支持（同时回收匿名页和文件页）|
|15|6.6.30|deprecated/android15-6.6-2024-08|支持|
|16|6.12.38|android16-6.12-2025-08|支持|

>![](public_sys-resources/icon-note.gif) **说明：** 
>
>安卓16的trunk_staging构建实际使用6.12内核（`kernel/prebuilts/6.12/`），而非BoardConfig默认的6.6。

### host进程裁剪（`--trim-host-processes`）

`--trim-host-processes=true|false`控制host侧可选的组件裁剪，默认`false`。后端VMM（`qemu`/`stratovirt`）始终需要；host包中保留的组件如**表 4**所示，其中`socket_vsock_proxy`是否启动由`deploy/cvdctl.sh --launch-mode`决定（`adb-tcp`默认启动，`vmm`不启动）。

**表 4** host进程裁剪保留范围

|Android版本|`true`（裁剪）|`false`（默认）|
|---|---|---|
|14|`socket_vsock_proxy`|`socket_vsock_proxy`、`config_server`、`modem_simulator`|
|15|`socket_vsock_proxy`|`socket_vsock_proxy`、`secure_env`|
|16|`socket_vsock_proxy`|`socket_vsock_proxy`、`secure_env`|

- `config_server`、`modem_simulator`仅a14提供，`true`时从host包移除。
- 安卓14的`secure_env`裁剪是后续patch的前提，始终应用，两种模式都不保留。
- 安卓15/16的`modem_simulator`仍在host包内，但`deploy/cvdctl.sh`启动时固定传入`--enable_modem_simulator=false`，两种模式都不启动。
- `kernel_log_monitor`、`logcat_receiver`、`tombstone_receiver`、`echo_server`、`metrics_service`、`pica`、`openwrt`/`openwrt_control_server`、`wmediumd`、`launch_streamer`、`screen_recording_server`、`nfc_connector`、`control_env_proxy_server`等由始终生效的裁剪patch关闭，与开关无关；`netsim`/`rootcanal`、`gnss_grpc_proxy`、`adb_connector`、`webrtc`由部署脚本的启动参数关闭。
- 安卓15/16的U-Boot `u-boot-0002-bypass-oemlock-without-secure-env.patch`始终保留：有无`secure_env`都能正常启动。
- 若使用`true`编译的产物，请参见《[用户指南](user_guide.md)》进行部署使用。若使用`false`编译的产物，请参见[deploy/scripts/README.md](../../deploy/scripts/README.md)。

在`/home/cuttlefish-workspace/Kbox-patches/patchForCuttlefish/`目录下运行：

```shell
cd /home/cuttlefish-workspace/Kbox-patches/patchForCuttlefish
./build_cf.sh /home/cuttlefish-workspace/aosp14 a14 --trim-host-processes=true    # 精简 host 包
./build_cf.sh /home/cuttlefish-workspace/aosp16 a16 --trim-host-processes=true
```

## 修订记录

|文档版本|发布日期|修改说明|
|---|---|---|
|01|2026-12-30|第一次正式发布。|
