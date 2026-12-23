# 实施与验证

按 [清单](prd.md) 逐项验收。

## 2026-12-23 当前候选进展

- 当前应用候选为 `119b7b8`，公开构建 `51258234711` 成功。171 项 Flutter 测试、25 项打包脚本测试、Flutter 分析、格式检查和未签名 ARM64 HAP 均通过。
- HAP SHA-256 为 `43279c0d5f59a9c0c17d7f97a8448d2b0eb2ee24578756248670d7fbfe46f174`。Provenance 绑定完整提交 `119b7b865af44242c8fa17eea00ace827177df7c`，下载文件与 SHA256SUMS 一致。
- 播放器沉浸层只增加控件淡入、轻微位移和浮层过渡，动画结束后隐藏控件移出树，电视焦点回归保持通过。未修改播放器会话、路由栈、前后台和销毁逻辑。
- 当前签名 workflow 仍受账户付款或 spending limit 阻塞，公开 HAP 继续保持未签名，H01、E03、E05、E07、E08、F04、E12、F12、G08、G09 和 H07 仍待对应环境验收。
- 当前逐项状态和候选摘要以 [current-candidate.md](current-candidate.md) 为准。

## 历史状态快照 · 2026-12-22

- 当前应用候选为 `ce11004`，公开构建 `51104141214` 成功。170 项 Flutter 测试、25 项打包脚本测试、Flutter 分析、格式检查和未签名 ARM64 HAP 均通过。
- HAP SHA-256 为 `ac158755919f5a97c6f9f0f24225bcdce86c33dc39075e9153d77e06d51a09e4`。Provenance 绑定该运行和提交，下载文件与 SHA256SUMS 一致。
- 首页主推显示公开集数与总集数，并在存在有效断点时显示观看百分比和进度条。详情页显示公开集数、观看百分比和 `position / duration` 时间位置。首页、详情 widget 回归覆盖相关文案和进度值。
- 云端回归发现并修复首页 200% 字号窄屏进度行溢出、详情集数文案格式问题、海报缺图状态垂直溢出、追剧卡进度布局、首页主推元信息层级、详情题材标签、片库历史卡信息层级、海报卡片进度反馈、主推与接着看重复展示，并接入独立 GuoApp 兼容红果适配层，运行 `51104141214` 通过全量质量门。
- 最近 HDC 列表为空。私有签名 workflow 为 active，运行 `49999395941` 和 `50000105532` 仍在 Runner 分配前因账户付款或 spending limit 失败。未发送新的签名 dispatch。
- 当前逐项状态和候选摘要以 [current-candidate.md](current-candidate.md) 为准。

## 历史状态快照 · 2026-12-20

当时公开 main 的最新提交是 `24e36de`，应用代码基线为 `f0c6041`，公开构建运行 `50558772634` 成功生成未签名 ARM64 HAP。私有签名运行 `49999395941` 和 `50000105532` 均在 Runner 分配前因账户付款或 spending limit 失败。HDC 曾短暂发现 `192.168.3.33:34457`，启动 Reelo 返回成功并进入前台，随后连接在抓取屏幕快照前断开。当前候选以顶部 2026-12-22 状态段和 [`current-candidate.md`](current-candidate.md) 为准。

本轮尝试使用公开候选 HAP 安装到 `192.168.3.33:34457`。HAP 摘要与 `SHA256SUMS` 一致，但设备返回 `code:9568320 error: no signature file`，因此未覆盖安装。设备现有 versionCode 2 安装保持不变。

后文的旧运行号、App Pack、Testing Only 和“等待创建私有签名仓库”等内容属于当时的过程记录。它们只用于追溯，不能覆盖当前候选索引中的状态。当前验收顺序是账单恢复后重新签名，独立验签，真机安装和覆盖升级，再复核重启数据。

检查无效输入、相同数据反复导入、会话释放、版本与验签、安装及交付文档。

运行格式检查、静态分析及对应 Flutter 用例。跨层联调结果归档到[父任务](../12-13-hongguo-ui-upgrade/implement.md)。

## H05 云构建迁移 · 2026-12-15

