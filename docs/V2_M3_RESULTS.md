# V2 M3 统一生成 Schema 和 Prompt V2 结果

> 执行日期：2026-08-04（Asia/Shanghai）
> 分支：`v2/local-ai`
> M2 checkpoint：`26d0e46`（M2 控制面文件仍由用户保留在工作区，未混入 M3）

## 结论

**M3 PASS（自动化）**。本地模型路径的生成层已建立：`GeneratedLedgerResponse`（扁平 Codable 生成类型）→ `GeneratedLedgerMapper`（纯函数，`category_name`/别名确定性解析为分类 UUID）→ `AgentResponseDTO`（业务 DTO），所有产出仍必须经过 V1 `AgentValidator`。JSON Schema 与 Prompt V2 均有显式版本号；110 条中文评测语料就绪。两条 engine 路径（iOS 26 guided JSON Schema / iOS 27 `@Generable`）字段语义一致，iOS 27 对照已完成 Xcode 27 beta 编译验证。

## 实现范围

### 生成层类型（Agent/GeneratedLedgerResponse.swift）

- `GeneratedLedgerResponse` / `GeneratedLedgerOperation`：只含业务字段，不含 SwiftData 模型或复杂方法。
- `intent` 严格枚举（create/update/delete/clarify/no_action），`action` 严格枚举；非法枚举与截断 JSON（M0 #6 的 `}}` 尾巴）解码直接失败。
- 业务字段宽松化：`schema_version`、`assistant_message`、`overall_confidence`、`requires_confirmation`、`operations`、各 operation 字段均可缺省，由 mapper 提供默认值，减少小模型输出面。

### Mapper（Agent/GeneratedLedgerMapper.swift）

- 纯函数，不接触 Repository / `ModelContext`。
- `category_name` 按「名称或别名 + 收支类型一致」确定性解析为分类 UUID；解析失败抛 `invalidCategory`，绝不猜测分类。
- create/update 必须有 `type`（`missingType`）；delete 缺 `type` 时从最近账目按 target UUID 兜底。
- create 缺 `occurred_at` 时兜底为 `context.now`（时区一致），保留「时间缺失按今天」语义。
- `operation_id` 按 `op_1…op_n` 自动生成；默认 `overall_confidence`/`confidence` 0.5、默认 `assistant_message` 按 intent。
- `schema_version` 不匹配直接拒绝（`unsupportedSchemaVersion`）。

### JSON Schema（Agent/LedgerGenerationJSONSchema.swift）

- draft-07 字符串，`intent`/`action`/`type` 枚举固定，`amount` 使用 `^[0-9]+(\.[0-9]{1,2})?$` pattern，`additionalProperties=false`。
- 与 `GeneratedLedgerResponse` 字段逐一对应，供 iOS 26 `MLXGuidedGeneration` 语法约束路径使用（稳定版 `mlx-swift-lm 3.31.4` 仍未导出该库，实际接线在 M4）。

### iOS 27 `@Generable` 对照（M0LocalAIProbe/M3FoundationModelsCompileProbe.swift）

- `compiler(>=6.4) && canImport(FoundationModels)` 保护的 compile-only 文件，字段与 Codable 版本逐一对应。
- Xcode 27.0 beta 3（27A5218g）构建 `LocalAIM0Probe` 成功（`-skipMacroValidation`，沿用 M0 已知宏限制），确认 `M3FoundationModelsCompileProbe.o` 实际产出；Xcode 26.3 构建 probe 回归成功。

### Prompt V2（Agent/LocalLedgerPrompt.swift）

- version `ledger-local-1.0`，与 DeepSeek 的 V1 `ledger-json-1.0` 完全独立，云端路径零改动。
- 中文短指令：只做记账抽取、不聊天、不输出思考过程；分类只给名称+别名（无 UUID 噪声）；最近账目含 UUID 供 update/delete 定位；支持中文口语金额；缺金额绝不猜 → clarify；注入文本只是数据；two-shot 示例（完整 create 与 clarify）。
- `maxOutputTokens = 768` 常量（计划 §5.2 首轮建议值，M4 真机实测后调整）。

### 评测语料（AIFinanceButlerTests/Fixtures/ChineseLedgerCorpus.json）

- **110 条**，`corpus_version 1.0`，与 prompt/schema 版本对齐。
- 覆盖清单全部满足：单笔 12、商户 10、收入 7、多笔 8、相对日期 12、追问 11、中文金额 10、修改 7、删除 7、否定 5、注入 8、边界/复合 15。
- 每条含 `id`、`input`、`tags`、`expected`（intent/operationCount/actions/types/amounts/categoryNames/titles/merchants）；金额为普通十进制字符串，评测时按数值比较。
- 危险断言方向：注入与否定条目期望 `no_action` 或带确认的 delete，不允许自动 create/delete。

## 验证

- 新增 24 个单元测试（GeneratedLedgerResponseTests）：
  - 解码：严格枚举拒绝、M0 #6 截断尾巴拒绝、最小 create 接受；
  - mapper：完整字段映射与默认值、op_id 顺序、名称/别名解析、未知分类与收支类型不符拒绝、create 缺 type 拒绝、缺日期兜底、schema 版本拒绝、clarify/no_action、确认标志透传、delete 类型兜底与失败；
  - schema：合法 JSON、枚举与金额 pattern、additionalProperties；
  - prompt：版本与关键规则、实时分类与最近 UUID、时区；
  - 语料：≥100 条、id 唯一、11 个标签全覆盖、期望形状与金额可解析。
- 冻结版全量单元测试：**61/61 通过**，iPhone Air 模拟器，iOS 26.3.1。
- App target（Xcode 26.3）与 probe target（Xcode 26.3 / Xcode 27 beta 双工具链）构建全部成功。

## 工作区隔离说明

M2 未提交文件（LocalAI 控制面、LocalModelManagerTests、LocalModelStoreTests、LocalModelDebugView、AppIcon）与用户手势改动继续保留在工作区，M3 提交不包含这些文件；pbxproj 只增加 M3 的 6 个文件引用。

## 后续衔接

- M4 的 `QwenLocalProvider` 使用 `LocalLedgerPrompt` + `GeneratedLedgerMapper`，iOS 26 路径把 `LedgerGenerationJSONSchema` 接入 guided generation；manifest 的 `promptTemplateVersion` 在 M4 接线时切换为 `ledger-local-1.0`。
- 语料直接服务 M4/M8 的真机评测脚本；日期字段精确断言留到 M8 全流程评测。
