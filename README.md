# DSH 随行

**把 DeepSeek Harness 带到 HarmonyOS NEXT 手机上。** 电脑端运行一个轻量 Host 桥接插件，手机端是原生 ArkTS / ArkUI 客户端。配对后可以查看任务进度、接收权限请求并直接回复、继续对话、查看并保存成果文件，并在任务完成或账户余额不足时收到系统通知。

当前版本：App **1.14.0** / 桥接 **1.14.1**（桥接协议 `v1`）。

> 隐私说明：仓库只保留通用源码和部署模板，不包含真实服务器地址、自有域名、路由器地址、内网地址、管理密钥、设备 token 或真实对话截图。配置文件中的主机名和网络标识均为占位符或软件运行必需的本地回环值。

## 功能

- **任务总览**：当前与历史任务、状态筛选、运行阶段、待办进度。
- **手机优先审批**：DSH 工具权限请求优先发到手机；可允许一次或拒绝，超时后交回电脑端原有流程。
- **实时任务进度**：运行耗时、当前工具活动的用户可见摘要与思考状态计时；不传输思考正文、命令参数或工具结果。
- **对话**：只展示真实用户输入和非空助手文本，支持分页读取更早消息、继续发送文本及受控图片附件。
- **成果与文件**：列出明确交付的成果和工作区记录中的改动文件，支持鉴权下载和手机保存；不暴露电脑绝对路径。
- **本地通知**：任务完成/失败/需关注，以及权限请求；点击通知强制刷新并打开最新任务内容。
- **低余额提醒**：电脑端定时读取真实钱包余额，低于可配置门槛时提醒；持续不足有冷却时间，恢复或关闭后撤销。仅保存余额、阈值、状态和时间，不保存账户凭据。
- **会话统计条**：手机对话输入区上方显示与 DSH 桌面端同口径的轮/步数、输出速度 `tok/s`、累计 token、缓存命中率和上下文占用百分比。
- **1.14.1 桥接热修复（手机端无需重装）**：DSH 选择模型后会追加持久的 `model/selection` 事件，而旧的 `request/header` 仍描述上一次实际请求的模型；1.14.0 只读后者，导致界面看起来改完又回到旧模型。桥接现在优先读取最新的 `model/selection`，所以选择后下一次快照/轮询立即回显新模型名、版本徽标与推理档位；模型菜单也按当前已选提供商排序并去重。权限/Craft 写入接口不变；真实手机的任务已回读为所选的 `DeepSeek-V4.1-Flash High` 和 `深度模式`。
- **1.14.0 可交互运行时状态条**：上述状态现在都可从手机修改。点权限打开设置面板选择只读/工作区可写/完全权限/自动；点“桥开/关”直接切换 Craft MCP 桥；点“净室/深度模式”直接切换并等待插件排空；点模型或版本徽标打开设置面板，选择模型及 Off/Low/High/Max 推理档位。修改经手机的设备鉴权调用桥接，桥接再调用 DSH `permissionPresets`、`sessionController.selectModel` 与 Craft 插件本机鉴权 API，并写审计、刷新界面；失败会显示原因，原状态不变。
- **1.13.0 运行时状态条**：在统计条上方新增与桌面工具栏对应的状态——当前权限预设（如完全权限）、Craft 插件 MCP 桥开/关、净室/深度模式、模型版本徽标（如 1214）、模型显示名与推理档位（如 DeepSeek-V4.1-Flash High）。权限取当前会话 preset，模型/档位取会话请求配置，Craft 开关与模式只读其本机状态文件；不执行插件管理操作。
- **1.12.1 清理**：删除三个无调用者的页面包装方法、不再使用的 `CountsModel` 导入、无用接口 `ApiErrorDto` 以及两个遗留的模拟器/审批开发脚本；功能与协议不变。
- **语音与截图**：语音转文字填入输入框，发送前可编辑；可从相册选图发送。

## 目录

```text
dsh-mobile/
├─ harmony/                  HarmonyOS NEXT 原生客户端（ArkTS / ArkUI）
│  └─ entry/src/main/ets/
│     ├─ pages/              ArkUI 展示、交互与状态编排
│     ├─ services/           API、SSE、凭据、通知、语音等外部适配
│     ├─ domain/             无 I/O 的任务与成果规则
│     ├─ utils/              纯格式化工具（零导入）
│     └─ model/              DTO、页面模型、归一化契约
├─ bridge/                   DeepSeek Harness Host 插件（Node.js ESM）
│  ├─ src/
│  │  ├─ bridge.js           应用编排、快照与审批用例
│  │  ├─ dsh-tasks.js        DSH 主机适配器
│  │  ├─ domain/             无状态事件→视图规则
│  │  ├─ http-server.js      HTTP / SSE 传输层
│  │  ├─ store.js            持久化
│  │  └─ protocol.js         协议、脱敏、随机配对码
│  ├─ tests/                 行为测试
│  └─ bin/                   本机管理 CLI
├─ tools/check-architecture.mjs  可执行依赖守卫
├─ docs/ARCHITECTURE.md      分层架构与依赖边界
├─ releases/                 未签名 release HAP 产物
└─ README.en.md              英文概要
```

详细依赖图、各层约束和后续路线见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。

## 电脑端桥接

### 运行要求

- 支持插件机制的 DeepSeek Harness 桌面端
- Node.js 22 及以上
- 公网使用时需要由你自行准备受信任 HTTPS 的入口；桥接默认只监听本机回环地址

