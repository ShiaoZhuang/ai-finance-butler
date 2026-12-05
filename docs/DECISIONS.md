# Decisions

## D-001 独立工程

本项目从空目录创建，不读取或复用既有 `SmartLedgerIOS` 的代码和架构。工程目录按需求使用 `ai 财务管家`，target/module 使用无空格的 `AIFinanceButler`。

## D-002 产品范围优先级

用户本轮明确排除预算、资产管家和购物返现，因此没有照搬需求文档中与该指令冲突的预算段落。底部使用“明细 / 图表 / 设置”三 Tab；AI Composer 取代参考产品中央加号，成为主操作。

## D-003 原创设计语言

保留参考截图中成熟的“暖黄头部、日期分组、图表周期切换、类别排行”信息结构，但采用原创名“账舟”、系统 SF Symbols、暖金/陶土/松绿色和系统材质。没有复制商标、图标或专有素材。

## D-004 财务真值

金额永远以分为单位的正 `Int64` 持久化；收支方向单独存储。所有显示和 API 十进制金额都经过 `MoneyCodec`，拒绝超过两位小数。

## D-005 关系与迁移

账目用稳定 `categoryID` 关联分类，历史分类停用而非硬删除。V1 使用 `VersionedSchema` 和空 migration plan，为后续迁移保留入口。

## D-006 AI 权限边界

Provider 只返回 DTO，不拿 Repository 或 ModelContext。模型输出必须经过 `AgentValidator` 和确认策略；同一 request ID 由仓储幂等防重。

## D-007 模型基线

2026-07-19 核验官方 DeepSeek 文档后，默认使用 `deepseek-v4-flash`；legacy `deepseek-chat` / `deepseek-reasoner` 不作默认。JSON Output 是稳定路径，strict function calling Beta 不作为 MVP 依赖。

## D-008 验收设备

本机存在 iPhone Air（iOS 26.3.1），因此未使用近似机型。构建、11 个单元测试、1 个 UI 端到端测试和两张视觉截图均基于该环境。

## D-009 M0.1 本地模型候选

2026-07-20 用户明确批准启动 M0.1，使用固定 revision `93760be4f1f69842a46bc13dbdc0f19e291392a3` 的 `mlx-community/Qwen3.5-2B-MLX-4bit`，与 M0 的 0.8B 4-bit 基线运行完全相同的 10 条中文记账语料、提示词、生成参数、schema 和语义/安全断言。三轮结果均为 10/10 schema、9/10 语义/安全；第三轮在飞行模式关闭 Wi-Fi/蜂窝、USB 有线连接下由 cached-only 路径完成。M0 Exit Criteria 全部通过。用户认可当前 2B 表现并确认其为 V2 首选本地模型；是否默认启用仍由后续 `ProviderSelection` 与产品设置策略决定。M1 作为下一里程碑独立启动。

## D-010 Provider 选择与云端回退默认值

2026-07-20，M1 将 `ProviderMode` 扩展为 `automatic / localQwen / appleSystem / deepSeek / demo`。已有 UserDefaults 中合法的 `demo`、`deepSeek` 原值保持选择不变；无旧值的新安装使用 `automatic`。`automatic` 默认只尝试本地 Qwen 和 Apple 系统模型，只有用户显式开启后才把 DeepSeek 加入候选；手动选择本地 provider 时，即使允许自动云端回退也不会静默上传。Mock 永远不参与真实自动选择。

## D-011 M2 模型下载与安装控制面

2026-07-20，生产 `LocalModelCatalog` 直接采用用户已认可的 2B 候选，而不保留计划初稿中的 0.8B：固定 `mlx-community/Qwen3.5-2B-MLX-4bit` revision `93760be4f1f69842a46bc13dbdc0f19e291392a3`、10 个运行时文件及 1,749,079,691 bytes 的逐文件 SHA-256 清单。

M2 的 Hugging Face MVP source 使用文件级 `URLSessionDataDelegate`，没有把 Manager 耦合到 MLX 自带 downloader。原因是本阶段必须同时具备确定的 Range 恢复、逐文件固定哈希、最大响应大小、mock `URLProtocol`、明确取消语义和同卷原子安装；`ModelArtifactSource` 边界仍允许 M7 无感替换为 Background Assets。安装前采用“剩余下载 + 声明安装 + 512 MiB”保守容量门槛。自动化测试只使用微型假模型；真实 1.7 GB 全量下载不作为普通 CI 测试。
