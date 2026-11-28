# cuttlefish-base RPM 打包

把 Cuttlefish 的 host 系统层配置打成 openEuler RPM。

- 内容来源：`us-docker.pkg.dev/android-cuttlefish-artifacts/cuttlefish-orchestration/cuttlefish-orchestration:<VERSION>-arm64`
- 上游代码：<https://github.com/google/android-cuttlefish>（tag `v<VERSION>`）
- 本目录只做二进制重打包，不做源码编译
- 构建输入固定为 [`files/`](files/)，离线可复现，不依赖 zip 或 docker

## 包内容

```text
/etc/udev/rules.d/60-cuttlefish-base.rules
/etc/security/limits.d/1_cuttlefish.conf
/etc/modules-load.d/cuttlefish-common.conf
/etc/NetworkManager/conf.d/99-cuttlefish.conf
/etc/default/cuttlefish-host-resources
/usr/lib/tmpfiles.d/cuttlefish.conf
/usr/lib/cuttlefish-common/bin/capability_query.py
```

共 7 个文件。`capability_query.py` 是 host 包（`cvd-host_package.tar.gz`）中 `assemble_cvd`、`run_cvd`、
`libcuttlefish_device_config.so` 的**硬编码依赖路径**，缺了它启动会报
`Invalid vm_manager: qemu_cli`；除此之外不含其他预编译组件。

`files/` 下按类别存放 6 个源文件。第 7 个包内文件 `/usr/lib/tmpfiles.d/cuttlefish.conf` 不在 `files/` 中，由 `build-rpm.sh` 生成，内容为 `d /run/cuttlefish 0755 root root -`。

| 路径 | 安装位置 |
|---|---|
| `files/udev/60-cuttlefish-base.rules` | `/etc/udev/rules.d/` |
| `files/limits/1_cuttlefish.conf` | `/etc/security/limits.d/` |
| `files/modules/cuttlefish-common.conf` | `/etc/modules-load.d/` |
| `files/networkmanager/99-cuttlefish.conf` | `/etc/NetworkManager/conf.d/` |
| `files/default/cuttlefish-host-resources` | `/etc/default/` |
| `files/cuttlefish-common/bin/capability_query.py` | `/usr/lib/cuttlefish-common/bin/` |

## 文件

| 文件 | 作用 |
|---|---|
| `cuttlefish-base.spec` | RPM 定义 |
| `build-rpm.sh` | 组装 staging → `rpmbuild` 一键脚本 |
| `files/` | 打包输入（配置 + capability_query.py） |
| `README.md` | 本说明 |

## 构建依赖

- `rpmbuild`（openEuler：`dnf install rpm-build`）

无需网络与 docker。

## 快速开始

```bash
cd Kbox-patches/packaging

./build-rpm.sh
# 指定版本 / openEuler 发行版后缀
./build-rpm.sh --version 1.57.15 --release 1.oe2403
```

产物：

```text
packaging/.build/rpmbuild/RPMS/noarch/cuttlefish-base-<ver>-<rel>.noarch.rpm
```

## 安装 / 升级 / 卸载

```bash
sudo dnf install ./cuttlefish-base-1.55.0-1.oe2403.noarch.rpm
sudo dnf upgrade ./cuttlefish-base-1.56.0-1.oe2403.noarch.rpm
sudo dnf remove  cuttlefish-base
```

安装后需要重开终端（或重新登录），`root` 的附加组（`cuttlefish`、`cvdnetwork`、`kvm`）
才会对当前会话生效。

`%pre` 创建系统组，并迁移手工部署留下的未托管配置（`/etc` 下先备份为 `*.pre-rpm`）；
`%post` 将 root 加入组、加载 `vhci-hcd/vhost_net/vhost_vsock`、
`udevadm control --reload`、`systemd-tmpfiles --create`。

依赖：`qemu-img`、`swtpm`、`libcap`、`slirp4netns`、`jq`、`elfutils-libs`、`systemd`；
`NetworkManager` 为 `Recommends`（未安装时对应配置不生效，无副作用）。

## 与 deploy/cvdctl.sh 的衔接

本包只做系统层准备，不含 host 包（`cvd-host_package.tar.gz`）。各版本的 host 包由
`deploy/cvdctl.sh` 从部署根目录的 `hosts/<ver>.tar.gz` 解压到 `<base>/cf/<ver>/`，
镜像从 `images/<ver>/*.zip` 解压到 `<base>/cf/<ver>/product/`；启动、查看与停止均通过
该脚本完成，用法见 [docs/zh/user_guide.md](../docs/zh/user_guide.md)。

**不要把 host 包内容解压或复制到 `/usr/lib/cuttlefish-common`**：两边 `etc/`
没有重叠语义，合并会留下过期副本。系统层与 host 包应严格分离，唯一例外是
`capability_query.py`，已包含在本包中。

## 版本管理

RPM 的 `Version` 与镜像 tag 一一对应：

| RPM Version | 镜像 tag | 上游 tag |
|---|---|---|
| 1.55.0 | `1.55.0-arm64` | `v1.55.0` |
| 1.57.15 | `1.57.15-arm64` | `v1.57.15` |

升级时只改 `--version`，spec 不需要改。`Release` 用于 openEuler 发行版后缀
（`1.oe2203` / `1.oe2403` 等）。`files/` 的内容需与目标版本同步更新。

## 已知限制

- 不包含 host 包（`cvd-host_package.tar.gz`），host 包由 `deploy/cvdctl.sh` 按版本解压使用。
- `capability_query.py` 不可省略；若自行重新编译 host 包，其二进制会把
  `/usr/lib/cuttlefish-common` 写死，除非修改构建时的安装前缀。
- 配置与脚本来自上游 Ubuntu 构建，当前已在 openEuler 24.03 上验证；
  更换 openEuler 大版本后建议做一次回归。
- openEuler 若启用 SELinux enforcing，需按实际报错补充策略（当前 spec 未包含）。
- `vhci-hcd` 在未编译 `CONFIG_USBIP_CORE` 的内核上加载失败，属内核配置问题，
  不影响实例启动。

## 校验

```bash
rpm -qip cuttlefish-base-*.rpm
rpm -qpl cuttlefish-base-*.rpm          # 7 个文件
rpm -qp --requires cuttlefish-base-*.rpm
rpm -qp --configfiles cuttlefish-base-*.rpm
```

## 修订记录

|文档版本|发布日期|修改说明|
|---|---|---|
|01|2026-12-30|第一次正式发布。|
