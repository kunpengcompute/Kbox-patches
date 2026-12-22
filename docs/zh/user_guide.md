# 用户指南

本文说明在openEuler aarch64主机上部署并启动Cuttlefish实例的操作步骤。

>![](public_sys-resources/icon-note.gif) **说明：** 
>
>本文用`<base>`表示部署根目录，例如`/home/user/cuttlefish-workspace`。

- 镜像与host包来自同一份源码，版本必须一一对应（14的host包只配14的镜像，15/16同理）。
- 系统级依赖（udev、kvm权限、`/run/cuttlefish`、`vhost_vsock`、用户组等）由`cuttlefish-base` RPM一次性准备，请参见[packaging/README.md](../../packaging/README.md)；host运行组件来自各版本自编的`cvd-host_package.tar.gz`，两者严格分离，不要混放。

## 环境准备

- 目标主机aarch64，KVM可用，具备root权限。
- 已安装`iptables`，可修改`net.ipv4.ip_forward`。
- 默认后端为`stratovirt`，先安装`stratovirt`与`qemu-img`（`qemu-img`用于把磁盘转成stratovirt需要的raw格式）：

  ```shell
  wget https://dl-cdn.openeuler.openatom.cn/openEuler-24.03-LTS-SP3/update/aarch64/Packages/stratovirt-2.4.0-15.oe2403sp3.aarch64.rpm
  sudo yum install -y ./stratovirt-2.4.0-15.oe2403sp3.aarch64.rpm
  sudo yum install -y qemu-img
  ```

- 改用`--backend qemu`时无需安装上述软件：a15/a16使用host包内自带的qemu，a14使用系统`/usr/bin/qemu-system-aarch64`。
- 已按《[编译指南](compile_guide.md)》编译出各版本的host包与镜像包，并按《编译指南》中的产物落位说明放置到部署根目录。
- **前提条件**：用`deploy/cvdctl.sh`部署时，安卓镜像包与`cvd-host_package.tar.gz`必须使用`--trim-host-processes=true`编译（见《[编译指南](compile_guide.md)》的“host进程裁剪”）。若使用未裁剪的镜像和Host二进制文件（`--trim-host-processes=false`，默认），请参见[deploy/scripts/README.md](../../deploy/scripts/README.md)。

## RPM安装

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

## 目录与产物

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
|后端|`stratovirt`|可改用`--backend qemu`|
|启动方式|`adb-tcp`|`adb-tcp`额外启动`socket_vsock_proxy`提供adb TCP；`vmm`只保留VMM；可用`--launch-mode`覆盖|
|CPU / 内存|4核 / 8192 MB|可用`--cpus`、`--memory_mb`覆盖|
|显示规格|720x1280@30 / 320dpi|可用`--width`、`--height`、`--dpi`、`--refresh`覆盖|
|adb TCP起始端口|6520|实例号N使用`6520+N-1`|

## 启动 / 查看 / 停止

### 启动

在仓库目录执行：

```shell
cd <base>/Kbox-patches
sudo deploy/cvdctl.sh start a14
```

常用选项如**表 2**所示。

**表 2** cvdctl.sh启动常用选项

|选项|作用|
|---|---|
|`--backend qemu\|stratovirt`|选择后端，默认`stratovirt`|
|`--launch-mode adb-tcp\|vmm`|选择启动方式，默认`adb-tcp`：`adb-tcp`额外启动`socket_vsock_proxy`（adb TCP与scrcpy），`vmm`只保留VMM|
|`--cpus N` / `--memory_mb N`|覆盖默认4核 / 8192 MB|
|`--width N` / `--height N`|显示宽度 / 高度，默认`720` / `1280`|
|`--dpi N`|显示密度，默认`320`|
|`--refresh N`|刷新率（Hz），默认`30`|
|其余参数|原样透传给`assemble_cvd`|

显示相关参数（`--width`/`--height`/`--dpi`/`--refresh`）经bootconfig（`androidboot.lcd_*`）传给guest的HWC3 noop显示路径，默认720x1280@30、320dpi，可用对应环境变量`CVD_WIDTH`/`CVD_HEIGHT`/`CVD_DPI`/`CVD_REFRESH`替代。三项限制：

- 仅在包含noop显示参数化补丁的镜像上生效；不包含该补丁时固定720x1280@30、320dpi；
- 修改后需`stop`再`start`实例才生效；
- 参数非法（非数字或0）时guest回落为默认值。