Web、HAP 和 App Pack 统一走 [Reelo build](../../../.github/workflows/build.yml)。检查运行对应的提交、测试结果、产物摘要和签名类型。后文的离线打包与真机记录仅用于追溯旧版。H07 继续跟踪内部测试分发。

首次完整云构建 [49494391103](https://github.com/RongleXie/reelo/actions/runs/49494391103) 对应提交 `51374a1`，GitHub 托管 Windows 运行器成功上传 `reelo-web` 和 `reelo-ohos-unsigned`。回归测试使用 `test/fixtures` 下的两份公开目录样本，消除了对本机 Trellis 研究目录的依赖。

### 交付复核

[运行 49497508990](https://github.com/RongleXie/reelo/actions/runs/49497508990) 对应提交 `6f8701cb01a857dffa8a13d7f51efe7575013b35`。141 项 Flutter 测试、15 项脚本测试、静态分析、30 个 Dart 文件格式与素材检查通过。电视模拟遥控从当前集右移确认切到第 2 集，再按确认暂停。G09 仍待硬件验收。

已下载两项制品至 `build/actions/49497508990/`，核对 Web 的 index.html、main.dart.js 和 flutter_bootstrap.js，以及鸿蒙包的 SHA256SUMS。HAP 与 App Pack 内层 HAP 的 ARM64 libapp.so 摘要均为 `8eb5a1cc660fd41d08287e97ba24e8cd9f151f873d71f1363df7f71557b9fa19`。

| 产物 | 字节 | SHA-256 |
| --- | ---: | --- |
| entry-default-unsigned.hap | 48,237,134 | `76440150b0cb5ae3c8260d2edec39ceff862725df6eb0e7a4940e0193650a78f` |
| reelo-default-unsigned.app | 27,163,953 | `35016803ec1fb87c46ec15d9ad2b340a4972f86b30b838b0675630151a11b79b` |
| 包内 entry-default.hap | 48,237,399 | `99e8f28092d38bf5cf6e1ed4b7be6125908e6a48b4aca3fa20c43a950cb42642` |

该次运行为 unsigned，后续签名复核见下节。

### 云端开发签名复核

私有仓库已配置 Actions Secret `REELO_DEVELOPMENT_SIGNING`。[首次尝试](https://github.com/RongleXie/reelo/actions/runs/49500685221) 缺少 DevEco 密钥库的配套 material 文件。补齐后，提交 `41378097c1b9cdf5f2085859c8d5c172356d8227` 的 [自动未签名构建](https://github.com/RongleXie/reelo/actions/runs/49503334645) 和 [main 手动开发签名](https://github.com/RongleXie/reelo/actions/runs/49503651947) 均通过。签名运行通过 141 项 Flutter、16 项脚本测试和静态分析，30 个 Dart 文件格式零变化，媒体与美术清单各 9 条校验通过。

下载目录为 `build/actions/49503651947/`。逐包核对云端日志、SHA256SUMS 与下载文件，使用 SDK 独立验签。包名 `io.github.ronglexie.reelo`，版本 `0.1.0+1`，入口 `EntryAbility`，设备为 phone、tablet、2in1、tv。独立 HAP 的 Profile 为 debug。App Pack 内层模块与独立 HAP 的 arm64-v8a/libapp.so 摘要均为 `8eb5a1cc660fd41d08287e97ba24e8cd9f151f873d71f1363df7f71557b9fa19`。

| 产物 | 字节 | SHA-256 |
| --- | ---: | --- |
| entry-default-signed.hap | 48,477,493 | `0e8b2ccc313d11a636cbf7527306b075758425dc7d38489f4d0270c959d5dbda` |
| reelo-default-signed.app | 27,178,684 | `559d3763b4687a5e0248ee5db16bf4b99fbc0fb1600cb4bc68c7980c381b1274` |
| 包内 entry-default.hap | 48,237,399 | `145036b2c12faa7d499ae2c3c51a49fe91ea9adcfa03e46642a4db9830bb29cf` |

最初复核发现本机 MEDIA-LICENSE.json、demo/README.md 和 OFL.txt 使用 LF，Windows 运行器检出为 CRLF。对比 Git 原文确认只有换行差异。用相同提交的 Windows 检出副本复核通过。提交 `e76f251` 在 `assets/.gitattributes` 固定文本资源换行，当前工作区直接执行 `--verify` 和 `--verify-app-pack --compare-hap` 均通过。详见[验签命令](../../../README.md#手动开发签名)。

对 `e76f251` 使用 Git 的 `core.autocrlf=true/false/input` 分别检验 4 份文本资源，12 次 SHA-256 均与签名运行制品一致。下载的 Web 预览入口齐全，16 份资源逐字节一致。[自动构建 49512029382](https://github.com/RongleXie/reelo/actions/runs/49512029382) 耗时 10 分 14 秒，回归、Web、未签名 ARM64 双包检查及上传均通过。运行器提示 checkout、cache/restore 和 upload-artifact 的 v4 版本声明使用 Node.js 20，本次由 Node.js 24 兼容运行。

该阶段的 Testing Only 上传要求已经取消，后续交付以云端开发签名 HAP 为准。本次下载的开发包尚待设备验收。

## 升级与分发准备

### H07 云端制品交接 · 2026-12-15

发现 DevEco 上传目录仍保存相同版本、相同文件名的旧 App Pack（`26ceca…`），与签名运行 49503651947 下载包（`559d37…`）不同。实施步骤如下。

- [x] 通过独立入口复核同一签名运行的两份文件、SHA256SUMS、开发 Profile、Dart 代码、ArkTS 和 Flutter 引擎，验证成功后才更新 DevEco 上传副本。
- [x] 验证摘要错误、混包、错误 Profile、复制内容变化、重复执行和旧包留存。使用已有云端制品实测，核对上传目录实际摘要。
- [x] [GitHub Actions 运行 49515690308](https://github.com/RongleXie/reelo/actions/runs/49515690308) 对应 `44d9c26`，耗时 10 分 55 秒。静态分析通过，30 个文件格式零变化，141 项 Flutter 和 21 项脚本测试通过，已上传 Web 和未签名双包。两份包的三项代码摘要均与上一份签名运行 49503651947 相同。
- [x] 用户已确认取消 Testing Only 上传。该历史阶段不再继续，当前验收改为云端开发签名 HAP 的真机安装和覆盖升级。

提交 `44d9c26` 添加 [内测上传准备命令](../../../README.md#内测上传准备)。本机 21 项打包脚本单测通过。对签名运行 49503651947 的下载目录执行两次 `--stage-testing-only`，独立 HAP 的 Profile 为 debug。App Pack 与独立 HAP 的 Dart、ArkTS、Flutter 引擎摘要均一致，DevEco 默认目录只有一份 App Pack。第二次执行跳过写入，修改时间保持一致。

| 对象 | 校验值 SHA-256 |
| --- | --- |
| 上传目录 `ohos/build/outputs/default/reelo-default-signed.app` | `559d3763b4687a5e0248ee5db16bf4b99fbc0fb1600cb4bc68c7980c381b1274` |
| 旧版备份 `build/ohos/previous/<旧包摘要>/reelo-default-signed.app` | `26cecaa190af434213f910711d707679239ad424832aba94ebe5f33404ca3599` |
| `ets/modules.abc` | `c5ac31a8b164508e7669d4a51846db3e020a78151d0c89c840ffafaa7cb265a2` |
| `libs/arm64-v8a/libflutter.so` | `ed8aa8ca6589e6d96122ae67ada8790cced68b6952010d00e8ca7292cbb7ec40` |

该阶段曾因桌面连接不可用暂停。用户随后明确取消 Testing Only 上传，后续改为云端开发签名 HAP。设备调试仍按用户安排暂停。

### 归零修复后的签名包

[开发签名运行 49523930756](https://github.com/RongleXie/reelo/actions/runs/49523930756) 对应 `64a5950c455f8c8411e405685d35352057545f5c`，2026-12-15 构建耗时 9 分 38 秒。144 项 Flutter 测试、21 项脚本测试、静态分析和格式检查通过。该次下载目录为 `build/actions/49523930756/reelo-ohos-signed/`。核对日志、文件和 SHA256SUMS 后，SDK 验证包名 `io.github.ronglexie.reelo`、版本 `0.1.0+1`、独立 HAP 的 debug Profile，两包的 Dart、ArkTS、Flutter 引擎摘要分别一致。应用代码 SHA-256 与同提交的自动构建 49521769120 相同，见[播放器验证](../12-13-reelo-core/implement.md)。

| 文件 | 字节 | SHA-256 |
| --- | ---: | --- |
| `hap/entry-default-signed.hap` | 48,477,492 | `a074a3a76f9d0da6e30d3707bee3dce3ee8c0a081f07121ea5b05998eea491d9` |
| `app/reelo-default-signed.app` | 27,184,331 | `9e75586c54165b15f930e6ab6a933fdc23b9045fb0ca657c806afd3b1c2229a5` |
| 包内 `entry-default.hap` | 48,237,399 | `9afa5fa47648b84c74b7f923f08e3462512bc1cff3c1cb9d3f94b27962c03558` |

该阶段保留运行 49503651947 对应的 `559d3763`，新版 `9e75586c` 单独保存。后续取消 Testing Only 上传，升级验收使用更高 versionCode 的云端开发签名 HAP。

### H07 内测升级候选

首版采用已交接的签名运行 49503651947（0.1.0+1）。连续定位修复通过后，升级候选采用 0.1.1+2。分别保留首版和候选包，等待通过开发签名 HAP 在真机验证。

- [x] 同步应用、鸿蒙模块和关于页版本，测试核对页面、pubspec 和 AppScope。
- [x] GitHub Actions 在同一提交完成自动和开发签名构建，下载并验签候选包。
- [x] 对比首版和候选包的 bundleName、versionCode、入口、设备声明及摘要，核对 DevEco 首版副本。
- [x] 核对首版和升级版的片库读写实现与原生存储键。
- [x] 使用首版格式回放升级后的首次写入失败、再次保存和模拟重启。
- [x] 用户确认取消 Testing Only 上传，交付改为云端开发签名 HAP。
- [ ] 真机安装首版 HAP，记录版本、收藏、旧演示记录、线上第二集进度、搜索历史及偏好。
- [ ] 安装 0.1.1+2 开发签名 HAP，执行覆盖升级。重启后核对版本和原有数据。

2026-12-15，提交 `c1a6a1b94c16e7281a0d4ee857994d3103cacc79` 的 [自动构建](https://github.com/RongleXie/reelo/actions/runs/49541154202) 和 [开发签名构建](https://github.com/RongleXie/reelo/actions/runs/49545558700) 都通过 151 项 Flutter 和 21 项脚本测试。关于页测试对照 AppScope 与 pubspec，静态分析通过，30 个 Dart 文件格式零变化。两次运行都上传了 Web 和 ARM64 双包，四个模块的 Dart、ArkTS、引擎摘要分别一致。

| 用途 | 版本 | 签名运行 | App Pack SHA-256 |
| --- | --- | --- | --- |
| 首版 | 0.1.0+1 | 49503651947 | `559d3763b4687a5e0248ee5db16bf4b99fbc0fb1600cb4bc68c7980c381b1274` |
| 升级候选 | 0.1.1+2 | 49545558700 | `9d2cf3d9a90d969bb274312cb4068f400c6116c25882470448f7f7a3a8855365` |

逐一读取两个 App Pack 的 pack.info、包内 entry-default.hap 的 module.json 及对应独立 HAP。版本码从 1 增至 2，包名均为 `io.github.ronglexie.reelo`，入口 `EntryAbility`，设备均为 phone、tablet、2in1、tv。两次下载的四份文件均与各自 SHA256SUMS 相符。候选包通过 SDK 独立验签，HAP 为 debug Profile，48,477,488 字节，SHA-256 为 `4de40d479876487d5497d935e50a473d4b70141a85330d943b51e0318a5c4f8f`。候选 App Pack 为 27,183,529 字节，内层 HAP 的 SHA-256 为 `c4cd95b85c9ca7bb5538081573bf2397a7aef07980b231a2ccec042e9f34a284`。

片库升级回放使用固定的 0.1.0+1 schema 1 样本，包含旧演示记录、线上第二集 61 秒进度、两部收藏、两条搜索记录、自动连播、倍速和外观设置。升级后先确认没有写入，再模拟进度保存返回存储错误，检查内存与新实例都恢复 61 秒且底层 JSON 未变。随后重试保存至 74 秒，重新创建片库实例后从存储通道读回 74 秒，三次独立读取和两次写入均符合预期。

[自动构建 49566503372](https://github.com/RongleXie/reelo/actions/runs/49566503372) 对应测试提交 `39000a3d4d14bd54f1981743488e9de9e29e6e72`，通过 152 项 Flutter、21 项脚本测试和格式检查，并上传 Web 与未签名双包。生成的 libapp.so SHA-256 为 `3b9955f609dba4102424d374a4109b0c376369ccbbda156fdfd55887cf18be0a`，与签名运行 49545558700 相同。该运行只增加测试代码，应用代码保持不变。真机同渠道升级和重启后的数据保留仍待验收。
已核对 `ohos/build/outputs/default/reelo-default-signed.app` 是首版，目录中只有这一份 App Pack。真机安装及数据基线完成后，以运行 49601711058 的开发签名 HAP 做覆盖升级。

[开发签名运行 49601711058](https://github.com/RongleXie/reelo/actions/runs/49601711058) 对应提交 `39000a3d4d14bd54f1981743488e9de9e29e6e72`，构建耗时 12 分 21 秒。152 项 Flutter、21 项脚本测试、静态分析和格式检查通过。下载目录为 `build/actions/49601711058/reelo-ohos-signed/`，文件与 `SHA256SUMS` 及云端记录一致。SDK 独立验签确认包名 `io.github.ronglexie.reelo`、版本 `0.1.1+2`、入口 `EntryAbility`、设备 phone、tablet、2in1、tv，Profile 为 debug。HAP 为 48,477,492 字节，SHA-256 为 `53ff50dce1d652abf0256abd88ed0b2f331bf5323fb913e35ec1964eba54f2f7`。本次不再执行 Testing Only 上传，该 HAP 就是当前交付物。
### 验收流程

1. 记录已装包的包名、版本、签名身份和用户数据基线。导出同步码备份收藏与进度，另记偏好及搜索历史。保留前一版源码、签名包及摘要。
2. 同步修改 pubspec.yaml 和 ohos/AppScope/app.json5，升级时提高 versionCode。在 GitHub Actions 的 main 分支触发开发签名，按 README 下载该次运行的制品，记录运行编号、SDK、版本、架构和 SHA-256，执行 verify-app 与 verify-profile。
3. 恢复真机调试后，用 `hdc list targets` 确认已授权设备。核对签名兼容性后执行 `hdc -t <设备> install -r build/actions/<运行编号>/reelo-ohos-signed/hap/entry-default-signed.hap`，随后用 `shell aa start -a EntryAbility -b io.github.ronglexie.reelo` 启动，使用 `shell bm dump -n io.github.ronglexie.reelo` 复核版本及更新时间。覆盖失败时保留安装及数据，核对版本与签名。
4. 检查历史演示记录、冷启动、搜索、两集音画、倍速、暂停拖动、切集、后台与重复退出。第二集超过 30 秒后强退并重启，核对位置、收藏、偏好及旧 ID。验证断网重试和双设备同步冲突。
5. 当前交付采用私有仓库开发签名 HAP。账单恢复后，先对公开运行执行 dry run，校验运行号、提交、provenance、SHA256SUMS 和 HAP 摘要，再按需 dispatch。下载签名制品后执行独立验签，核对包名、版本、Profile、设备声明和签名前后三项代码摘要。恢复真机后安装当前签名 HAP，记录数据基线，完成 P0 播放、覆盖升级和重启数据保留验收。
6. 升级出现数据损坏或播放阻断时停止扩大分发。用上一版可用代码及兼容当前数据的读取逻辑，生成更高 versionCode 的同签名修复版本，先验证覆盖与恢复。必要时预览备份码的差异后合并收藏及进度，复查本机偏好。

## 2026-12-13 复核

player_experience_test 和 library_transfer_test 覆盖预取取消、手动同步预览与回滚。构建使用 tool/reelo_hap.py，包和签名见父任务。 全量 80 项通过。阶段内已验证 6/8 项。

- F12 两个隔离浏览器经剪贴板往返合并，双方保留 2 部收藏和较新的 9 秒进度，重复预览 0 项并禁用合并。单条及批量管理、失败回滚已测。待两台实机传递。
- H07 已列出分发签名、升级及验证流程，正式渠道、分发材料与实际升级验收待定。

## 2026-12-14 续作

- 该阶段曾选择内部测试渠道，并实现独立 App Pack 构建、内部模块复核和摘要导出。后续用户取消 Testing Only 上传，改为云端开发签名 HAP。原渠道核对见 `research/agc-internal-test.md`。
- 无线调试在 12 月 14 日安装尝试中断开，最新包的安装和启动结果未知。旧的 20:20 包曾通过覆盖安装，不能作为最新包验收证据。
- Testing Only 上传已经取消，不再跟踪 AppGallery Connect 邀请测试、云端重签和受邀设备分发。后续验收改为真机安装开发签名 HAP、覆盖更高 versionCode 并重启核对片库。

### 2026-12-14 App Pack 复核

- 2026-12-14 全量 Flutter 测试 81 项通过，格式检查、flutter analyze --fatal-infos、演示素材校验及 python -B -m unittest tool.test_reelo_hap -v 通过。

- 使用 `python tool/reelo_hap.py --studio 'F:/iSoftware/iProgramSoft/HarmonyOS/DevEco Studio' --flutter '../.omx/toolchains/flutter-ohos' --offline --app-pack` 完成 `assembleApp` 离线构建。
- 独立执行 `python tool/reelo_hap.py --studio 'F:/iSoftware/iProgramSoft/HarmonyOS/DevEco Studio' --verify-app-pack build/ohos/app/reelo-default-signed.app` 通过。
- App Pack 为 `build/ohos/app/reelo-default-signed.app`，大小 27,140,523 字节，SHA-256 为 `69f3dd51fdf1240280592cf2dc65d2b132f1c8cbde8227a421031cb19b7a3ee7`。同一制品已导出到 `ohos/build/outputs/default/reelo-default-signed.app`，供 DevEco Upload Product 使用。
- 唯一模块为 `entry-default.hap`，大小 48,167,385 字节，SHA-256 为 `b190712f28aee4654546aea1f6835caab43492f6adf8a788044ecee818609e71`。包名为 `io.github.ronglexie.reelo`，版本为 `0.1.0+1`，架构为 `arm64-v8a`。
- 构建使用 Flutter revision `eb3be16003d73e42d2e45657278473c00fb91355` 和 Hvigor `6.26.22`。本地检查确认 ZIP 完整性、唯一模块、模块元数据、ARM64 库和字体内容。
- 该历史阶段曾计划 Testing Only 上传。当前已经取消这一步骤，后续只验收云端开发签名 HAP 的真机安装与覆盖升级。

### 2026-12-14 当前会话复核

- 对照华为当前文档，修正分发说明：DevEco `Testing Only` 负责上传时云端重签，AppTest 邀请群组是后续分发配置。指定设备发布要求企业开发者；AppTest 能力需在当前应用控制台确认。研究和官方文档链接见 `research/agc-internal-test.md`。
- 修正 App Pack 校验报告中的签名状态文案，明确为 `DevEco Testing Only cloud signing pending`，并补充对应单元断言。
- `dart format --output=none --set-exit-if-changed lib test` 检查 29 个文件，0 项修改。
- `flutter analyze --fatal-infos` 通过。`flutter test --no-pub` 在本机用户级 `%APPDATA%` 写入权限限制下首次未启动用例；将 `APPDATA`、`LOCALAPPDATA`、`TEMP` 和 `TMP` 指向仓库忽略目录后重跑，81 项全部通过。
- `python -B -m unittest tool.test_reelo_hap -v` 的 5 项测试通过。App Pack 独立校验通过，字节数、App Pack 与 HAP 摘要和上文一致。9 项演示媒体及 9 项美术素材摘要校验通过。
- 华为文档确认 DevEco 上传入口读取当前工程 `build/outputs/{product}`。打包脚本现将验证后的 App Pack 分别原子导出到两个交付位置，并增加副本一致性测试。重建后 App Pack 为 27,140,523 字节，摘要为 `69f3dd51fdf1240280592cf2dc65d2b132f1c8cbde8227a421031cb19b7a3ee7`；包内 HAP 摘要为 `b190712f28aee4654546aea1f6835caab43492f6adf8a788044ecee818609e71`。
- 使用 DevEco SDK 的绝对路径运行 HDC，设备列表为 `[Empty]`。真机和内部测试控制台验收仍未完成。
- 本轮桌面控制初始化后，Windows 应用枚举遇到 native pipe 连接错误；未打开发布界面、未上传 App Pack。

### 2026-12-14 鸿蒙粘贴入口与制品更新

- 使用隔离工作树 ../.omx/toolchains/flutter-ohos/.tmp/flutter-ohos-3.35.7，核对 Flutter 3.35.7 提交 eb3be16003d73e42d2e45657278473c00fb91355 和 Dart 3.9.2。原 SDK 工作树实际为 9b4e3db8、Dart 3.14.0。使用项目 .tmp/pub-cache 及独立临时目录，dart pub get --offline --enforce-lockfile 成功。定向测试与全量测试串行执行，避免同一目录下的 unit_test_assets 写入冲突。
- 29 个 Dart 文件格式检查零变化，flutter analyze --no-pub --fatal-infos 通过。片库同步 16 项、Flutter 全量 93 项通过，日志位于 .tmp/trellis-f12-suite.log。构建脚本 5 项通过，9 份演示媒体与 9 份美术素材摘要通过。Web JavaScript 构建通过，wasm-opt 缺失导致 Wasm 预检失败，另有 CupertinoIcons 字体提示。检查 NotoSansSC 两个字重的字符映射，均覆盖 lib 中的非 ASCII 字符。
- F12 通过模拟平台通道覆盖授权失败、空内容、超长、错误格式、读失败、取消、手动编辑、重复回调、先后请求及关窗重开。构建产物中 ArkTS 和 Dart 均包含视图类型及通道事件。两个模块权限清单只声明 ohos.permission.INTERNET。
- 以下为本轮 0.1.0+1、arm64-v8a、Hvigor 6.26.22 的交付摘要。开发包通过独立 --verify 及 SDK verify-app、verify-profile，Profile 为 debug。App Pack 通过 --verify-app-pack，DevEco 上传副本摘要相同。

| 制品 | 字节 | SHA-256 |
|---|---:|---|
| build/ohos/hap/entry-default-signed.hap | 48,461,977 | 955bc9433ae9a4b0291f2a2229e915291403df762f5caab22414993bc80d35cb |
| build/ohos/app/reelo-default-signed.app | 27,165,659 | 889e7399ad4fbca75a34f8cebadf575919e5543c2b7d5ade0ac2df1dd44b0094 |
| App Pack 内 entry-default.hap | 48,220,037 | 1b67886d40271e6f498f6ee9f2e2ae0b85097d1b88c43d082502d098918e6862 |

- HDC 列表为空，192.168.1.7:42315 连接失败。切换至 192.168.150.92:34457 后，五次 tconn 连接失败。电脑 WLAN 为 192.168.150.14，系统邻居状态为 Unreachable，尚未执行覆盖安装。两台设备需实际点击原生粘贴按钮，核对授权与拒绝、合并前后数量、同剧较新进度、重复导入零变化和重启后数据。F12 保留待验收。
- 桌面应用枚举曾返回 native pipe 连接错误，浏览器宿主不可用。用户随后取消 Testing Only 上传，H07 改为真机安装开发签名 HAP 和更高版本覆盖升级。

### 2026-12-14 覆盖安装记录与后续播放器构建

- 上述 955bc943 开发包后来已在 SUP-AL90 覆盖安装成功。首次安装时间保留 1797084584120，更新时间从 1797179567691 变为 1797241296137。解锁后启动成功，播放截图见[核心任务](../12-13-reelo-core/implement.md)。双机片库合并仍待验收。

### 2026-12-15 播放器与片库修复后的本地交付

- 11 项打包脚本测试通过。独立 HAP 及 App Pack 内的 HAP 均校验 9 条演示记录共用的视频、9 张图片、两份来源清单、两款字体和 OFL 许可。对照工程和 pack.info 复核 EntryAbility 及 phone、tablet、2in1、tv。设备顺序可以不同，缺失、重复或错误声明会中断导出。
- 新版沿用 Flutter eb3be160、Hvigor 6.26.22、arm64-v8a 和 io.github.ronglexie.reelo 0.1.0+1。开发 HAP 通过 --verify，Profile 为 debug。App Pack 通过 --verify-app-pack，DevEco 副本逐字节一致。两包的 libapp.so 摘要均为 da3da5cf09c2be960b1ea18caf47773d6a296197daf19fe45c5814f680bf3b95。

| 制品 | 字节 | SHA-256 |
|---|---:|---|
| build/ohos/hap/entry-default-signed.hap | 48,477,491 | ad7febd9fd6c687ff59c096f5d702a57bbb86f9eeceda45c26783198b51462b3 |
| build/ohos/app/reelo-default-signed.app | 27,179,067 | 26cecaa190af434213f910711d707679239ad424832aba94ebe5f33404ca3599 |
| App Pack 内 entry-default.hap | 48,237,281 | 4c0e0907ef8e8e968f5b1bc2256dfeb0d7d2cc5f2cdb78c8691d563b53f77b46 |

该版本尚未安装。当前 H07 不再要求 Testing Only 上传，只待真机安装开发签名 HAP 并核对数据。

### 2026-12-15 F12 同步码和存储回滚

- 导出等待此前写入完成，排除写入失败的收藏。若回滚后无内容则显示提示。关闭弹窗后，等待期间发起的复制请求失效。保存超时后需再次点复制。完全重复或更旧的记录跳过持久化，合并失败保留预览和重试入口。
- library_transfer_test.dart 和 home_experience_test.dart 共 28 项通过。修复前在关闭动画期间仍可观察到剪贴板写入，见 .tmp/trellis-library-wait-red.log。修复后验证等待期间取消、超时后重试、队列连续写入及预览回滚，见 .tmp/trellis-library-wait-green.log。两台鸿蒙设备间的授权、合并和重启仍待实测。

## 2026-12-15 F12 延迟合并和再次打开

首次读取失败后点击同步会再次读取，连续点击等待同一次结果。保存中可以关闭窗口或系统返回，保存请求继续按序执行。原窗口保留时可在失败后重试，关窗后通过提示反馈最终结果。四项新用例修复前均失败，修复后同步专项 26 项通过，见 .tmp/trellis-sync-recovery-red.log 和 .tmp/trellis-sync-recovery-green.log。

## 2026-12-16 H07 方案 C 交付路径更新

当前交付路径采用公开源码加私有签名仓库。公开仓库生成未签名 HAP 和来源清单，私有仓库执行开发签名并产出可安装 HAP。Testing Only 上传继续取消。

历史记录：本轮只完成零额度本地准备，包括 Apache-2.0 许可证、公开工作流拆分、独立签名脚本、私有签名模板和本地单元测试。当时的仓库可见性、历史制品清理、私有仓库创建和云端薄签名验证尚未完成，后续记录已完成仓库切换、私有仓库配置和 Secret 写入。
## 2026-12-16 H07 公开仓库切换记录

历史记录：远程仓库已完成公开切换，历史制品和旧签名 Secret 已在切换前清理。公开工作流只生成未签名 HAP 和来源清单，早期记录曾写成“私有签名仍待创建”。该状态已被后续记录 supersede，当前私有签名仓库已存在并配置 Secret，当前阻塞是账户付款或 spending limit 导致 Runner 未分配。
## 2026-12-20 当前签名前预检

公开候选 02304e1 已通过运行 50536771732 生成未签名 HAP。trigger_signing.ps1 -RunId 50536771732 dry run 已验证来源仓库、提交、运行号、provenance、SHA256SUMS 和 HAP 摘要，未发送 dispatch。签名运行仍等待账户计费和 spending limit 恢复。

