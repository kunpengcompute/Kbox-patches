# 未裁剪版 Cuttlefish 部署与使用（trim=false）

本指南适用于 Android 14/15/16 使用 `--trim-host-processes=false`（默认值）编译的产物。在宿主机上用 `build.sh` 生成 Host 和镜像两个 RPM，在目标主机上安装后，从安装目录调用对应版本的启动脚本。

如果编译时指定了 `--trim-host-processes=true`，请改用[裁剪版用户指南](../../docs/zh/user_guide.md)中的 `deploy/cvdctl.sh`。裁剪选项由编译脚本决定，RPM 打包不会改变裁剪模式。

## 目录结构

```text
deploy/scripts/
├── android14/
│   ├── cvd-images-and-host-binaries-14.spec   # Android 14 RPM 打包 spec
│   ├── run_qemu.sh                            # Android 14 QEMU 启动脚本
│   └── run_stratovirt2.sh                     # Android 14 StratoVirt 启动脚本
├── android15/
│   ├── cvd-images-and-host-binaries-15.spec   # Android 15 RPM 打包 spec
│   ├── run_qemu.sh                            # Android 15 QEMU 启动脚本
│   └── run_stratovirt2.sh                     # Android 15 StratoVirt 启动脚本
├── android16/
│   ├── cvd-images-and-host-binaries-16.spec   # Android 16 RPM 打包 spec
│   ├── run_qemu.sh                            # Android 16 QEMU 启动脚本
│   └── run_stratovirt2.sh                     # Android 16 StratoVirt 启动脚本
├── build.sh                                   # 统一 RPM 打包脚本
└── README.md                                  # 本说明文档
```

## 构建环境准备

- 依赖工具：`rpmbuild`、`rpm`、`unzip`、`tar`、`python3`（openEuler 安装示例）：

  ```bash
  sudo dnf install -y rpm-build unzip tar python3
  ```

- 架构说明：spec 中声明了 `ExclusiveArch: aarch64`，打包过程仅解压并重打包预编译产物，不包含源码编译步骤。
  - 在 `aarch64` 主机上执行 `build.sh` 时将直接原生构建；
  - 在 `x86_64` 主机（如 AOSP 编译机）上执行时，`build.sh` 会自动追加 `--target aarch64` 完成跨架构打包。
- 磁盘空间：构建阶段会在工作目录中解压镜像与 Host 包并执行 zstd 压缩，建议确保工作目录所在分区预留至少 15～20 GB 可用空间（可通过 `--workdir` 指定到大容量磁盘目录）。

## 准备编译产物

按[编译指南](../../docs/zh/compile_guide.md)准备源码。以 Android 14 为例，在仓库根目录执行：

```bash
(cd patchForCuttlefish && ./build_cf.sh "$AOSP_PATH" a14 --trim-host-processes=false)
```

Android 15/16 分别使用 `a15`、`a16` 和对应的 AOSP 源码。打包时选用同一次构建生成的两个压缩包，默认在 `$AOSP_PATH/out/dist/` 下：

- 镜像包：`aosp_cf_arm64_only_phone-img-eng.android-build.zip`
- Host 工具包：`cvd-host_package.tar.gz`

> **说明**：如果压缩包来源于含 Git LFS 的仓库，请先执行 `git lfs pull` 拉取真实文件；`build.sh` 会自动拦截尚未拉取的 Git LFS 指针文件。

## 使用 `build.sh` 打包 RPM

以下打包命令均从仓库根目录执行。若在另一台机器上打包，先复制两个压缩包，再将输入路径换成实际存放位置。

### 方式一：指定产物目录（`--input-dir`）

适用于镜像包与 Host 包位于同一目录（例如 AOSP 编译输出目录 `$AOSP_PATH/out/dist`）：

```bash
# 打包 Android 14（版本号支持 android14 / a14 / 14，15/16 同理）
./deploy/scripts/build.sh android14 --input-dir "$AOSP_PATH/out/dist"
```

`--input-dir` 会自动在目录内查找 `aosp_cf_arm64_only_phone-img-eng.android-build.zip`（或唯一匹配的 `aosp_cf_arm64_only_phone-img-*.zip`）以及 `cvd-host_package.tar.gz`（或 `a<ver>.tar.gz`）。

### 方式二：分别指定文件路径（`--image` / `--host`）

当两个压缩包不在同一目录或已重命名（例如按部署目录存放为 `hosts/a15.tar.gz` 与 `images/a15/*.zip`）时，可直接传入具体路径：

