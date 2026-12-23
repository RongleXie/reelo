# 当前交付候选索引

更新时间：2026-12-23

## 当前候选

| 字段 | 值 |
|---|---|
| 公开仓库 | RongleXie/reelo |
| 公开 main | 12754c4（候选文档同步） |
| 应用代码基线 | 7ce033ba4d2711648b4855f04a4744ce307eb8d3 |
| 公开构建运行 | 51267425861，成功 |
| 版本 | 0.1.1+2 |
| Bundle | io.github.ronglexie.reelo |
| 制品 | reelo-ohos-unsigned |
| HAP | entry-default-unsigned.hap |
| HAP SHA-256 | 7c829c19c556cd4804c414a10ec9ff68ff569554124746fba83d8282a87fd368 |
| libapp.so SHA-256 | 453c2e32c59b1d5ceb14237cddb928c575da2ef6cfef260f9fae4a53273955aa |
| ArkTS SHA-256 | c6d220425c0ba175ce1bba6cba8dd86c755734c84de282c40061d7030a78cbea |
| Flutter 引擎 SHA-256 | ed8aa8ca6589e6d96122ae67ada8790cced68b6952010d00e8ca7292cbb7ec40 |
| 设备声明 | phone、tablet、2in1、tv |

## 工作区后续变更

当前应用候选为 `7ce033b`，远程 main 现为 `12754c4`，该提交只同步交付文档。公开运行 `51267425861` 通过 171 项 Flutter 测试、25 项打包脚本测试、分析、格式检查和未签名 ARM64 HAP 构建。正式 Provider 默认使用独立 `HongguoSourceAdapter`，源标识为 `hongguo`，兼容 GuoApp 风格的红果剧集 ID 和 Reelo 现有 ID，默认源回归测试已通过。播放器沉浸层的控件淡入、轻微位移和浮层过渡，以及启动品牌渐入已通过质量门。动效时长已集中到共享 motion token。HAP、provenance 和 SHA256SUMS 已下载并核对，签名 dry run 已通过。

## 已验证

- 25 项打包脚本测试通过。
- Flutter 分析通过，171 项 Flutter 测试通过，34 个 Dart 文件格式检查无改动。
- 未签名 ARM64 HAP、provenance 和 SHA256SUMS 已上传。
- tool/reelo_hap.py --verify-report 在没有 DevEco 环境变量时独立核验通过。
- 当前运行 `51267425861` 的来源、提交、provenance、SHA256SUMS 和 HAP 摘要已独立核对通过。签名 dry run 已通过，未发送 dispatch。账户恢复后可对该运行 dispatch。
- 签名 workflow 只在私有仓库执行固定的 sign_hap_private.py，公开仓库的源码和脚本不进入 Secret 环境。
- 之前运行 `50970122327` 的签名 dry run 只适用于旧应用候选，不再作为当前签名输入。
- 备份恢复界面覆盖剪贴板复制/粘贴、预览与确认、写入回滚及重试。关闭对话框后，迟到的剪贴板响应会被忽略。
- 备份码未加密，界面和 README 已说明。
- 首页主推公开集数、真实观看进度和窄屏布局回归已通过。
- 详情页真实观看进度和窄屏布局回归已通过。
- 追剧卡进度条和观看进度回归已通过。
- 详情进度文案包含保存百分比和 `position / duration` 时间位置，widget 回归已通过。
- 缺图海报标题占位和窄屏布局回归已通过。
- 追剧卡观看进度反馈回归已通过。
- 缺图海报标题身份回归已通过。

## 计费恢复后的签名步骤

~~~powershell
Set-Location F:\iProgramming\iProjects\temp\hongguotv\reelo
.\.tmp\trigger_signing.ps1 -RunId 51267425861
.\.tmp\trigger_signing.ps1 -RunId 51267425861 -Dispatch
gh run list --repo RongleXie/reelo-signing --limit 5
gh run watch <sign-run-id> --repo RongleXie/reelo-signing --exit-status
gh run download <sign-run-id> --repo RongleXie/reelo-signing -n reelo-ohos-signed -D build/actions/<sign-run-id>/reelo-ohos-signed
python -B tool/reelo_hap.py --studio 'F:\iSoftware\iProgramSoft\HarmonyOS\DevEco Studio' --verify build/actions/<sign-run-id>/reelo-ohos-signed/hap/entry-default-signed.hap
~~~

先执行 dry run，再按需 dispatch。签名材料只保存在私有仓库 Actions Secret。