示例：

```shell
sudo deploy/cvdctl.sh start a15 --cpus=8
sudo deploy/cvdctl.sh start a15 --width 1080 --height 1920 --refresh 60
sudo deploy/cvdctl.sh start a16 --backend qemu
sudo deploy/cvdctl.sh start a15 --launch-mode vmm   # 只保留VMM，不启动socket_vsock_proxy
```

`start`会依次完成：

1. 版本目录缺少`bin/assemble_cvd`时，解压默认host包`<base>/hosts/<ver>.tar.gz`。
2. 版本目录缺少`product/boot.img`时，解压默认镜像包`<base>/images/<ver>/*.zip`。
3. 按全局唯一实例号创建`cvd-wtap-NN`、`cvd-mtap-NN`、`cvd-etap-NN`三个tap。
4. 所有版本在客户机启动前自动执行host侧网络配置：tap地址、firewalld trusted区、`ip_forward`与MASQUERADE；客户机地址由host按实例号预分配并经bootconfig下发。
5. qemu后端自动把`etc/bootloader_aarch64/bootloader.qemu`复制为镜像目录下的`bootloader`。
6. 调用`assemble_cvd`组装实例，再直接拉起qemu/stratovirt，不经过`launch_cvd`/`run_cvd`。
7. `adb-tcp`方式下VMM拉起后启动host侧`socket_vsock_proxy`，将guest adbd映射为host的TCP端口，并放通firewalld对应端口；`vmm`方式跳过该步骤。
8. 所有版本在客户机就绪（`sys.boot_completed=1`）后由后台任务关闭captive portal，并停止`vsoc_input_service`（两种方式都不经过`run_cvd`，host侧没有vsock输入监听），`start`本身不阻塞。
9. 写入状态文件`/run/cuttlefish/cvdctl/<id>.env`。

`start`在“配置生成 + VMM进程拉起”后返回（最多等待180秒），客户机仍在后台继续启动，通常1～3分钟就绪。

多实例：实例号在三个版本间全局唯一，CID为实例号加2，tap与端口均按实例号区分，因此a14/a15/a16的多个实例可以同时运行。

### 客户机网络与地址分配

每个实例使用独立子网，地址在客户机启动前由host按实例号静态分配，经bootconfig（`androidboot.eth1_static_*`）下发，由guest侧Connectivity以静态方式纳管`eth1`。

|项|规则|实例号N=1示例|
|---|---|---|
|子网|`192.168.(97+N).0/24`|`192.168.98.0/24`|
|host tap（`cvd-etap-NN`）|`.1`|`192.168.98.1`|
|guest `eth1`|`.100/24`|`192.168.98.100/24`|
|默认网关|`.1`|`192.168.98.1`|
|DNS|`223.5.5.5`、`114.114.114.114`|同左|

客户机内可用以下命令核对（adb目标按启动方式替换）：

```shell
adb -s <host-ip>:6520 shell getprop ro.boot.eth1_static_ip
adb -s <host-ip>:6520 shell ip -br addr show eth1
adb -s <host-ip>:6520 shell ip route show table eth1
```

**预期结果**（以实例号N=1为例，其余实例将`98`换成`97+N`）：

- `getprop ro.boot.eth1_static_ip`输出`192.168.98.100/24`
- `ip -br addr show eth1`输出中`eth1`状态为`UP`、地址为`192.168.98.100/24`：

  ```output
  eth1             UP             192.168.98.100/24
  ```

- `ip route show table eth1`输出包含子网路由与默认路由：

  ```output
  192.168.98.0/24 dev eth1 proto kernel scope link src 192.168.98.100
  default via 192.168.98.1 dev eth1
  ```

三条命令输出均与上述一致，说明静态地址、接口地址与默认路由均已生效。

### 只启动VMM（vmm方式）

两个后端都只依赖`assemble_cvd`组装与网络配置，随后直接拉起VMM，不经过`launch_cvd`/`run_cvd`。`adb-tcp`（默认）在VMM之外启动`socket_vsock_proxy`；`vmm`只保留VMM与虚拟机：

```shell
# adb-tcp（默认）：VMM + socket_vsock_proxy
sudo deploy/cvdctl.sh start a14
sudo deploy/cvdctl.sh start a15 --backend qemu

# vmm：只保留 VMM
sudo deploy/cvdctl.sh start a14 --launch-mode vmm
sudo deploy/cvdctl.sh start a15 --backend qemu --launch-mode vmm
```