```bash
./deploy/scripts/build.sh android15 \
  --image /path/to/images/a15/aosp_cf_arm64_only_phone-img-eng.android-build.zip \
  --host  /path/to/hosts/a15.tar.gz
```

### 常用选项

| 选项 | 说明 |
|---|---|
| `<version>` | 必选，指定 Android 版本，支持 `android14` / `android15` / `android16`（或简写 `a14`/`a15`/`a16`、`14`/`15`/`16`） |
| `-i, --image <path>` | 指定 Android 镜像 `.zip` 路径（不限原文件名） |
| `-H, --host <path>` | 指定 Cuttlefish host `.tar.gz` 路径（不限原文件名） |
| `-d, --input-dir <dir>` | 指定产物目录，自动识别目录下的镜像包与 Host 包（与 `--image`/`--host` 混用时显式参数优先） |
| `-o, --output <dir>` | 将生成的两个 RPM 复制到指定输出目录 |
| `-w, --workdir <dir>` | 指定临时构建根目录（默认 `deploy/scripts/.build`，已配置在 `deploy/scripts/.gitignore` 中） |
| `--keep` | 构建完成后保留 `BUILD/`、`BUILDROOT/`、`SOURCES/`、`SPECS/` 临时目录便于排查（默认自动清理） |

### 构建产物

默认产物输出在 `deploy/scripts/.build/rpmbuild/RPMS/aarch64/` 下（依次构建多个版本时不会覆盖其他版本的 RPM），每个版本产出 2 个包（`<版本>` 取自 spec 的 `Version` 字段，当前为 `1.2`）：

| Android 版本 | Host 工具包 RPM | 设备镜像 RPM | 安装目录 |
|---|---|---|---|
| Android 14 | `cvd-android-14-host-v<版本>.aarch64.rpm` | `cvd-android-14-images-v<版本>.aarch64.rpm` | `/opt/lib/cvd-host-packages/android-14` |
| Android 15 | `cvd-android-15-host-v<版本>.aarch64.rpm` | `cvd-android-15-images-v<版本>.aarch64.rpm` | `/opt/lib/cvd-host-packages/android-15` |
| Android 16 | `cvd-android-16-host-v<版本>.aarch64.rpm` | `cvd-android-16-images-v<版本>.aarch64.rpm` | `/opt/lib/cvd-host-packages/android-16` |

`build.sh` 通过软链接将两个大压缩包挂入 `rpmbuild/SOURCES/`，避免额外拷贝数 GB 源包。

## 直接使用 `rpmbuild` 与 `.spec`（可选）

若需在外部 CI / OBS 等环境中直接调用 `rpmbuild` 而不经过 `build.sh`，只需将两个输入包按 spec 中 `Source0`/`Source1` 的固定名称放入 `SOURCES/` 后构建即可（以 Android 14 为例）：

```bash
TOPDIR=/tmp/cvd-rpmbuild
mkdir -p "$TOPDIR"/{BUILD,BUILDROOT,RPMS,SOURCES,SPECS,SRPMS}

ln -sf "$(readlink -f /path/to/aosp_cf_arm64_only_phone-img-eng.android-build.zip)" \
  "$TOPDIR/SOURCES/aosp_cf_arm64_only_phone-img-eng.android-build.zip"
ln -sf "$(readlink -f /path/to/cvd-host_package.tar.gz)" \
  "$TOPDIR/SOURCES/cvd-host_package.tar.gz"

# aarch64 主机直接执行；x86_64 主机追加 --target aarch64
rpmbuild -bb \
  --define "_topdir $TOPDIR" \
  deploy/scripts/android14/cvd-images-and-host-binaries-14.spec
```

## RPM 校验、安装与使用

目标主机需为支持 KVM 的 aarch64 主机，具备 root 权限。按[系统层 RPM 说明](../../packaging/README.md)安装 `cuttlefish-base` 并重新登录。另行准备所选后端和实例网络，版本 RPM 不会创建 TAP 设备或启动实例。

将同版本的两个 RPM 复制到目标主机。**启动脚本不包含在 RPM 中**，还需将仓库中 `deploy/scripts/android<版本>/` 下的两个启动脚本复制过去，或直接使用目标主机上的仓库。以下以 Android 14 为例，校验和安装命令在 RPM 所在目录执行。

### 校验包信息与文件清单

```bash
rpm -qip cvd-android-14-host-v*.aarch64.rpm
rpm -qlp cvd-android-14-host-v*.aarch64.rpm | head -n 20
rpm -qlp cvd-android-14-images-v*.aarch64.rpm | head -n 20
```

