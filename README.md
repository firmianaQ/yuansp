<p align="center">
  <img src="design/logo/kinox_logo_1024.png" width="96" height="96" alt="KINOX Logo" style="border-radius: 20px;" />
</p>

# KINOX · 影曜

[![CI & Build](https://github.com/firmianaQ/yuansp/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/firmianaQ/yuansp/actions/workflows/ci.yml) [![MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

**KINOX（影曜）** 是一款以 **Obsidian Cinema（黑曜影院）** 视觉为核心的开源跨端个人视频播放器（独立演进自 YuanSP，完全向后兼容既有本地片库、观看记录与 `ysp-v2` 扩展源协议），支持 Windows、Android、iOS（含 iPad）和 macOS。你可以播放本机片库、连接个人 NAS / Emby / Jellyfin / Plex 媒体库，或在同一局域网内用手机浏览器访问电脑上的 **KINOX 局域网影院** 搜索、选集和续播。

[项目网站](https://firmianaq.github.io/yuansp/) · [使用指南](docs/USER_GUIDE.md) · [文档目录](docs/README.md) · [构建与发布](docs/MULTIPLATFORM_BUILD.md) · [反馈问题](https://github.com/firmianaQ/yuansp/issues)

## 下载与安装

优先查看 [GitHub Releases](https://github.com/firmianaQ/yuansp/releases)。如果还没有发布版本，或想试用最新构建，登录 GitHub，进入 [CI & Build](https://github.com/firmianaQ/yuansp/actions/workflows/ci.yml)，打开包含目标平台的成功运行，在页面底部 **Artifacts** 下载并解压。构建产物保留 14 天，单纯的检查任务不会生成安装包。

| 平台 | 在 Artifacts 中找 | 安装或运行 |
| --- | --- | --- |
| Windows x64 | `kinox-windows-x64-release` | 继续解压内层 ZIP，在完整目录中运行 `kinox.exe`，保留 DLL 和 `data/` |
| Android | `kinox-android-apks` | 按设备架构选择 `kinox-android-*.apk`，多数新手机使用 `arm64-v8a`。覆盖安装需要签名一致 |
| iPhone / iPad | `kinox-ios-unsigned-release` | IPA 未签名，需自行签名后安装。也可直接用 Safari 访问[局域网控制台](docs/USER_GUIDE.md#局域网控制台) |
| macOS | `kinox-macos-bundle` | 解压内层 ZIP 得到 `KINOX.app`，分发前请自行处理签名与公证 |

推送客户端、核心包或构建工作流的改动到 `main` 时，默认打包 Windows 和 iOS。仓库维护者可在 **Run workflow** 中选择四个平台和构建模式，详见[工作流说明](docs/MULTIPLATFORM_BUILD.md#通过-github-actions-构建和发布)。

## 第一次使用

- **播放本地影片**　切换到「本地」，打开右上角 `···`，选择「设置扫描目录」或「添加单个视频文件」。
- **连接个人媒体库**　打开 `···` →「视频源」，选择 WebDAV、Emby、Jellyfin、Plex 等入口，按提示填写自己的服务器信息。
- **在手机上选集**　电脑端打开 `···` →「设置」，查看「局域网 Web 控制台地址」，用同一网络内的浏览器访问。请只在可信网络中开启共享。
- **找回隐藏的视频源**　长按首页「KINOX / 影曜」或视频源页的「视频源」标题。永久恢复请在对应卡片的菜单里点「取消隐藏」。

更多操作见[本地扫描、收藏与快捷键](docs/USER_GUIDE.md)。编写自有媒体源可从[源开发教程](docs/SOURCE_AUTHORING.md)或 [AI 写源工具](skills/yuansp-source-authoring/README.md)开始。

## 参与开发

安装包含 Dart `^3.14.0` 的 Flutter 稳定版，准备好目标平台工具链后，在仓库根目录执行以下命令。

```sh
cd app
flutter pub get
flutter run
```

全局视觉令牌单一事实来源位于 `design/tokens.json`，修改后运行 `node scripts/sync_design_tokens.mjs` 即可一键同步 Flutter 端、局域网控制台与官网样式变量。

[客户端开发](app/README.md)介绍代码入口和测试方法。[系统架构](docs/ARCHITECTURE.md)说明播放器、执行引擎、代理和本地数据库之间的关系。静态网站和源仓库的维护方式见[分发指南](docs/GITHUB_DISTRIBUTION.md)。

## 许可与内容来源

项目采用 [MIT 许可证](LICENSE)。项目提供播放器、源协议和示例模板，不提供未经授权的影视内容。请仅使用自有或获授权的媒体，导入脚本前检查来源和代码。
