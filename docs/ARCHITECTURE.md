# Architecture

## 模块边界

### Domain

- `LedgerTransaction`、`LedgerCategory`、`AgentTurn` 属于 SwiftData V1；V2 新增 `ConversationRecord`；V3 新增独立的 `ConversationDebugPayload`，保存实际提示词与 API 原始响应。各版本通过轻量迁移保留既有账本。
- 金额真值为 `Int64 amountMinor`，`MoneyCodec` 负责十进制字符串与分之间的严格转换。
- 收支方向由 `TransactionKind` 表达，金额本身始终大于 0。

### Data

- `TransactionRepository` / `CategoryRepository` 是 Feature 与持久化之间的边界。
- `SwiftDataLedgerRepository` 负责查询、实时汇总、分类类型校验、请求幂等和批量 create 的全有/全无保存。
- `CategoryCatalog` 通过 37 个稳定 UUID 幂等初始化默认分类。
- `BackupService` 在导入前完成 schema、金额、标题和分类引用的全量预检，再一次保存。

### Agent

```text
Composer 文本
  → AgentContextBuilder（当前时间、时区、实时启用分类、最近 10 条摘要）
  → AIProviderRegistry（ProviderSelection / Availability / FallbackPolicy）
  → AIProvider（Mock、DeepSeek；后续接入本地 provider）
  → ProviderExecutionResult
      ├→ AgentResponseDTO（纯业务输出，schema_version=1.0）
      └→ ProviderExecutionTrace（provider / model / path / latency / raw output）
  → AgentValidator（金额 / 日期 / UUID / 分类类型 / 目标存在性）
  → LedgerAgent 确认策略
  → Repository 写入
  → Composer 成功卡、滚动定位、撤销
```

Provider 不能拿到 `ModelContext`，也不能直接写数据库。模型给出的 confidence 只是输入之一，不能绕过确定性规则。

新安装默认 `automatic`，但自动模式默认禁止云端回退；只有用户显式授权后才会把 DeepSeek 加入候选。手动选择本地 provider 时，失败不会静默上传到云端。旧 `demo` / `deepSeek` UserDefaults 原值迁移后保持不变。

### Features

- `LedgerHomeView`：按月筛选、按日分组、搜索、手动编辑与悬浮 Composer。
- `ComposerPanel`：UI 状态机和短期澄清上下文，不保存隐藏思考；用户原话与为追问拼接的实际提示词分开传递。
- `AnalyticsView`：从 SwiftData 明细即时派生趋势、构成、排行和对比。
- `SettingsView`：分类、AI、备份、隐私和演示数据。

## Composer 状态机

```text
idle → interpreting → posted ──undo──→ undone ──redo──→ posted
                  ├→ clarify → interpreting
                  ├→ confirm → posted / cancelled
                  └→ failed → retry / manual
```

离开页面会取消网络 Task。发送期间按钮禁用；数据库另用 `clientRequestID` 防止重试或竞态产生重复账目。

## 一致性与撤销

- 多笔 create 在验证全部 operation 后一次 `ModelContext.save()`。
- update/delete 只允许一次处理一条，避免跨多实体的半完成状态。
- create 的撤销记录新 UUID；update/delete 的撤销保存操作前 `TransactionDraft` 快照。
- create 现在保存完整快照，支持撤销后反撤销；状态卡只有点击“完成”或 App 进入后台后才收起。
- 类别被并发停用时，执行前验证会失败，不会静默改用其他分类。

## 线程模型

SwiftData `ModelContext`、Repository、`LedgerAgent` 和 UI 环境均隔离在 `MainActor`。DeepSeek 的 URLSession 请求以 `async/await` 运行并支持取消；返回后才回到 MainActor 执行验证与写入。
