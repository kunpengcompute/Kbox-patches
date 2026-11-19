# 用户指南

本文说明在openEuler aarch64主机上部署并启动Cuttlefish实例。部署、启动、查看、停止与验证默认通过仓库内的`deploy/cvdctl.sh`完成，该脚本负责解压host包与镜像、组装实例、配置网络、拉起VMM，并在实例就绪后建立adb转发；未裁剪的包与不使用`run_cvd`的场景请参见第8节。

>![](public_sys-resources/icon-note.gif) **说明：** 
>
>本文用`<base>`表示部署根目录，例如`/home/user/cuttlefish-workspace`。

- 镜像与host包来自同一份源码，版本必须一一对应（14的host包只配14的镜像，15/16同理）。
- 系统级依赖（udev、kvm权限、`/run/cuttlefish`、`vhost_vsock`、用户组等）由`cuttlefish-base` RPM一次性准备，请参见[packaging/README.md](../../packaging/README.md)；host运行组件来自各版本自编的`cvd-host_package.tar.gz`，两者严格分离，不要混放。

## 1 环境准备

- 目标主机aarch64，KVM可用，具备root权限。
- 已安装`dnsmasq`、`iptables`，可修改`net.ipv4.ip_forward`。
- 如使用stratovirt后端，先安装`stratovirt`与`qemu-img`（默认后端为qemu，可跳过）：

  ```shell
  wget https://dl-cdn.openeuler.openatom.cn/openEuler-24.03-LTS-SP3/update/aarch64/Packages/stratovirt-2.4.0-15.oe2403sp3.aarch64.rpm
  sudo yum install -y ./stratovirt-2.4.0-15.oe2403sp3.aarch64.rpm
  sudo yum install -y qemu-img
  ```

- 已按《[编译指南](compile_guide.md)》编译出各版本的host包与镜像包，并按第3节放置到部署根目录。
- **前提条件**：用`deploy/cvdctl.sh`部署时，安卓镜像包与`cvd-host_package.tar.gz`必须使用`--trim-host-processes=true`编译（见《[编译指南](compile_guide.md)》5.2）；未裁剪（`false`）的包不能走`cvdctl.sh`，可按8.1用`launch_cvd`启动。

## 2 RPM安装

系统层配置由[packaging/README.md](../../packaging/README.md)中构建的RPM提供：

```shell
cd <base>/Kbox-patches/packaging
./build-rpm.sh
sudo dnf install .build/rpmbuild/RPMS/noarch/cuttlefish-base-*.rpm
```

**预期结果**

- `rpm -ql cuttlefish-base | wc -l`输出7
- `getent group cuttlefish cvdnetwork kvm`输出三个组
- `lsmod | grep vhost_vsock`有输出
- `/run/cuttlefish`存在

>![](public_sys-resources/icon-note.gif) **说明：** 
>
>- RPM的`%post`会把root加入`cuttlefish`、`cvdnetwork`、`kvm`组，当前会话的补充组不会立即更新，需重开终端或重新登录后再启动实例。
>- 本包不含host运行组件；`cvd-host_package.tar.gz`由`deploy/cvdctl.sh`解压到版本目录使用，不要合并到`/usr/lib/cuttlefish-common`。

## 3 目录与产物

部署根目录布局：

```text
<base>/
├── Kbox-patches/                  # 本仓库
├── hosts/
│   └── <ver>.tar.gz               # host 包，ver = a14 | a15 | a16
├── images/
│   └── <ver>/*.zip                # AOSP 镜像包
└── cf/
    └── <ver>/                     # 版本目录：bin/ etc/ product/
        └── runs/<id>/             # 实例根目录，id 形如 a14-1
```

`deploy/cvdctl.sh`的默认值全部可省略，无需显式设置环境变量，具体如**表 1**所示。

**表 1** cvdctl.sh默认配置项

|项|默认值|说明|
|---|---|---|
|版本目录|`<base>/cf/<ver>`|由脚本所在位置推导，不依赖当前目录或`HOME`|
|host包|`<base>/hosts/<ver>.tar.gz`|仅当版本目录还没有`bin/assemble_cvd`时解压|
|镜像包|`<base>/images/<ver>/*.zip`|仅当`<版本目录>/product/boot.img`不存在时解压|
|后端|`qemu`|可改用`--backend stratovirt`|
|CPU / 内存|4核 / 8192 MB|可用`--cpus`、`--memory_mb`覆盖|
|adb TCP起始端口|6520|实例号N使用`6520+N-1`|

