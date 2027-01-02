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

公开仓库负责测试、静态分析、未签名 HAP 构建和来源清单生成。私有签名仓库 `RongleXie/reelo-signing` 已配置 Secret 和 workflow，签名实现保留在私有仓库。签名状态按目标运行结果登记，签名材料保存在私有仓库 Secret。全部构建都在 GitHub Actions 云端运行，本机下载制品并执行独立验签。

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

签名仓库的工作流模板见 [.github/workflow-templates/reelo-signing.example.yml](.github/workflow-templates/reelo-signing.example.yml)。私有仓库已注册 `.github/workflows/sign-reelo.yml`，触发方式使用 `repository_dispatch`，载荷包含公开运行编号、提交和未签名 HAP 摘要。2026 年 12 月的 Runner 额度失败保留为历史记录。本轮已完成候选复审、签名和独立验签，实际结果见本地交付记录 `.tmp/jan02-visual-continuity/signed-delivery.json`。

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

Web 预览通过本机代理加载真实目录和封面，片库以现有 schema v1 JSON 保存到 localStorage 的 `reelo.library_state_v1` 键，刷新后恢复。新版标签通过同源 IndexedDB 事务协调同步 compare-and-set，写入前核对已读取快照。发生冲突后冻结本标签修改，显式重新读取成功后再恢复操作。旧版已开标签未参与该协议，仍可能无锁覆盖。浏览器拒读、拒写或容量不足时沿读取重试与写入回滚提示处理。浏览器缺少鸿蒙 AVPlayer 插件，远程播放页显示失败与重试，本地演示视频支持标明模拟状态的预览。电视布局可在构建时追加 `--dart-define=REELO_DEVICE=tv`。

## 片库同步与备份

打开“手动同步片库”，复制本机同步码。在另一台设备点击“粘贴”或手动输入，核对新增收藏和更新进度数量后选择“合并片库”。将合并后的同步码传回原设备即可完成双向同步。旧同步码只包含收藏、追剧和观看进度，搜索记录与偏好各自保存在本机。

“完整备份与恢复”会把收藏、追剧、观看进度、搜索历史、播放偏好和外观偏好编码成版本化备份。恢复前可以先解析预览，恢复操作会覆盖本机片库。备份不包含媒体 URL、请求头和本地文件路径。备份码未加密，请只保存到可信位置。

## 鸿蒙交付

公开构建在 GitHub Actions 的临时工程中执行 assembleHap，核对包名、版本、入口、设备声明、ARM64 库、字体、媒体和美术素材。私有签名流程对已构建的未签名 HAP 执行本地签名，并复核签名前后代码摘要一致。开发签名材料由账号持有人管理，禁止提交到 Git。已签名包可使用 tool/reelo_hap.py 的 --verify 独立复核。

## 验收进度

下述 `build/actions/`、`.tmp/`、`.trellis/` 及功能清单链接指向维护者本地交付记录，位于 Git 忽略目录或文件中。

### 当前验证快照 · 2027-01-02 · abae43d

应用 `abae43d7bf3a447200ea51fbcdcdf864836b09e4`，版本 `0.1.1+3`。常规 `53233485342` 与诊断/Web `53233543519` 均成功，各通过 366 项 Flutter、27 项打包、46 文件格式、静态分析和 9 项媒体及 9 项美术摘要检查，诊断另通过 81 项播放器回归。两轮各 16 组元信息几何最大位移为 0，HAP/Web 来源、归档及代码摘要已核对。

本轮完成暖返回续看卡首帧闪灰、详情主按钮显现过慢及中断返回末段内容空白三项修复。返回与进场专项为 4 场景、156 帧、108 条断言，全部通过。原 13 阶段浏览器矩阵及 6 场景实钟底栏均通过，后者为 30 帧、66 条断言。

反向末段保留起始透明度 20% 为本轮自主视觉取舍。Web 使用固定公开 fixture、模拟播放器、DPR 1 和 1× 字号。主会话目视 13 份图像，其中 2 份旧候选图、8 张新候选原尺寸图和 3 张配对缩图板。981 份浏览器证据已冻结，包含 871 份 PNG 图像及配对、时间线图。

