# 本地推理（LocalAI iOS）

在 iPhone 上离线跑 GGUF 模型的原生 App。基于 llama.cpp，Metal 全量卸载，支持从「文件」导入自己的模型文件。

当前版本 `0.1.0`：**不内置模型**，只包含推理内核和模型管理。内置 qwen-3.5-0.8b 在下一步加（把 gguf 放进 `Resources/Models/` 后重新打包即可，App 会自动识别为「内置」）。

## 已实现

- 导入任意 `.gguf`：文件 App 选择、用其他 App 打开、或用数据线在访达的「文件共享」里拖进 `本地推理/Models`
- 模型列表：大小、内置/外部标记、删除、一键加载
- 流式对话：逐字输出，可随时中断
- 对话时不重复算历史：与上一轮做 token 前缀匹配，只解码新增部分（KV 复用）
- 性能相关：`n_gpu_layers = -1` 全量上 Metal、FlashAttention 自动、KV 缓存 f16、mmap 加载、批量预填充 512
- 工程可调：上下文长度、最大输出、温度、Top-K/P、Min-P、重复惩罚、系统提示词，设置落地到 UserDefaults
- 界面全中文，深色，纯本地无任何网络请求

## 构建

GitHub Actions 全自动，推 `main` 或手动 `workflow_dispatch`：

1. 拉取 llama.cpp `v1.1.1`，用 CMake + Xcode 生成 iOS 工程，编 `llama` 静态库（arm64 / Metal）
2. 所有 `.a` 用 `libtool` 合成 `libllama_all.a`
3. `swiftc` 直接编译 `Sources/*.swift` 成 `LocalAI.app`（不走 xcodeproj，不需要签名）
4. 组装 `Payload/` 打成 `dist/LocalAI-0.1.0-b1-unsigned.ipa`
5. 产物推到 Actions Artifacts，同时发到 `ipa-latest` Release，可直接下载

下载地址（每次构建自动覆盖）：
`https://github.com/kekeke-123/LocalAI-Runner/releases/download/ipa-latest/LocalAI-0.1.1-b1-unsigned.ipa`

## 两个包

| 包 | 触发方式 | 内容 |
| --- | --- | --- |
| `build-unsigned-ipa` | push main / 手动 | 空包，不带模型，只含推理内核 |
| `build-qwen-bundle` | 手动 workflow_dispatch | 内置 qwen2.5-0.5b-instruct Q4_K_M，启动直接可用 |

内置模型走 `scripts/fetch_model.sh` 在 CI 里下载到 `Resources/Models/`，不打进 git。要换模型改 `MODEL_NAME` / `MODEL_URL` 两个环境变量即可，App 会自动把 `.app/Models/*.gguf` 识别成「内置」。

本地 macOS 复现：

```bash
./scripts/build_llama_ios.sh
./scripts/build_app.sh
./scripts/package_ipa.sh
```

## 安装

产出的 ipa 没有签名，需要自己重签或用允许未签名的环境安装：

- Sideloadly / AltStore：拖入 ipa，用你自己的 Apple ID 重签
- TrollStore：直接安装（未签名即可）

首次启动会停在「还没有模型」的界面，导入一个 gguf 就能聊。iPhone 上建议 Q4_K_M 量化的 0.3B–4B 模型。

## 代码结构

```
Sources/
  LocalAIApp.swift      入口
  ChatView.swift        聊天界面
  ChatStore.swift       状态、模型文件、会话存档
  LlamaEngine.swift     llama.cpp 封装：加载、模板、分词、流式生成
  ModelListView.swift   模型管理
  SettingsView.swift    参数设置
scripts/
  build_llama_ios.sh    交叉编译 llama.cpp
  build_app.sh          swiftc 编 App + 补 plist 元信息
  package_ipa.sh        打未签名 ipa
```

## 实现说明

- 上下文超预算时先丢最早的对话轮次重建提示词；极端情况下只保留末尾能放下的 token 并清空 KV
- 生成时按 UTF-8 边界攒字节，避免多字节汉字被 token 切断
- 采样链顺序：penalties → top-k → top-p → min-p → temp → dist（温度为 0 时用 greedy）
- 停止条件：EOG、达到最大输出、上下文写满、手动中断

## 可选：Xcode 调试

装了 XcodeGen 可以 `xcodegen generate` 生成 `LocalAI.xcodeproj`，但需要先跑一遍 `scripts/build_llama_ios.sh` 产出静态库。CI 走的是 swiftc 路径，不依赖这个工程文件。