## 4 启动 / 查看 / 停止

### 4.1 启动

在仓库目录执行：

```shell
cd <base>/Kbox-patches
sudo deploy/cvdctl.sh start a14
```

常用选项如**表 2**所示。

**表 2** cvdctl.sh启动常用选项

|选项|作用|
|---|---|
|`--image <zip>`|指定镜像包|
|`--image-dir <dir>`|直接指定已解压镜像目录（内含`boot.img`）|
|`--host-package <tar.gz>`|指定host包|
|`--force-image`|强制重新解压镜像包|
|`--backend qemu\|stratovirt`|选择后端，默认`qemu`|
|`--cpus N` / `--memory_mb N`|覆盖默认4核 / 8192 MB|
|其余参数|原样透传给`assemble_cvd`|

示例：

```shell
sudo deploy/cvdctl.sh start a15 --cpus=8
sudo deploy/cvdctl.sh start a16 --backend stratovirt
```

`start`会依次完成：

1. 版本目录缺少`bin/assemble_cvd`时，解压默认host包`<base>/hosts/<ver>.tar.gz`。
2. 版本目录缺少`product/boot.img`时，解压默认镜像包`<base>/images/<ver>/*.zip`。
3. 按全局唯一实例号创建`cvd-wtap-NN`、`cvd-mtap-NN`、`cvd-etap-NN`三个tap。
4. 所有版本在客户机启动前自动执行host侧网络配置：tap地址、firewalld trusted区、dnsmasq（DHCP/DNS）、`ip_forward`与MASQUERADE。
5. qemu后端自动把`etc/bootloader_aarch64/bootloader.qemu`复制为镜像目录下的`bootloader`。
6. 调用`assemble_cvd`组装实例，再按后端拉起`run_cvd`（qemu）或`stratovirt`。
7. VMM拉起后启动host侧`socket_vsock_proxy`，将guest adbd映射为host的TCP端口，并放通firewalld对应端口。
8. 所有版本在客户机就绪（`sys.boot_completed=1`）后由后台任务关闭captive portal，`start`本身不阻塞。
9. 写入状态文件`/run/cuttlefish/cvdctl/<id>.env`。

`start`在“配置生成 + VMM进程拉起”后返回（最多等待180秒），客户机仍在后台继续启动，通常1～3分钟就绪。

多实例：实例号在三个版本间全局唯一，CID为实例号加2，tap与端口均按实例号区分，因此a14/a15/a16的多个实例可以同时运行。

### 4.2 查看

```shell
sudo deploy/cvdctl.sh list
```

输出示例：

```output
ID         VER   SLOT  CID   ADB    BACKEND    ROOT
a14-1      a14   1     3     6520   qemu       <base>/cf/a14/runs/a14-1
a15-1      a15   2     4     6521   stratovirt <base>/cf/a15/runs/a15-1
```

`ADB`列显示`-`表示该实例的host侧adb TCP代理未启动，查看`<实例根目录>/adb-proxy.log`定位原因。

### 4.3 停止

```shell
sudo deploy/cvdctl.sh stop a14-1
sudo deploy/cvdctl.sh stop all
```

`stop`只处理指定实例：停止host侧adb代理与captive portal等待任务、停止VMM与宿主机进程、回收该实例的tap与网络配置（DHCP/NAT）、关闭firewalld中该实例的adb TCP端口，并删除`<实例根目录>`与状态文件。

### 4.4 日志与状态

- 状态文件：`/run/cuttlefish/cvdctl/<id>.env`
- 启动日志：`<实例根目录>/launch.log`
- adb代理日志：`<实例根目录>/adb-proxy.log`
- captive portal等待日志：`<实例根目录>/captive.log`（所有版本）
- 实例目录：`<实例根目录>/cuttlefish/instances/cvd-<N>/`
- 实例配置：`<实例根目录>/cuttlefish/assembly/cuttlefish_config.json`

## 5 adb验证

