# V2 M2 本地模型下载与存储状态机结果

> 执行日期：2026-07-20（Asia/Shanghai）
> 分支：v2/local-ai
> M1 checkpoint：26d0e46

## 结论

**M2 PASS（自动化与 Debug 入口）**。App 已具备固定模型目录、可恢复文件级下载、完整 SHA-256 校验、同卷原子安装、重启识别、精确占用统计和定向删除能力。设置中的 Debug 入口可驱动唯一状态机；普通测试全部使用几十到几百字节的本地 fixture，不下载真实 1.7 GB 权重。

真实 2B 模型已在 M0 真机验证其加载与离线生成。本里程碑没有重复执行一次 1.7 GB 的 Hugging Face 全量网络下载；M2 验证的是相同 manifest/路径/哈希下的下载与安装控制面，真实下载按钮保留给 Debug 手工验收，M4 再完成正式 provider 的真机端到端闭环。

## 固定模型清单

| 字段 | 值 |
| --- | --- |
| 业务 ID | qwen3.5-2b-mlx-4bit-v1 |
| 上游 | mlx-community/Qwen3.5-2B-MLX-4bit |
| Revision | 93760be4f1f69842a46bc13dbdc0f19e291392a3 |
| 量化 | MLX affine 4-bit，group size 64 |
| License | Apache-2.0 |
| 声明文件 | 10 个运行时文件 |
| 下载/安装逻辑大小 | 1,749,079,691 bytes |
| Prompt / schema | ledger-json-1.0 / 1.0 |

清单逐文件固定相对路径、字节数和 SHA-256。总大小必须与逐文件合计完全相等；拒绝浮动 revision、路径穿越、重复文件、保留文件名，以及会和 .partial 暂存文件发生冲突的声明。

## 实现范围

### Catalog 与 Store

- LocalModelCatalog 只暴露验证后的 manifest，并固定用户已认可的 2B 模型。
- 暂存目录：Library/Caches/ModelStaging/<model-id>/<revision>/。
- 安装目录：Library/Application Support/LocalModels/<model-id>/<revision>/。
- 安装根目录排除 iCloud 备份。
- 所有目标路径必须保持在受控根目录内；现存父级、文件和断链符号链接均被拒绝。
- 校验器拒绝未声明文件，包括隐藏文件；只允许内部 checkpoint。
- 每个文件先检查类型和大小，再流式计算 SHA-256。
- 校验全部通过后写入安装标记，并在同一 volume 上原子 move；重启通过完整 manifest 安装标记和文件大小恢复 ready。
- 占用同时记录逻辑字节和文件系统实际分配字节；删除仅解析并删除指定 model/revision。

### 下载源

- HuggingFaceArtifactSource 只接受 HTTPS base URL 和固定 revision URL。
- 使用 URLSessionDataDelegate 直接流式写入 .partial，不把权重整体载入内存。
- 断点请求使用 Range: bytes=<offset>-，只接受匹配的 206 Content-Range。
- 拒绝非 HTTPS 重定向、无效响应、服务器忽略 Range、现有偏移不一致，以及响应超过 manifest 声明大小。
- 进度按磁盘已有字节计算；取消保留或清除暂存由 Manager 的明确意图决定。

### Manager 与 Debug UI

- LocalModelManager 是 actor，状态覆盖：
  notInstalled → queued → downloading → paused → verifying → installing → ready → loading → loaded，并包含 updateAvailable / deleting / failed。
- 暂停保留 checkpoint；继续从现有 .partial 偏移恢复；取消删除暂存。
- 校验在 utility task 执行并响应取消，迟到的进度回调不能让状态从 verifying/ready 倒退。
- 原子安装完成后的迟到“取消”不会制造 UI 未安装但磁盘仍有权重的孤儿状态。
- 删除前提供 prepareForDeletion 异步钩子，供 M4 runtime 先取消推理和 unload。
- AppEnvironment 统一持有 Store/Manager；内存/UI 测试使用独立临时目录，不污染用户模型。
- Debug 设置页显示固定模型信息、进度、已下载/总大小、暂停/继续/取消、失败原因、实际占用和定向删除。

## 容量策略

安装前要求：

    剩余下载字节 + 声明安装字节 + 512 MiB 安全余量

这是保守上限，符合计划中“暂存 + 安装 + 安全余量”的门槛。计算使用溢出检查；系统无法返回 important-usage capacity 时不做虚假的空间承诺，而由实际文件系统错误兜底。

## 验证

- M2 隔离套件：13/13 通过。
  - manifest 固定 revision/大小与路径拒绝；
  - checksum 失败不可安装；
  - 原子安装与重启识别；
  - 定向删除；
  - 文件及父级符号链接、隐藏未声明文件拒绝；
  - mock URLProtocol 的 HTTP Range 续传与 Range 忽略拒绝；
  - Manager 暂停/继续、取消、容量不足、校验失败。
- 冻结版全部单元测试：37/37 通过，iPhone 17 Pro Max 模拟器，iOS 26.3.1。
- 冻结版非手势完整回归：43/43 通过（37 单元 + 6 UI/集成），iPhone 17 Pro Max 模拟器，iOS 26.3.1；命令层排除两条开始 M2 前已存在的未提交手势用例。
- iOS 27 模拟器额外回归中，App 与单元测试可编译运行；三条既有 UI 用例因系统键盘和 App 同时暴露名为“发送”的按钮而查询歧义，并触发 runner 诊断收集超时。该问题不在 M2 文件范围内，iOS 26.3.1 基线无此失败。

## 工作区隔离说明

开始 M2 前已存在且未提交的手势滚动、Money/UI 测试和 AppIcon 资源继续由用户保留。M2 提交只包含 LocalAI、Debug 入口、环境接线、对应测试、工程引用和文档；不会暂存上述用户文件。

## 后续衔接

- M3 复用 manifest 中的 promptTemplateVersion / schemaVersion，实现统一生成 schema、mapper 和 Prompt V2。
- M4 的 runtime 从 LocalModelInstallation.directory 加载，不再调用浮动 Hugging Face model ID。
- M4 删除模型时把 runtime cancel/unload 接到 prepareForDeletion。
- M6 把 Debug 卡片升级为正式设置体验并补蜂窝/Wi-Fi 产品策略。
- M7 只需新增 BackgroundAssetsSource，不改变 Manager/Store/UI 状态机。