`vmm`方式的行为：

- 仍执行`assemble_cvd`组装、tap、静态地址与NAT配置，并在客户机就绪后设置captive portal，只跳过`socket_vsock_proxy`。
- host上不监听adb TCP端口，`list`的`ADB`列为`-`、`MODE`列为`vmm`；adb只能走vsock（CID = 实例号 + 2，见“通过vsock连接（vmm方式）”），因此远端机器无法adb连接，也不能远端scrcpy投屏。
- 客户机就绪（`sys.boot_completed=1`）后，脚本自动执行`adb shell stop vsoc_input_service`。两种方式都不经过`run_cvd`，host侧没有vsock输入监听（7000/7100），该服务连接失败会反复崩溃，累计4次后init置位`sys.init.updatable_crashing`，连带杀掉WebView等进程（表现为浏览器或应用刚打开就退出），不能省略这一步。
- 停止方式：`sudo deploy/cvdctl.sh stop <实例ID>`，会结束VMM并回收tap与网络配置。

### 查看

```shell
sudo deploy/cvdctl.sh list
```

输出示例：

```output
ID         VER   SLOT  CID   ADB    BACKEND    MODE       ROOT
a14-1      a14   1     3     6520   qemu       adb-tcp    <base>/cf/a14/runs/a14-1
a15-1      a15   2     4     -      stratovirt vmm        <base>/cf/a15/runs/a15-1
```

`ADB`列显示`-`表示该实例的host侧adb TCP代理未启动：可能是`vmm`模式，也可能是代理启动失败，后者查看`<实例根目录>/adb-proxy.log`定位原因。

### 停止

```shell
sudo deploy/cvdctl.sh stop a14-1
sudo deploy/cvdctl.sh stop all
```

`stop`只处理指定实例：停止host侧`socket_vsock_proxy`与captive portal等待任务、结束VMM进程、回收该实例的tap与网络配置（静态地址/NAT）、关闭firewalld中该实例的adb TCP端口，并删除`<实例根目录>`与状态文件。

### 日志与状态

- 状态文件：`/run/cuttlefish/cvdctl/<id>.env`
- 启动日志：`<实例根目录>/launch.log`
- adb代理日志：`<实例根目录>/adb-proxy.log`
- captive portal等待日志：`<实例根目录>/captive.log`（所有版本）
- 实例目录：`<实例根目录>/cuttlefish/instances/cvd-<N>/`
- 实例配置：`<实例根目录>/cuttlefish/assembly/cuttlefish_config.json`

## adb验证

实例固定使用`--adb_mode=native_vsock --run_adb_connector=false`，客户机内部的adbd监听vsock端口5555。以`adb-tcp`方式启动时（默认），`cvdctl.sh start`在VMM拉起后自动启动host侧`socket_vsock_proxy`，把该端口映射为host的TCP端口，实例号N使用`6520+N-1`，并自动放通firewalld对应端口。直接按TCP地址连接即可：

```shell
adb devices
adb connect <host-ip>:6520
adb -s <host-ip>:6520 shell getprop sys.boot_completed
adb -s <host-ip>:6520 shell getprop ro.build.version.release
```

`sys.boot_completed`输出`1`表示客户机已就绪，`ro.build.version.release`输出对应版本号（14/15/16）。

以上TCP方式仅适用于`adb-tcp`方式；`vmm`方式不启动TCP代理，只能通过vsock连接（见“通过vsock连接（vmm方式）”）。

>![](public_sys-resources/icon-note.gif) **说明：** 
>
>- `<host-ip>`为运行实例的host地址，`6520`对应实例号1，第2个实例使用6521，以此类推；实例号与端口可从`deploy/cvdctl.sh list`的`ADB`列确认，显示`-`表示该实例的TCP代理未启动。
>- 客户机仍以vsock方式运行，host本机也可以绕过代理直连：CID = 实例号 + 2（`a14-1`为3），`adb connect vsock:3:5555`。该方式仅用于本机调试或代理异常时的排查。

### 通过vsock连接（vmm方式）

`vmm`方式不启动`socket_vsock_proxy`，没有TCP端口映射，只能通过vsock连接guest的adbd，CID = 实例号 + 2：

```shell
adb devices
adb connect vsock:3:5555
adb -s vsock:3:5555 shell getprop sys.boot_completed
```

