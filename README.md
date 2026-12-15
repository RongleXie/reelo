# Reelo

Reelo 是面向鸿蒙手机、平板和电视的短剧客户端。正式入口使用红果公开目录，支持首页选剧、按题材浏览、分页搜索、公开集播放、收藏、续播和同步码合并。手机和平板使用悬浮导航和封面环境光，电视使用遥控焦点与顶部导航。

搜索首次检查两页，继续搜索每次检查三页，并纳入已浏览分类。界面显示实际覆盖范围。剧集总数与当前可播放的公开集数分别展示。历史演示 ID 仍可访问，三部九集演示内容共用一段 45 秒合成视频。素材记录见 [媒体清单](assets/demo/MEDIA-LICENSE.json)。

## 技术基线

| 部分 | 选择 |
| --- | --- |
| UI 与业务 | Flutter 3.35.7 / Dart 3.9.2 |
| 状态管理 | flutter_riverpod 3.0.3 |
| 路由 | go_router 16.3.0 |
| 鸿蒙宿主 | OpenHarmony SIG Flutter 分支、Stage FlutterAbility |
| 鸿蒙媒体 | ArkTS AVPlayer、Flutter Texture、平台通道 |
| 鸿蒙本地状态 | Preferences Kit |
| 鸿蒙模板 SDK | compatible 5.0.5(17)，target 26.0.0 |

Flutter 分支固定在 `eb3be16003d73e42d2e45657278473c00fb91355`，上游为 https://gitcode.com/openharmony-sig/flutter_flutter.git。Flutter 与 Dart 版本及依赖锁定信息见 `toolchain.json` 和 `pubspec.lock`。

## GitHub Actions 云构建

Reelo 的 Web、鸿蒙 HAP 和 App Pack 统一由 GitHub 托管的 Windows 运行器生成。推送至 main（纯文档和 Trellis 更新除外）、向 main 提交 PR，或在 Actions → Reelo build → Run workflow 手动启动。工作流见 [build.yml](.github/workflows/build.yml)。

从项目目录可以使用 GitHub CLI 触发、跟踪并下载指定运行的产物。将 RUN_ID 替换为对应运行编号。

```sh
gh workflow run build.yml --ref main
gh run list --workflow build.yml
gh run watch RUN_ID --exit-status
gh run download RUN_ID -n reelo-ohos-unsigned -D build/ohos
gh run download RUN_ID -n reelo-web -D build/web
```

云端按 toolchain.json 锁定 Flutter 提交，使用 HarmonyOS CLI 26.0.1.450。工作流检查依赖锁、Dart 格式、静态分析、Flutter 测试、打包脚本和媒体摘要。产物保留 7 天。鸿蒙压缩包包含 ARM64 release 模式的 HAP、App Pack 和 SHA256SUMS。下载后核对摘要及对应提交。默认产物为未签名包，设备安装需要有效的开发签名，内部测试分发还需完成 AppGallery Connect 重签和邀请。

## 手动开发签名

在 Actions → Reelo build → Run workflow 选择 main 并勾选 `development_signing`。手动签名需要仓库 Actions Secret `REELO_DEVELOPMENT_SIGNING`。日常推送和 PR 走未签名流程。签名运行会独立校验 HAP 的开发 Profile 与包名，两种构建都会比对 HAP 和 App Pack 内层模块的 `libapp.so`、`ets/modules.abc` 和 `libflutter.so` 摘要。

该 Secret 存放 UTF-8 JSON 的 Base64 编码。使用可迁移的 DevEco `sign-config.json5` 配置，要求单个 `default` 产品、`HarmonyOS` 类型。在内存中将 `material.certpath`、`profile` 和 `storeFile` 的路径分别替换为证书、Profile 和密钥库文件的 Base64 内容，再编码整个 JSON。仅通过 GitHub Actions Secrets 提供，禁止提交到 Git、日志或制品。运行器会在打包前恢复文件，完成或失败后清理。

DevEco 自动签名还需把该密钥库随附的 `material` 文件放入同一份 Secret。JSON 顶层 `devEcoMaterial` 以文件相对于 `material/` 的路径为键，文件内容的 Base64 为值。路径使用正斜杠，仅接受 `ac`、`ce`、`fd/0`、`fd/1` 和 `fd/2` 下的文件。

```sh
gh workflow run build.yml --ref main -f development_signing=true
gh run list --workflow build.yml
gh run watch RUN_ID --exit-status
gh run download RUN_ID -n reelo-ohos-signed -D build/actions/RUN_ID/reelo-ohos-signed
```

在与运行对应的提交上复核。将下列 PowerShell 命令中的 `RUN_ID` 和 DevEco Studio 路径替换为实际值。先对照 Actions 摘要和 `SHA256SUMS` 核对文件，再检查开发签名、Profile 和 App Pack 内的模块。

