# Flutter 客户端开发

[项目首页](../README.md) · [文档目录](../docs/README.md) · [系统架构](../docs/ARCHITECTURE.md) · [平台工具链与打包](../docs/MULTIPLATFORM_BUILD.md)

## 本地运行

在仓库根目录打开终端。使用 Flutter 稳定版，随附 Dart 版本需符合 [pubspec.yaml](pubspec.yaml) 的 `^3.14.0` 约束。客户端通过相对路径引用三个本地包，克隆时请保留同级的 [packages](../packages/) 目录。

```sh
cd app
flutter --version
flutter doctor -v
flutter pub get
flutter devices
flutter run
```

有多台设备时用 `flutter run -d 设备ID` 指定目标，例如 `flutter run -d windows`。后续命令均在 `app/` 下执行。

## 代码入口

| 修改目标 | 入口 |
| --- | --- |
| 初始化、路由、依赖组装 | [main.dart](lib/main.dart)、[router.dart](lib/app/router.dart)、[app_providers.dart](lib/core/providers/app_providers.dart) |
| 本地首页、文件和目录 | [local](lib/features/local/)、[device_storage_service.dart](lib/core/storage/device_storage_service.dart) |
| 视频源、搜索与历史 | [sources](lib/features/sources/)、[search](lib/features/search/)、[library](lib/features/library/) |
| 播放器手势与键盘 | [ysp_player_surface.dart](lib/features/player/widgets/ysp_player_surface.dart) |
| 线路、选集和收藏 | [video_detail_player_page.dart](lib/features/player/presentation/video_detail_player_page.dart) |
| 局域网控制台 | [请求处理](lib/core/lan/lan_web_console_handler.dart)、[页面与脚本](lib/core/lan/lan_web_console_html.dart) |
| 应用设置与数据 | [设置页](lib/features/mine/presentation/mine_page.dart)、[偏好设置](lib/core/settings/app_settings.dart)、[数据库](lib/core/database/app_database.dart) |

## 检查与测试

```sh
flutter analyze
flutter test
```

修改播放器后可单独运行 `flutter test test/player_desktop_interaction_test.dart`。修改收藏、历史或续播后执行 `flutter test test/favorite_and_resume_test.dart`。备份的测试见 [backup_restore_test.dart](test/backup_restore_test.dart)。

修改 Drift 表或查询定义后，用以下命令重新生成 [app_database.g.dart](lib/core/database/app_database.g.dart)，并检查迁移逻辑和生成文件的差异。常规启动无需重新生成。

```sh
dart run build_runner build
```

还修改了 Dart 包、源清单或 Web 前端时，参照[全仓检查](../docs/MULTIPLATFORM_BUILD.md#全仓检查)执行对应命令。