源码及完整证据独立复审均为 APPROVE、0 findings，累计复核 9 份源码、4 份辅助脚本及 56 份证据文件。标准签名 `53235430976` 与诊断签名 `53235489206` 均成功，成对 HAP 已通过 SDK 独立验签并发布到 `build/ohos/hap/`。 [完整复审回执](.tmp/jan02-visual-continuity-check-r4-evidence.json)

功能台账保持 63 项已验证、1 项已实现、13 项待验收、1 项部分完成。后续依次处理短标题详情共同容量留白、浏览器实际 2× 字号与设备验收。真机视觉、触控、帧节奏、原生纹理及音画、40 轮往返、100 次切集、覆盖升级和平板、电视、二合一、双设备验收仍待对应环境，长期目标保持 blocked。

[连续性回归](build/actions/53233543519/jan02-continuity/summary.json) · [浏览器执行](build/actions/53233543519/next-batch-web/execution-20270102T022240Z.json) · [目视范围](build/actions/53233543519/visual-review.md) · [证据冻结](build/actions/53233543519/jan02-evidence-freeze.json) · [签名交付](.tmp/jan02-visual-continuity/signed-delivery.json)

### 历史验证快照 · 2027-01-01 · 16a13c0

应用 `16a13c0d3a4ac544fb396a1433857788a2c5cd76`，版本 `0.1.1+3`。常规 `53158977087` 与诊断/Web `53159116918` 均成功，各通过 355 项 Flutter、27 项打包、46 文件格式、静态分析和 9+9 素材摘要检查，诊断额外通过 81 项播放器回归。HAP/Web 来源、归档、工具链和代码摘要已核对，每轮 16 组几何最大偏移为 0，两份签名输入预检通过。

手动同步入口在实际启动或加入恢复读取后发布公共结果，覆盖失败、切页后完成和加入 pending 重试。无新读取的打开、取消保留公共结果身份与原提示关闭状态。新增 14 项回归覆盖正常和已关闭损坏提示两种起点，检查新损坏结果、迟到成功与失败、重试加入窗口、零自动写入及明确重新提交。

新 Web 原 13 阶段与十项附加回归全部退出 0。启动入口恢复专项通过 4 个标签记录、22 张截图和 120 条断言，覆盖两种起点、真实偏好冲突、入口拒读、底栏切页、公共重试、零自动写入和明确重提后的完整导出与刷新回读。共 886 张候选截图的摘要已冻结，目视范围按对应记录登记。

独立复审与开发签名、独立验签结果分别按 `.tmp/next-batch-review-16a13c0/receipt.json` 和 `.tmp/jan01-signing-delivery.json` 的实际回执关联。

功能状态继续为 63 项已验证、1 项已实现、13 项待验收、1 项部分完成，长期目标保持 blocked。暖返回 16 ms 的续看占位、反向 144 ms 的内容空档、短标题详情的共同容量留白及浅色窄屏 176 ms 主动作接近透明的过渡继续保留。浏览器实际两倍字号待确认。G06、真机视觉、系统字号、触控、原生纹理与音画、40 轮往返、100 次切集、覆盖升级及平板、电视、二合一和双设备验收等待对应设备证据。

[启动入口恢复回归](build/actions/53159116918/next-batch-web/jan01-launcher-hydration/summary.json) · [目视范围](build/actions/53159116918/visual-review.md) · [基础冻结](build/actions/53159116918/visual-evidence-freeze.json) · [七专项冻结](build/actions/53159116918/jan01-evidence-freeze.json)

858bfff 的独立代码和架构复审均要求修改，去重后 MEDIUM 1。手动同步入口在冲突后拒读会遗漏公共恢复入口，旧版 Web 已在正常与已关闭损坏提示两个起点实际复现。原复审及 188 份可变输入保存在 `.tmp/jan01-prior-candidate-858bfff/`，负例证据保存在 `.tmp/jan01-launcher-baseline-53144935354/`。

