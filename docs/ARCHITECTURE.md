# DSH 随行 · 分层架构与依赖边界

本文记录 1.12.x 的依赖梳理与分层解耦；1.13.0 新增运行时状态条的纯领域 presenter 与 Craft 状态适配器；1.14.0 增加其写入侧窄接口（DSH permission/model、Craft authenticated local API），仍由桥接编排与HTTP鉴权围栏控制。目标不是增加功能，而是让 **协议/领域规则、外部适配、传输和 UI** 的变化不再互相牵扯，同时保持 HTTP/SSE 协议、手机 UI 行为和既有测试完全兼容。

## 1. 梳理结论：此前的耦合热点

| 模块 | 重构前规模 | 主要问题 | 本次处理 |
|---|---:|---|---|
| `bridge/src/dsh-tasks.js` | 1086 行 | DSH 适配器同时包含消息/进度/统计的纯展示规则 | 抽出 `domain/conversation-presenter.js`；任务源保留兼容再导出，旧调用与测试不用改导入路径 |
| `bridge/src/protocol.js` | 混有加密与文本处理 | 纯领域若直接依赖 protocol，会间接带上 `node:crypto` | 抽出无依赖 `text.js`；只剩 `truncateText` 是共享文本能力 |
| `harmony/.../pages/Index.ets` | 5541 行 | ArkUI 组件内同时放任务状态机、成果分组、统计格式化和大量页面状态 | 纯规则/格式化移到 `domain/`、`utils/`，页面只保留 `@State`、事件编排、ArkUI 构建和主题映射 |
| `model/Models.ets` | 683 行 | 手机数据契约都集中在这里 | 保留为共享契约层；它不依赖 kit/services/pages，domain 与 services 可以共同使用而不形成反向依赖 |

数量只是症状，真正的约束是：**状态只能由编排层拥有，领域规则必须无 I/O、传输格式必须稳定、基础设施细节不能泄漏进 UI。**

## 2. 重构后的依赖方向

```mermaid
flowchart TB
  subgraph Bridge["电脑端桥接（Node ESM）"]
    IDX["index.js<br/>组合根"] --> HTTP["http-server.js<br/>HTTP/SSE 传输"]
    IDX --> BR["bridge.js<br/>应用编排 / 快照"]
    IDX --> BM["balance-monitor.js<br/>余额监测应用服务"]
    IDX --> ST["store.js<br/>持久化适配"]
    HTTP --> PR["protocol.js<br/>协议契约 + 安全工具"]
    BR --> PR
    BR --> TS["dsh-tasks.js<br/>DSH 主机适配器"]
    BM --> ST
    TS --> DOM["domain/conversation-presenter.js<br/>纯事件→视图模型"]
    DOM --> TXT["text.js<br/>无依赖文本工具"]
    PR --> TXT
  end
  subgraph Mobile["鸿蒙手机（ArkTS / ArkUI）"]
    UI["pages/Index.ets<br/>展示与状态编排"] --> SVC["services/*<br/>API / SSE / 凭据 / 通知 / 语音"]
    UI --> RULES["domain/TaskRules + ResultRules<br/>纯业务规则"]
    UI --> FMT["utils/Format.ets<br/>纯格式化"]
    UI --> MODEL["model/Models.ets<br/>共享 DTO / UI Model + 归一化"]
    SVC --> MODEL
    RULES --> MODEL
    RULES --> FMT
    SVC --> KITS["@kit.NetworkKit / CoreFileKit / NotificationKit ..."]
  end
  BR -. "HTTP JSON / SSE（协议 v1）" .-> SVC
```

### 2.1 电脑端桥接

| 层 | 文件 | 职责 | 允许依赖 |
|---|---|---|---|
| 组合根 | `index.js` | 读取配置、创建对象、注册 DSH 生命周期与定时器 | 所有内层；仅这里知道具体实现如何拼起来 |
| 传输层 | `src/http-server.js` | 路由、HTTP 状态码、Bearer/Origin/HTTPS 校验、限流、二进制下载、SSE | 应用服务、协议、Node HTTP |
| 应用层 | `src/bridge.js` | 任务/审批/余额提醒的应用用例、快照版本与事件发布 | 任务源、持久化、协议；不处理 HTTP |
| 应用服务 | `src/balance-monitor.js` | 低余额状态机、提醒冷却、设置更新 | 注入的余额读取函数与 store；不直接碰 HTTP |
| 主机适配 | `src/dsh-tasks.js` | 把 DSH `sessionController/sessionProjections/workspaceChanges/attachments/deepseekAccount` 转成手机可消费数据 | DSH 注入上下文、纯领域、文本工具 |
| 领域层 | `src/domain/conversation-presenter.js` | 事件 → 可显示消息/附件引用/运行进度/统计指标 | 仅 `text.js`；无 Node API、无 ctx、无状态 |
| 基础能力 | `src/text.js` | 文本截断 | 无 |
| 协议/安全 | `src/protocol.js` | 版本、工具标签/脱敏、配对码、哈希/随机数；再导出 `truncateText` | Node crypto、text |
| 持久化 | `src/store.js` | 设备、审计、运行时状态原子落盘 | Node fs |
| 纯队列 | `src/approval-queue.js` | 待审批计时与一次性决定状态机 | 注入时钟/回调，无 HTTP |

**关键反转：** `bridge.js` 原来负责一切，现在余额监测通过构造参数读取余额和回调 `requestRefresh`；HTTP 仅调用应用对象。领域 presenter 不读取 DSH 上下文，只接收普通事件数组和布尔值，所以测试可不启动 DSH。

### 2.2 鸿蒙手机

