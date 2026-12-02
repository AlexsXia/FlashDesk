# FlashDesk

FlashDesk 是一款基于 RustDesk 的远程桌面客户端，使用自建服务端，并针对中文使用场景与界面做了定制。

## 功能

- 远程桌面控制、文件传输、剪贴板同步、音频与终端
- 连接自建的会合/中继服务器，也可在设置中改用其他服务器
- 桌面端与移动端统一的 FlashDesk 界面
- 支持 Windows、macOS、Linux、Android 与 iOS

## 下载

构建产物发布在 [GitHub Releases](https://github.com/AlexsXia/FlashDesk/releases)。

## 从源码构建

依赖与上游 RustDesk 相同：Rust 工具链、Flutter 3.24.5 以及各平台原生 SDK；Windows 还需要 vcpkg 与 LLVM。

```bash
git clone https://github.com/AlexsXia/FlashDesk.git
cd FlashDesk
git submodule update --init --recursive
python3 build.py --help
python3 build.py --flutter
```

Linux 下可通过 `--package` 指定安装包类型，具体参数以 `python3 build.py --help` 为准。

## 目录

- `src/`：Rust 客户端与本地服务
- `libs/`：屏幕采集、输入、剪贴板等基础库
- `flutter/`：Flutter 界面
- `res/`：图标与打包资源
- `account-server/`：账号服务

## 开源协议与致谢

FlashDesk 以 AGPL-3.0 发布，完整源代码见本仓库。

本项目基于 [RustDesk](https://github.com/rustdesk/rustdesk)，其版权归 Purslane Tech Pte. Ltd. 及 RustDesk 贡献者所有。原项目的版权声明与 AGPL 许可条款见 [NOTICE](NOTICE) 与 [LICENCE](LICENCE)。
