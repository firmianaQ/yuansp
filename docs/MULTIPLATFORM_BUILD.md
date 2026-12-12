# 五端跨平台环境准备、本地编译与自动发版指南

猿视频（`app/`）基于 Flutter 框架与 `media_kit`（libmpv）打造，支持一套代码编译运行于 **Android / iOS / iPadOS / macOS / Windows** 五个主流平台。

---

## 1. 通用环境前置要求

- **Flutter SDK**：建议 `3.35+`（需匹配 `app/pubspec.yaml` 中声明的 Dart SDK `^3.13.7`）
- **Git** 与 **Node.js 22+**（如需本地校验 `sources/` 或构建 `web/`）
- 首次拉取源码后，先检查全仓依赖与代码生成产物：

```bash
# 1. 验证核心 Dart 包（无需任何原生构建工具）
for pkg in ysp_protocol ysp_proxy ysp_engine; do
  (cd packages/$pkg && dart pub get && dart analyze && dart test)
done

# 2. 拉取 Flutter 主应用依赖
cd app
flutter pub get

# 3. 若修改了 app_database.dart 中的 Drift 表结构，请重新生成代码
dart run build_runner build --delete-conflicting-outputs

# 4. 静态分析与单元测试
flutter analyze
flutter test
```

---

## 2. 各平台编译工具链与本地出包指令

### 2.1 Android（手机与安卓平板）

- **环境要求**：JDK 21（Temurin）、Android SDK（API 34/35）与 Android Build Tools。
- **本地编译指令**：

```bash
cd app
# 分架构打包（推荐，大幅减小单个 APK 体积）
flutter build apk --release --split-per-abi
# 产物路径：app/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk 等

# 或生成 Google Play / 通用 AAB 包
flutter build appbundle --release
```

- **已配置权限与深链清单（`app/android/app/src/main/AndroidManifest.xml`）**：
  - `INTERNET` / `ACCESS_NETWORK_STATE` / `ACCESS_WIFI_STATE`：拉取源仓库、网络播放与本地回环代理。
  - `CHANGE_WIFI_MULTICAST_STATE`：局域网 SSDP 多播搜索支持 DLNA 投屏的电视或机顶盒。
  - `WAKE_LOCK`：全屏视频播放期间保持屏幕常亮。
  - `android:usesCleartextTraffic="true"`：兼容本地回环 `http://127.0.0.1` 媒体代理服务及第三方明文流地址。
  - `<data android:scheme="yuansp" />`：允许外部浏览器或源商店通过 `yuansp://` 深链直接唤醒 App 导入源。
- **常见构建与模拟器调试排障**：
  - **中文父路径下的静态分析**：若工程放置在含非 ASCII（中文）字符的路径下，`flutter analyze` 可能因 Dart LSP Server JSON-RPC 编码问题报错，可直接使用 `dart analyze` 完成全量静态检查。
  - **Gradle 网络代理（严禁写入仓库配置）**：受限网络环境构建 Android 包时，请通过临时环境变量注入代理，切勿修改 `app/android/gradle.properties` 提交个人代理地址：
    ```bash
    HTTP_PROXY=http://127.0.0.1:<代理端口> HTTPS_PROXY=http://127.0.0.1:<代理端口> \
    GRADLE_OPTS="-Dhttp.proxyHost=127.0.0.1 -Dhttp.proxyPort=<代理端口> -Dhttps.proxyHost=127.0.0.1 -Dhttps.proxyPort=<代理端口>" \
    flutter build apk --debug
    ```
  - **Android 模拟器播放画面黑屏（`EGL_BAD_ATTRIBUTE`）**：部分 Android Studio 虚拟设备（如 API 35 默认宿主机 GPU 透传）在创建 `media_kit` / libmpv OpenGL 上下文时可能触发 `EGL_emulation: eglCreateContext error 0x3004 (EGL_BAD_ATTRIBUTE)`，导致音频、进度与弹幕正常但视频画面黑屏。可在 AVD 设置中将 `OpenGL ES renderer` 切换为 `SwiftShader / Software`，或直接在真机上运行验收。