实例固定使用`--adb_mode=native_vsock --run_adb_connector=false`，客户机内部的adbd监听vsock端口5555。`cvdctl.sh start`在VMM拉起后自动启动host侧`socket_vsock_proxy`，把该端口映射为host的TCP端口，实例号N使用`6520+N-1`，并自动放通firewalld对应端口。直接按TCP地址连接即可：

```shell
adb devices
adb connect <host-ip>:6520
adb -s <host-ip>:6520 shell getprop sys.boot_completed
adb -s <host-ip>:6520 shell getprop ro.build.version.release
```

`sys.boot_completed`输出`1`表示客户机已就绪，`ro.build.version.release`输出对应版本号（14/15/16）。

>![](public_sys-resources/icon-note.gif) **说明：** 
>
>- `<host-ip>`为运行实例的host地址，`6520`对应实例号1，第2个实例使用6521，以此类推；实例号与端口可从`deploy/cvdctl.sh list`的`ADB`列确认，显示`-`表示该实例的TCP代理未启动。
>- 客户机仍以vsock方式运行，host本机也可以绕过代理直连：CID = 实例号 + 2（`a14-1`为3），`adb connect vsock:3:5555`。该方式仅用于本机调试或代理异常时的排查。

### 5.1 裁剪socket_vsock_proxy（可选）

`cvdctl.sh`没有单独关闭adb TCP代理的启动开关。`start`过程中的代理启动逻辑会检查`<版本目录>/bin/socket_vsock_proxy`是否存在且可执行，不存在时打印警告并跳过，不影响实例启动。因此裁剪只需移除该二进制。已部署的版本目录可直接删除：

```shell
sudo rm -f <base>/cf/<ver>/bin/socket_vsock_proxy
```

希望后续部署都不再携带时，在host包`cvd-host_package.tar.gz`中同样删除该文件后重新打包，放到`<base>/hosts/<ver>.tar.gz`。`cvdctl.sh`只在版本目录缺少`bin/assemble_cvd`时解压host包，已删除的文件不会被自动恢复；若用`--host-package`重新解压或删除版本目录后重装，代理会随包恢复。删除只影响之后的`start`，已运行实例的代理进程需执行`stop`后才会退出。

裁剪后没有TCP端口映射，只能通过vsock连接guest的adbd，CID = 实例号 + 2：

```shell
adb devices
adb connect vsock:3:5555
adb -s vsock:3:5555 shell getprop sys.boot_completed
```

使用限制：

- 仅支持host本机（Linux，且`vhost_vsock`可用）；Windows、macOS及远端机器没有vsock，无法连接。
- host上不监听TCP端口，firewalld与云安全组无需放通，也不能通过IP或EIP访问。
- 第6节的scrcpy投屏依赖TCP代理，裁剪后只能在同一台host本机执行投屏；远端投屏不可用。
- 多实例共存时按CID区分，命令中需用`-s vsock:<CID>:5555`指定目标实例。

## 6 scrcpy投屏

实例就绪后，host侧的`socket_vsock_proxy`监听`0.0.0.0:(6520+N-1)`并转发到guest `vsock <CID>:5555`，对应firewalld端口已自动放通。远端机器直接把这台host当作TCP设备接入：

```shell
set ADB_SERVER_SOCKET=
adb kill-server
adb start-server
adb connect <host-ip>:6520
adb devices
scrcpy -s <host-ip>:6520
```

>![](public_sys-resources/icon-caution.gif) **注意：** 
>
>scrcpy版本按安卓版本选择，不要混用，具体如**表 3**所示。

**表 3** scrcpy版本配套关系

|实例版本|scrcpy版本|说明|
|---|---|---|
|a14|3.3.1|3.3.1、4.1均可投屏|
|a15|3.3.1|4.1服务端会降权为shell用户，a15音频策略拒绝其创建`AudioRecord`，连接会断开；必须用4.1时加`--no-audio`，只能投视频|
|a16|4.1|3.3.1不支持Android 16|

其中`<host-ip>`为host的访问地址，`6520`为实例号1的adb TCP端口。若要从公网访问，需在EIP/网关上把`6520+N-1`映射到本机，并在云安全组放通同一端口；公网连不上时先用host内网地址确认`socket_vsock_proxy`已监听。