### 历史验证快照 · 2027-01-01 · 858bfff

应用 `858bfff942d061cb3162bff3aeb058ab0a8a6aa7`，版本 `0.1.1+3`。常规 `53144932726` 与诊断/Web `53144935354` 均成功，各通过 341 项 Flutter、27 项打包、46 文件格式、静态分析和 9+9 素材摘要检查，诊断额外通过 81 项播放器回归。HAP/Web 来源、归档、工具链和代码摘要已核对，每轮 16 组几何最大偏移为 0，两份签名输入预检通过。

本轮将普通片库提示的关闭状态绑定到当次读取结果。普通重建和同周期切页保留关闭，新读取完成后重新提供对应提示与重试，迟到的关闭回调只影响原提示。新增八项应用回归覆盖两种弹窗的三个关闭时序及相同值、复用异常对象的新结果。

新 Web 原 13 阶段与九项附加回归全部退出 0。提示关闭生命周期专项通过 4 个标签记录、24 张截图和 144 条断言，覆盖初始损坏提示关闭、弹窗重建、底栏切页、新读取失败、公共重试、零自动写入和明确重提后的刷新回读。共 864 张候选截图的摘要已冻结。

本节记录本批云端和浏览器验证快照。独立复审与开发签名、独立验签分别按 `.tmp/next-batch-review-858bfff/receipt.json` 和 `.tmp/jan01-signing-delivery.json` 的实际回执关联。

功能状态继续为 63 项已验证、1 项已实现、13 项待验收、1 项部分完成，长期目标保持 blocked。暖返回 16 ms 的续看占位、反向 144 ms 的内容空档及短标题详情的共同容量留白继续保留。浏览器实际两倍字号待确认。G06、真机视觉、系统字号、触控、原生纹理与音画、40 轮往返、100 次切集、覆盖升级及平板、电视、二合一和双设备验收等待对应设备证据。

[提示生命周期回归](build/actions/53144935354/next-batch-web/jan01-notice-dismissal/summary.json) · [目视范围](build/actions/53144935354/visual-review.md) · [基础冻结](build/actions/53144935354/visual-evidence-freeze.json) · [六专项冻结](build/actions/53144935354/jan01-evidence-freeze.json)

601325e 的独立代码和架构复审均要求修改，去重后 MEDIUM 1。已关闭的旧损坏提示会屏蔽新读取失败和重试，旧版 Web 的备份与同步两条路径已复现。原复审和输入归档保留在 `.tmp/jan01-prior-candidate-601325e/`。

### 历史验证快照 · 2027-01-01 · 601325e

应用提交为 `601325e8cd083a7909b90ca58ce1d7f93b236ce5`，版本 `0.1.1+3`。常规 `53133670318` 与诊断/Web `53133719711` 均成功，各通过 333 项 Flutter 回归、27 项打包测试、静态分析与格式检查，诊断另通过 81 项播放器回归。两份 HAP 与 Web 的来源、摘要和诊断标记已核对，原 13 阶段与八项附加 Web 回归全部通过，840 张候选截图的摘要已冻结。[候选登记](.trellis/tasks/12-13-reelo-delivery/current-candidate.md)

本轮修复备份及同步弹窗重读后的全局读取状态同步。关闭期间完成的成功、失败请求同样更新公共状态，关闭后切换一级页面仍可触达读取失败提示及重试。六项应用级回归覆盖关闭前失败、关闭后迟到失败和关闭后迟到成功，保留零自动写入与重新确认后的单次提交。Web 关闭切页专项通过 4 个记录、14 张截图和 110 条断言，刷新后的完整片库回读一致。[关闭切页回归](build/actions/53133719711/next-batch-web/jan01-modal-dismiss/summary.json)