### 检查本机状态

桥接运行后，可用随包 CLI 检查。Windows PowerShell：

```powershell
cd bridge
.\bin\dsh-mobile-admin.cmd status
```

健康检查只需访问你配置的桥接入口的 `/health`。示例响应：

```json
{"ok":true,"service":"dsh-mobile-bridge","protocol":1,"version":"1.14.1"}
```

### 配置

插件配置入口在 `bridge/cordis.patch.yml`，默认是安全的本地监听示例：

```yaml
- insert:
    - id: dsh-mobile-bridge
      name: '@local/dsh-mobile-bridge'
      config:
        listenHost: 127.0.0.1
        listenPort: 39421
        basePath: ''
        approvalFallbackMs: 45000
        pollIntervalMs: 15000
        maxSessions: 24
        maxHistoryTurns: 8
```

常用配置项：

- `listenHost` / `listenPort`：监听地址与端口。只有明确需要由独立反向代理转发时才调整；默认回环监听最安全。
- `publicBaseUrl`：手机可访问的 HTTPS 基址，供手机端配置；仓库不提供真实值。使用通用占位符 `https://YOUR_PUBLIC_HOST:39421` 说明格式。
- `trustProxyHeaders`：仅当受控反向代理会覆盖并传入可信的原协议头时启用。不要直接暴露无 TLS 的非回环监听。
- `basePath`：可选路径前缀，必须与反向代理配置匹配。
- `approvalFallbackMs`：手机未响应时交回电脑端的等待时间。
- `maxSessions` / `maxHistoryTurns`：任务清单与每任务历史待办保留上限。

### 公网部署模板（无真实地址）

1. 把桥接服务放在受信任 HTTPS 反向代理之后，反向代理与应用之间可使用受控内网或本机连接。
2. 保持 **SSE 不缓冲**：关闭代理缓冲与压缩，设置足够长的读取超时。
3. 将代理后端指向桥接监听端口；如果代理在另一台主机上，按实际拓扑设置 `listenHost`，并加主机防火墙限制来源。
4. 配置 `publicBaseUrl` 为你自己的 HTTPS 入口；不要把管理入口暴露到公网。
5. 手机连接时填写同一个 HTTPS 入口，再输入电脑端生成的一次性配对码。

**不要**使用路由器管理地址作为 App 服务器地址，也不要把桥接管理端口、SSH、路由器管理页面或桥接默认监听端口直接开放给整个互联网。管理接口仍只接受本机回环来源；如果部署在另一台代理之后，公网访问管理接口应返回拒绝。

### 安全边界

- 手机与桥接之间的应用数据需要 Bearer 设备 token；非回环来源默认要求 HTTPS，除非显式选择不安全的局域网调试模式。
- 配对码一次性、短时有效、规范化后生成；设备可单独撤销。
- 手机只获得任务标题、会话状态、可显示对话、受控成果文件清单与有限附件读取能力，不能指定任意主机路径。
- 工具调用摘要会脱敏并受限长；不返回推理正文、命令参数全文或工具结果全文。
- 状态、设备、审计和 token 属本机私有数据，不属于仓库；`.gitignore` 已忽略桥接运行状态、构建产物和缓存。

## 手机端

- HarmonyOS NEXT 原生 ArkTS / ArkUI，工程位于 `harmony/`。
- 用 DevEco Studio 打开工程，配置你自己的签名后执行 debug 或 release 构建。
- 模拟器或真机需要改为你自建且可访问的 HTTPS 桥接入口。
- `releases/` 内是未签名 release HAP，仅用于产物校验或自行签名；不能直接替代正式签名包分发。

### 手机端配置要点

1. 先确认桥接 `/health` 正常。
2. 电脑端生成一次性配对码。
3. 手机填写你的 HTTPS 桥接入口和配对码，选择本次设备名称。
4. 授予通知权限后可在后台接收任务完成与权限请求通知。
5. 语音输入需要麦克风权限；发送图片需要系统图片选择器授权。

## 测试与架构守卫

```powershell
cd bridge
npm test
npm run check:architecture
```

- **桥接行为测试**：38 项，覆盖协议、审批队列、余额提醒、任务/对话/进度/统计投影、文件与下载边界、HTTP 鉴权与 SSE。
- **架构守卫**：扫描桥接与手机端源码的静态导入，强制依赖向内、领域层无基础设施依赖，并检测本地模块循环依赖。当前结果为 23 个源码模块、30 条本地依赖、0 违规、0 循环。
- 手机构建需要 DevEco Studio / hvigor 及其 SDK；不在桥接 Node 测试范围内。

## 版本与产物校验

- 版本：**1.14.0**
- HarmonyOS `versionCode`：**1120100**
- 桥接协议：**v1**
- release HAP：`releases/DSH-Suixing-1.14.0-harmony-release-unsigned.hap`
- 大小：**537,681 字节**
- SHA-256：`35dc957a1302ec1b4cd3f1829e3bcd3d7f213f939bfbf7c2c131bf6b805b1eaa`

本次发布前已清除真实网络地址、自有域名、服务器/路由器标识、历史部署日志与截图，并重写 Git 历史，旧提交不再保留。代码中仅保留软件运行必需的本机回环监听和测试用保留示例地址。

## 许可

本仓库为私有项目，未声明开源许可证。