## 7 常见问题

- **提示找不到`assemble_cvd` / `run_cvd`**：host包不完整或未放到`<base>/hosts/<ver>.tar.gz`，重新编译并放置host包后重试。
- **`start`返回超时**：默认等待180秒，超时表示配置或VMM进程未拉起；查看`<实例根目录>/launch.log`末尾的报错。客户机自身启动较慢时，`start`返回后继续用`adb`判断就绪即可。
- **客户机无法访问公网**：确认`cvd-etap-NN`已配置网关地址、firewalld中位于trusted区、dnsmasq进程在运行；a14/a15/a16都需要host侧网络配置就绪后客户机才能获得DHCP地址与默认路由。
- **同一实例号端口冲突**：实例号全局唯一，端口随实例号递增；如需并存更多实例，先`list`确认已占用的实例号。
- **stratovirt后端启动失败**：确认`stratovirt`与`qemu-img`可用，且版本目录中存在`etc/bootloader_aarch64/bootloader.stratovirt`。
- **远端无法adb连接**：先在本机执行`ss -ltnp | grep 6520`确认`socket_vsock_proxy`已监听；再确认firewalld与云安全组放通了`6520+N-1`。若内网可连而公网refused，说明公网IP未做端口映射（EIP需在网关把该端口映射到本机），与实例本身无关。

## 8 其他启动方式

`deploy/cvdctl.sh`只支持用`--trim-host-processes=true`编译的包。下面两种方式用于其它场景：8.1使用未裁剪的包，直接调包内的`launch_cvd`启停实例；8.2在已经完成组装与网络配置后，绕过`run_cvd`与`socket_vsock_proxy`，由qemu或stratovirt直接拉起VMM。

### 8.1 用launch_cvd启停未裁剪的包

未裁剪（`--trim-host-processes=false`）的host包保留了`secure_env`（a15/a16）、`config_server`与`modem_simulator`（a14）等进程，可以直接用Cuttlefish自带的`launch_cvd`：它自行完成`assemble_cvd`、拉起host进程与VMM，并把实例配置软链到`$HOME/.cuttlefish_config.json`供`stop_cvd`使用。

`launch_cvd`从`$HOME/etc/cvd_config`读取机型配置（`phone`等），host包的`etc/cvd_config/`正好在该位置，因此必须把`HOME`指向版本目录，否则会报`Could not read config file .../cvd_config_phone.json`：

```shell
cd <base>/cf/a15
export HOME=$PWD
```

多实例用`-num_instances`（从`-base_instance_num`起连续占用实例号）或`-instance_nums`（逗号分隔，按需挑号），实例号在a14/a15/a16之间全局唯一；启动前先用`deploy/cvdctl.sh list`确认要用的实例号没有被其它实例占用：

```shell
sudo env HOME="$PWD" ./bin/launch_cvd \
  --num_instances=3 --base_instance_num=1 \
  --system_image_dir="$PWD/product" \
  --vm_manager=qemu_cli --gpu_mode=guest_swiftshader --enable_audio=false \
  --start_webrtc=false --adb_mode=native_vsock --run_adb_connector=false \
  --proxy_fastboot=false --start_gnss_proxy=false --enable_host_bluetooth=false \
  --enable_host_nfc=false --enable_host_uwb=false \
  --netsim_bt=false --netsim_uwb=false --enable_wifi=false --enable_modem_simulator=false \
  --report_anonymous_usage_stats=n --daemon=true
```

- a14不追加`--enable_host_nfc=false --enable_host_uwb=false`与`--netsim_bt=false --netsim_uwb=false --enable_wifi=false --enable_modem_simulator=false`这两行参数：a14不支持其中的`--enable_host_nfc`、`--netsim_uwb`、`--enable_wifi`；`--report_anonymous_usage_stats=n --daemon=true`需保留。
- `--daemon=true`让`launch_cvd`在客户机启动完成后退出、实例继续运行；省略时前台阻塞。`--report_anonymous_usage_stats=n`避免首次启动时的交互提问。
- 其余参数与[deploy/backends/qemu.sh](../../deploy/backends/qemu.sh)保持一致：`qemu_cli`、`guest_swiftshader`、`native_vsock`，并关闭webrtc、netsim、wifi等可选组件；`--enable_audio=false`用于避开包内没有音频服务的问题。
- 实例号N对应CID=N+2、tap `cvd-{m,e,w}tap-NN`、adb TCP `6520+N-1`。`launch_cvd`在`native_vsock`模式下不保证启动host侧的adb TCP转发，本地调试直接用`adb connect vsock:<CID>:5555`；需要远端TCP接入时，按第6节手动启动`socket_vsock_proxy`并放通firewalld。
- qemu会在启动时按`ifname`创建tap，但不会`ip link set up`。需要客户机联网时，先按4.1的方式创建并拉起tap，再对所有版本执行`deploy/network/setup_network.sh --instance N`。