独立代码及架构复审由 `.tmp/next-batch-review-601325e/receipt.json` 关联，开发签名及独立验签由 `.tmp/jan01-signing-delivery.json` 关联。暖返回 16 ms 的续看占位、反向 144 ms 的内容空档及短标题详情留白仍待打磨。浏览器实际两倍字号、真机视觉、系统字号、触控、原生音画、覆盖升级及多设备验收继续待对应证据。[目视记录](build/actions/53133719711/visual-review.md)

### 历史候选 · 2027-01-01 · fb771de

应用提交为 `fb771dec02805ebcdc9e249e6a14723cf56d8ff2`，版本 `0.1.1+3`。常规 `53113941835` 与诊断/Web `53113995147` 均成功，各通过 327 项 Flutter、27 项打包测试、46 个 Dart 文件格式、静态分析及 9 项媒体和 9 项美术摘要校验，诊断另通过 81 项播放器测试。两份 HAP 和 Web 的归档、来源、工具链、代码摘要及诊断标记已核对，两次各 16 组几何样本的最大偏移为 0，两份签名输入 dry run 通过。[当前候选](.trellis/tasks/12-13-reelo-delivery/current-candidate.md)

备份恢复、同步合并及两处复制入口已增加准确冲突反馈与弹窗内重新读取，保留输入和预览。新 Web 模态专项通过 4 个场景、12 张截图、92 条断言，覆盖重复冲突、重读失败后重试、零自动写入和用户重新确认。完整浏览器矩阵原 13 阶段与六项附加脚本均退出 0，证据已冻结。[弹窗回归](build/actions/53113995147/next-batch-web/jan01-modal-conflicts/summary.json)

该候选的独立复审结果为代码 REQUEST CHANGES、架构 WATCH，发现弹窗重读失败后关闭及切页可能隐藏公共恢复入口。本轮已修复并补充六项应用级回归，原复审回执与输入继续保留在 `.tmp/next-batch-review-fb771de/`。

本轮浏览器证据共 826 张候选截图。基础矩阵 677 张，实钟底栏 30 张、66 条断言，追剧拒写 2 张、8 条断言，收藏真实触控拒写 3 张、9 条断言，合计 712 张。新增双标签、IndexedDB 协调故障、视觉、模态四专项各 4 场景，依次为 2 图/35 条、4 图/46 条、96 图/80 条、12 图/92 条，共 114 图、253 条断言。基础冻结含 877 份文件，两份冻结的 write 与后续摘要核对均通过。 [基础冻结](build/actions/53113995147/visual-evidence-freeze.json) · [新增冻结](build/actions/53113995147/jan01-evidence-freeze.json)

目视范围为 8 张配对板、3 张模态图与 6 张原尺寸单图。配对板按缩图布局抽样。反向 144 ms 仍有单海报内容空窗，暖返回 16 ms 的续看仍短暂占位，短标题详情保留共同文字容量留白。浏览器 2 倍字号的实际缩放尚待确认，真机效果继续待 G06。 [目视范围](build/actions/53113995147/visual-review.md)

### 历史候选 · 2027-01-01 · 1fe78db

2027-01-01，当前应用候选为 `1fe78dbc274dfc19ee9d583c705db139fb0a996f`，版本 `0.1.1+3`。常规 `53099274031` 与诊断/Web `53099337893` 均成功，各通过313项Flutter、27项打包测试、46个Dart文件格式、分析及9项媒体和9项美术摘要校验，诊断另通过81项播放器测试。两份HAP与Web归档、来源、工具链、代码摘要和诊断标记已核对。两次各 16 组几何样本最大偏移为 0，两份签名输入 dry run 通过。[当前候选](.trellis/tasks/12-13-reelo-delivery/current-candidate.md)

本轮已实现 Web 跨标签片库冲突保护、320 短屏续看布局、390 手机动作稳高和有效目录缓存返回首帧。窄屏详情反向时下方内容保留至最后 12% 再退场，主按钮标签测量移到 CoverLight 取色动画外层。冲突错误反馈保留准确类别，冲突后需显式重读。

