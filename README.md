# Reelo

面向手机、平板与电视的短剧应用，当前版本为 0.1.0 工程起点。

已实现首页、发现、片库、我的四个页面，深色果红主题，以及手机和平板的悬浮导航与环境光效果。电视模式使用独立顶部导航，可通过方向键移动焦点、确认键进入页面。

内容源、真实播放、收藏持久化、账号和鸿蒙系统插件尚未接入。当前页面使用空状态。

## 技术基线

| 部分 | 选择 |
| --- | --- |
| UI 与业务 | Flutter 3.35.7 / Dart 3.9.2 |
| 状态管理 | flutter_riverpod 3.0.3 |
| 路由 | go_router 16.3.0 |
| 鸿蒙宿主 | OpenHarmony SIG Flutter 分支、Stage FlutterAbility |
| 鸿蒙模板 SDK | compatible 5.0.5(17)，target 26.0.0 |

Flutter 分支固定在 `eb3be16003d73e42d2e45657278473c00fb91355`，上游为 https://gitcode.com/openharmony-sig/flutter_flutter.git。配置详见 `toolchain.json`。依赖锁定在 `pubspec.lock`。

## 本地运行

按照 `toolchain.json` 中的版本与提交检出 Flutter 鸿蒙分支，安装 Dart 3.9.2，并把 SDK 加入 PATH。在项目首次完成 `flutter pub get` 后，进入项目目录运行。

```sh
flutter pub get
flutter run -d chrome
```

电视模式通过构建参数显式启用，屏幕宽度不会自动切换输入模式。

```sh
flutter run -d chrome --dart-define=REELO_DEVICE=tv
```

鸿蒙开发需配置 DevEco Studio、匹配的 SDK 与设备签名，再通过分支 Flutter 工具构建和运行。鸿蒙宿主声明 phone、tablet、2in1 和 tv 设备类型，页面与输入交互尚未在对应鸿蒙设备上实测。当前目录同时保留 Android、iOS、Web 和 Windows 宿主，设备上的适配与发布构建需各自验证。

## 验证

```sh
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
flutter build web
```

基础测试覆盖窄屏触控导航、片库切换与电视方向键导航。原生播放和鸿蒙 HAP 构建尚未验证。

## 目录

- `lib/core` 管理路由、设备模式与主题
- `lib/shared` 提供触控和电视公共页面外壳
- `lib/features` 提供初始业务页面
- `test` 保存导航与布局回归测试
- `ohos` 保存鸿蒙 Stage 宿主

后续按已确定的方向接入内容服务、鸿蒙 AVPlayer Texture 播放与 Asset Store Kit 凭据存储。UI 参考已有 V4 设计，工程代码独立编写。