停止同一批实例（`stop_cvd`读取`$HOME/.cuttlefish_config.json`，必须使用同一个版本目录和`HOME`）：

```shell
cd <base>/cf/a15
sudo env HOME="$PWD" ./bin/stop_cvd                    # 停掉该配置中的所有实例
sudo env HOME="$PWD" ./bin/stop_cvd -clear_instance_dirs   # 同时删除实例目录
```

>![](public_sys-resources/icon-note.gif) **说明：** 
>
>同一版本目录不要同时混用`cvdctl.sh`与`launch_cvd`：两者都会写`.cuttlefish_config.json`并占用实例号。

### 8.2 直接拉起VMM（不使用run_cvd / socket_vsock_proxy）

若host包进一步去掉了`socket_vsock_proxy`等进程，可以只保留VMM：先完成一次组装与网络准备，再用下面的最小命令启动qemu或stratovirt。此时host上只有VMM与虚拟机，adb只能走vsock（`adb connect vsock:<CID>:5555`），没有TCP端口映射。

前置：先确定实例号N、实例根目录ROOT与组装好的实例目录INST，再准备tap。

```shell
# 下文的 qemu/stratovirt 命令统一沿用这组变量；实际使用时把 N 改成未被占用的实例号
N=5; CID=$((N+2)); SUF=$(printf '%02d' $N)
CF=<base>/cf/a15
ROOT=<base>/cf/a15/runs/manual          # 与 4.1 的实例根目录同构
INST=$ROOT/cuttlefish/instances/cvd-$N

# 1) tap（qemu 会按 ifname 自建但不会 up，这里先建好并拉起）
for p in wtap mtap etap; do
  ip tuntap add dev cvd-$p-$SUF mode tap 2>/dev/null || true
  ip link set cvd-$p-$SUF up
done

# 2) 组装：方式 A 或方式 B 任选一种，产物都是 $INST
# 3) 所有版本：sudo deploy/network/setup_network.sh --instance $N
```

**方式 A：复用cvdctl已解压的host包与镜像，单独组装一次**

`cvdctl.sh start`中真正耗时的是解压host包与镜像，版本目录`<base>/cf/<ver>`可以一直复用。下面的命令与[deploy/backends/qemu.sh](../../deploy/backends/qemu.sh)一致，只是不执行最后的`run_cvd`：

```shell
# 沿用上面的 N、CF、ROOT、INST
IMG=$CF/product
CONFIG=$ROOT/cuttlefish/assembly/cuttlefish_config.json

mkdir -p "$ROOT"
cp -f "$CF/etc/bootloader_aarch64/bootloader.qemu" "$IMG/bootloader"
rm -f "$CF/.cuttlefish_config.json"

cd "$CF"
env CUTTLEFISH_INSTANCE=$N HOME="$CF" CUTTLEFISH_CONFIG_FILE="$CONFIG" \
    ANDROID_TZDATA_ROOT="$CF" ANDROID_DATA="$CF" ANDROID_ROOT="$CF" \
    ./bin/assemble_cvd \
      --resume=false --cpus=4 --memory_mb=8192 \
      --gpu_mode=guest_swiftshader --vm_manager=qemu_cli \
      --start_webrtc=false --adb_mode=native_vsock --run_adb_connector=false \
      --proxy_fastboot=false --start_gnss_proxy=false --enable_host_bluetooth=false \
      --instance_nums=$N --instance_dir="$ROOT/cuttlefish" \
      --assembly_dir="$ROOT/cuttlefish_assembly" --system_image_dir="$IMG" \
      --enable_host_nfc=false --enable_host_uwb=false \
      --netsim_bt=false --netsim_uwb=false --enable_modem_simulator=false --enable_wifi=false
# stratovirt 再加：--extra_bootconfig_args=androidboot.boot_devices=7fc0000000.pcie
# a14 去掉最后两行
```