本轮在固定目录、详情及封面样本与模拟播放器下完成 Web 复验。新增浏览器专项均通过。双标签 4 场景、35 条断言、2 张图，IndexedDB 故障 4 场景、46 条断言、4 张图，320/390 宽浅深主题视觉专项 4 场景、96 帧、80 条断言，页面异常均为 0。原矩阵和目视抽样复核已完成。[双标签](build/actions/53099337893/next-batch-web/jan01-multitab/summary.json) · [协调故障](build/actions/53099337893/next-batch-web/jan01-idb-faults/summary.json) · [视觉专项](build/actions/53099337893/next-batch-web/jan01-visual/summary.json)

原矩阵 13 阶段退出码均为 0。56 对静态画面、32 场景的 355 动态帧与 168 条断言，元信息 16 场景、176 帧、464 条断言，完整备份 28 图、188 条，存储故障 6 图、83 条，长标题 44 图、52 条及提示键盘 12 图、28 项均通过，输入重开 4 次回读一致。实钟底栏 30 图、66 条，追剧拒写 2 图、8 条，收藏触控拒写 3 图、9 条均通过。原矩阵及触控专项共 712 张候选截图，新增三专项 102 张，合计 814 张。目视抽样范围和保留边界已登记，基础冻结清单含 877 份文件，新增冻结清单含 102 张截图，两份清单的文件摘要已核对。[目视复核](build/actions/53099337893/visual-review.md) · [基础冻结](build/actions/53099337893/visual-evidence-freeze.json) · [新增冻结](build/actions/53099337893/jan01-evidence-freeze.json)

暖返回的主推在 16 ms 采样已完整，续看卡仍有短暂占位。144 ms 反向后段仅剩单海报与返回入口，短标题详情仍保留共同文字容量。旧版已开 Web 标签未参与协调协议，仍可能覆盖数据。浏览器 2 倍字号未确认。G06 和长期目标保持 blocked，真机视觉、真实触控、系统字号、原生纹理、两集音画、100 次切集、覆盖升级、平板、电视和双机待对应设备。以上为本次未签名候选快照。后续独立复审以 `.tmp/next-batch-review-1fe78db/receipt.json` 登记，复审后签名交付及独立验签以 `.tmp/jan01-signing-delivery.json` 登记。

### 历史验收记录

2026-12-13 的记录核验了真实推荐、跨页搜索、分类、详情、两集媒体响应、Web 三档六页布局、断网重试及两个浏览器间的片库合并。2026-12-14，SUP-AL90 覆盖安装 955bc943 开发包，已见第 2 集画面、暂停拖动到 01:01 和重启后的续看进度。

