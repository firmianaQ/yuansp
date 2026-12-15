# 多平台构建与发布

[文档目录](README.md) · [运行客户端](../app/README.md) · [下载与安装](../README.md#下载与安装) · [GitHub Actions](#通过-github-actions-构建和发布)

## 环境准备

安装 Git 和 Flutter 稳定版，用 `flutter --version` 确认随附的 Dart 满足 [app/pubspec.yaml](../app/pubspec.yaml) 的 `^3.14.0` 约束。运行 `flutter doctor -v` 检查所选平台。校验视频源或构建网站时，建议与 CI 一样使用 Node.js 24。

| 构建目标 | 本机工具链 | 项目配置 |
| --- | --- | --- |
| Windows x64 | Windows、Visual Studio 的「使用 C++ 的桌面开发」工作负载和 Windows SDK | [Windows 工程](../app/windows/) |
| Android | Android SDK、JDK 21，按 Gradle 提示安装对应的 NDK | [Gradle 配置](../app/android/app/build.gradle.kts)采用 Flutter 提供的 SDK 版本，最低 API 至少为 24 |
| iPhone / iPad | macOS、Xcode、CocoaPods | [iOS Podfile](../app/ios/Podfile) 指定 iOS 15.0 |
| macOS | macOS、Xcode、CocoaPods | [macOS Podfile](../app/macos/Podfile) 指定 macOS 12.0 |

## 本地打包

先从仓库根目录执行 `cd app` 和 `flutter pub get`。下列命令均在 `app/` 下运行，只需执行目标平台对应的一项。

| 目标 | 命令 | 输出位置 |
| --- | --- | --- |
| Windows | `flutter build windows --release` | `build/windows/x64/runner/Release/`，分发时保留整个目录及 DLL、`data/` |
| Android 分架构 APK | `flutter build apk --release --split-per-abi` | `build/app/outputs/flutter-apk/` |
| Android App Bundle | `flutter build appbundle --release` | `build/app/outputs/bundle/release/` |
| iOS 未签名应用 | `flutter build ios --release --no-codesign` | `build/ios/iphoneos/Runner.app` |
| macOS | `flutter build macos --release` | `build/macos/Build/Products/Release/` 内的 `.app` |

### 签名与安装

- **Android** 使用包名 `com.tiwei.yuansp`。将自己的签名参数写入本机的 `app/android/key.properties`，格式见下方。使用绝对路径可以避免 Gradle 相对路径歧义。请勿提交密钥库和密码。未找到密钥库时，当前构建会回退到调试签名，即使构建模式为 `release`。覆盖安装需要签名一致，跨 CI 运行时尤其要注意。
- **iOS** 本地命令只产生 `.app`。CI 将其放入 `Payload/` 后压成未签名 IPA。安装到真机前需用匹配的证书和描述文件签名。若从 Xcode 运行，打开 `ios/Runner.xcworkspace` 并为 Runner 选择开发团队。
- **macOS** 下载的 ZIP 只包含应用包。对外分发前按目标渠道要求完成代码签名和公证。

```properties
storeFile=D:/keys/yuansp.jks
storePassword=REPLACE_WITH_STORE_PASSWORD
keyAlias=REPLACE_WITH_ALIAS
keyPassword=REPLACE_WITH_KEY_PASSWORD
```

Android 模拟器有声音却黑屏且日志包含 `EGL_BAD_ATTRIBUTE` 时，尝试把虚拟设备的图形渲染切到 Software / SwiftShader，再用真机复核。

## 全仓检查

以下命令从仓库根目录运行，适用于 Bash 或 Git Bash。在 PowerShell 中也可分别进入 `packages/ysp_protocol`、`packages/ysp_proxy`、`packages/ysp_engine` 运行相同的三条 Dart 命令，再按注释切换目录完成其余检查。

```bash
set -e
for pkg in ysp_protocol ysp_proxy ysp_engine; do
  (cd "packages/$pkg" && dart pub get && dart analyze && dart test)
done

# 仓库根目录
node sources/tools/build_registry.mjs --check
# web/ 和 app/ 各自在子 shell 内运行
(cd web && npm ci && npm run build)
(cd app && flutter pub get && flutter analyze && flutter test)
```

索引摘要取决于文件的实际字节。Windows 检出时若自动转换为 CRLF，请先看[索引校验说明](GITHUB_DISTRIBUTION.md#生成与校验索引)。修改数据库结构后还需[重新生成 Drift 代码](../app/README.md#检查与测试)。

## 通过 GitHub Actions 构建和发布

在仓库的 **Actions → CI & Build** 中查看检查结果和构建产物。工作流配置见 [ci.yml](../.github/workflows/ci.yml)。

- 向 `main` 提交 PR 时，自动校验 Dart 核心包、源仓库索引、Web 前端和 Flutter 应用。
- 推送到 `main` 时执行相同检查。若本次推送修改了 `app/`、`packages/` 或工作流本身，检查通过后会自动生成 Windows x64 ZIP 和 iOS 未签名 IPA。
- 手动打包时，点击 **Run workflow**，选择分支、构建模式和目标平台。可勾选 Windows、iOS、Android、macOS，默认选中前两个。普通手动构建可取消 `run_ci` 跳过检查。完成后到本次运行的 **Artifacts** 下载，保留期为 14 天。

### 发布 GitHub Release

1. 在 **Run workflow** 中选择要发布的版本，勾选 `publish_release`，填写 `tag_name`（例如 `v3.1.0`）。新标签会指向此次构建的提交。已有标签必须指向同一提交。仅推送标签不会触发发布。
2. 发版会自动执行全部检查，并使用 `release` 模式构建四个平台，覆盖手动选择的平台、模式和跳过检查选项。
3. 四端都成功后，GitHub Release 会附带自动生成的变更说明、按 ABI 拆分的 `kinox-android-*.apk`、`kinox-macos.zip`、`kinox-windows-x64.zip`、`kinox-ios-unsigned.ipa` 和 `SHA256SUMS.txt`。iOS 包需自行签名后安装。

下载后，在 PowerShell 中用 `Get-FileHash ./kinox-windows-x64.zip -Algorithm SHA256` 与同一 Release 的 `SHA256SUMS.txt` 对照。若已下载所有附件，可在提供 GNU Coreutils 的终端中执行 `sha256sum -c SHA256SUMS.txt`。

网站由单独的 [Deploy Pages](../.github/workflows/pages.yml) 工作流部署，触发条件见[分发指南](GITHUB_DISTRIBUTION.md#静态网站与-github-pages)。
