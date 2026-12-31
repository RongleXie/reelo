# Reelo

Reelo 是面向鸿蒙手机、平板和电视的短剧客户端。正式入口默认使用红果目录适配器，源标识为 `hongguo`，兼容 GuoApp 风格的红果剧集 ID 和 Reelo 现有记录 ID，并支持首页选剧、按题材浏览、分页搜索、公开集播放、收藏、续播和同步码合并。红果请求、解析和媒体校验由 Reelo 自有实现负责。手机和平板使用悬浮导航和封面环境光，电视使用遥控焦点与顶部导航。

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

## GitHub Actions 云构建与签名分工

公开仓库只负责测试、静态分析、未签名 HAP 构建和来源清单生成。私有签名仓库 `RongleXie/reelo-signing` 已创建，签名 Secret 已配置，私有 workflow 已注册并将签名实现保留在私有仓库。签名运行当前受 GitHub 账户计费状态阻塞，签名材料不进入公开仓库。全部构建都在 GitHub Actions 云端运行，本机只下载制品并执行独立验签。

推送至 main（纯文档和 Trellis 更新除外）、向 main 提交 PR 时运行未签名构建。手动触发同一工作流时额外生成 Web 预览。公开构建产物包含未签名 HAP、来源清单和 SHA256SUMS，来源清单记录运行编号、提交、工具链版本、未签名 HAP 摘要以及包内三项代码摘要。

```sh
gh workflow run build.yml --ref main
gh run list --workflow build.yml
gh run watch RUN_ID --exit-status
gh run download RUN_ID -n reelo-ohos-unsigned -D build/ohos
gh run download RUN_ID -n reelo-web -D build/web
```

### 播放诊断

常规构建默认关闭诊断。定位切集或首帧问题时，在 Reelo build 的 Run workflow 中勾选 `playback_trace`，或执行以下命令。开关仅作用于 HAP。手动诊断运行会额外执行开启诊断的播放器回归。

```sh
gh workflow run build.yml --ref main -f playback_trace=true
gh run download RUN_ID -n reelo-ohos-unsigned -D build/actions/RUN_ID/reelo-ohos-unsigned
python -B tool/reelo_hap.py --verify-report build/actions/RUN_ID/reelo-ohos-unsigned/hap/entry-default-unsigned.hap
```

两个模式沿用签名流程所需的制品名和 HAP 文件名。按运行编号分目录保存，核对来源清单里的 `artifact.traceEnabled`、验包报告里的 `traceEnabled` 和 SHA-256。诊断包为 `true`，常规内测包为 `false`。对照测试要选择相同提交。

筛选设备日志中的 `ReeloPlayer`，按 `traceId` 和 `attempt` 关联一次尝试。手势松手或点选开始计时，沿 `releasingTraceId` 和 `releasingAttempt` 查看阻塞当前尝试的旧会话。Flutter 和原生各自使用单调时钟，在同一端内计算阶段耗时。撤封面后的首个 Flutter 帧可用于定位延迟，实际画面以设备录屏为准。

## 私有仓库开发签名

签名仓库的工作流模板见 [.github/workflow-templates/reelo-signing.example.yml](.github/workflow-templates/reelo-signing.example.yml)。私有仓库已注册 `.github/workflows/sign-reelo.yml`，触发方式使用 `repository_dispatch`，载荷包含公开运行编号、提交和未签名 HAP 摘要。公开仓库不会生成签名 HAP。最近一次签名运行因 GitHub 账户付款或 spending limit 状态而未获得 Runner，相关详情见本地迭代计划。

签名流程依次下载公开制品，校验摘要和来源清单，恢复开发签名材料，调用私有签名仓库固定的 `sign_hap_private.py` 和 `hap-sign-tool.jar` 本地签名模式生成开发签名 HAP，再独立验签并上传签名制品。签名步骤不执行公开仓库检出的脚本。签名材料继续使用现有 `REELO_DEVELOPMENT_SIGNING` Secret 载荷结构，包含开发证书、Profile、密钥库和 DevEco 物料文件。材料只保存在私有签名仓库的 Secret 中，禁止提交到 Git、日志或制品。