## 真机 P0 验收

| 编号 | 操作 | 证据要求 | 状态 |
|---|---|---|---|
| E03 | 播放两集真实远程内容 | 两集首帧、画面、声音、时长和首帧耗时 | 待验收 |
| E05 | 暂停、归零、拖动、连续快进、上下集、跳集 | 目标帧、进度、边界提示和旧音轨释放 | 待验收 |
| E07 | 前后台、锁屏、退出和反复进入 | 后台暂停、恢复、迟到事件隔离和纹理释放 | 待验收 |
| E08 | 弱网、过期地址、超时和不可播 | 重试、重新取址、取消预取和错误提示 | 待验收 |
| F04 | 混合旧记录后强退重启 | 收藏、历史、追剧、进度、搜索历史和播放偏好 | 待验收 |
| H07 | 覆盖安装更高 versionCode | 同签名覆盖升级、版本变化和数据保留 | 部分 |

## 当前候选全部待验收项

执行矩阵见[当前候选设备验收矩阵](device-acceptance-matrix.md)。

以下项目因缺少当前 `7ce033b` 候选的设备或安装证据，继续保持待验收。旧开发包、旧截图和 Web 模拟播放不替代这些证据。

| 编号 | 范围 | 当前缺口 | 状态 |
|---|---|---|---|
| A03 | 手机首屏 | 当前候选真机冷启动、主推和续看 | 待验收 |
| E03 | 播放器 | 两集真实远程内容的音画、时长和首帧耗时 | 待验收 |
| E05 | 播放器 | 归零、拖动、切集、边界和旧音轨释放 | 待验收 |
| E07 | 播放器 | 前后台、锁屏、退出和纹理释放 | 待验收 |
| E08 | 播放器 | 弱网、过期地址、超时和不可播提示 | 待验收 |
| E12 | 播放器 | 真实倍速、回退 15 秒和偏好恢复 | 待验收 |
| F04 | 片库 | 新旧记录混合后的强退重启和续播落点 | 待验收 |
| F07 | 片库 | 当前候选的统计、存储说明和关于页 | 待验收 |
| F12 | 片库 | 两台设备授权、往返合并和重启复核 | 待验收 |
| G06 | 视觉 | 当前候选的真实内容和新版布局真机复核 | 待验收 |
| G08 | 多端 | 平板、二合一旋转、分屏和键鼠 | 待验收 |
| G09 | 多端 | 真实电视遥控器的焦点和分层返回 | 待验收 |
| H01 | 交付 | 当前候选签名 HAP 安装和启动 | 待验收 |
| H07 | 交付 | 签名 HAP、覆盖升级和重启数据保留 | 部分 |

## 当前外部状态

- 2026-12-23 复核 GitHub 状态时，公开仓库 `RongleXie/reelo` 仍为 public，远程 `main` 为 `12754c4`，应用候选为 `7ce033b`。`12754c4` 只同步交付文档，公开运行 `51267425861` 已成功完成 171 项 Flutter 测试、25 项打包脚本测试、分析、格式检查和未签名 ARM64 HAP 构建。私有签名仓库的 workflow 仍为 active，最近签名运行 `50000105532` 的 job 没有分配 runner，`runner_id` 为 `0` 且没有执行步骤。当前仍不发送新的 dispatch。
- 签名仓库运行 `49999395941` 和 `50000105532` 均在 Runner 分配前失败，GitHub 结论指向账户付款或 spending limit 阻塞。两次失败都没有产生签名制品，因此不能将历史签名包当作当前候选交付物。
- 本轮审查短暂发现无线设备 `192.168.3.33:34457`。设备上存在 `io.github.ronglexie.reelo`，版本 `0.1.1`、versionCode `2`，系统信息显示为 debug/none。启动 `EntryAbility` 返回成功，任务记录显示 Reelo 进入前台并存在对应进程。抓取屏幕快照前无线连接断开，随后 `hdc list targets` 恢复为空。该安装记录尚未与当前候选 `7ce033b` 的签名 HAP 建立制品摘要绑定，因此不能替代当前候选的签名安装证据。设备证据已保存到 `.tmp/device-audit-20261220/package-dump.txt`。
- 历史运行 `50558772634` 的未签名 HAP 曾因 `no signature file` 被设备拒绝安装。当前运行 `51267425861` 对应候选仍是未签名包，不能安装到设备。
- 当前公开 HAP 是未签名构建，不能标记为可安装签名交付。