### 2.2 iOS 与 iPadOS（iPhone / iPad）

- **环境要求**：macOS 主机 + Xcode（15+）+ CocoaPods（`sudo gem install cocoapods` 或 Homebrew 安装）。
- **本地编译指令**：

```bash
cd app/ios && pod install && cd ..
# 调试真机运行
flutter run -d <ios-device-id>

# 编译未签名或归档 Release 包（Xcode Archive 导出 .ipa 供自签名或分发）
flutter build ios --release --no-codesign
```

- **已配置权限与深链清单（`app/ios/Runner/Info.plist`）**：
  - `CFBundleURLSchemes`：`["yuansp"]`，支持网页一键唤醒导入。
  - `NSAppTransportSecurity`：`NSAllowsArbitraryLoads = true` 与 `NSAllowsLocalNetworking = true`，保障本地回环代理与多协议视频流加载。
  - `NSLocalNetworkUsageDescription`：向用户解释使用局域网权限发现附近 DLNA 大屏设备的用途。
  - `UISupportedInterfaceOrientations~ipad`：支持 iPad 全四方向旋转及分屏多任务适配。

### 2.3 macOS 桌面端（Apple Silicon & Intel）

- **环境要求**：macOS 主机 + Xcode + CocoaPods。
- **本地编译指令**：

```bash
cd app
flutter build macos --release
# 产物路径：app/build/macos/Build/Products/Release/yuansp_app.app
```

- **已配置沙盒权限（`app/macos/Runner/DebugProfile.entitlements` 与 `Release.entitlements`）**：
  - `com.apple.security.app-sandbox = true`：开启 macOS 应用沙盒保障系统安全。
  - `com.apple.security.network.client = true`：允许发起 GitHub 与视频源出站请求。
  - `com.apple.security.network.server = true`：允许本地 `127.0.0.1` HTTP Range 媒体代理服务绑定端口并接收局域网 DLNA 响应。

### 2.4 Windows 桌面端（x64）

- **环境要求**：Windows 10/11 + Visual Studio 2022（勾选“使用 C++ 的桌面开发”工作负载及 Windows 10/11 SDK）。
- **本地编译指令**：

```powershell
cd app
flutter build windows --release
# 产物目录：app\build\windows\x64\runner\Release\（包含 exe 及 media_kit 依赖的 libmpv DLL）
```

> 分发 Windows 绿色版时，必须将 `Release/` 目录下的全部 `.dll` 与 `data/` 文件夹一并打包成压缩包，不可只复制单个 `.exe`。

---

## 3. 通过 GitHub Actions 构建和发布

在仓库的 **Actions → CI & Build** 中查看检查结果和构建产物。工作流配置见 [ci.yml](../.github/workflows/ci.yml)。

- 向 `main` 提交 PR 时，自动校验 Dart 核心包、源仓库索引、Web 前端和 Flutter 应用。
- 推送到 `main` 时执行相同检查。若本次推送修改了 `app/`、`packages/` 或工作流本身，检查通过后会自动生成 Windows x64 ZIP 和 iOS 未签名 IPA。
- 手动打包时，点击 **Run workflow**，选择分支、构建模式和目标平台。可勾选 Windows、iOS、Android、macOS，默认选中前两个。普通手动构建可取消 `run_ci` 跳过检查。完成后到本次运行的 **Artifacts** 下载，保留期为 14 天。

### 发布 GitHub Release

1. 在 **Run workflow** 中选择要发布的版本，勾选 `publish_release`，填写 `tag_name`（例如 `v3.1.0`）。新标签会指向此次构建的提交。已有标签必须指向同一提交。仅推送标签不会触发发布。
2. 发版会自动执行全部检查，并使用 `release` 模式构建四个平台，覆盖手动选择的平台、模式和跳过检查选项。
3. 四端都成功后，GitHub Release 会附带自动生成的变更说明、按 ABI 拆分的 Android APK、`yuansp-macos.zip`、`yuansp-windows-x64.zip`、`yuansp-ios-unsigned.ipa` 和 `SHA256SUMS.txt`。iOS 包需自行签名后安装。