2026-12-31，应用提交 `08f25158e94a78114a8783894c1cc58c13b7f5ab` 的[常规云端构建](https://github.com/RongleXie/reelo/actions/runs/52811344008)和[诊断云端构建](https://github.com/RongleXie/reelo/actions/runs/52811444646)均成功，通过 289 项 Flutter 测试、27 项打包脚本测试、Flutter analyze、43 个 Dart 文件格式检查及未签名 ARM64 HAP 构建。两次均通过 9 条媒体和 9 条美术素材摘要校验。诊断构建额外通过 77 项开启诊断的播放器测试。版本为 `0.1.1+2`，常规 HAP SHA-256 为 `45b6d9f12c8163c52072c9df6e30bdacf0d8016c3252c057a06a1515b6c259e9`，诊断 HAP 为 `efb98b3a6a574ac16ad792002ad7216133221dee04f57c9d8a3c0ef80412578f`。来源、工具链、SHA256SUMS、包内资源和三项代码摘要已核对，两份签名输入 dry run 通过。

同一作品的标题、题材和总集数变化时，16 组云端测试中海报、播放按钮、收藏及滚动位置的最大变化均为 0 逻辑像素。短标题和无题材的详情会多留文字空间。Web 运行 52811444646 留存 56 对静态画面和 32 个场景的 355 帧，168 条断言通过。快速返回时部分中间帧仅显示海报、返回键和背景，连续切回首页时出现短暂加载态，320×700 首屏的续看卡与底栏有交叠。

`12835d4` 修复从详情返回后底栏消失的问题。`08f2515` 修复读取片库失败时误报保存失败的问题。6 组返回操作均能通过底栏进入发现页，24 个检查帧均无误报。追剧和收藏写入失败时能回滚，重试后保存成功。手输备份、刷新恢复、存储回滚及键盘操作已复验，旧版备份流程的 13 次页面异常在本次复验中降为 0。

第一轮（`cda030b`，52402573731）视觉与动效修改覆盖中央主推与相邻海报、环境色、不透明页面背景、多层详情海报身份、底栏恢复、标题随海报位置渐入，以及延迟详情的稳定布局。云构建 Web 在 320×700、390×844、480×900、1024×768 完成 240 帧复核，覆盖进入中立即返回、16 ms 步进、四栏连点、浅深主题、缺图、减少动画及运行中切换、选集和设置面板。采样未见旧页面透出、双主体和文字遮挡，页面及控制台错误为 0。预览采用固定目录和详情样本，播放器使用模拟后端。

第二轮（`b5da6a4`，52711124143）统一了六页的标题、元信息、辅助动作与表面层级，减轻手机主推边界和底栏阴影，详情主播放、收藏与追剧按可用宽度组合。主推按候选标题与进度测量稳定高度，详情等待态复用本地记录并在分集解析后确认具体集号。未知总数的详情采用来源与公开数双行元信息，避免响应到达后动作区下移。四档尺寸、浅深主题的六页及历史页形成 56 张新画面，与第一轮同条件配对核对 112 项截图摘要。该轮 Web 另复核 32 个操作场景，留存 355 帧，通过 168 条页面、作品身份和面板断言，覆盖快速返回、16 ms 步进、多层详情、四栏连点、减少动画、缺图、延迟详情及浅深弹窗。新增首页题材和详情推荐的局部失败与重试，回归检查恢复后的页面状态。两种主题的推荐恢复样本各预设一次 HTTP 503，恢复路径通过，其余页面、控制台和意外请求错误为 0。320 宽两倍字号与迟到详情布局由云端 Flutter widget 测试验证。浏览器字号探针未取得可确认的系统两倍缩放画面。后续提交 `95fbaa0`（52752450323）另留存 56 张静态画面和 355 帧，手输备份时曾出现 13 次页面异常。

近期迭代完成播放器沉浸层、短时品牌渐入、共享动效时长、片库与个人页质感、发现页结果过渡，以及详情主动作和选集状态层级优化。电视端和减少动画模式保持同步渲染。正式 Provider 默认使用独立红果目录适配器，源标识为 `hongguo`，兼容 GuoApp 风格的红果剧集 ID 和 Reelo 现有 ID，默认源回归测试通过。近期迭代新增追剧持久化、公开集数更新检查、竖屏上下滑切集、媒体线路契约、完整片库备份恢复、备份导出身份和搜索历史校验，并增加无 DevEco 环境下 HAP 报告模式、备份恢复剪贴板、覆盖、回滚、迟到响应隔离、未加密提示、首页公开集数和观看进度反馈、缺图海报标题占位、详情缺图一致性、追剧卡进度条、首页主推元信息标签、详情题材标签、片库历史卡信息层级、海报卡片进度反馈和主推内容去重。红果请求、解析和媒体校验由 Reelo 自有实现负责。当前红果公开响应未提供备用地址，因此仍只使用主线路。公开构建交付未签名 HAP，开发签名交付按本地独立记录登记。私有签名 workflow 已注册，本轮签名执行及独立验签按 `.tmp/jan01-signing-delivery.json` 登记。当前候选的真实内容视觉、触控流畅度、两集音画、100 次切集、后台恢复、弱网、重启续播、平板、电视及双机片库仍待对应环境验收。签名安装、同签名更高 versionCode 覆盖升级和数据保留继续待验收。Testing Only 上传已取消。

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