完成后磁盘就在`$ROOT/cuttlefish/instances/cvd-$N/`，之后反复启停VMM都不用再跑`assemble_cvd`，`$ROOT`可以长期保留复用：

```shell
ls "$INST"/overlay.img "$INST"/persistent_composite_overlay.img "$INST"/sdcard_overlay.img
```

**方式 B：直接接管一个已经存在的实例目录**

例如接管上次组装留下的目录，或cvdctl正在管理的`a15-2`（`cvdctl.sh list`的`ROOT`列）：

```shell
ROOT=<base>/cf/a15/runs/a15-2
N=2; CID=$((N+2)); SUF=02
CF=<base>/cf/a15
INST=$ROOT/cuttlefish/instances/cvd-$N
```

- 变量改成目标实例后，把上面的tap循环按新的`N`再执行一次（`ip tuntap add`已存在会报错，`|| true`会忽略）。
- 同一实例号只能有一个VMM在跑，接管前先结束原来的qemu/stratovirt进程，否则会同时写同一份磁盘。
- 不要用`cvdctl.sh stop`收尾：它会删除实例根目录。需要保留文件时只结束VMM进程，之后自行清理tap与网络配置。
- 不要复制实例目录来并行运行：qcow2 overlay的backing路径仍指向原目录，容易读到错误的父镜像；需要多份请用方式A另组装一个实例号。

qemu（a15/a16，使用host包自带的qemu）：

```shell
QEMU=$CF/bin/aarch64-linux-gnu/qemu/qemu-system-aarch64
NPORTS=31                    # a14 为 10
HV=(); for i in $(seq 0 $((NPORTS-1))); do
  HV+=(-chardev null,id=hvc$i -device virtconsole,bus=virtio-serial.0,chardev=hvc$i)
done

$QEMU -name guest=cvd-$N,debug-threads=on \
  -machine virt,accel=kvm,gic-version=3,usb=off,dump-guest-core=off \
  -cpu host -smp 4,cores=4,threads=1 -m 8192M \
  -no-user-config -nodefaults -no-shutdown -rtc base=utc -boot strict=on -display none \
  -device virtio-gpu-pci,id=gpu0,xres=720,yres=1280 \
  -device virtio-serial-pci-non-transitional,max_ports=$NPORTS,id=virtio-serial \
  "${HV[@]}" \
  -drive file=$INST/overlay.img,if=none,id=drive0,aio=threads \
  -device virtio-blk-pci-non-transitional,drive=drive0,id=virtio-disk0,bootindex=1 \
  -drive file=$INST/persistent_composite_overlay.img,if=none,id=drive1,aio=threads \
  -device virtio-blk-pci-non-transitional,drive=drive1,id=virtio-disk1 \
  -drive file=$INST/sdcard_overlay.img,if=none,id=drive2,aio=threads \
  -device virtio-blk-pci-non-transitional,drive=drive2,id=virtio-disk2 \
  -device vhost-vsock-pci-non-transitional,guest-cid=$CID \
  -netdev tap,id=hostnet0,ifname=cvd-mtap-$SUF,script=no,downscript=no \
  -device virtio-net-pci-non-transitional,netdev=hostnet0,id=net0,mac=00:1a:11:e0:cf:00 \
  -netdev tap,id=hostnet1,ifname=cvd-etap-$SUF,script=no,downscript=no \
  -device virtio-net-pci-non-transitional,netdev=hostnet1,id=net1,mac=00:1a:11:e1:cf:00 \
  -object rng-random,id=objrng0,filename=/dev/urandom \
  -device virtio-rng-pci-non-transitional,rng=objrng0,id=rng0,max-bytes=1024,period=2000 \
  -L $CF/usr/share/qemu/aarch64-linux-gnu \
  -bios $CF/etc/bootloader_aarch64/bootloader.qemu
```

a14的差异：