| 层 | 文件 | 职责 | 依赖规则 |
|---|---|---|---|
| 平台入口 | `entryability/EntryAbility.ets` | 接收通知 Want、加载页面 | 平台 kit |
| 展示/编排 | `pages/Index.ets` | `@State`、生命周期、交互事件、ArkUI builder、转调服务/领域函数 | 可向内依赖 model/utils/domain/services |
| 服务适配 | `services/ApiService`、`SyncService`、`StorageService`、`NotificationService`、`VoiceInputService` | HTTPS REST、SSE、凭据持久化、系统通知、语音识别与录音 | 只依赖 model/utils 和平台 kit；禁止依赖 pages/domain |
| 领域规则 | `domain/TaskRules.ets`、`domain/ResultRules.ets` | 任务阶段/筛选、成果分组、增删行数、徽标/元信息/按钮标签 | 仅 model、utils；禁止 kit/HTTP/页面 |
| 纯工具 | `utils/Format.ets` | 时间、大小、ID、TPS、token 缩写、阈值、进度计时格式 | **零导入、零状态、零 I/O** |
| 共享契约 | `model/Models.ets` | DTO、页面模型、归一化函数 | 保持轻依赖；禁止 kit/services/pages/domain |

`TaskRules.resolveTaskPhase` 现在是唯一的任务阶段判定来源。颜色和中文标签仍在 UI 展示层（它们属于设计决定）；判断条件不再埋在页面方法里。`ResultRules` 同样独立拥有“已编辑/交付”的纯规则，而文件选择、下载和保存仍是服务/平台职责。

## 3. 本次具体改动

### 桥接端
- 新增 `bridge/src/domain/conversation-presenter.js`：迁出对话消息提取、工具活动进度、整段会话统计口径与缓存命中格式化；全部保持为纯函数。
- 新增 `bridge/src/text.js`：`truncateText` 的唯一实现；`protocol.js` 再导出，历史导入保持兼容。
- `dsh-tasks.js` 从 1086 行降到约 860 行；`conversationMessagesFromEvents`、`conversationProgressFromEvents`、`sessionMetricsFromProjections` 由 `dsh-tasks.js` 兼容再导出，既有测试不改导入。
- HTTP 路由、返回 JSON 字段、SSE 协议、状态持久化格式均不变。

### 手机端
- 新增 `utils/Format.ets`（65 行）：原在 `Index.ets` 顶层的纯函数和统计/阈值/进度格式算法移入此处。页面调用同名导入，没有行为变化。
- 新增 `domain/TaskRules.ets`（42 行）：`resolveTaskPhase`、`matchesTaskFilter`、`filterTasks`、`countTasks`。
- 新增 `domain/ResultRules.ets`（72 行）：交付/改动文件分组、可见前四项、新增/删除行总数、编辑路径回退、文件徽标、元信息、操作按钮标签。
- `Index.ets` 的对应方法保留为薄委托（或去重导入），不再在 UI 内重新实现业务条件；5541 → 约 5427 行（第二轮又删除3个无调用者的包装方法和无用导入/接口）。**没有把所有 UI 都拆完**：5 千多行 ArkUI builder 仍是展示层单文件，这是下一步组件化对象，不是业务规则/传输层混杂。

## 4. 可执行的依赖守卫

`dsh-mobile/tools/check-architecture.mjs` 是零依赖 Node 脚本，扫描桥接 `src/*.js` 与手机 `ets/**/*.ets`：

1. 解析静态 import/export 的本地模块，检查目标存在；
2. 强制桥接 `domain` 不导入 Node 运行时/HTTP/store，仅允许同域或 `text.js`；
3. 强制手机 `utils` 零 kit/状态依赖，`domain` 不依赖 kit/services/pages，`services` 不依赖 pages/domain，`model` 不依赖 kit/services/pages/domain；
4. 对本地依赖图做三色 DFS，发现循环依赖立即失败。

运行：

```powershell
cd dsh-mobile/bridge
npm run check:architecture
# 或：node ..\tools\check-architecture.mjs --json
```

当前结果：**PASS**（23 个源码模块、30 条本地依赖、0 违规、0 循环）。架构检查不替代运行时测试；另有 `npm test` 的 38 项行为测试与 Harmony 构建/模拟器回归。

## 5. 兼容性与后续边界

- 对外协议保持 `v1`，现有手机配对设备无需重新配对。此次是内部结构整理，不应要求重建任何 token。
- `Models.ets` 仍是共享契约的聚合入口，适合作为后续按领域拆分 DTO 的起点；当前为避免 ArkTS 再导出与 UI 导入回归，不在此轮强行拆成多文件。
- `dsh-tasks.js` 的 DSH 适配和 `http-server.js` 的路由仍是较大的内聚文件；进一步可按 HTTP route group / DSH adapter（tasks、conversation、files、account）拆分，但需同步扩展 fixtures，收益低于本轮先隔离纯规则。
- 第二轮死代码清理：`Index` 删除 `restartSync`、`completedTaskCount`、`taskMatchesFilter` 包装；删除未使用的 `CountsModel` 导入、`ApiErrorDto`、`tools/emulator-approve-driver.mjs` 与 `bridge/tests/live-phone-simulator.mjs`。公共协议/测试所需导出保留。
- 下一步推荐：把 `Index` 的 TaskTab、ConversationView、Mine/Notification、NewTask/Preview 拆成独立 ArkUI 组件，状态和外设调用通过 props/回调注入，逐步把编排逻辑迁入无 ArkUI 依赖的控制器；每次拆分都以现有 38 项桥接测试 + 双构建 + 模拟器通知/对话回归为门槛。
