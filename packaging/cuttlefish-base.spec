# Copyright 2026 Huawei Technologies Co., Ltd.
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# cuttlefish-base.spec
#
# Cuttlefish host 系统层 RPM：udev / limits / modules-load / NetworkManager /
# tmpfiles / 用户组，以及 host 包硬编码引用的 capability_query.py。
#
# 实例运行组件（launch_cvd、crosvm、bootloader、cvd_config 等）不包含在本包中：
# 它们来自各版本 AOSP 构建的 cvd-host_package.tar.gz，解压到独立目录后，
# 以 HOME=<该目录> 启动。
#
# 包内文件来自 packaging/files/，与该文件集逐字节一致。

%{!?cf_version:%global cf_version 1.55.0}
%{!?cf_release:%global cf_release 1.oe2403}

%global debug_package %{nil}
AutoReqProv: no

Name:           cuttlefish-base
Version:        %{cf_version}
Release:        %{cf_release}
Summary:        Host-side configuration for Cuttlefish
License:        Apache-2.0
URL:            https://github.com/google/android-cuttlefish
Source0:        %{name}-%{version}.tar.gz

BuildArch:      noarch

Requires:       qemu-img
Requires:       swtpm
Requires:       libcap
Requires:       slirp4netns
Requires:       jq
Requires:       elfutils-libs
Requires:       systemd
Recommends:     NetworkManager

%description
Host-side configuration for Cuttlefish, repacked from the official
cuttlefish-orchestration image (upstream tag v%{cf_version}).

It provides:
  - udev rules, limits, modules-load, NetworkManager config
  - tmpfiles entry for /run/cuttlefish
  - the cuttlefish / cvdnetwork / kvm system groups
  - capability_query.py, at the path hardcoded by the host package's
    assemble_cvd / run_cvd

The Cuttlefish runtime (launch_cvd, crosvm, bootloaders, cvd_config, ...) is
NOT included. Extract cvd-host_package.tar.gz into a dedicated directory and
start it with HOME set to that directory.

%prep
%setup -q

%build
# 纯配置文件，无需构建

%install
rm -rf %{buildroot}
mkdir -p %{buildroot}
cp -a . %{buildroot}/

%pre
# 迁移：手工部署方式留下的未托管配置文件会与 RPM 文件清单冲突。
# 仅当目标路径不被任何 RPM 拥有时才清理；/etc 下文件先备份为 *.pre-rpm。
for p in \
    /etc/udev/rules.d/60-cuttlefish-base.rules \
    /etc/security/limits.d/1_cuttlefish.conf \
    /etc/modules-load.d/cuttlefish-common.conf \
    /etc/NetworkManager/conf.d/99-cuttlefish.conf \
    /etc/default/cuttlefish-host-resources ; do
    if [ -e "$p" ] && ! rpm -qf "$p" >/dev/null 2>&1 ; then
        cp -a "$p" "$p.pre-rpm" >/dev/null 2>&1 || :
        rm -rf "$p" >/dev/null 2>&1 || :
    fi
done

# 创建 Cuttlefish 所需系统组（已存在则跳过）
for g in cuttlefish cvdnetwork kvm ; do
    getent group "$g" >/dev/null 2>&1 || groupadd -r "$g" >/dev/null 2>&1 || :
done
exit 0

%post
# 组成员关系：root 需要加入这三个组
for g in cuttlefish cvdnetwork kvm ; do
    usermod -aG "$g" root >/dev/null 2>&1 || :
done

# 加载内核模块（modules-load.d 只在开机时生效，安装时手动加载一次）
for m in vhci-hcd vhost_net vhost_vsock ; do
    /sbin/modprobe "$m" >/dev/null 2>&1 || :
done

if command -v udevadm >/dev/null 2>&1 ; then
    udevadm control --reload >/dev/null 2>&1 || :
fi

if command -v systemd-tmpfiles >/dev/null 2>&1 ; then
    systemd-tmpfiles --create %{_prefix}/lib/tmpfiles.d/cuttlefish.conf >/dev/null 2>&1 || :
fi

echo "cuttlefish-base installed."
echo "提示：root 的附加组变更需重开终端/重新登录后对当前会话生效。"
exit 0

%postun
if command -v udevadm >/dev/null 2>&1 ; then
    udevadm control --reload >/dev/null 2>&1 || :
fi
exit 0

%files
%defattr(-,root,root,-)
%config(noreplace) /etc/udev/rules.d/60-cuttlefish-base.rules
%config(noreplace) /etc/security/limits.d/1_cuttlefish.conf
%config(noreplace) /etc/modules-load.d/cuttlefish-common.conf
%config(noreplace) /etc/NetworkManager/conf.d/99-cuttlefish.conf
%config(noreplace) /etc/default/cuttlefish-host-resources
%{_prefix}/lib/tmpfiles.d/cuttlefish.conf
%{_prefix}/lib/cuttlefish-common/bin/capability_query.py

%changelog
* Thu Nov 19 2026 Kbox <kbox@example.com> - %{cf_version}-%{cf_release}
- Single host-configuration package for Cuttlefish
- Include capability_query.py, required by the host package's hardcoded path