```sh
gh api repos/RongleXie/reelo-signing/dispatches -f event_type=sign-reelo -F 'client_payload[run_id]=RUN_ID' -F client_payload[commit]=COMMIT_SHA -F client_payload[sha256]=UNSIGNED_SHA256
gh run list --repo RongleXie/reelo-signing
gh run download SIGN_RUN_ID --repo RongleXie/reelo-signing -n reelo-ohos-signed -D build/actions/RUN_ID/reelo-ohos-signed
```

在与运行对应的提交上复核。将下列 PowerShell 命令中的 `RUN_ID` 和 DevEco Studio 路径替换为实际值。先对照 Actions 摘要和 `SHA256SUMS` 核对文件，再检查开发签名和 Profile。

```powershell
$studio = 'C:/Program Files/Huawei/DevEco Studio'
$packages = 'build/actions/RUN_ID/reelo-ohos-signed'
$hap = "$packages/entry-default-signed.hap"
Get-Content "$packages/SHA256SUMS"
Get-FileHash $hap -Algorithm SHA256
python -B tool/reelo_hap.py --studio $studio --verify $hap
```

验签脚本逐字节比对工程与包内资源。`assets/.gitattributes` 按 Windows 运行器的 CRLF 固定文本资源换行。复核早期提交时，可用 `git -c core.autocrlf=true worktree add --detach ../reelo-verify COMMIT_SHA` 在独立目录检出对应源码，并向其中的验签脚本传入制品绝对路径。

## Web 预览

下载并解压 reelo-web 到 build/web，执行 `python tool/serve_web.py --port 8767`，打开 `http://127.0.0.1:8767/`。

Web 预览通过本机代理加载真实目录和封面，片库以现有 schema v1 JSON 保存到浏览器 localStorage 的 `reelo.library_state_v1` 键，刷新后恢复。浏览器拒读、拒写或容量不足时沿现有读取重试与写入回滚提示处理。浏览器缺少鸿蒙 AVPlayer 插件，远程播放页会显示失败与重试。仅本地演示视频支持标明模拟状态的预览。电视布局可在构建时追加 `--dart-define=REELO_DEVICE=tv`。

## 片库同步与备份

打开“手动同步片库”，复制本机同步码。在另一台设备点击“粘贴”或手动输入，核对新增收藏和更新进度数量后选择“合并片库”。将合并后的同步码传回原设备即可完成双向同步。旧同步码只包含收藏、追剧和观看进度，搜索记录与偏好各自保存在本机。

“完整备份与恢复”会把收藏、追剧、观看进度、搜索历史、播放偏好和外观偏好编码成版本化备份。恢复前可以先解析预览，恢复操作会覆盖本机片库。备份不包含媒体 URL、请求头和本地文件路径。备份码未加密，请只保存到可信位置。

## 鸿蒙交付

公开构建在 GitHub Actions 的临时工程中执行 assembleHap，核对包名、版本、入口、设备声明、ARM64 库、字体、媒体和美术素材。私有签名流程对已构建的未签名 HAP 执行本地签名，并复核签名前后代码摘要一致。开发签名材料由账号持有人管理，禁止提交到 Git。已签名包可使用 tool/reelo_hap.py 的 --verify 独立复核。

## 验收进度

2026-12-13 的记录核验了真实推荐、跨页搜索、分类、详情、两集媒体响应、Web 三档六页布局、断网重试及两个浏览器间的片库合并。2026-12-14，SUP-AL90 覆盖安装 955bc943 开发包，已见第 2 集画面、暂停拖动到 01:01 和重启后的续看进度。