- qemu用系统`/usr/bin/qemu-system-aarch64`，不需要`-L`；`-bios $CF/etc/bootloader_aarch64/bootloader.qemu`。
- 磁盘为`overlay.img`、`persistent_composite.img`、`sdcard.img`。
- 每个hvc端口用独立的`virtio-serial-pci-non-transitional,max_ports=1`控制器（与qemu实机命令一致），不是单个多端口控制器。
- 额外加`cvd-wtap-$SUF`的tap与`virtio-net-pci`。

stratovirt（磁盘必须是raw）：

```shell
SV=/usr/bin/stratovirt
BOOT=$CF/etc/bootloader_aarch64/bootloader.stratovirt
RAW=<root>/stratovirt
mkdir -p $RAW
qemu-img convert -O raw -S 4k $INST/overlay.img $RAW/os.img
qemu-img convert -O raw -S 4k $INST/persistent_composite_overlay.img $RAW/persistent.img
qemu-img convert -O raw -S 4k $INST/sdcard_overlay.img $RAW/sdcard.img
# a14：persistent_composite.img / sdcard.img 本身是 raw，直接 cp --sparse=always

SVARGS=(
  -name cvd-$N -machine virt -accel kvm -cpu host
  -m 8192M -smp 4,cores=4,threads=1
  -drive file=$BOOT,if=pflash,unit=0,readonly=true
  -qmp unix:/tmp/stratovirt-$N.sock,server,nowait
  -serial file,path=$INST/internal/serial-log-file
  -drive id=drive0,file=$RAW/os.img
  -device virtio-blk-pci,id=virtio-disk0,drive=drive0,bus=pcie.0,addr=0x2,bootindex=1
  -drive id=drive1,file=$RAW/persistent.img
  -device virtio-blk-pci,id=virtio-disk1,drive=drive1,bus=pcie.0,addr=0x3
  -drive id=drive2,file=$RAW/sdcard.img
  -device virtio-blk-pci,id=virtio-disk2,drive=drive2,bus=pcie.0,addr=0x4
  -device virtio-gpu-pci,id=gpu0,bus=pcie.0,addr=0x10,max-outputs=1
  -device virtio-serial-pci,id=virtio-serial0,bus=pcie.0,addr=0x11
  -chardev file,id=hvc0,path=$INST/internal/kernel-log-file
  -device virtconsole,id=hvc0,chardev=hvc0
  -device vhost-vsock-pci,id=vsock0,guest-cid=$CID,bus=pcie.0,addr=0x6
  -netdev tap,id=hostnet0,ifname=cvd-mtap-$SUF
  -device virtio-net-pci,id=net0,netdev=hostnet0,bus=pcie.0,addr=0x8,mac=00:1a:11:e0:cf:00
  -netdev tap,id=hostnet1,ifname=cvd-etap-$SUF
  -device virtio-net-pci,id=net1,netdev=hostnet1,bus=pcie.0,addr=0x9,mac=00:1a:11:e1:cf:00
  -object rng-random,id=objrng0,filename=/dev/urandom
  -device virtio-rng-pci,id=rng0,rng=objrng0,bus=pcie.0,addr=0x5,max-bytes=1024,period=2000
)
# 其余 hvc 端口用 null chardev：a14 到 hvc9，a15/a16 到 hvc30
for i in $(seq 1 30); do SVARGS+=(-chardev null,id=hvc$i -device virtconsole,id=hvc$i,chardev=hvc$i); done
$SV "${SVARGS[@]}"
```

stratovirt注意事项：

- 只支持raw磁盘，`-drive`不支持qcow2，必须先`qemu-img convert`。
- PCIe主机桥是`7fc0000000.pcie`（qemu为`4010000000.pcie`），组装时必须加`--extra_bootconfig_args=androidboot.boot_devices=7fc0000000.pcie`，否则first-stage init找不到`super`。
- `virtio-gpu-pci`必须显式添加；hvc端口数量a14为10、a15/a16为31，少给会触发`Invalid port id`并panic。
- 裁剪后host上不再有创建keymaster/gatekeeper FIFO的进程，hvc只能用`null`/`file` chardev，不能用pipe。

直接拉起VMM后没有`stop_cvd`可用，停止实例即结束对应的qemu/stratovirt进程，再按需回收tap与网络配置。