使用限制：

- 仅支持host本机（Linux，且`vhost_vsock`可用）；Windows、macOS及远端机器没有vsock，无法连接。
- host上不监听TCP端口，firewalld与云安全组无需放通，也不能通过IP或EIP访问。
- “scrcpy投屏”一节依赖TCP代理，`vmm`方式只能在同一台host本机执行投屏；远端投屏不可用。
- 多实例共存时按CID区分，命令中需用`-s vsock:<CID>:5555`指定目标实例。

## scrcpy投屏

使用`adb-tcp`方式（默认）的实例就绪后，host侧的`socket_vsock_proxy`监听`0.0.0.0:(6520+N-1)`并转发到guest `vsock <CID>:5555`，对应firewalld端口已自动放通。远端机器直接把这台host当作TCP设备接入：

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

## 自定义图片注入（相机）

镜像内置的相机HAL从客户机目录`/data/local/tmp/img-data/`读取PNG作为相机数据源。

以下命令中的`<host-ip>:6520`为“adb验证”一节的adb TCP地址；`vmm`方式改用`vsock:<CID>:5555`（见“通过vsock连接（vmm方式）”）。镜像需为userdebug/eng版本，`adb root`可用。

**使用方法**

1. 以root重启adbd，并临时关闭SELinux（enforcing下HAL无权读取该目录）：

   ```shell
   adb -s <host-ip>:6520 root
   adb -s <host-ip>:6520 shell setenforce 0
   ```

2. 把PNG图片放到客户机的`/data/local/tmp/img-data/`目录：

   ```shell
   adb -s <host-ip>:6520 shell mkdir -p /data/local/tmp/img-data
   adb -s <host-ip>:6520 push ./landscape.png /data/local/tmp/img-data/
   adb -s <host-ip>:6520 shell chmod 755 /data/local/tmp/img-data
   adb -s <host-ip>:6520 shell chmod 644 /data/local/tmp/img-data/*.png
   ```

3. 关闭并重新打开相机应用。

**预期结果**：相机预览与拍照结果均为注入的图片，前置与后置摄像头使用同一张图片。

**使用约束**

- 只识别PNG格式，其他格式忽略。
- 目录中只保留一张图片；存在多张时取目录中遍历到的第一张，顺序不保证按文件名排序。
- 图片在相机启动时加载并缓存，更换或删除图片后需重启相机应用才生效；仍未生效时执行`sudo deploy/cvdctl.sh stop <实例ID>`后重新`start`。
- 删除目录下所有PNG并重启相机后，恢复为系统默认模拟场景（绿色方块）。
- 图片按输出分辨率非等比拉伸填满，宽高比不一致时会变形。
- `setenforce 0`为临时设置，实例重启后恢复enforcing；生产环境应通过sepolicy放行。

## 常见问题

- **提示找不到`assemble_cvd`**：host包不完整或未放到`<base>/hosts/<ver>.tar.gz`，重新编译并放置host包后重试。
- **`start`返回超时**：默认等待180秒，超时表示配置或VMM进程未拉起；查看`<实例根目录>/launch.log`末尾的报错。客户机自身启动较慢时，`start`返回后继续用`adb`判断就绪即可。
- **客户机无法访问公网**：先在客户机确认`getprop ro.boot.eth1_static_ip`有值、`ip -br addr show eth1`为`192.168.(97+N).100/24`、`ip route show table eth1`含`default via 192.168.(97+N).1`；再在host确认`cvd-etap-NN`已配置`.1`地址、firewalld中位于trusted区、`net.ipv4.ip_forward=1`且已添加MASQUERADE。
- **同一实例号端口冲突**：实例号全局唯一，端口随实例号递增；如需并存更多实例，先`list`确认已占用的实例号。
- **stratovirt后端启动失败**：确认`stratovirt`与`qemu-img`可用，且版本目录中存在`etc/bootloader_aarch64/bootloader.stratovirt`。
- **远端无法adb连接**：先在本机执行`ss -ltnp | grep 6520`确认`socket_vsock_proxy`已监听；再确认firewalld与云安全组放通了`6520+N-1`。若内网可连而公网refused，说明公网IP未做端口映射（EIP需在网关把该端口映射到本机），与实例本身无关。

## 修订记录

|文档版本|发布日期|修改说明|
|---|---|---|
|01|2026-12-30|第一次正式发布。|