2026-12-31，应用提交 `08f25158e94a78114a8783894c1cc58c13b7f5ab` 的[常规云端构建](https://github.com/RongleXie/reelo/actions/runs/52811344008)和[诊断云端构建](https://github.com/RongleXie/reelo/actions/runs/52811444646)均成功，通过 289 项 Flutter 测试、27 项打包脚本测试、Flutter analyze、43 个 Dart 文件格式检查及未签名 ARM64 HAP 构建。两次均通过 9 条媒体和 9 条美术素材摘要校验。诊断构建额外通过 77 项开启诊断的播放器测试。版本为 `0.1.1+2`，常规 HAP SHA-256 为 `45b6d9f12c8163c52072c9df6e30bdacf0d8016c3252c057a06a1515b6c259e9`，诊断 HAP 为 `efb98b3a6a574ac16ad792002ad7216133221dee04f57c9d8a3c0ef80412578f`。来源、工具链、SHA256SUMS、包内资源和三项代码摘要已核对，两份签名输入 dry run 通过。

同一作品的标题、题材和总集数变化时，16 组云端测试中海报、播放按钮、收藏及滚动位置的最大变化均为 0 逻辑像素。短标题和无题材的详情会多留文字空间。Web 运行 52811444646 留存 56 对静态画面和 32 个场景的 355 帧，168 条断言通过。快速返回时部分中间帧仅显示海报、返回键和背景，连续切回首页时出现短暂加载态，320×700 首屏的续看卡与底栏有交叠。

`12835d4` 修复从详情返回后底栏消失的问题。`08f2515` 修复读取片库失败时误报保存失败的问题。6 组返回操作均能通过底栏进入发现页，24 个检查帧均无误报。追剧和收藏写入失败时能回滚，重试后保存成功。手输备份、刷新恢复、存储回滚及键盘操作已复验，旧版备份流程的 13 次页面异常在本次复验中降为 0。

第一轮（`cda030b`，52402573731）视觉与动效修改覆盖中央主推与相邻海报、环境色、不透明页面背景、多层详情海报身份、底栏恢复、标题随海报位置渐入，以及延迟详情的稳定布局。云构建 Web 在 320×700、390×844、480×900、1024×768 完成 240 帧复核，覆盖进入中立即返回、16 ms 步进、四栏连点、浅深主题、缺图、减少动画及运行中切换、选集和设置面板。采样未见旧页面透出、双主体和文字遮挡，页面及控制台错误为 0。预览采用固定目录和详情样本，播放器使用模拟后端。

第二轮（`b5da6a4`，52711124143）统一了六页的标题、元信息、辅助动作与表面层级，减轻手机主推边界和底栏阴影，详情主播放、收藏与追剧按可用宽度组合。主推按候选标题与进度测量稳定高度，详情等待态复用本地记录并在分集解析后确认具体集号。未知总数的详情采用来源与公开数双行元信息，避免响应到达后动作区下移。四档尺寸、浅深主题的六页及历史页形成 56 张新画面，与第一轮同条件配对核对 112 项截图摘要。该轮 Web 另复核 32 个操作场景，留存 355 帧，通过 168 条页面、作品身份和面板断言，覆盖快速返回、16 ms 步进、多层详情、四栏连点、减少动画、缺图、延迟详情及浅深弹窗。新增首页题材和详情推荐的局部失败与重试，回归检查恢复后的页面状态。两种主题的推荐恢复样本各预设一次 HTTP 503，恢复路径通过，其余页面、控制台和意外请求错误为 0。320 宽两倍字号与迟到详情布局由云端 Flutter widget 测试验证。浏览器字号探针未取得可确认的系统两倍缩放画面。后续提交 `95fbaa0`（52752450323）另留存 56 张静态画面和 355 帧，手输备份时曾出现 13 次页面异常。

近期迭代完成播放器沉浸层、短时品牌渐入、共享动效时长、片库与个人页质感、发现页结果过渡，以及详情主动作和选集状态层级优化。电视端和减少动画模式保持同步渲染。正式 Provider 默认使用独立红果目录适配器，源标识为 `hongguo`，兼容 GuoApp 风格的红果剧集 ID 和 Reelo 现有 ID，默认源回归测试通过。近期迭代新增追剧持久化、公开集数更新检查、竖屏上下滑切集、媒体线路契约、完整片库备份恢复、备份导出身份和搜索历史校验，并增加无 DevEco 环境下 HAP 报告模式、备份恢复剪贴板、覆盖、回滚、迟到响应隔离、未加密提示、首页公开集数和观看进度反馈、缺图海报标题占位、详情缺图一致性、追剧卡进度条、首页主推元信息标签、详情题材标签、片库历史卡信息层级、海报卡片进度反馈和主推内容去重。红果请求、解析和媒体校验由 Reelo 自有实现负责。当前红果公开响应未提供备用地址，因此仍只使用主线路。当前公开交付为未签名 HAP。私有签名 workflow 已注册，开发签名按用户安排等待 2027 年 1 月 1 日起核实额度。当前候选的真实内容视觉、触控流畅度、两集音画、100 次切集、后台恢复、弱网、重启续播、平板、电视及双机片库仍待对应环境验收。签名安装、同签名更高 versionCode 覆盖升级和数据保留继续待验收。Testing Only 上传已取消。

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
