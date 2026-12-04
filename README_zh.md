<p align="center"><img src="assets/frog.png" alt="" width="88"></p>

<h1 align="center">frog</h1>

<p align="center">自托管的多 Bot AI 助理：能聊天，也能在后台替你干活 —— 危险操作要你批准，密钥不进模型</p>

<p align="center">
  <a href="https://github.com/llc370219/frog-bot/releases">下载</a> ·
  <a href="docs/overview.md">深度介绍</a> ·
  <a href="docs/backend-and-clients.md">客户端接入</a> ·
  <a href="docs/advanced.md">进阶配置</a> ·
  <a href="https://t.me/+pKQYEaxzidU4ZjZh">Telegram 群</a>
</p>

**frog 是一个装在你自己服务器或本机上的 AI 助理平台。** 你可以通过 macOS、Windows（Beta）或 iOS / iPadOS 客户端同时使用多个 AI 助理。它们平时陪你对话，需要动手时就在后台读写文件、执行命令、按计划定时干活。模型方面，既能接任意 OpenAI 兼容模型，也能通过 CLI 大脑模式直接驱动宿主机上的 Claude、Codex、Antigravity 等官方 CLI。所有危险操作都要你亲手批准，密钥加密保存，模型永远看不到明文，数据全部留在你自己的机器上。

## 项目介绍

每个 Bot 分两层：**聊天层**用快模型和你交流、派活、汇报；**后台执行器**负责读写文件、执行命令，可以用内置 Agent（任意 OpenAI 兼容 API），也可以交给 Pi（用同一套 API 渠道，经本机网关转发，Pi 拿不到真实 Key）。Codex CLI、Claude Code 等暂不支持。

最多可以建 32 个 Bot，每个 Bot 的对话、任务、核心记忆、专属资料库、目标与规划、密钥、定时计划和工作区都相互独立。

## 架构逻辑

<p align="center"><img src="docs/images/architecture.png" alt="frog 系统架构" width="900"></p>

服务端是**一个纯 Go 二进制**，不依赖外部数据库，也无需 Web 前端。各个原生客户端共用这一个后端：写操作走 REST，实时更新走 SSE / WebSocket（断线按 `Last-Event-ID` 续传），并内置零配置 E2EE 端到端加密穿透。

- **聊天层**（`internal/bot/chat.go`）：理解需求、查证事实，用 `start_task` 派活。它没有批准工具，也不能执行命令。
- **监工**（`supervisor.go`）：纯 Go 代码，负责排队、暂停/继续、检查点和卡住检测。任务结束时唤醒聊天层，每个任务只汇报一次。
- **执行器**（`internal/onefrog/`）：在模型和工具之间循环。每一步都通过 SSE 直接推到界面，不经过聊天层。
- **事件日志**（`stream.jsonl`）：所有状态都由事件重放得到，重启后消息、任务、审批全部恢复。

## 项目亮点

- **安全性**：每次工具调用都经过三层审批：写死的规则 → 可选的审核模型 → 你在卡片上点批准。批准记录绑定「任务 + 工具 + 参数哈希」，在聊天里说「同意」不算数。密钥用 AES-256-GCM 加密，模型只能写 `{{secret:NAME}}`，真实值在执行前一刻注入，输出中的密钥（含各种编码）会自动脱敏。服务器模式使用 bcrypt 登录、限速和同源校验。
- **自动化与协作**：多个任务并行跑，超出并发上限自动排队；可以随时插话、暂停、调整顺序。Bot 定时任务独立支持单次、每天、每周、每月、间隔（可限时间段/星期）和 Cron 表达式 6 种触发模式；个人日程采用 Notion 风格时间轴并可由 AI 协助维护；宿主机全局备忘录支持按条控制 AI 读写权限。任务在两步之间的安全点暂停，重启后能从断点继续。
- **Bot / Agent 自定义**：每个 Bot 可以单独设置职责、头像，以及聊天模型和 Agent 模型。Agent 可以切换到 Pi，直接在客户端里为它选择 API 渠道和模型。审批策略可调（`untrusted` / `on-request` / `auto` / `never`）。多台设备的 Bot 之间可以互相协作。

> [!WARNING]
> Agent 能在服务端机器上执行命令。Linux 上它的命令跑在 Landlock 沙箱里，读不到 frog 的登录数据和密钥，但仍能访问这台机器的其余部分；需要 root 时会弹卡片，你输入登录密码才执行（见 [沙箱与提权](docs/advanced.md#agent-沙箱与提权)）。请把服务端部署在**专门的 Linux 服务器**上。

## 使用方法

| | 是什么 | 运行在哪 |
|---|---|---|
| **服务端** | `frogbot` / `frog` 本体：Bot、模型调用、Agent 执行、Coding 工作台与数据都在这里 | Linux 服务器、macOS 或 Windows 宿主机（x86_64 / arm64） |
| **客户端** | macOS（14+）、Windows（10/11，Beta）、iOS / iPadOS（18+） | 你的 Mac、Windows 电脑、iPhone 和 iPad |

模型 Key 和 CLI 登录只保存在服务端，客户端只保存 7 天有效的登录会话或配对后的 E2EE 加密凭证。

> [!IMPORTANT]
> **不建议在日常电脑上以服务器模式直接暴露公网端口**：Agent 能在宿主机执行命令。推荐本机使用内置 E2EE 加密穿透（`frog pair` 扫码直连），或把服务器模式部署在专门的 Linux 服务器上。

**1. 安装服务端**（建议带上域名，自动配置 HTTPS；不带域名时也可用 `frog pair` 走 E2EE 加密穿透）

```bash
curl -fsSL https://raw.githubusercontent.com/llc370219/frog-bot/main/scripts/install.sh | sudo DOMAIN=bot.example.com bash
```

脚本会注册 systemd 服务，最后打印访问地址、用户名和初始密码（只显示一次）。重新运行同一条命令即可升级；忘记密码用 `sudo frog passwd`；卸载在命令末尾加 `-s uninstall`。需要用 Docker 部署时见 [进阶配置](docs/advanced.md)。

**2. 连接客户端**：运行 `frog pair` 在终端打印配对二维码，用原生客户端扫码接入；或在客户端添加服务器时填写地址和账号。

- **macOS** 解压后将 `frog.app` 拖到「应用程序」，源码位于 [clients/macos](clients/macos/README.md)。[下载 frog-macos.zip](https://github.com/llc370219/frog-bot/releases/latest/download/frog-macos.zip)
- **Windows（Beta）** 在 [Releases](https://github.com/llc370219/frog-bot/releases) 下载最新 `clients-v*-beta.*` 便携版，源码位于 [clients/windows](clients/windows/README.md)。
- **iOS / iPadOS** 用 Xcode 打开 `clients/ios/frog.xcodeproj` 签名安装到自己的设备上，见 [clients/ios/README.md](clients/ios/README.md)。

**3. 配置模型**：连接后在客户端「设置 → API 渠道」填写接口地址和 Key（整台设备只配一次），再到「设置 → 模型与 Agent」为每个 Bot 选择模型，或切换 CLI 大脑模式直接使用宿主机已安装的官方 CLI。

原生客户端都会检查 GitHub 正式版更新。macOS 通过 Sparkle 自动更新；iOS 提示新版本后使用 Xcode 重新安装。

## 许可证

[MIT](LICENSE)。界面和素材沿用自 [Onefrog](https://github.com/llc370219/onefrog)，详见 [ATTRIBUTION.md](ATTRIBUTION.md)。
