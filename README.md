# Cuttlefish安卓镜像介绍

本文档介绍Cuttlefish安卓镜像，涵盖源码补丁、编译脚本、部署脚本与配套文档，用于在openEuler主机上完成安卓镜像编译、Host环境部署与实例启停，适用于在鲲鹏aarch64服务器上部署Cuttlefish实例的开发者。

## 项目简介

Cuttlefish是AOSP官方提供的虚拟设备，可在服务器上直接运行完整的Android系统。本仓库面向鲲鹏aarch64服务器，提供Cuttlefish（Android 14/15/16）的源码补丁、编译脚本、部署脚本与配套文档，用于在openEuler主机上完成安卓镜像编译、Host环境部署与实例启停。

本仓库包含以下内容：

- AOSP侧补丁与镜像编译脚本，用于编译安卓镜像与Host工具包。
- guest内核构建脚本，支持DAMON内存回收等定制内核。
- Host系统层RPM，用于准备udev、limits、内核模块、用户组等系统级依赖。
- 实例部署与启动脚本，统一管理host包解压、镜像组装、网络配置、VMM拉起与adb转发。

## 软件架构

Cuttlefish实例由Host层与Guest层组成，Host层负责系统依赖、实例组装与VMM运行，Guest层运行Android系统。

- Host系统层：由`cuttlefish-base` RPM提供udev规则、limits配置、内核模块（`vhost_vsock`等）、用户组与`/run/cuttlefish`目录。
- Host运行层：由各版本AOSP编译出的`cvd-host_package.tar.gz`提供`assemble_cvd`、bootloader与`cvd_config`等组件（包内的`run_cvd`/`launch_cvd`不被`cvdctl.sh`使用）。
- VMM层：默认使用stratovirt，也可使用qemu后端；两种后端均由`assemble_cvd`组装后直接拉起，`--launch-mode`控制是否额外启动`socket_vsock_proxy`（`adb-tcp`，默认）或只保留VMM（`vmm`）。
- Guest层：Android镜像与定制内核，对外通过vsock提供adb通道。

## 目录结构

```text
Kbox-patches/
├── deploy/                           # 实例部署与启动脚本
│   ├── backends/                     # qemu / stratovirt 后端
│   ├── network/                      # host 侧网络配置
│   ├── scripts/                      # --trim-host-processes=false：Android 14/15/16 启动脚本与 RPM 打包方式
│   └── cvdctl.sh                     # --trim-host-processes=true：实例管理入口
├── docs/                             # 项目文档目录
│   ├── LICENSE                       # 文档许可证（CC-BY 4.0）
│   └── zh/                           # 中文文档目录
│       ├── figures/                  # 中文文档图片资源目录
│       ├── public_sys-resources/     # 提示图标资源目录
│       ├── compile_guide.md          # Cuttlefish安卓镜像编译指南
│       ├── menu.md                   # 文档导航
│       └── user_guide.md             # Cuttlefish实例部署与启动指南
├── kernelForCuttlefish/              # guest 内核构建（含 DAMON）
├── packaging/                        # cuttlefish-base RPM
├── patchForCuttlefish/               # AOSP 侧补丁与 build_cf.sh
├── LICENSE                           # 代码许可证（Apache 2.0）
└── README.md                         # 项目介绍
```

## 环境部署

Cuttlefish安卓镜像的编译仅支持在x86服务器下进行，操作系统要求为Ubuntu 22.04 LTS；实例部署要求aarch64主机，并具备KVM能力与root权限。详细要求与操作步骤请参见《[编译指南](docs/zh/compile_guide.md)》与《[用户指南](docs/zh/user_guide.md)》。

各版本配套关系如**表 1**所示。

**表 1** Cuttlefish版本配套关系

|Android版本|AOSP分支|Host包|镜像包|
|---|---|---|---|
|14|android-14.0.0_r28|`cvd-host_package.tar.gz`|`aosp_cf_arm64_only_phone-img-eng.android-build.zip`|
|15|android-15.0.0_r17|`cvd-host_package.tar.gz`|`aosp_cf_arm64_only_phone-img-eng.android-build.zip`|
|16|android-16.0.0_r4|`cvd-host_package.tar.gz`|`aosp_cf_arm64_only_phone-img-eng.android-build.zip`|

## 学习文档

|学习资源类别|学习资源名称|学习资源简介|
|---|---|---|
|文档|[编译指南](docs/zh/compile_guide.md)|提供Cuttlefish安卓镜像、Host工具包与定制内核的编译指导。|
|文档|[用户指南](docs/zh/user_guide.md)|提供Host环境部署、实例启动、adb验证与常见问题处理指导。|

## 免责声明

此代码仓仅包含AOSP、Linux Kernel相关补丁与功能演示代码，旨在展示特定功能的使用方法与集成方法，请勿将本仓库代码直接用于生产环境。所有代码仅为技术参考，不继承或承诺任何上下游软件的安全设计与防护机制。本仓库中的示例代码可能存在安全缺陷、漏洞或不完整实现，鲲鹏计算社区不对代码的安全性、稳定性及合规性承担任何责任。使用者应自行评估风险，并根据实际场景进行安全加固。任何因使用本仓库代码所引发的安全问题，均由使用者自行承担，建议持续关注上游开源项目的安全公告与版本更新。

**致本项目使用者**

- 本项目仅供调试和开发之用，使用者需自行承担使用风险，并理解以下内容：
    - 数据处理及删除：用户在使用本工具过程中产生的数据属于用户责任范畴。建议用户在使用完毕后及时删除相关数据，以防信息泄露。
    - 数据保密与传播：使用者了解并同意不得将通过本工具产生的数据随意外发或传播。对于由此产生的信息泄露、数据泄露或其他不良后果，本工具及其开发者概不负责。
    - 用户输入安全性：用户需自行保证输入的命令行的安全性，并承担因输入不当而导致的任何安全风险或损失。对于输入命令行不当所导致的问题，本工具及其开发者概不负责。

- 免责声明范围：本免责声明适用于所有使用本工具的个人或实体。使用本工具即表示您同意并接受本声明的内容，并愿意承担因使用该功能而产生的风险和责任，如有异议请停止使用本工具。
- 在使用本工具之前，请**谨慎阅读并理解以上免责声明的内容**。对于使用本工具所产生的任何问题或疑问，请及时联系开发者。

## License

本项目采用Apache License 2.0许可证，详见[LICENSE](LICENSE)文件。
本项目的文档适用CC-BY 4.0许可证，具体参见文件[docs/LICENSE](docs/LICENSE)。

## 贡献声明

欢迎大家为社区做贡献。如果使用过程中有任何问题或建议，或者需要反馈特性需求和bug报告，可以提交[Issues](https://gitcode.com/boostkit/community/blob/master/docs/contributor/issue-submit.md)联系我们，具体贡献方法可参考[贡献指南](https://gitcode.com/boostkit/community/blob/master/docs/contributor/contributing.md)。同时也欢迎大家在[讨论专区](https://gitcode.com/boostkit/community/discussions)展开讨论交流。感谢您的支持。

## 建议与交流

欢迎大家为社区做贡献。如果有任何疑问或建议，请提交[Issues](https://gitcode.com/boostkit/community/blob/master/docs/contributor/issue-submit.md)，我们会尽快回复。感谢您的支持。

## 致谢

感谢来自社区的每一个PR，欢迎贡献Cuttlefish安卓镜像！

## 修订记录

|文档版本|发布日期|修改说明|
|---|---|---|
|01|2026-12-30|第一次正式发布。|
