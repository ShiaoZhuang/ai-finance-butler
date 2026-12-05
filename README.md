# AI 财务管家（账舟）

一个面向 iPhone 的本地优先个人记账 App：用户在明细页底部自然地描述一笔收支，AI 只负责生成结构化候选操作；本地校验器验证金额、日期、分类与目标账目后，仓储才会写入 SwiftData。应用中文名为 **AI财务管家**，产品内原创名称为 **账舟**。

`v2/local-ai` 是本地推理实验分支。稳定云端 API 版在 `main`。本分支包含 Qwen 模型下载、离线推理、评测和 Debug 性能记录。完整交接计划见 [V2 本地 AI 全流程实施计划](docs/V2_LOCAL_AI_PLAN.md)。

在 Debug 启动参数中加入 `-localAIPerformance`，可在系统日志的 `LocalAIPerformance` 类别查看加载、Prefill/Decode 吞吐、提交延迟和热状态。历史报告中的提交编号对应当时的内部记录。

## 当前范围

- 明细：月份切换、月收入/支出/结余、按日分组、搜索、收支筛选、对话记录、手动增改删。
- AI 记账：单笔、多笔原子入账、缺信息追问、最近账目纠错、删除确认、撤销/反撤销、完成收起、幂等重试。
- 图表：周/月/年，支出/收入切换，月份弹窗，趋势与平均线，分类环图、排行下钻、收支对比。
- 设置：37 个默认分类、自定义分类与停用、DeepSeek 配置、Keychain、JSON 备份/导入、CSV 导出、隐私说明。
- 不包含：预算、资产管家、购物返现、发现、社交、理财产品入口。

## 技术与架构

SwiftUI、SwiftData、Swift Charts、Observation、Swift Concurrency、URLSession、Security/Keychain、XCTest/XCUITest。项目采用四层：

```text
Features（明细 / Composer / 图表 / 设置）
       ↓
Agent（上下文 → Provider → DTO → 本地校验 → 执行）
       ↓
Data（Repository / 默认分类 / 备份导入导出）
       ↓
Domain（SwiftData V3 schema / 分为单位的金额真值）
```

关键边界见 [ARCHITECTURE.md](docs/ARCHITECTURE.md)，AI JSON 协议见 [AI_PROTOCOL.md](docs/AI_PROTOCOL.md)。

## 环境、打开与构建

- Xcode 26.3，Swift 6.2.4 编译器（工程使用 Swift 5 语言模式）。
- Deployment Target：iOS 26.0。
- 实际验收设备：iPhone 17 Pro Max 与 iPhone Air，iOS 26.3.1。
- 工程由 `xcodegen` 生成，已提交生成好的 `.xcodeproj`。
- 真机运行时，在 Xcode 的 Signing & Capabilities 选择自己的开发团队。

```bash
open AIFinanceButler.xcodeproj

# 修改 project.yml 或增加文件后
xcodegen generate

# 构建
xcodebuild build -project AIFinanceButler.xcodeproj -scheme AIFinanceButler \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath DerivedData

# 单元测试
xcodebuild test -project AIFinanceButler.xcodeproj -scheme AIFinanceButler \
  -destination 'platform=iOS Simulator,name=iPhone Air' \
  -only-testing:AIFinanceButlerTests

# UI 端到端测试
xcodebuild test -project AIFinanceButler.xcodeproj -scheme AIFinanceButler \
  -destination 'platform=iOS Simulator,name=iPhone Air' \
  -only-testing:AIFinanceButlerUITests
```

App 显示名和 Bundle ID 的唯一配置入口在 `project.yml`：

- `INFOPLIST_KEY_CFBundleDisplayName`
- `PRODUCT_BUNDLE_IDENTIFIER`（App/Test/UI Test 各一处）

## 体验 46 元 AI 入账闭环

1. 直接运行 App；默认是无需 API Key 的“演示模式”。
2. 在明细页底部输入：`我刚才好利来买了两个熔浆蛋糕花了46`。
3. 点击发送；状态卡依次显示“正在理解”与“已记账”。
4. 明细出现“好利来熔浆蛋糕 −46”，本月支出增加 46 元，图表同步更新。
5. 点击成功卡的“撤销”可回退，“反撤销”可恢复；点击“完成”收起状态卡。

还可以尝试：

- `今天工资到账18000`
- `昨天晚上打车回家 37.5`
- `午饭32，打车18，买苹果25`
- `买了本书`（会追问金额）
- `刚才那笔不是46，是43`
- `删掉刚才那笔`（必须确认）

## DeepSeek 配置

设置 → AI 服务 → 模式选 DeepSeek，填写 HTTPS 服务地址、模型名和自己的 API Key。Key 只写入系统 Keychain，不进入源码、plist、日志或备份。

截至 2026-07-19，默认模型为 `deepseek-v4-flash`，请求 `POST /chat/completions`，开启 `response_format: {"type":"json_object"}` 与非思考模式。网络错误、429 和 5xx 采用有限指数退避；4xx 配置错误不盲目重试；同一 `clientRequestID` 不会重复写账。

客户端直连只适合个人开发。公开发布必须使用服务端代理，契约和威胁边界见 [BACKEND_PROXY.md](docs/BACKEND_PROXY.md)。

## 数据与隐私

- SwiftData 是离线唯一事实来源，金额持久化为 `Int64 amountMinor`。
- 默认不保留对话调试数据；可在设置中显式开启。开启后在“明细页左上角筛选 → 对话记录”查看每次用户原话，并点进详情查看实际发送文本和 API 原始返回。删除时可选择是否一并删除该对话新增的明细。
- 设置的数据区域显示本地数据与缓存的实际占用、API 原始返回的内容大小，并支持只清除 API 原始返回而保留对话与账目。
- AI 最多获得当前输入、实时启用分类、当前时间/时区与最近 10 条摘要，不上传整个账本。
- JSON 备份包含分类与账目但不含 Key；导入先整体校验，再按 UUID 去重。
- CSV 只导出明细。

## 当前限制

- Mock Provider 是固定评测集和常见关键词的本地确定性实现，不是完整自然语言模型。
- 真实 DeepSeek 集成需要用户自己的 Key，常规测试不访问真实网络。
- “上周五”、中文大写金额等复杂本地解析主要交给结构化模型；离线 Mock 只覆盖固定评测集。
- 当前只做单用户、CNY、本地数据库；未实现云同步、小组件或快捷指令。
