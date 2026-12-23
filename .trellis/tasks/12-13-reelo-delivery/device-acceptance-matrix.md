# Reelo 当前候选设备验收矩阵

更新时间：2026-12-23

本矩阵只适用于通过私有签名 workflow 生成、并经 `tool/reelo_hap.py --verify` 核对的当前候选 HAP。公开未签名 HAP 不能用于安装验收。

## 候选登记

| 字段 | 记录值 |
|---|---|
| 公开提交 | `119b7b865af44242c8fa17eea00ace827177df7c` |
| 公开运行 | `51258234711` |
| 签名运行 | `<signing-run-id>` |
| HAP SHA-256 | `<signed-hap-sha256>` |
| Bundle | `io.github.ronglexie.reelo` |
| 版本 | `0.1.1+2` 或候选实际版本 |
| Profile | `debug` |
| 设备 | `SUP-AL90` / 实际型号 |
| HDC 地址 | `<ip:port>` |

## 安装前检查

```powershell
hdc list targets
hdc -t <ip:port> shell bm dump -n io.github.ronglexie.reelo
python -B tool/reelo_hap.py --verify build/actions/<sign-run-id>/reelo-ohos-signed/hap/entry-default-signed.hap
```

记录安装前的 `versionCode`、`versionName`、`firstInstallTime`、`updateTime`、签名 Profile 和用户数据摘要。

## H01 安装与启动

```powershell
hdc -t <ip:port> install -r build/actions/<sign-run-id>/reelo-ohos-signed/hap/entry-default-signed.hap
hdc -t <ip:port> shell aa start -a EntryAbility -b io.github.ronglexie.reelo
hdc -t <ip:port> shell bm dump -n io.github.ronglexie.reelo
```

验收记录：

- [ ] 安装返回成功
- [ ] Bundle、versionCode、versionName 正确
- [ ] 签名身份和 Profile 正确
- [ ] 冷启动进入首页
- [ ] 截图和包信息已保存

## A03、F07、G06 首屏与内容视觉

- [ ] 冷启动记录首屏耗时
- [ ] 主推显示真实标题、题材、公开集数和续播入口
- [ ] 我的页面统计、存储说明和关于页版本正确
- [ ] 真实内容页面使用当前候选截图
- [ ] 记录网络失败、封面失败和重试状态

## E03、E05 播放控制

- [ ] 第 1 集首帧、画面、声音、真实时长和首帧耗时
- [ ] 第 2 集首帧、画面、声音、真实时长和首帧耗时
- [ ] 暂停和恢复
- [ ] 拖动到中间位置
- [ ] 拖回 0 秒
- [ ] 连续快进
- [ ] 上集、下集和跳集
- [ ] 末集边界提示
- [ ] 切集后旧音轨和旧事件已释放

## E07、E08 生命周期和网络

- [ ] 播放中切后台，再回前台
- [ ] 锁屏，再解锁恢复
- [ ] 退出播放页，再次进入
- [ ] 反复进入和退出不重复创建纹理
- [ ] 过期地址重新取址
- [ ] 弱网超时提示和重试
- [ ] 不可播内容错误提示
- [ ] 预取取消不影响当前播放

## F04 重启与数据保留

- [ ] 收藏、历史、追剧状态、搜索历史和播放偏好已记录
- [ ] 第二集超过 30 秒的断点已记录
- [ ] 覆盖安装后以上数据全部保留
- [ ] 重启后首页续播集数正确
- [ ] 续播位置误差不超过 2 秒
- [ ] 主动归零后保存为 0 秒

## E12、F12、G08、G09 多端验收

- [ ] 六档倍速音画速度正确
- [ ] 回退 15 秒和片头归零正确
- [ ] 两台设备导出和授权粘贴成功
- [ ] 冲突合并选择较新进度
- [ ] 重复导入预览为 0 项且不写入
- [ ] 平板旋转和分屏保持会话
- [ ] 二合一键鼠操作保持焦点
- [ ] 电视遥控启动、暂停、选集和返回

## 证据目录

建议保存到 `.tmp/device-acceptance-<date>/`，包含 `candidate.json`、安装前后包信息、播放与生命周期日志、片库日志和截图。任何一项失败都保留原始日志和截图，并在功能清单中保持“待验收”。
