# V2 M1 Provider 契约与 Registry 结果

> 执行日期：2026-07-20（Asia/Shanghai）
> 分支：`v2/local-ai`
> M0 checkpoint：`ab3275b`

## 结论

**M1 PASS**。Provider 返回值已改为业务 DTO 与执行 trace 分离的 envelope；DeepSeek、Mock、`LedgerAgent`、设置迁移和错误 raw output 均已迁移。Registry 明确执行自动选择与回退策略，默认不允许自动上传云端。

## 实现范围

- 新增 `ProviderExecutionResult`、`ProviderExecutionTrace` 和五种 `ExecutionPath`。
- `AgentResponseDTO` 删除调试用 `rawAPIResponse`，恢复为纯业务 schema。
- DeepSeek 成功与失败均生成 provider/model/path/latency/token/raw output trace；HTTP 请求参数保持 V1 不变。
- Mock 的确定性业务输出保持不变，原始 JSON 改存 trace。
- `LedgerAgent` 通过 `AIProviderRegistry` 解析 provider，并在成功、确认和失败路径保留已有对话调试 raw output 行为。
- 新增 `ProviderSelection`、`FallbackPolicy`、Registry registration/availability/factory/resolution。
- `ProviderMode` 增加 `automatic / localQwen / appleSystem / deepSeek / demo`。

## 设置迁移与隐私矩阵

| 输入状态 | M1 结果 |
| --- | --- |
| 旧值 `demo` | 保持 `demo` |
| 旧值 `deepSeek` | 保持 `deepSeek` |
| 无旧值 | 新安装默认 `automatic` |
| 未知旧值 | 迁移为 `automatic` 并写回规范值 |
| `automatic` + 未授权云端 | 只尝试 `localQwen → appleSystem` |
| `automatic` + 已授权云端 | 尝试 `localQwen → appleSystem → deepSeek` |
| 手动 `localQwen` | 只尝试本地 Qwen，不静默回退 |
| `demo` | 仅显式选择或测试使用，不参与真实自动选择 |

## 验证

- 当前工作区单元测试：24/24 通过。
- 当前工作区排除两条已知手势失败后的完整套件：30/30 通过，iPhone 17 Pro Max 模拟器，iOS 26.3.1。
- M0 `ab3275b` 干净快照只叠加 M1 文件：完整 28/28 通过；由于工程已要求 `AppIcon`，隔离目录补入当前工作区未提交的 AppIcon 资源后执行。
- 独立验证 DeepSeek request body 的 `response_format=json_object`、`thinking=disabled`、`max_tokens=1800`、认证头和 endpoint 均未变化。
- 503 错误携带 DeepSeek trace 与原始响应；`LedgerAgent → Registry → DeepSeek` 的 `no_action` 和对话调试 raw output 行为通过回归。

## 工作区隔离说明

开始 M1 前已存在且未提交的手势滚动、AppIcon 与对应测试均由用户保留。M1 提交不包含这些源码/测试/资源；Xcode 工程文件只增加 M1 新 Swift 文件引用。当前工作区完整套件中的两条失败为左滑删除手势测试，M1 不修改其实现或断言。