```powershell
$studio = 'C:/Program Files/Huawei/DevEco Studio'
$packages = 'build/actions/RUN_ID/reelo-ohos-signed'
$hap = "$packages/hap/entry-default-signed.hap"
$app = "$packages/app/reelo-default-signed.app"
Get-Content "$packages/SHA256SUMS"
Get-FileHash $hap, $app -Algorithm SHA256
python -B tool/reelo_hap.py --studio $studio --verify $hap
python -B tool/reelo_hap.py --studio $studio --verify-app-pack $app --compare-hap $hap
```

验签脚本逐字节比对工程与包内资源。`assets/.gitattributes` 按 Windows 运行器的 CRLF 固定文本资源换行。复核早期提交时，可用 `git -c core.autocrlf=true worktree add --detach ../reelo-verify COMMIT_SHA` 在独立目录检出对应源码，并向其中的验签脚本传入制品绝对路径。

## 内测上传准备

复核 Actions 运行编号、提交和文件摘要后，使用上面的 `$studio` 与 `$packages` 将该次运行的 App Pack 放入 DevEco 上传目录。

```powershell
python -B tool/reelo_hap.py --studio $studio --stage-testing-only $packages
```

命令校验双包 SHA256SUMS、HAP 的 debug Profile、模块、素材与三份代码摘要。它将不同的旧包备份到 `build/ohos/previous/<旧包摘要>/`，再原子替换 `ohos/build/outputs/default/reelo-default-signed.app`。相同文件重复执行会跳过写入。成功后核对输出的 `sha256` 和 `devEcoUploadFile`，在 DevEco 的 Upload Product 中选择对应文件和 Testing Only。AppGallery Connect 云端重签、邀请、安装与升级另行验收。

## Web 预览

下载并解压 reelo-web 到 build/web，执行 `python tool/serve_web.py --port 8767`，打开 `http://127.0.0.1:8767/`。

Web 预览通过本机代理加载真实目录和封面，刷新后内存片库会重置。浏览器缺少鸿蒙 AVPlayer 插件，远程播放页会显示失败与重试。仅本地演示视频支持标明模拟状态的预览。电视布局可在构建时追加 `--dart-define=REELO_DEVICE=tv`。

## 片库同步

打开“手动同步片库”，复制本机同步码。在另一台设备点击“粘贴”或手动输入，核对新增收藏和更新进度数量后选择“合并片库”。将合并后的同步码传回原设备即可完成双向同步。同步码包含收藏和观看进度，搜索记录与偏好各自保存在本机。

## 鸿蒙交付

打包脚本在 GitHub Actions 的临时工程中执行 assembleHap 与 assembleApp，核对包名、版本、入口、设备声明、ARM64 库、字体、媒体和美术素材。App Pack 还会检查唯一模块和 pack.info。开发签名材料由账号持有人管理，禁止提交到 Git。已签名包可使用 tool/reelo_hap.py 的 --verify 或 --verify-app-pack 独立复核。

## 验收进度

2026-12-13 的记录核验了真实推荐、跨页搜索、分类、详情、两集媒体响应、Web 三档六页布局、断网重试及两个浏览器间的片库合并。2026-12-14，SUP-AL90 覆盖安装 955bc943 开发包，已见第 2 集画面、暂停拖动到 01:01 和重启后的续看进度。

2026-12-15，提交 `4137809` 的 [自动构建](https://github.com/RongleXie/reelo/actions/runs/49503334645) 和 [手动开发签名](https://github.com/RongleXie/reelo/actions/runs/49503651947) 通过。下载后独立验证了 HAP 的 debug Profile、两份制品的 SHA-256 以及 App Pack 内外模块的 ARM64 应用代码。两集音画、准确续播位置、远程切集、后台恢复、平板、电视和多设备同步待实机验收。内部测试分发仍需完成 AppGallery Connect 上传、云端重签、测试邀请、受邀设备安装与同渠道升级。

## 主要目录

- `lib/core` 管理 Provider、路由、设备模式和主题
- `lib/data` 提供红果目录、历史演示兼容、片库存储及同步码
- `lib/domain` 定义短剧、剧集、媒体和观看记录模型
- `lib/features` 提供精选、发现、详情、播放、片库和我的页面
- `lib/playback` 定义播放器接口、鸿蒙后端和测试预览后端
- `lib/shared` 提供响应式应用壳与悬浮导航
- `ohos/entry/src/main/ets/plugins` 实现鸿蒙 AVPlayer、Texture 与 Preferences 插件
- `test` 保存领域、插件契约、存储和页面回归测试
- `tool/verify_demo_media.py` 校验媒体权利记录、路径和摘要
