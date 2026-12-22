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

%global cvd_dest /opt/lib/cvd-host-packages/android-15
%global firmware_dest /opt/lib/firmware/android-15
# The upstream host executables and libraries are already built. Keep their
# bytes and archive permissions, including symlinks, as supplied.
%global debug_package %{nil}
%global __os_install_post %{nil}
%global _binary_payload w3.zstdio
# Keep header tags escaped until RPM formats each package's output filename.
# Use define (not global) to avoid an extra expansion when defining the macro.
# Release remains part of the RPM metadata, but is omitted from artifact names.
%define _rpmfilename %%{ARCH}/%%{NAME}-v%%{VERSION}.%%{ARCH}.rpm

Name:           cvd-android-15-host
Version:        1.2
Release:        1%{?dist}
Summary:        Android 15 Cuttlefish host binaries and shared libraries
# A complete license inventory was not supplied with the input archives.
License:        NOASSERTION
ExclusiveArch:  aarch64
Source0:        aosp_cf_arm64_only_phone-img-eng.android-build.zip
Source1:        cvd-host_package.tar.gz
BuildRequires:  coreutils
BuildRequires:  python3
BuildRequires:  tar
BuildRequires:  unzip
# Keep bundled libraries private to this prebuilt distribution under /opt.
# Host runtime prerequisites must be supplied by the deployment environment.
AutoReqProv:    no

%description
Prebuilt Cuttlefish binaries and shared libraries for Android 15 on an
AArch64 host.

%package -n cvd-android-15-images
Summary:        Android 15 Cuttlefish ARM64 virtual device images
AutoReqProv:    no

%description -n cvd-android-15-images
ARM64 virtual device images for Android 15 Cuttlefish.

%install
umask 022
stage=$(mktemp -d "%{_builddir}/cvd-stage.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
mkdir "$stage/images" "$stage/host"
unzip -q "%{SOURCE0}" -d "$stage/images"
tar --extract --gzip --file "%{SOURCE1}" --directory "$stage/host" \
    --no-same-owner --same-permissions
chmod 0755 "$stage/images" "$stage/host"
mkdir -p "%{buildroot}%{cvd_dest}"

# Generate separate RPM ownership lists before merging the staging directories.
python3 - "$stage" "%{cvd_dest}" "%{_builddir}" <<'PYTHON'
from pathlib import Path
import stat
import sys

stage, target, manifest_dir = map(Path, sys.argv[1:])
directive = chr(37) + 'dir '
entries = {}
for package in ('images', 'host'):
    root = stage / package
    paths = {}
    with (manifest_dir / (package + '.files')).open('w', encoding='utf-8') as manifest:
        for directory in (target.parent, target):
            print(directive + str(directory), file=manifest)
        for entry in sorted(root.rglob('*')):
            relative = entry.relative_to(root)
            if any(character.isspace() or character in '\\"*?[]' + chr(37)
                   for character in str(relative)):
                raise SystemExit(f'Unsupported RPM manifest path: {relative!s}')
            mode = entry.lstat().st_mode
            directory = stat.S_ISDIR(mode)
            if stat.S_ISLNK(mode):
                if Path(entry.readlink()).is_absolute() or not entry.resolve().is_relative_to(root):
                    raise SystemExit(f'Symlink leaves the Android installation directory: {relative!s}')
            elif not (directory or stat.S_ISREG(mode)) or mode & 0o6000:
                raise SystemExit(f'Unsupported archive entry type or mode: {relative!s}')
            paths[relative] = (directory, stat.S_IMODE(mode))
            print((directive if directory else '') + str(target / relative), file=manifest)
    entries[package] = paths

for path in sorted(entries['images'].keys() & entries['host'].keys()):
    image_entry = entries['images'][path]
    host_entry = entries['host'][path]
    if not image_entry[0] or image_entry != host_entry:
        raise SystemExit(f'Conflicting paths in ZIP and TAR.GZ: {path!s}')
PYTHON

cp -a --no-preserve=ownership "$stage/images/." "%{buildroot}%{cvd_dest}/"
cp -a --no-preserve=ownership "$stage/host/." "%{buildroot}%{cvd_dest}/"

# Package a standalone firmware copy so RPM manages installation and removal.
mkdir -p "%{buildroot}%{firmware_dest}"
cp --dereference --preserve=mode,timestamps \
    "$stage/host/etc/bootloader_aarch64/bootloader.stratovirt" \
    "%{buildroot}%{firmware_dest}/bootloader.stratovirt"

%files -f %{_builddir}/host.files
%defattr(-,root,root,-)
%dir /opt/lib/firmware
%dir %{firmware_dest}
%{firmware_dest}/bootloader.stratovirt

%files -n cvd-android-15-images -f %{_builddir}/images.files
%defattr(-,root,root,-)
