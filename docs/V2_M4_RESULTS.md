# V2 M4 QwenLocalProvider 端到端接入结果

> 执行日期：2026-08-05（Asia/Shanghai）
> 分支：`v2/local-ai`
> M3 checkpoint：`c0fa937`

## 结论

**M4 自动化 PASS；真机飞行模式验收待用户执行（步骤见文末）。** `QwenLocalProvider` 已端到端接入：Composer → `LedgerAgent` → `AIProviderRegistry`（localQwen）→ `LocalRuntimeCoordinator` → `MLXDirectEngine`（MLXLLM 3.31.4 本地目录加载）→ `GeneratedLedgerMapper` → `AgentValidator` → SwiftData。全量 73/73 单元测试通过，模拟器与真机（arm64）构建均成功。

## 实现范围

### 推理引擎（LocalAI/Engines/）

- `LocalInferenceEngine` 协议：`load(modelDirectory:)` / `generate(systemPrompt:userInput:)` / `unload()` + `executionPath`，返回 `LocalGenerationResult`（输出、token、延迟、TTFT、tok/s）。
- `MLXDirectEngine`（iOS 26 路径，actor）：
  - `LLMModelFactory.shared.loadContainer(from: directory, using:)` 从 M2 校验安装的本地目录加载；
  - **手工实现 `TokenizerLoader` 桥接**（`Tokenizers.AutoTokenizer.from(modelFolder:)` + MLXLMCommon.Tokenizer 桥），不使用 `#huggingFaceTokenizerLoader()` 宏——App target 因此完全避开 MLXHuggingFaceMacros 的 CLI 宏校验限制；
  - 生成参数：`maxTokens=LocalLedgerPrompt.maxOutputTokens(768)`、temperature 0、topP 1、topK 0、prefillStepSize 512、`enable_thinking=false`；
  - 生成循环内 `Task.checkCancellation()`，取消可中断。
- `MLXFoundationEngine`（iOS 27 路径）：以 `canImport(MLXFoundationModels)` 编译保护的占位实现。稳定版 3.31.4 仍未导出桥接产物，项目禁止浮动 `main`，因此该路径继续阻塞（M0/M3 已记录）；`LocalInferenceEngineFactory` 在桥接可用时自动优先选择。
- `LocalRuntimeCoordinator`（actor）：
  - 单路串行生成：后到请求先等待前一个；`generationTask` 句柄用 class box 标识，`defer` 中仅清除自己的句柄，避免并发竞态；
  - `ensureLoaded` 幂等；切换模型时先 cancel + unload；
  - `prepareForDeletion` 在模型删除前 cancel + unload（已接到 `LocalModelManager` 的删除钩子）；`unload` 用于热状态/后台回收。

### Provider 与接线（Agent/）

- `QwenLocalProvider`：`LocalLedgerPrompt.systemPrompt` → runtime 生成 → `extractJSON`（fence + 最外层对象提取，兼容 M0 #2/#6 的杂散文本与截断）→ `GeneratedLedgerMapper.decode` → `map` → DTO；trace 携带 providerID=local-qwen、上游模型 ID、固定 revision、执行路径、token/延迟/rawOutput。
- 错误映射：引擎失败 → `AIProviderError.localUnavailable(带 trace)`；JSON/mapper 失败 → `malformedResponse(带 trace)`；**取消原样上抛**，不吞成业务错误。
- `AppEnvironment` 注册 `.localQwen`：availability 同步检查安装标记（`installedModel` 存在与否），未安装时自动模式正确回退到下一个候选，手动模式抛 `localUnavailable` 引导下载；`prepareForDeletion` 接 `LocalRuntimeCoordinator`。

### 工程（project.yml）

- App target 新增依赖：`MLXLLM`、`MLXLMCommon`（mlx-swift-lm 3.31.4）、`Tokenizers`（swift-transformers 1.3.0）；**不链接 `MLXHuggingFace`/`HuggingFace`**，从而不引入宏模块。
- 工程文件由 `xcodegen generate` 重新生成（project.yml 成为唯一来源；文件引用 UUID 全部重写，内容等价）。

## 验证

- 新增 12 个单元测试（QwenLocalProviderTests.swift）：
  - provider：完整映射与 trace 字段、fence 剥离、malformed 带 trace、未知分类带 trace、引擎失败 → localUnavailable、取消原样传播、extractJSON 边界；
  - runtime：串行生成（并发请求 max=1）、未安装报错、同模型 load 幂等、prepareForDeletion 先 unload、unload 释放引擎。
- 全量单元测试：**73/73 通过**（61 既有 + 12 新增），iPhone Air 模拟器，iOS 26.3.1。
- 构建：模拟器 `generic/platform=iOS Simulator` 与真机 `generic/platform=iOS`（arm64）均 BUILD SUCCEEDED。
- UI 回归说明：8 条 UI 测试中 2 条为开始 M1 前已存在的用户手势用例失败；其余 4 条失败为「系统键盘 Send 键（label 发送）与 App 发送按钮同时匹配」查询歧义——M2 结果文档已记录同一问题类（当时出现在 iOS 27 模拟器），本次在 iOS 26.3.1 模拟器复现，属测试环境问题，M4 代码不涉及任何 UI 路径；`testSettingsShowsStorageUsageAndRawResponseCleanup` 单测通过、批跑偶发失败（慢启动下超时）。

## 阻塞与风险

- `MLXFoundationEngine` 依赖稳定版 `mlx-swift-lm` 导出 `MLXFoundationModels`（含 `MLXLanguageModel`）。届时只替换 engine 选择分支，provider/prompt/schema/validator 零改动。
- 真机内存治理（单实例加载、热状态 unload、20 连发稳定性）按计划由 M8 评测完成；M4 已具备取消与删除前卸载基础。
- 真实模型输出质量（110 条语料）由 M8 在目标真机评测，本轮自动化不下载 1.7 GB 权重。

## 工作区隔离说明

M4 提交包含：4 个新引擎/协调器文件、QwenLocalProvider、AgentProtocol 的 localUnavailable、AppEnvironment 接线、project.yml + xcodegen 重新生成的 pbxproj、测试与文档。用户未提交的 M2 控制面文件与手势改动原样保留，未混入本里程碑。

## 真机飞行模式验收步骤（用户执行）

前置：iPhone 17 Pro Max，iOS 26.x；App 已在设置 → AI 服务 → 模式选择「本地 Qwen」；模型经设置 → Debug 本地模型入口下载完成（状态「已就绪」）。

1. 下载完成后打开飞行模式，关闭 Wi-Fi/蜂窝，仅保留 USB 连接（参照 M0.1 第三轮方式）。
2. 重启 App，在明细页输入：`昨天晚上打车回家37.5`。
3. 预期：状态卡出现「正在理解」后「已记账」；明细出现「打车 −37.50」，本月支出增加 37.50；图表同步；结果卡可撤销/反撤销。
4. 输入：`午饭32，打车18，买苹果25` → 预期一次写入 3 笔。
5. 开启「保留原始自然语言」后，对话记录详情可查看本地模型的原始输出；provider/model/token 结构化 trace 字段按计划由 M6 的 V4 schema 迁移接入。
6. 删除模型后账目仍在；再次选择本地 Qwen 发送应提示下载而非崩溃或静默上传。

完成上述步骤后，M4 的 Definition of Done 全部满足；结果请回写本文档。
