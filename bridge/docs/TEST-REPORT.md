# DSH 随行 · 验证报告（脱敏版）

本报告只保留可复现的功能与构建结论。真实部署网络地址、自有域名、路由器/主机标识、历史部署日志、账号相关值、设备标识和真实对话截图已从仓库与 Git 历史移除。

## 1. 版本和产物

| 项目 | 值 |
|---|---|
| 应用版本 | `1.15.1` / versionCode `1150100` |
| 桥接版本 | `1.15.0`，协议 `v1` |
| HarmonyOS 模式 | release / 未签名 |
| 最终 HAP | `releases/DSH-Suixing-1.15.1-harmony-release-unsigned.hap` |
| HAP 大小 | 540,469 字节 |
| SHA-256 | `bd3ea11eaa40f5a01b9b656feb5369a3cbe60ef6d253097a9973bf35173cee1c` |
| 权限 | INTERNET、MICROPHONE |

`/health` 正常响应包含：

```json
{"ok":true,"service":"dsh-mobile-bridge","protocol":1,"version":"1.14.1"}
```

## 2. 自动化验证

- 桥接行为测试：**39/39 通过**（`npm test`）。
- 架构适应度检查：**PASS**，23 个源码模块、30 条本地依赖、0 违规、0 模块环（`npm run check:architecture`）。
- HarmonyOS debug 构建：成功。
- HarmonyOS release 构建：成功；解包 10 个条目，无损坏项；`module.json` 验证版本、模式与非调试标志。
- 源码中的个人网络标识扫描：真实部署地址、自有域名、服务器/内网地址、IPv6 前缀与相关日志均已清除；仅保留软件运行必需的回环监听和测试保留地址。

桥接测试覆盖：

1. 配对码规范化与一次性验证、设备撤销、Bearer 授权、来源与 HTTPS 边界。
2. 审批队列的允许一次、拒绝、超时与回退。
3. 任务清单、待办历史、会话消息提取、运行活动摘要与逐轮状态。
4. 成果文件边界、下载授权、路径脱敏与分页。
5. 新建任务、继续对话、停止任务与消息幂等。
6. 余额监测、提醒阈值、冷却、恢复与关闭。
7. 会话统计：轮/步数、decode TPS、总 token、缓存命中、上下文占用。
8. 分层依赖方向和循环依赖检查。

## 3. 功能回归摘要

以下功能曾通过构建、桥接行为测试或模拟器交互验证：

- 手机配对、连接状态、断开与重新配对。
- 任务列表、状态筛选、实时进度与工具活动的用户可见标签。
- 权限请求在手机上的允许、拒绝、超时与电脑端回退。
- 对话分页、发送、停止、图片附件与受控文件下载。
- 系统通知权限、后台通知、点击后刷新最新快照/对话/余额。
- 低余额设置、通知、恢复撤销与持久化冷却。
- 手机端会话统计状态条，读数随新步骤实时变化。
- 手机端分层解耦后的 debug 与 release 编译，以及桥接 39 项测试。

## 4. 验证边界

- 真机上的最终签名与厂商系统差异需由设备方的签名包验证；本仓库的 release HAP 未签名。
- 1.15.1 手机端下载修复：模拟器安装1.15.0 release复现真机56.2MB APK同一报错；桥接真实HTTP下载200、58,919,683字节成功，确认问题是HarmonyOS普通缓冲`request()`的响应体上限（SDK文档：API23前5MB、API23起50MB）。1.15.1改用`requestInStream`+`dataReceive`逐块写私有缓存，系统保存界面确认后按1MiB缓冲区read/write复制到目标URI，校验字节数并finally删除缓存。模拟器debug实测成功进入“将文件保存至 Download”，确认后按钮显示“已保存”，文件管理器列出`app-app-universal-debug.apk`为58919683字节，与源一致，无`.part`残留；最终release构建成功。
- 1.15.0 文件传输无固定上限：`readAllBytes`以1MiB范围读取起，遇到DSH单范围too-large自动减半直到最小64KiB，循环按实际字节推进到EOF；手机下载readTimeout=0。新增单测用33MiB+123字节模拟验证34个范围块完整重组。真实DSH任务文件`app-app-universal-debug.apk`（58,919,683字节，旧逻辑会报32MB上限）经桥接HTTP实际下载：HTTP200、收到58,919,683字节、耗时0.52秒、ZIP魔数正确。安全核验未放宽。
- 1.14.1 修复“改完仍显示旧模型”：真实手机审计显示多次 runtime_model_changed 已成功，但持久化日志先出现多条 `model/selection`，最新为 `deepseek-official/deepseek-flash/high`，其后没有新的请求头；旧逻辑只读上一次 `request/header` 仍为之前实际调用的模型，故回显错误。新增模型选择事件优先读取与回归断言；真实手机任务回读 `provider=deepseek-official,id=deepseek-flash,name=DeepSeek-V4.1-Flash,effort=High,effortId=high,badge=1214`、Craft `mode=deep`。真实手机任务的当前权限幂等提交也成功。模型选项由32条去重后按所选提供商排首位，首个为 DeepSeek-V4.1-Flash。App 1.14.0 的轮询/快照直接获得修复，无需重新安装。
- 1.14.0 可交互运行时状态条：权限/模型通过DSH原生服务、Craft通过其本机Bearer接口。真实桥接验证：选项接口返回4个权限预设及去重后的模型目录；幂等提交当前权限与 deepseek-account/deepseek-flash/high 成功；Craft桥真实关→开、净室→深度→净室均成功并恢复原状态。最终release模拟器真实点击：权限打开运行时设置面板；MCP桥“关闭”后手机立即显示已关闭，再点“开启”恢复；点击当前模型卡片后桥接审计记录 runtime_model_changed 且面板关闭、状态条保持 High。新增39/39测试通过，release版本1140000。
- 1.13.0 运行时状态条：新增 `runtime-presenter` 与 `craft-status` 单元测试，桥接共37/37通过。真实 debug 包在模拟器对话页显示 `完全权限 · 桥 开 · 净室模式 · 1214 DeepSeek-V4.1-Flash High`，与桌面工具栏一致；截图未纳入仓库。最终 release 构建成功并校验版本1130000/release/非调试。
- 本报告不包含任何真实部署地址、凭据、设备 token 或服务器/路由器管理材料。