### 安装

```bash
# 安装指定版本的 Host 包与镜像包
sudo dnf install -y \
  ./cvd-android-14-host-v*.aarch64.rpm \
  ./cvd-android-14-images-v*.aarch64.rpm
rpm -V cvd-android-14-host cvd-android-14-images
```

`rpm -V` 无输出且退出码为 0 表示校验通过。每次安装只创建对应版本的目录。三个版本同时安装后的布局如下：

```text
/opt/lib/
├── cvd-host-packages/
│   ├── android-14/          # bin/、etc/、lib64/、nativetest64/、usr/ 及镜像文件
│   ├── android-15/
│   └── android-16/
└── firmware/
    ├── android-14/bootloader.stratovirt
    ├── android-15/bootloader.stratovirt
    └── android-16/bootloader.stratovirt
```

Host 运行组件（`bin/`、`lib64/`、`etc/` 等）与 Android 分区镜像（`boot.img`、`super.img` 等）均位于 `/opt/lib/cvd-host-packages/android-<ver>/` 下，两个 RPM 分别维护各自的文件归属清单，支持独立升级或卸载。Host 包还会将 `etc/bootloader_aarch64/bootloader.stratovirt` 另放一份到 `/opt/lib/firmware/android-<ver>/bootloader.stratovirt`，该文件随 Host 包一起安装和卸载。

### 使用 QEMU

Android 14 需要系统的 `qemu-system-aarch64`，Android 15/16 使用 Host 包内的 QEMU。以下命令在目标主机的 root 终端执行，将 `SCRIPTS` 改为启动脚本所在的绝对路径。脚本以当前目录为 `HOME`，从 `./bin/` 调用 `launch_cvd` 并生成实例磁盘，因此要先进入安装目录，不能在源码目录直接启动。

```bash
VER=14   # Android 15/16 改为 15 或 16
SCRIPTS=/path/to/Kbox-patches/deploy/scripts/android${VER}
cd "/opt/lib/cvd-host-packages/android-${VER}" || exit 1
bash "$SCRIPTS/run_qemu.sh"
```

查看状态或停止 QEMU 实例时，在另一个 root 终端进入同一安装目录，并使用相同的 `HOME`：

```bash
cd /opt/lib/cvd-host-packages/android-14 || exit 1
HOME="$PWD" ./bin/cvd_status
HOME="$PWD" ./bin/stop_cvd
```

### 使用 StratoVirt（已有实例磁盘）

`run_stratovirt2.sh` 直接调用 `/usr/bin/stratovirt`，不组装镜像。首次使用时，先用上面的 QEMU 流程生成磁盘，停止 QEMU 后再切换。不要让两个后端同时写入同一组磁盘。

- 确认安装目录下的 `cuttlefish/instances/cvd-1/` 中已有 `os_composite.img`、`persistent_composite.img`、`sdcard.img` 和 `internal/`。Android 15/16 还需要脚本中 `-chardev pipe` 对应的 FIFO 和配套 Host 进程。
- 脚本固定使用 `cvd-mtap-01`、`cvd-etap-01`、vsock CID `3` 和 `/tmp/stratovirt.sock`。先准备好 TAP 设备并确认资源未被其他实例占用。不同版本的 RPM 可以共存，但不能用这些默认值并发启动。

在设置了上述 `VER` 和 `SCRIPTS` 的 root 终端中执行：

```bash
cd "/opt/lib/cvd-host-packages/android-${VER}" || exit 1
bash "$SCRIPTS/run_stratovirt2.sh"
```

此实例不由 `cvdctl.sh` 或 `stop_cvd` 管理。可通过 QMP 套接字 `/tmp/stratovirt.sock` 管理 StratoVirt。

### 卸载

先停止对应实例，再卸载该版本的两个 RPM。例如：

```bash
sudo dnf remove -y cvd-android-14-host cvd-android-14-images
```

## 注意事项

- spec 内置了文件清单与冲突检查脚本：若 `Source0`（镜像 zip）与 `Source1`（host tar.gz）中存在同路径的非目录文件、权限不一致的同名目录、越界软链或包含空白/通配符的异常路径，打包阶段会主动报错终止。
- 镜像与 Host 包采用预编译二进制重打包模式（`AutoReqProv: no`、`%global __os_install_post %{nil}`），保留原归档权限与相对软链，运行时依赖需由宿主机环境（如 `cuttlefish-base` RPM、QEMU/StratoVirt）提供。
