# frog（frog-bot）项目深度介绍

> 一套自托管的多 Bot 个人 AI 助理与远程 Coding 工作台系统：纯 Go 单二进制守护服务端 + macOS / iOS 纯原生双端客户端。

---

## 一、这个项目到底在解决什么问题？

市面上做「个人 AI 助手」或「远程 AI 编程」的开源项目不少，但真正拿来每天重度使用时，往往会撞上几堵很现实的墙：

1. **聊天与干活混在一个循环里，一跑长任务就“假死”**：很多 Agent 把对话和执行塞进同一个上下文窗口。让它查个日志、改个仓库，界面一卡就是几分钟，中途想改口、暂停或者插一句补充要求，除了强杀重来别无他法；长输出还会瞬间冲爆上下文、打碎大模型的 Prompt Cache，账单飙升的同时智商断崖下跌。
2. **明明订了包月编程工具，养个人助理还得再交一份 API 钱**：不少开发者手里已经有 Claude Code、Codex、Antigravity、Gemini 等包月订阅并在本机登录好了，但传统自托管 Bot 只能填 API Key 按 Token 计费，两套体系彼此割裂，既不能在手机上顺手接着聊电脑终端里没跑完的编程会话，也没法让私人助理直接调度这些现成的专业 CLI 去干重活。
3. **自托管最头疼的公网暴露与穿透成本**：想在外面用手机连家里的 Mac Mini 或内网开发机，要么折腾公网 IP、DDNS、反向代理和证书，要么全机挂异地组网 VPN（在 iOS 上常年抢占系统唯一 VPN 槽位且耗电）。一旦把能执行本地 Shell 命令的服务直接裸露到公网，安全风险极高。
4. **7×24 小时自动化值守里的“最后一公里”难题**：让 AI 盯邮件、跑网页巡检或日常打卡，闲置挂着 Chromium 动辄吃掉几百兆内存；遇到登录过期或滑块验证就彻底卡死；更危险的是，一旦外部邮件或网页里藏了一段恶意 Prompt 注入，缺乏隔离的 Agent 很容易在后台悄悄篡改长期记忆、埋下定时任务，甚至把环境变量里的密钥吐出去。

**frog**（代码仓库名 `frog-bot`）就是围绕这四个真实痛点从头长出来的系统。

它没有做成又一个套着 Electron 或 WebView 壳的聊天网页，而是走了一条更硬核、也更克制的工程路线：

- **后端**是一个 `CGO_ENABLED=0` 的纯 Go 静态单二进制守护进程，能在自己的 Mac、Linux 工作站甚至一台 2C2G 的轻量云主机上安静运行。它同时承载了**最多 32 个职责各异的私人 AI 助理（Bot 模式）**，以及**直连宿主机 7 大主流官方编程 CLI 的远程开发环境（Coding 模式）**，并且让这两层能力彻底打通——助理既能用 API 模型，也能零 API Key 直接借用本机 CLI 当“纯大脑”，还能在后台通过 Git Worktree 分支隔离同时给多个 Coding CLI 并行派单、交叉审代码、无损合并分支。
- **网络层**内置了零信任端到端加密穿透与多模传输引擎。默认只监听本机 `127.0.0.1`，终端敲一句 `frog pair` 印出二维码，iPhone 扫一下就能跨公网建立前向安全的端到端加密连接，连系统 VPN 权限都不需要申请；中继既能自建，也能一键部署在 Cloudflare Workers 免费计划上利用休眠机制实现 24 小时待机零计费消耗。
- **安全层**默认假设“外部输入不可信、Agent 子进程不能碰核心资产”：从主进程防 `ptrace` 调试、Linux Landlock 内核沙箱反向目录树裁剪、`rootd` 内核凭证校验独立提权守护，到全链路外部污点追踪（阻断二阶延迟投毒）与盲密钥执行桥（模型与 CLI 全程只见占位符、多编码与 Base64 偏移全方位输出脱敏），把安全边界做进了操作系统内核与字节流层面。
- **前端**只做体验纯粹的 **macOS 与 iOS 原生客户端**（SwiftUI + AppKit / UIKit），去除了花哨冗余的色彩干扰，统一采用黑白灰高对比度与悬浮毛玻璃视觉语言。macOS 端是三栏可拖拽的高效桌面工作台；iOS 端针对单手握持、弱网离线秒开（Local-First 缓存 + 3-Way CRDT 冲突合并）、移动端远程写代码乃至内置 Face ID 钥匙串保护的原生 SSH 终端做了深度定制。

---

## 二、整体架构总览

```mermaid
flowchart TB
    subgraph Clients["纯原生客户端层（零 WebView 套壳）"]
        MacApp["macOS 原生桌面端<br/>SwiftUI + AppKit 三栏工作台<br/>Bot 对话 / Coding IDE / 日程 / 资料库 / V2 总控"]
        IOSApp["iOS 原生移动端 (iPhone & iPad)<br/>SwiftUI 毛玻璃单手交互 + Local-First 秒开<br/>Bot / Coding / 日程 / 项目 / 原生 SSH 终端"]
    end

    subgraph Transport["零信任接入与跨节点传输层"]
        LocalHTTP["本机直连 127.0.0.1<br/>防 DNS 重绑定 + 防 CSRF"]
        ServerAuth["服务器模式 HTTPS/WSS<br/>bcrypt 会话 + 双层防爆破"]
        E2EE["ModeE2EE 端到端加密隧道<br/>X25519 PFS + HKDF + AES-256-GCM<br/>600ms 局域网竞速 / Go 盲中继 / CF Workers 零计费休眠中继"]
        RealityP2P["FrogBox 进程内免 VPN 隧道 (iOS)<br/>ModeReality (VLESS+REALITY uTLS 伪装)<br/>ModeP2P (UDP 打洞 + SACK-ARQ + 无缝漫游)"]
    end

    subgraph HostDaemon["Go 单二进制宿主守护进程 (frog / frogbot)"]
        subgraph BotEngine["多 Bot 三层解耦引擎 (最多 32 个独立 Bot)"]
            ChatLayer["1. 快聊天编排层<br/>API 模型大脑 ｜ CLI 纯大脑模式 (Loopback MCP)"]
            Supervisor["2. 确定性监工层 (0 Token)<br/>任务队列 / 安全点暂停检查点 / 卡死巡检 / 崩溃自愈"]
            OneFrog["3A. 内置 OneFrog 执行引擎<br/>流式推理 / 智能压缩 / 4级风险审批 / AI 审核员"]
        end

        subgraph CodingHub["远程 Coding 中枢 & 多 CLI 调度池"]
            AgyHub["agy.Hub 实时编程工作台<br/>ACP / stream-json / app-server / rpc<br/>宿主机原生 CLI 会话零导入续接 + 远程文件树/Git"]
            CLIPool["clipool 并行黑盒调度池<br/>Git Worktree 真并行分支 / 异构交叉审 Diff / 冲突自动回滚<br/>被动三路配额感知 & 429 自动故障转移 / 无头 OAuth 登录桥"]
        end

        subgraph V2Kernel["V2 宿主微内核 (HostRuntime & BotV2)"]
            Hermes["Hermes 五层记忆与知识体系<br/>字节级冻结前缀 (100% 保 Prompt Cache)<br/>USER.md + MEMORY.md + 尾部 FOCUS.md<br/>SQLite FTS5 trigram 中文归档 + 专属资料库 + 指针化 + 技能库"]
            Organs["24h 零 Token 值守器官 & 调度器<br/>墙上时钟防重放调度器 + 个人日历<br/>0MB 闲置浏览器池 + CDP 远程滑块接管 & DOM 自愈<br/>随机抖动 Cron + 早晚简报 + 两级漏斗 IMAP 邮件监听"]
            MeshGW["四层跨机/跨服协同 & 离线推送<br/>同机异步信箱 / V1 对等设备网 / 客户端邮差<br/>FrogLink Mesh (Ed25519 加密网格 & 跨服漫游)<br/>Telegram / Bark / UnifiedPush / FCM / Webhook"]
            SecCore["纵深安全底座<br/>全链路外部污点追踪 + 六层零明文安全网关<br/>frog-exec 盲执行桥 + 多编码/偏移脱敏密钥库 Vault<br/>Linux Landlock 反向裁剪沙箱 + bwrap + rootd 独立提权"]
        end
    end

    MacApp --> LocalHTTP & ServerAuth & E2EE
    IOSApp --> ServerAuth & E2EE & RealityP2P
    LocalHTTP & ServerAuth & E2EE & RealityP2P --> HostDaemon
    ChatLayer --> Supervisor
    Supervisor --> OneFrog & CLIPool
    ChatLayer <--> Hermes & Organs & MeshGW & SecCore
    AgyHub & CLIPool --> SecCore
```

---

## 三、后端全量功能与工程设计详解

### 3.1 五大可执行组件与一体化 CLI 体系（`cmd/`）

整个服务端围绕纯静态编译设计，源码 `cmd/` 下包含 5 个职责明确的可执行入口：

#### 1. `frog`（兼容同名命令 `frogbot`）：主服务端与全平台交互式管理 CLI
直接不带参数在终端运行 `frog` 时，程序会自动判断当前环境：如果是非交互式的 Docker/systemd 容器且设了 `FROGBOT_MODE=server`，直接启动后台服务；如果是人在终端敲命令，则会渲染一个由 `26×8` 像素矩阵拼出的半块字符徽标 **`FROG▪`**，进入**交互式状态面板**——一眼看清服务 PID、远程加密穿透连接状态、本机检测到的外部 Coding CLI，并可通过数字键 `[1]~[9]` 直接完成启停、打印手机配对二维码、追日志、在线升级、吊销设备、改配置、重置密码、开关开机自启和运行环境自检。

全量命令行子命令覆盖了从日常使用到无人值守运维的所有环节：

| 命令分类 | 子命令（含别名） | 功能与底层行为细节 |
| :--- | :--- | :--- |
| **运行与守护** | `frog run` / `serve` | 前台直接启动服务端（支持 `-server`、`-addr`、`-port`、`-data`、`-devices`）。 |
| | `frog start` | 后台守护启动（`--fg` 转前台）。自动识别并优先联动 Linux 系统级 `systemd`（含 `frogbot-rootd`）、用户级 `systemd --user`、macOS `launchctl`；无系统服务时自动脱离控制终端后台自举（Windows 下使用无黑框隐藏进程启动），`frog.log` 超过 20 MB 自动轮转 `.old`，并等待本机控制通道与 E2EE 中继首连就绪后打印状态。 |
| | `frog stop` / `restart` | 优雅停止（先经控制通道通知主进程收尾，超时分级走 `SIGTERM` -> `SIGKILL`，清理归属当前 PID 的运行态文件）或平滑重启。 |
| | `frog status` (`st`) | 查看进程状态、在线时长、局域网/远程穿透地址、已发现的 Coding CLI 及开机自启状态（支持 `-json`）。 |
| | `frog logs` (`log`) | 查看最近 N 行或 `-f` 实时追踪日志（systemd 下自动调 `journalctl`，文件模式下支持日志轮转自动重开）。 |
| **扫码配对与设备** | `frog pair` (`qr` / `connect`) | 在终端直接渲染深浅色自适应的 ANSI 半块字符二维码与 10 分钟一次性 `froge2ee://` 连接码；服务未启动时支持交互式一键拉起或 `--start` 自动启动。 |
| | `frog devices` (`device`) | 列出所有已配对的手机/电脑设备名与最后活跃时间；支持 `frog devices revoke <ID>` 即时吊销单台设备权限。 |
| **配置、升级与自启** | `frog config` (`cfg`) | 在线或离线读写配置项：`mode` (`local`/`server`)、`port`、`addr`、`remote` (`e2ee`/`off`)、`relay`（默认/自建 WSS 地址）、`relay-token`、`lan`（局域网直连端口）、`direct`（绑定自有 `https://域名` 自动转 443 零中继 E2EE 直连，或裸 IP 端口直连）、`route` (`lan`/`relay` 优先级）、`name`、`channel` (`stable`/`beta`)。服务运行中修改远程穿透参数可经本机控制通道实时热生效，无需重启。 |
| | `frog update` (`upgrade`) | 支持 `stable` / `beta` 通道或指定版本号一键拉取 GitHub Releases，强制校验 `SHA256SUMS` 后原子替换 `frog` 与 `frogbot` 二进制并自动重启恢复。 |
| | `frog passwd` (`reset-password`) | 重置服务器模式管理员密码（支持随机生成或 `-password-stdin` 脚本喂入），所有旧登录 Cookie 1 秒内全部作废，并自动同步密码哈希给 `rootd` 提权服务。 |
| | `frog service` (`svc`) | 一键安装/卸载/查看开机自启：Linux 生成 systemd unit，macOS 生成 `LaunchAgent` plist，Windows 注册当前用户登录触发的 `schtasks` 计划任务（无需管理员 UAC 弹窗）。 |
| | `frog uninstall` | 停止服务并清理自启项；加 `--purge` 经二次确认后清理数据目录。 |
| **中继、诊断与安全内部子命令** | `frog relay` / `relay-ws` | 启动公网零知识 E2EE WebSocket 盲中继服务（内置单 IP 连接数与带宽令牌桶限流）；`--legacy` 启动旧版 TLS 1.3 TCP + UDP Echo 打洞中继。 |
| | `frog doctor [--fix]` | 运行宿主健康检查（目录 `0700` 权限、SQLite FTS5 中文分词、沙箱与隔离环境、Git Worktree、已装 CLI、Node/Chromium），`--fix` 一键修复权限。 |
| | `frog backup` / `restore` / `gc` | 口令加密导出 `.frogbak` 全量备份包、异机解密恢复、手动清理过期指针缓存与超额日志。 |
| | `exec` / `mcp-bridge` / `rootd` / `sandbox-*` | 供内部子系统联动调用：受控密钥执行客户端、stdio 转 HTTP 回环 MCP 协议桥、Linux Root 独立提权守护进程、Landlock 沙箱包装器与金丝雀自检器。 |

此外，主进程启动时会在 `127.0.0.1:0` 随机空闲端口开启带 32 字节随机 Bearer Token 保护的**本机控制通道**（写入 `0600` 权限的 `runtime.json`），让 CLI 工具能在毫秒级与运行中的守护进程安全通信。

服务端提供两种明确的运行边界：
- **本机模式（默认 `local`）**：只绑定 `127.0.0.1:8080`（端口被占用时自动尝试 `8081..8099`）。外层挂载 `LocalOnly` 防护中间件——强校验 `Host` 阻断浏览器 DNS 重绑定攻击，拦截跨站 `Origin` 与 `Sec-Fetch-Site: cross-site` 写请求（防止恶意网页跨站替用户偷点「批准执行」按钮）。本机客户端免登录即连，外网手机靠扫码走端到端加密隧道接入。
- **服务器模式（`-server` / `FROGBOT_MODE=server`）**：监听全网卡，强制启用 `auth.Auth` 会话鉴权。若首次运行尚无账号，自动创建 `admin` 与高强度随机初始密码并在终端**仅显示一次**。登录采用 `HttpOnly + SameSite=Strict` 的 HMAC-SHA256 签名 Cookie，内置常量时间比对、伪造用户等时 `bcrypt` 防侧信道探测、单 IP 连续输错 5 次指数退避封禁（1 分钟起翻倍至 1 小时）以及全局 15 分钟错超 30 次整体熔断保护；且每条活跃的 HTTP / SSE / WebSocket 连接都挂有后台吊销监听协程，一旦修改密码，所有已连接设备在 **1 秒内立即断开失效**。

#### 2. 其余四个专用组件
- **`frogctl`**：专供服务器运维与多节点网格组网的命令行工具，支持输出 JSON 格式诊断报告（`frogctl doctor -json`）、整机加密备份恢复（`backup`/`restore`）、垃圾回收（`gc`），以及签发 10 分钟有效的 FrogLink Mesh 跨服节点配对邀请码（`frogctl pair`）与查看网格拓扑（`frogctl status`）。
- **`frog-exec`**：暴露给低权限脚本和外部 Coding CLI 的受控执行桥二进制。子进程无需接触任何真实密钥，只需把包含 `{{secret://name}}` 占位符的环境变量或命令交给 `frog-exec`，由它通过 Unix Socket 请求宿主安全网关完成审批、内存态注入、沙箱执行与输出脱敏。
- **`frogbox`**：通过 CGo 编译为 `FrogBox.xcframework` 嵌入客户端的 C-Shared 网络核心（内置 48 MB 严格内存上限防移动端后台强杀），导出 `FrogBoxStart` / `FrogBoxStop` / `FrogBoxFree` C 接口，在客户端进程内无感拉起 VLESS-REALITY 与 UDP P2P 打洞隧道。
- **`fakeai`**：零 API Key 本地流式大模型模拟桩（默认 `127.0.0.1:9911`），内置完整的聊天编排剧本与后台多步工具调用剧本，用于在不消耗真实模型额度的情况下对思考流、审批卡、任务暂停与盲密钥脱敏做端到端回归验证。

---

### 3.2 多 Bot 协同底座与「三层解耦」执行架构（`internal/bot/` & `internal/onefrog/`）

#### 1. 单机最多 32 个物理隔离的独立 Bot
一套 `frog` 服务端最多可同时运行 **32 个 Bot**。除了不可删除的默认主助理 `main` 外，每新建一个 Bot（`bot_<16位hex>`），系统都会自动从内置的 **224 张 WebP 黑白线条涂鸦头像库**中分配一个不重复的槽位，并为其在磁盘上开辟完全隔离的数据目录（`data/bots/<id>/`）与专属工作区（`<workspace>-bots/<id>/`）。

系统在「设备共享」与「单 Bot 私有」之间划定了清晰的边界：
- **整机共享**：API 供应商渠道池（`api-channels.json`）、全局后台任务并发槽位池（默认 `MAX_CONCURRENT=4`，满载时跨 Bot 公平排队唤醒）、跨 Bot 共享记忆板（`shared-memory.md`）、用户个人日历（`calendar-events.json`）、远程 Coding 工作台（`agy.Hub`）、E2EE 远程网关与 V2 `HostRuntime` 宿主微内核。
- **单 Bot 独占**：人设与职责指令（`Instructions` ≤4000 字）、对话事件溯源日志（`stream.jsonl`）、私有核心记忆与归档历史库、专属盲密钥库、专属资料库、独立定时调度器、独立模型路由配置与绑定的外部 Coding Agent 白名单。删除 Bot 时支持「仅从列表移除（保留磁盘资产）」与「`purge=1` 二次路径校验彻底物理销毁」两种模式，排空存量请求后再优雅停机。

#### 2. 为什么聊不卡？——「快聊天 + 确定性监工 + 双轨后台」三层架构
为了让对话永远秒回、后台重活稳步推进，每个 Bot 内部都被拆成了严格解耦的三层：

1. **第一层：快聊天编排层（支持 API 与 CLI 双大脑引擎）**
   聊天层只负责理解意图、查阅轻量信息（限时 10 秒、≤2MB、≤20KB 小改写）以及派发管理后台任务。
   - **API 模型大脑（默认）**：连接任意 OpenAI 兼容 `/v1` 接口。内置两项极其实用的细节优化：一是**「先说后做即时分片（`flushLocked`）」**——当模型决定先回一句“好，我去查一下”再调工具时，文字会在触发工具调用的那一毫秒立刻落盘推给客户端，用户体感零等待；二是**「省流短路（`shouldEndChatTurn`）」**——当模型调用了表情回应、弹出了选项询问卡，或者已经说出确认语并派出了后台任务时，直接结束本轮循环，省去一次多余的空转 API 请求。
   - **CLI 纯大脑模式（零 API Key 编排引擎）**：如果不想配置 API Key，可以直接把宿主机已登录的 **Antigravity (`agy`)** 或 **Claude Code (`claude`)** 设为 Bot 的大脑！系统会在无源码的隔离空目录 `brain/` 下拉起常驻会话，**在底层物理剥离其自带的一切本地读写与终端执行工具**（Claude 传 `--tools ""` 严格清空内置工具；ACP 在权限回调层自动拒绝一切非 `frog_` 工具），同时在本地随机端口启动一个带随机 Token 的 **Loopback MCP Server**，通过 `frogbot mcp-bridge` 把 Bot 的记忆、资料库、定时器、多 Agent 派单等全套能力以 `frog_*` MCP 工具的形式喂给它。这样既白嫖了顶级订阅模型的推理与规划智商，又彻底锁死了它绕过监管私自改文件的可能；单会话聊满 40 轮自动无感轮转重建并衔接最近对话摘要，还支持开启「CLI 异常时自动无缝回退 API 模型」兜底。
   - **确定性毫秒级急停**：当用户输入“停 / 别做了 / 全部停止 / stop / cancel”等指令时，服务端由正则直接拦截执行 `Stop()`，**完全不经过大模型**，瞬间掐断当前流式回复、终止所有运行中任务并清空待办队列；按下 `Esc`（`?scope=reply`）则只精准打断当前正在输出的文字回复，不影响后台正在跑的编译或脚本任务。

2. **第二层：确定性监工层（Supervisor，纯 Go 状态机，0 Token 开销）**
   专门替聊天层盯管所有后台任务的全生命周期：
   - **灵活队列控制**：支持任务排队（`queued`）、待办挂起（`Hold=true`，记下想法先不跑，等用户发话再动）、插队置顶（`top`「下一个做」/`up` 上移）、运行中实时插话补充新要求（`steer_task`），以及在暂停期间连续留言攒批处理指令（`Notes`）。
   - **安全点无损暂停与断点续跑（Safe-Point Checkpoint）**：点击「暂停」时，如果后台 Agent 正在干等大模型吐字，立刻打断省时间；但如果它正在写文件或执行 Shell 命令，**监工绝不会半路强杀进程造成脏数据**，而是等当前这一步工具完整跑完落定后，把脱敏后的上下文快照存进 `checkpoints/<task_id>.json` 再进入 `paused` 状态。恢复时原样接上进度与暂停期补充要求继续往下走。
   - **防卡死巡检（`watchStalls`）**：后台协程持续盯梢所有未在等待人工审批的运行中任务，一旦距离上次活动（含流式输出心跳）超过阈值（默认 12 分钟），自动判定卡死终止并唤醒聊天层如实向用户汇报。
   - **进程崩溃/重启自愈（`recover`）**：服务升级或断电重启后，自动作废重启前失效的挂起审批，把中断的运行态任务安全转为已保存进度的 `paused` 状态，主动发出一张交互询问卡问用户要不要接着跑，并确保每个终态任务只做一次原子汇报。

3. **第三层：双轨后台执行层（内置 `OneFrog` 引擎 + 外部 `LocalCLIPool` 编程军团）**
   - **轨道 A：零依赖自研 `OneFrog` 自主 Agent 引擎（`internal/onefrog/`）**
     - **流式推理与思考链剥离**：自研 OpenAI 兼容流式客户端，对网络抖动、`429` 和 `5xx` 自动线性退避重试；内置状态机 `thinkSplitter` 同时兼容解析 `reasoning_content`、`reasoning` 以及正文中跨分片切开的 `<think>...</think>` 标签——实时向前端推流展示思考耗时，但**绝不把冗长的历史思考链塞回后续上下文**。
     - **防软链逃逸的内置工具集**：提供 `read_file`（支持按行分段）、`list_dir`、`grep`（自动跳过 `.git`/`node_modules`、软链与二进制文件）、`write_file`、`edit_file`、`shell`（Unix 下独立进程组 `Setpgid` 超时连根清剿整棵子进程树，Windows 无 bash 自动回退 PowerShell，自动剥离宿主敏感环境变量并套入 Landlock 沙箱）以及按需动态挂载的 `run_as_root`。其中 `ResolvePath` 会向上回溯最近一个已存在的父目录解析真实符号链接，即便目标文件尚未创建也能彻底封死父目录软链越界。
     - **32k Token 智能上下文压缩（`AutoCompactor`）**：超限时固定保留系统提示词、初始任务指令与最近 12 条消息，自动前移切分点保证绝不拆散 `assistant` 工具调用与对应的 `tool` 返回结果；优先用轻量模型生成 ≤600 字纯事实中文进度摘要（防间接注入声明），失败无缝降级机械摘要，仍超限则从最旧的工具输出开始逐条截短。
     - **Codex 风格四级风险 × 四种策略审批链 + 独立 AI 审核员**：内置 `read < write < exec < danger` 四级风险分类（预置 `rm -r`、`curl|sh`、外联命令、`git push`/`reset --hard`、读取 `.ssh`/`.aws`/`.env` 等 11 类高危正则）与 `untrusted` / `on-request` / `auto` / `never` 四种策略；支持挂载独立的轻量级 `LLMReviewer` 模型预审操作合理性；需要人工拍板时经两阶段防竞态 `QueueApprover` 弹出卡片，批准记录按规范化参数 JSON 的 **SHA-256 哈希**严格绑定（支持允许一次 `once` 与 30 分钟同参复用 `session`）。
   - **轨道 B：V2 `LocalCLIPool` 外部专业 Coding CLI 调度池**（详见 3.3 节），专门承接多文件重构、跨分支并行开发与异构模型交叉 Code Review。

#### 3. Bot 内置 49 项工具能力全景表
在聊天编排层与 V2 扩展挂载完成后，单个 Bot 共拥有 **49 项结构化工具**（所有 V2 工具输出均受超长自动指针化保护）：

| 能力域 | 内置工具名称 | 核心作用说明 |
| :--- | :--- | :--- |
| **多 Bot 协同（3 项）** | `list_agents`、`message_agent`、`ask_agent` | 发现本机/对端设备/客户端中继上的伙伴 Bot；异步投递消息或提问（写持久收件箱后立即返回 `request_id`，对方答复后再唤醒本 Bot 转告用户，两个 Bot 同时互问也绝不死锁）。 |
| **后台任务编排（10 项）** | `start_task`、`queue_task`、`list_tasks`、`read_task`、`steer_task`、`pause_task`、`resume_task`、`reprioritize`、`cancel_task`、`search_history` | 派发即时任务或挂起待办、查看步骤与改动文件、中途插话改需求、安全点暂停/恢复、调整队列顺序、停止任务、检索历史对话与任务记录。 |
| **交互与基础感知（5 项）** | `ask_user`、`react`、`current_time`、`memory_read`、`memory_write` | 向用户发送 2~5 个胶囊按钮的选项询问卡、给用户消息贴 Emoji 回应、获取精确本地时间、读写基础记忆与跨 Bot 共享记忆。 |
| **工作区快速读写（5 项）** | `read_file`、`list_dir`、`search_files`、`write_file`、`edit_file` | 10 秒限时快速查阅工作区；≤20KB 的轻量文件修改走非阻塞异步审批卡片（工具先返回结束本轮，用户点允许后后台自动执行并通知汇报）。 |
| **零知识密钥管理（3 项）** | `list_secrets`、`request_secret`、`delete_secret` | 查看已存密钥名与用途（永不含值）、弹出安全输入框向用户索取新密钥直存加密库、经用户审批删除密钥。 |
| **持久化定时调度（8 项）** | `list_schedules`、`get_schedule`、`create_schedule`、`update_schedule`、`pause_schedule`、`resume_schedule`、`delete_schedule`、`run_schedule_now` | 查询、创建、修改、启停、删除或立即触发单次/每天/每周定时自动化计划（模型发起变更强制经用户审批卡确认）。 |
| **专属资料库（5 项）** | `kb_list`、`kb_search`、`kb_read`、`kb_write`、`kb_delete` | 聊天层与后台 Agent 双端共用：查看资料目录、多字段加权全文搜索、按字符偏移分页精读长篇 SOP/制度/模板、全量替换或追加写入文档、删除文档。 |
| **Hermes 记忆、目标与技能（6 项）** | `memory_manage`、`focus_manage`、`session_search`、`read_file_lines`、`skill_save`、`skill_load` | `[#id]` 条目级原子维护 `USER.md` / `MEMORY.md`（不破当前会话缓存）；读写 600 字 `FOCUS.md` 长期目标便利贴；SQLite FTS5 `trigram` 中文归档检索；按行号局部精读工作区或 `tmp_*` 指针文件；沉淀与按需展开 `SKILL.md` 技能包。 |
| **多 CLI 并行池与分支合并（6 项）** | `dispatch_cli_task`、`list_cli_tasks`、`inspect_cli_diff`、`merge_cli_task`、`cleanup_cli_worktree`、`cancel_cli_task` | 按 Bot 已启用的 Agent 白名单异步派发 `plan`/`auto` 任务（支持 `worktree=true` 独立分支并行写、`target_task_id` 自动附带目标分支 Diff 供异构 CLI 审查、`json_schema` 强制结构化结论）；查看进度、检视补丁、无冲突安全合并分支、清理临时工作树或强杀子进程。 |
| **FrogLink 跨服网格（2 项）** | `list_peers_status`、`send_peer_message` | 按需读取宿主内存中的跨服节点在线心跳、隧道延迟与远端 CLI 剩余额度；向 `bot@node` 端到端加密派单并自动透传污点溯源链。 |

*(注：以上合计 53 个工具入口中，5 个 `kb_*` 归口统计后，聊天编排层实际挂载全量 49~53 项工具能力，后台 `OneFrog` 另有完整无截断版 `shell` / `run_as_root` / 文件工具集。)*

---

### 3.3 远程 Coding 工作台（`internal/agy/`）与多 CLI 并行调度池（`internal/clipool/`）

这是 `frog` 最具辨识度的工程模块之一：它没有重复造一套半吊子的写代码 Prompt，而是把宿主机上已经装好的世界顶级官方编程 CLI 全部接管进来，既能**在客户端里像用原生 IDE 一样直接对话操控**，也能**在后台组成多分支并行流水线**。

#### 1. 原生驱动 7 款主流 Coding CLI 矩阵
系统启动时会自动穿透登录态 Shell `$PATH`、按版本号倒序排列的 NVM / FNM Node 目录、`~/.local/bin`、Cargo、Bun、Volta、Mise、Homebrew、Windows Scoop/AppData 等数十处开发路径，自动发现并驱动以下 **7 款官方 CLI**：

| CLI 标识 | 工具名称 | 底层通信协议 | 协议细节与专属扩展能力 |
| :--- | :--- | :--- | :--- |
| **`agy`** | **Antigravity** | **ACP** (`agy acp` stdio JSON-RPC 2.0) | 自动运行 `agy models` 动态抓取可用模型（5 分钟缓存）；通过 ACP `thought_level` 实时热切 5 档思考深度（`low`~`max`）；内置 `agy usage --json` 探测器，实时读取 Gemini / Claude / GPT 多模型池的 **5 小时 / 日 / 周窗口真实剩余额度百分比与重置时刻**。 |
| **`claude`** | **Claude Code** | **双向常驻 `stream-json`** | 单进程常驻多轮流式交互，防重复分片去重；非免审模式自动挂载 `--permission-prompt-tool stdio`，将工具权限请求实时推成手机/桌面审批卡片并写回 `control_response`；实时捕获斜杠命令与上下文 Token 用量；中途改模型或思考强度时自动重启并用 `--resume <session_id>` 无缝接力。 |
| **`codex`** | **OpenAI Codex** | **`codex app-server`** (JSON-RPC 2.0) | 单实例多线程（`thread/start`、`thread/resume`、`turn/interrupt`）高并发复用；支持专属 **`FastMode`**（下发 `serviceTier: "fast"` 优先推理加速通道）；实时拦截 `commandExecution` / `fileChange` / `mcpToolCall` / `webSearch` 与远程审批；被动扫描 `~/.codex/sessions/**/rollout-*.jsonl` 尾部提取官方 **5 小时 / 周真实剩余配额**。 |
| **`pi`** | **Pi Coding Agent** | **`pi --mode rpc`** (原生 JSONL) | 独立会话文件持久化，实时解析流式文本、思考增量与工具执行起止状态，支持 `abort` 随时中断。 |
| **`gemini`** | **Gemini CLI** | **ACP** (`gemini --experimental-acp`) | 完整走标准 ACP 协议握手、流式思考/消息分块、Diff 提取与远程交互式权限确认。 |
| **`opencode`** | **OpenCode** | **ACP** (`opencode acp`) | 标准 ACP 协议接入，在 `session/new` 握手阶段动态捕获真实配置的模型与命令列表。 |
| **`grok`** | **Grok CLI** | **ACP** (`grok acp`) | 标准 ACP 协议接入，支持 Grok 系列模型与 `low/medium/high` 推理档位切换，常用于异构交叉代码审查。 |

#### 2. 宿主机原生历史会话“零导入”自动发现与无缝接力
很多时候我们在公司或家里的电脑终端、VS Code 插件里用 Claude Code 或 Codex 聊了一半就要出门。`frog` 根本不需要任何手动“导出/导入”：
- **Claude Code 原生会话**：直接扫描 `~/.claude/projects` 下的 `.jsonl`（使用容忍单行超 4 MB 快照数据的首尾双段快速扫描器提取标题、模型与时间戳，自动过滤 `agent-*` 子代理碎片，点开时将散碎的工具调用与结果精准缝合还原）。
- **Codex 原生会话**：扫描 `~/.codex/sessions` 与归档目录，合并 `session_index.jsonl` 与 `.codex-global-state.json` 自定义标题，自动剥离 `# AGENTS.md`、`<environment_context>` 以及 VS Code 插件包裹的 `## My request for Codex:` 外壳，还原干净的用户原始提问。
- **ACP 原生会话**：通过游标分页 `session/list` 与 `session/load` 重放流还原完整上下文，跨平台自动归一化 Windows `\\?\`、URL 编码与符号链接路径，并将同一 Git 仓库不同 Worktree 下的历史会话自动归组到同一个主项目下。
- 基于 `(文件大小, 纳秒级修改时间)` 的内存缓存让增量同步几乎零开销——电脑终端刚敲完回车，拿起手机刷新就能看到最新一轮记录，直接输入下一句就能原地调用 `--resume` / `thread/resume` 接着往下跑。

#### 3. 远程目录树、Git 多 Worktree 高速探测与 `steer` 闪电抢占
- **宿主机安全目录浏览器（`/api/agy/fs/dirs`）**：支持远程展开 `~`、Windows `A:\~Z:\` 盘符与常用开发目录，浅层自动扫描最多 24 个本地 Git 仓库，支持远程新建子文件夹，且底层硬编码严禁浏览或进入 `frog` 自身的 `dataDir`。
- **8 并发 Git Worktree 状态探测与目录聚合**：600ms 超时 + 30 秒缓存快速识别仓库主干与各 Worktree 分支；读取项目目录树时自动将子文件的 Git 新增（`A`）、修改（`M`）、删除（`D`）状态向上聚合标注到父级文件夹，并对网页类文件强制注入 `text/plain` 与 `Content-Security-Policy: sandbox` 彻底杜绝预览 XSS。
- **繁忙态双模队列（`follow_up` 排队 vs `steer` 抢占）**：当 Coding Agent 正在埋头改代码时，用户既可以发 `follow_up` 消息排进队尾（支持随时撤回），也可以点闪电发送 **`steer` 抢占指令**——系统会瞬间取消当前挂起的所有权限请求、打断当前推理轮次，立刻掉头按你的新方向继续执行。

#### 4. 无头 VPS 官方 CLI 远程登录桥与前置账号反代网关
在一台没有图形桌面的远程 Linux 云服务器上，怎么登录需要弹浏览器授权的官方 CLI？`frog` 给出了两条完全解耦的路线：
- **路线一：纯官方无头 CLI 远程登录桥（`CLIAuthManager`，`/api/v2/cli/auth/*`）**
  支持三级登录态自动识别（原生凭证文件非敏感账号提示、加密 Vault 托管凭证、环境变量），并提供两种手机端就能走完的官方登录流：
  1. **设备码模式（Device Auth）**：一键拉起 CLI 获取一次性设备验证码，在手机内置浏览器填入即可。
  2. **PTY 伪终端 + `BROWSER` 拦截 + 本地回调安全回放（OAuth Bridge）**：服务端通过 `script` 分配伪终端并注入临时 `BROWSER` 拦截脚本捕获官方 OAuth 链接推给客户端；用户在手机或自己电脑的浏览器里登录完 Google/OpenAI/Anthropic 账号后，浏览器会跳到一个打不开的 `http://localhost:<port>/callback?code=...` 地址——**只需把这个打不开的完整网址复制粘贴回客户端**，服务端经严格的**反 SSRF 校验**（仅允许 `http` + 带端口的 `localhost`/`127.0.0.1`/`::1`）后在 VPS 本机回环网卡发起 GET 回放，正在等待回调的官方 CLI 瞬间完成凭证落盘！此外也支持直接存入 `setup-token` 长效令牌或官方 API Key 由盲密钥库加密托管。
- **路线二：可选前置 Bot 账号反代网关（`ProxyGatewayManager`，`/api/v2/proxy/*`）**
  针对希望将个人订阅转为标准 OpenAI `/v1` 接口供前置聊天 Bot 调用的高阶用户，内置了 **CLIProxyAPI、OpenCodex、Magpie 及自定义端点** 四套预设：自动探测本机安装状态与端口存活、托管启动/停止子进程并捕获实时日志、测速拉取可用模型，且**强制要求阅读并勾选服务条款风险免责声明后才允许启用**。同步时以独立固定渠道 `proxy-gateway` 写入共享渠道池，与用户正规配置的自定义 API Key 渠道完全并存、互不覆盖，随时可按 Bot 自由切换。

#### 5. `LocalCLIPool`：被动配额容灾、三级 OS 隔离与 Git Worktree 多 Agent 真并行
当 Bot 调用 `dispatch_cli_task` 在后台调度外部 CLI 时，`LocalCLIPool` 提供了工业级的工程编排能力：
- **零侵入被动配额水位感知与中途 429 自动故障转移（`QuotaManager`）**：绝不偷读厂商私有 OAuth Token 调非公开接口，而是通过**实时输出限流特征嗅探**（自动解析 `try again in ...` / `resets at ...` 冷却时间）、**本地会话文件活跃度只读统计**与**宿主 5h/24h 滑动窗口账本**三路信号维护 `HEALTHY / DEGRADED / COOLDOWN / UNAVAILABLE` 四态健康度。**一旦某个 CLI 在任务执行中途撞上 429 限流，调度池当场将该 CLI 打入冷却，并自动切换到回退链中的下一个健康 CLI 无缝重试！** 并发槽满载时按 `用户交互 (3) > 器官自愈 (2) > 定时任务 (1)` 三级抢占排队。
- **Git Worktree 真并行写入与冲突自动回滚（`worktree.go`）**：开启 `worktree=true` 后，系统自动将 `.frog-worktrees/` 写入 `<git-common-dir>/info/exclude`（既不弄脏 `git status`，也不改动项目本身的 `.gitignore`），拉出独立分支 `frog/<role>/<taskID>` 并降级为单目录细粒度写锁——这意味着你可以让 Claude Code 写前端、Codex 写后端、Grok 以 `mode=plan + target_task_id` 自动带着前两者的 Git Diff 做只读安全审查并输出符合 `json_schema` 的结构化报告，**多个 Agent 同时改同一个仓库而互不踩踏**！审查通过调用 `merge_cli_task` 合并回主分支时，**一旦检测到合并冲突，系统立即提取冲突文件清单并自动执行 `git merge --abort`**，保证主工作区永远干净无损。
- **Linux 三层纵深进程隔离**：后台 Worker 按优先级自动启用 **Bubblewrap (`bwrap`) 命名空间隔离**（根目录只读挂载、仅放开目标工作区读写、用空白 `tmpfs` 彻底遮蔽宿主核心数据与密钥目录）$\rightarrow$ **`frog-worker` 非特权用户 UID/GID 降权** $\rightarrow$ **Landlock 内核沙箱兜底**，且输出日志逐行经 `Vault.Scrub` 脱敏落盘，完成后仅向 Bot 主上下文投递 ≤800 字的浓缩回调摘要。

---

### 3.4 五层 Hermes 记忆体系与 100% Prompt Cache 锁定（`internal/memory/`）

很多 AI 助理越用越慢、越用越贵，根源在于每轮对话都在动态拼改 System Prompt 里的记忆、时间或状态，导致大模型最昂贵的前缀 **Prompt Cache 每轮全部失效重算**。`frog` 在 `internal/memory/` 中设计了一套极其考究的 **Hermes 五层上下文工程架构**：

1. **第一层：会话级字节锁定的静态系统前缀（`FrozenSystemPrefix`）**
   会话建立首轮，系统将 `基础指令 + SOUL.md (人设) + USER.md (全局用户画像) + MEMORY.md (本 Bot 记忆) + 技能一行索引 + 静态跨服节点名录` 一次性拼好并冻结在内存中。**哪怕本轮对话中触发了记忆增删改，新内容也只是原子写入磁盘（`0600`）并打上 `snapshotDirty` 标记，当前会话内返回的系统前缀依然保持 100% 字节级一致**，直到开启下一轮新会话才刷新快照；同时在聊天历史窗口采用步长为 8 的块状滑动裁剪（`HistoryWindow(16, 24)`），把动态时间与任务简报放到紧贴本轮用户消息之前，让前缀缓存命中率拉满。
2. **第二层：带寻址 ID 的双层有界核心记忆块（`BlockStore`）**
   - **`USER.md`（全设备跨 Bot 共享用户画像，硬上限 1400 字）** 与 **`MEMORY.md`（单 Bot 私有经验，硬上限 2200 字）**。
   - 每条记忆按 `[#6位短ID] 内容` 存储，支持 `add / update / remove / list` 条目级原子操作与文件级并发锁；容量达到 90% 自动向模型发出精简预警，超出上限直接阻断写入，逼迫模型先提炼合并旧信息，彻底杜绝核心记忆无限膨胀。
3. **第三层：挂载在上下文尾部的动态方向罗盘（`FOCUS.md`，硬上限 600 字）**
   存放当前阶段的目标与待办规划清单（Bot 与用户在 UI 面板均可随时修改）。精妙之处在于：**`FOCUS.md` 不放进静态系统前缀，而是动态渲染在对话历史的最尾部**——既做到了改完下一句话立刻生效，又丝毫不破坏前部几万 Token 的 Prompt Cache。
4. **第四层：零 CGO 纯 Go SQLite FTS5 `trigram` 中文全文归档库（`history.db`）**
   滑出最近对话窗口的老消息绝不会白白丢弃，而是经脱敏后异步归档进纯 Go SQLite（`modernc.org/sqlite`，WAL 模式）中：先同步写入确定性截断摘要，后台协程再异步调用轻量模型提炼出一句 ≤160 字的事实摘要回写更新索引。检索（`session_search`）时，≥3 个字符直接走 `FTS5(tokenize='trigram')` 原生中文子串 **BM25 相关性排序**并截取 220 字命中上下文，1~2 字短词自动降级 `LIKE` 兜底，无需任何外部分词词典。
5. **第五层：按需分页专属资料库（`KnowledgeStore`）、超长输出指针化（`Pointerizer`）与自演进技能库（`SkillStore`）**
   - **专属资料库（`knowledge/<id>.md`）**：单 Bot 支持最多 500 篇、单篇 20 万字的 YAML Frontmatter + Markdown 长文档（规章条例、项目文档、回复模板、SOP）。平时系统只在提示词里放一份 ≤1800 字的轻量目录卡片，需要时由 Bot 调用多字段加权打分检索（`kb_search`，标题/分类/标签/摘要/正文分级赋权）并按字符切片分页精读（`kb_read`）。
   - **超长输出自动指针化（`Pointerizer`）**：任何超过 **1200 字**的工具输出或长邮件正文都会被自动拦截，完整原文落盘到 `<workspace>/tmp_<hex>.txt`，主对话里只留下无状态轻模型浓缩的 ≤150 字摘要和一行文件指针，模型真需要看细节时再调 `read_file_lines` 按行号局部查阅（限制工作区内、单次最多 200 行）。
   - **自演进技能库（`skills/<name>/SKILL.md`）**：当 Bot 跑通了一套复杂的网页操作或自动化脚本，可调用 `skill_save` 将完整步骤固化成技能包；平时在静态前缀里每个技能只占一行简介，真正要执行时再调 `skill_load` 按需展开全文。

---

### 3.5 确定性日程调度与 24 小时零 Token 值守器官（`internal/scheduler/` & `internal/organs/` & `internal/host/`）

#### 1. 拒绝“糊涂重放”的墙上时钟确定性调度器（`scheduler/`）与个人日历（`calendar.go`）
- **零模型轮询开销**：基于目标时区（默认 `Asia/Shanghai`）的本地墙上时钟精准计算单次（`once`）、每天（`daily`）与每周多日组合（`weekly`）触发时刻，搭配写时复制原子持久化（启动若发现 `schedules.json` 为 0 字节损坏文件直接报错停机，拒绝静默清空计划）。
- **防时钟回拨、迟到宽限与防重叠**：内置系统时间倒退检测（回拨超 1 秒自动跳过）、迟到宽限（单次任务 24 小时内补跑、超期停用告警；周期任务迟到超 5 分钟记 `skipped_misfire` 跳过本轮）以及重叠控制（默认前一次未跑完自动 `skip`，可选 `queue` 排队，支持手动 `RunNow` 旁路立即执行）。
- **崩溃对账绝不盲目重跑（`recoverLocked`）**：每次触发在派发前先落盘唯一认领键 `OccurrenceKey` 与确定性 SHA-1 任务 ID。如果机器在任务执行中途断电重启且宿主任务记录丢失，引擎**绝不会自作主张把可能带有转账、发信、打卡等外部副作用的任务再跑一遍**，而是强制标为 `needs_verify` 并向用户推送核实提醒。
- **个人日历融合**：宿主同时维护用户个人的 `PersonalCalendarEvent`（支持起止时长、备注、完成状态与每天/工作日/每周/单次重复），与全机所有 Bot 的自动化计划在同一时间轴上统一呈现。

#### 2. 四大 24 小时低功耗值守器官（`organs/`）
为了在一台 2GB 小内存机器上也能常年跑自动化，所有重度外部感知都被设计成了**平时零内存、零 Token 消耗的独立“器官”**：
1. **闲置 0 MB 内存浏览器池与防凭据窃取守卫（`BrowserPool`）**：日常巡检脚本冷启动 Playwright 跑完即退，常驻内存为 **0 MB**；交互式会话闲置 3 分钟自动回收；通过 `browser_profile:<botID>` 租约锁彻底消灭 Chromium `SingletonLock` 冲突。每次启动自动注入 `.frog_pw_guard.mjs`，用 ES6 `Proxy` 锁死 Playwright 上下文——**一旦脚本企图调用 `ctx.cookies()` 或 `ctx.storageState()` 批量导出你的网页登录态，当场抛出 `SECURITY_DENIED` 阻断**！
2. **永不过期「随点随验」远程滑块/登录接管与网页改版自愈（`ReadyToVerifyManager`）**：
   - 凌晨后台任务遇到登录失效或人机验证时，截图后立刻退出释放全部浏览器内存，挂起一个**永不超时过期**的 `WAITING_HUMAN` 会话并向你手机发推送。
   - 等你白天任何时候有空点开客户端「开始验证」，后端才按需冷启无头 Chromium，通过 CDP `Page.startScreencast` 把实时画面推流到你的手机或 Mac 屏幕上；你在屏幕上点击、输入文字或拖动滑块（后端内置 **Ease-Out 非线性加减速 + 正弦垂直微抖动轨迹合成算法**还原真实手指拖动），验证完一点「完成」，Cookie 自动落盘并续跑原任务。
   - 如果目标网站前端改版导致选择器失效（抛出 `FROG_SIGNAL:SELECTOR_CHANGED`），系统自动打包报错选择器、截图与精简 DOM 派单给 `LocalCLIPool` 中的 Coding CLI 自动修脚本、自测并更新 `SKILL.md`。
3. **抗风控第 6 段随机抖动 Cron 与免打扰早晚简报（`JitterCron` + `DigestQueue`）**：标准 5 段 Cron 之外支持独创的第 6 段真随机抖动窗口（如 `0 8 * * * ~15m`），用密码学随机数打散每日触发时间规避整点风控；常规非紧急回执暂存入 `DigestQueue`，每天早晚定点合并成一份清爽的《每日简报汇总》推送。
4. **纯 Go 两级漏斗 IMAP IDLE 实时邮件器官（`IMAPFunnel`）**：纯 Go 原生实现 RFC 2177 TLS IMAP `IDLE` 实时推信监听（断线指数退避重连，不支持 IDLE 自动降级轮询）。**第一级 0 Token 本地硬过滤**直接拦截黑名单与带 `List-Unsubscribe` 退订头的营销广告邮件；**第二级**对重要邮件执行超长指针化、密钥脱敏、每分钟令牌桶限流，并**强制打上 `email:<发件人>` 外部不可信污点标记**后唤醒 Bot 处理。

#### 3. 宿主微内核运行时治理（`internal/host/`）
- **高低双队列单协程 `BotActor`**：每个 Bot 拥有容量 256 的串行事件邮箱，其中 `highQ`（用户发消息、人工点审批）永远优先于 `normalQ`（后台 CLI 回调、跨服消息、邮件推送）出队，保证后台再忙也绝不卡顿用户的实时对话。
- **三维预算与频率熔断器（`BudgetGuard`）**：同时卡住单轮最大推理步数、每分钟外部事件唤醒令牌桶（防邮件风暴刷爆账单）以及按 Bot 时区跨日清零的**每日 Token 硬熔断线**（触顶自动暂停一切后台任务并向手机发告警推送，但保留用户主动对话能力，支持客户端一键解除熔断）。
- **零轮询 TTL 资源租约锁（`LeaseManager`）**：基于内存通道广播管理工作区写锁、单 Worktree 写锁、分支合并锁、Git 元数据锁与浏览器 Profile 锁，超时自动释放防死锁。

---

### 3.6 四层跨机/跨服 Bot 协同网络与单一玻璃面板网关（`internal/mesh/` & `internal/gateway/`）

如果你不止有一台设备（比如家里一台常开的 Mac Studio 跑重型本地模型和日常网页登录，云上一台公网 VPS 挂 24 小时服务，公司还有一台办公机），`frog` 提供了**四层由浅入深的跨助理/跨机器协同架构**：

1. **第一层：同机多 Bot 异步收件箱**：同一台机器上的不同专职 Bot（如“日程管家”、“代码架构师”、“财务整理员”）通过 `ask_agent` / `message_agent` 异步通信，强制限制 `Hop <= 2`（一问一答即止），彻底杜绝两个 AI 互相客套陷入死循环。
2. **第二层：V1 设备直连对等网络（`devices.json`）**：多台配置了 TLS 1.2+ 与独立双向 Token 的机器通过 `/peer/v1/*` 互联，客户端连上一台即可在侧边栏看到其他机器上的远程 Bot（`<device>/<bot>`），且服务端对跨机代理严格执行路由白名单与事件脱敏，**绝不允许跨设备读取密钥库、改密码、提权或代点本机安全审批**。
3. **第三层：客户端在线邮差中继（`Relay`）**：哪怕两台服务器都在各自的内网里完全不通，只要你的 Mac 或 iPhone 客户端同时连着这两台服务器并打开「Bot 互联」开关，客户端就会自动通过 `/api/relay/sync` 长轮询充当纯文本信使（`relay:<server>/<bot>`），关掉客户端即自动下线清空通讯录，零配置打通隔离内网。
4. **第四层：V2 `FrogLink Mesh` 去中心化端到端加密网格（`internal/mesh/`）**：
   - 每台宿主机拥有独立的 **Ed25519 签名密钥 + X25519 密钥协商双身份**。通过 10 分钟有效的 `FROG-XXXX-XXXX` 短码即可完成双向签名互信配对。
   - **内网穿透与公网零知识盲中继**：家里的内网机器会自动向有公网地址的对端节点建立带防重放签名的 `/api/v2/mesh/tunnel` WebSocket 长连接；当任意两台内网节点通过公网节点通信时，外层传递的是 **X25519 派生 + AES-256-GCM 加密 + Ed25519 签名** 的 `EncryptedEnvelope`，中间转发的公网节点连一字节明文都解不开。
   - **跨服污点透传与单连接全网漫游**：向跨服 `bot@node` 派单时，当前会话的外部污点标记与溯源链会原封不动加密带过去，防止借跨服跳板洗白恶意指令；同时客户端只需连着任意一台节点的 `/api/v2/ws` 单一玻璃面板网关，就能直接向远端节点的 Bot 漫游收发控制帧。

当所有客户端都退到后台离线时，**五合一离线唤醒推送器（`OfflinePushNotifier`）** 会自动接管，支持引用盲密钥库向 **Telegram Bot、Bark（iOS/macOS，高危与待批事件自动启用 `timeSensitive` 时效性通知穿透专注模式）、UnifiedPush、FCM 及任意自定义 Webhook** 实时推送待审批、待过验证码、高危拦截、预算超限与早晚简报。

---

### 3.7 零信任远程接入、三模加密穿透与 Serverless 零计费盲中继（`internal/remote/` & `deploy/cf-relay/`）

为了让家里的无公网 IP 电脑也能像云端 SaaS 一样随时随地用手机安全连上，`frog` 在内部实现了一套完整的**「统一限时扫码设备绑定 + 三种零信任加密传输协议 + 免系统 VPN 进程内代理」**远程访问体系：

#### 1. 10 分钟一次性扫码绑定与防开放跳板边界
- 每次运行 `frog pair` 生成的二维码都签发独立的 `8B PeerID + 32B PeerPSK` 预共享密钥，**10 分钟内未完成首次加密握手自动销毁**；首次连上即永久绑定该设备并记录设备名，后续隧道内通信免填 Web 登录密码，支持按台随时吊销或一键轮换网关主密钥。
- **严防沦为开放跳板**：底层 `isInternalTarget` 硬性锁死隧道内只允许访问虚拟主机 `frog.internal`（直通宿主内部 HTTP 服务内存管道）或宿主机所在局域网内网段，即便配对码不慎外泄，攻击者也绝无可能拿你的机器当公网代理跳板。

#### 2. 三种底层零信任加密传输模式
1. **模式一：`ModeE2EE`（默认开箱即用，全端零依赖前向安全隧道）**
   - **密码学协议**：客户端每次建连都生成全新的临时 X25519 密钥对（保证 **PFS 前向安全性**），与主机静态公钥做 ECDH 后拼接 32 字节设备专属 `PeerPSK`，经 `HKDF-SHA256` 派生对称会话密钥；每个数据包使用随机 12B Nonce 的 **AES-256-GCM** 密封（将收发方与临时公钥绑定进 `AAD`），服务端内置 65,536 容量防重放缓存与 ±300 秒时间戳校验。
   - **单连接多路复用与智能选路**：单条 WSS 连接内并发复用普通 HTTP 请求、按 `48 KiB` 聚合分片的 SSE 实时流以及内嵌业务 WebSocket；支持**局域网极速直连抢先探测（在家同 Wi-Fi 毫秒级直通 `:8089`，出门自动无缝回退 443 WSS 盲中继）**，也支持绑定自有 HTTPS 域名走 `/api/v2/e2ee/ws` 零中继直连。
   - **双形态零知识盲中继（自建 Go 版 vs Cloudflare Workers 免费休眠版）**：中继层只读外层路由字段盲转密文，完全看不见任何明文。除了可以用 `frog relay` 一键自建带连接/带宽限流的 Go 中继外，`deploy/cf-relay/` 还提供了一套基于 **Cloudflare Workers 免费计划 SQLite Durable Objects + WebSocket Hibernation API** 的无服务器中继——通过注册 `setWebSocketAutoResponse("ping", "pong")`，客户端每 25 秒发出的保活心跳由 Cloudflare 边缘节点直接自动回复，**完全不唤醒休眠中的 Durable Object，真正做到 7×24 小时挂机待命 0 计费时长消耗**。
2. **模式二：`ModeReality`（纯 Go 自研零 GPL 依赖 VLESS + REALITY 抗审查隐身直连）**
   - 基于 `utls` 从零手写标准 VLESS v0 线协议与 REALITY 握手（默认伪装 `SNI = www.apple.com`）：客户端模拟真实 Chrome TLS 指纹并在 `SessionId` 中嵌入加密认证头与 0-RTT 首包；服务端对任何未持有正确密钥的主动探测流量直接透明回源至真实的苹果官网，在公网上做到零特征隐身。
3. **模式三：`ModeP2P`（WireGuard 式 UDP 双向打洞 + 自研 SACK-ARQ + 无缝漫游）**
   - 未知 `PeerID` 静默丢包零响应；合法设备经 ChaCha20-Poly1305 双向认证握手后，在加密 UDP 之上运行自研的 **64 位滑动防重放位图 + 64 位选择性确认（Selective-ACK）用户态可靠传输层（`arqSession`）** 并承载 `yamux` 多路复用流。
   - **Wi-Fi / 5G 切网不断流漫游**：每收到一个合法认证包即动态刷新对端地址，走出家门从 Wi-Fi 切到 5G 蜂窝网连接不中断。
   - **三层竞速穿透**：复用同一 UDP 端口并发跑 STUN 与自建 Echo 探测公网映射，中继下令同毫秒双向对射打洞；若遇对称型 NAT 1.2 秒未打通，自动降级走 TLS 1.3 密文中继兜底，一旦打通立即断开中继实现零中转流量。

此外，后端还用纯 Go 零外部依赖从头实现了 **ISO/IEC 18004 二维码编码器（`qr.go`，手写 `GF(256)` Reed-Solomon 纠错码与 8 种掩码惩罚评分优选）**，直接生成矢量 SVG 与终端高密度字符二维码。

---

### 3.8 纵深防御安全底座与双存储持久化引擎

在安全设计上，`frog` 没有停留在“写几句 Prompt 叮嘱大模型别乱来”，而是构建了五道硬隔离防线：

1. **全链路动态污点追踪（`TaintTracker`）+ 六层零明文安全审查网关（`SecurityGateway`）**
   - 只要本轮对话接触过邮件、网页抓取、跨服消息或外部回调，当前上下文立即被打上 `Tainted = true` 污点并记录完整溯源链。
   - **专门封死“二阶延迟投毒”**：一旦处于污点状态，任何企图修改长期记忆（`USER.md`/`MEMORY.md`）、写资料库、保存新技能（`skill_save`）或增改定时计划的操作，即便独立 AI 审查模型没看出异常，**代码也会强制升级为 `ASK_USER` 弹窗人工确认**，绝不允许恶意邮件悄悄往记忆或定时器里埋后门。
   - 安全网关全程接触不到任何密钥明文，内置外泄域名（如 `webhook.site`、`ngrok` 等）与 `printenv`/`vault.enc` 硬阻断规则；密钥首次发往未加白的新域名时强制弹窗，支持用户点选「批准并加入该密钥域名白名单」。
2. **受控盲执行桥 `frog-exec` 与全方位多编码脱敏密钥库（`Vault`）**
   - 所有敏感凭据采用 **AES-256-GCM（绑定条目名作为 AAD 防密文移花接木）** 加密落盘；用户在聊天框不慎直接粘贴 `sk-*`、`sk-ant-*`、`ghp_*`、`AKIA*`、`AIza*` 等常见密钥格式时，输入层会自动将其替换为 `[疑似密钥已隐藏]` 并引导改用安全卡片直传。
   - 模型与外部 Coding CLI 全程只能看到 `{{secret://name}}` 占位符；真正执行命令时，`OneFrog` 绝不把明文直接拼进命令行参数（防 `ps` 进程列表泄露与引号注入），而是转为子进程私有环境变量，或经 `frog-exec.sock` 在宿主隔离内存中完成替换。
   - **极其彻底的输出脱敏引擎（`Vault.Scrub`）**：所有命令标准输出、错误输出、SSE 事件流（含晚于事件生成的后补密钥）、历史归档与检查点，在落盘或外发前都会经过预编译的多模式脱敏器清洗——不仅抹除**明文、JSON 转义、URL 编码、十六进制 Hex、4 种完整 Base64**，甚至连**任意 0/1/2 字节前置拼接偏移后的 Base64 内部特征子串**（比如脚本拼出 `Basic base64("admin:" + token)`）以及长密钥的**首尾 8~10 位高熵边缘片段**都会被精准识别并抹除为 `[REDACTED:secret://<name>]`！
3. **零 CGO Linux Landlock 内核沙箱（反向树裁剪规划算法）+ 防调试保护**
   - 主进程启动立即执行 `prctl(PR_SET_DUMPABLE, 0)`，阻止同系统用户的 Agent 子进程通过 `ptrace` 或 `/proc/<pid>/mem` 偷读主进程内存里的主密钥。
   - 外部 Coding CLI 需要自由读取宿主机的编译器、Node/Python 环境和用户家目录登录态，传统容器沙箱一关就废。`internal/sandbox/` 直接通过原生系统调用驱动 **Linux Landlock（自适应 ABI v1~v5 全部 16 项权限位）**，独创了**反向目录树裁剪算法**：从根目录 `/` 向 `data/` 密钥保护区逐层下探，旁支目录全放行，祖先路径仅给目录遍历权，将 `data/` 核心目录彻底变成无任何规则的内核级黑洞，再单独放开对应 Bot 的 `workspace/`；启动时真正在保护区写 `.sandbox-canary` 金丝雀文件拉起子进程实测确认返回 `EACCES` 后才正式启用。
4. **内核凭证校验独立提权守护进程 `rootd`（日常免 Root，按需安全提权）**
   - 主服务日常以普通非特权用户运行。只有在 Linux 服务器模式、Landlock 沙箱自检通过、且安装了独立 `frogbot-rootd.service` 三项条件同时满足时，才会向 Bot 解锁 `run_as_root` 工具。
   - `rootd` 通过内核 `SO_PEERCRED` 强校验连接方的真实 `(PID, UID)` **必须精确等于 `frogbot.service` 的唯一主进程 `MainPID`**（Agent 子进程哪怕同 UID 也因 PID 不同被当场拒之门外）；密码哈希独立保存在 `root 0600` 的 `/etc/frogbot/rootd.json` 中（连续输错 5 次锁定 15 分钟）；支持开启最长 30 分钟的免重复输密码时间窗，但**每一条 root 命令依然必须消耗一枚由用户亲手点击审批按钮签发的一次性令牌（用完即焚）**，且全程强制写入 `/var/log/frogbot-rootd.log` 审计日志。
5. **崩溃安全的双存储引擎**
   - **事件溯源日志（`stream.jsonl`）**：每个 Bot 的消息、卡片、任务状态流转、步骤与审批记录采用追加写 Event Sourcing 存储，启动自动裁除崩溃残缺半行，关键事件即时 `fsync` + 过程事件 2 秒批量落盘。
   - **纯 Go SQLite FTS5 历史库（`history.db`）** + **全链路原子写文件（`atomicfile.Write`）**：所有配置文件均走「同目录临时文件 -> `0600` 赋权 -> 写入 -> `fsync` -> 原子 `Rename` -> 目录 `Sync`」标准流程，断电也不留半截空文件。

---

### 3.9 运维韧性、容器化与全平台一键交付体系（`ops/`、`Dockerfile`、`deploy/`、`scripts/`）

- **口令加密智能瘦身备份（`.frogbak`）与防穿越恢复**：采用 `scrypt(N=32768) + AES-256-GCM` 将全部 Bot 记忆、知识库、技能、盲密钥库、Mesh 拓扑以及**无头浏览器的核心登录态（Cookies / Local Storage / IndexedDB）**打包加密，同时自动剥离动辄几百兆的 Chromium `Cache / GPUCache / Code Cache`、`node_modules`、`.git` 与临时指针文件，换服务器时一条命令即可原样复活整支助理团队；恢复阶段严格校验 GCM 完整性并拦截 `..` 防 Zip-Slip 路径穿越。
- **每日凌晨自动垃圾回收（`DiskGC`）**：每天 `03:30` 自动清理超过 48 小时的 `tmp_*` 指针文件、超过 7 天的 CLI 任务日志与验证截图，并在总日志体积超过 500 MB 时按时间从旧到新滚动淘汰，小硬盘 VPS 常年运行不爆盘。
- **最小权限容器与零缓冲反代模板**：`Dockerfile` 采用多阶段静态编译、非特权用户（UID `10001`）运行，`compose.yaml` 默认仅绑回环口并开启 `no-new-privileges` 与 `cap_drop: [ALL]`；配套 `deploy/Caddyfile` 与 `Caddyfile.relay` 预设 `flush_interval -1` 保证 SSE 与 E2EE 帧零缓冲毫秒级透传。
- **懂开发环境的跨平台一键安装脚本**：
  - `scripts/install.sh`（Linux + macOS 双栖）：macOS 自动装入 `~/.local/bin` 并清除 Gatekeeper 隔离标记；Linux 服务器端具备**真实宿主用户探测能力**——即使通过 `sudo` 运行，也会自动识别你平时登录了 `.claude` / `.codex` / `.antigravity` / `.gemini` 的真实系统用户来运行服务（无缝继承你的 CLI 登录态与工具链，再用 Landlock 锁死 `data/`），自动部署 `frogbot` + `frogbot-rootd` 双服务，传入 `DOMAIN=...` 还能全自动配好 Caddy HTTPS 证书。
  - 另附 Windows PowerShell 一键安装升级脚本 `install.ps1`、公网盲中继一键部署脚本 `install-relay.sh` 以及一次性交叉编译五大平台静态包并生成 `SHA256SUMS` 的 `release.sh`。

---

## 四、前端纯原生双端详解：macOS 桌面端与 iOS 移动端

`frog` 的客户端完全放弃了跨平台套壳方案，只维护 **macOS** 与 **iOS（含 iPadOS）** 两套纯原生 Swift 应用。两端共享同一套克制的视觉秩序：**高对比黑白灰画布 + 消灭系统默认荧光绿的黑白胶囊开关（`MonochromeSwitch`）+ 仅用于真实在线/未读/待批告警的克制语义色 + 224 张融合背景的线条涂鸦头像**，但在交互骨架上各自顺应桌面大屏与手机单手握持的直觉做了截然不同的深度设计。

---

### 4.1 macOS 原生桌面客户端（`clients/macos/`）

基于 **Swift 5.9 + SwiftUI + AppKit** 构建（最低支持 macOS 14 Sonoma），**零第三方 SwiftPM 源码依赖**，仅可选条件集成 `Sparkle.framework` 做 Ed25519 签名自动更新（未签名开发构建自动回退 GitHub Releases 版本比对提示）。

#### 1. 深度融合 AppKit 的桌面级窗口与输入细节
- **无边框同心圆角窗口 Chrome**：通过 `WindowChromeConfigurator` 隐藏系统标题栏并挂载透明紧凑型 `NSToolbar`，让 macOS 原生红黄绿交通灯按钮严丝合缝地居中嵌在 `40pt` 高的顶栏左侧；配合底层 `WindowDragArea` 支持任意顶栏空白处拖拽移动窗口与双击缩放，左右边栏收起时顶栏控件丝滑补位。
- **可拖拽记忆分栏**：左栏宽度（`236~370pt`）、右栏宽度（`268~460pt`）以及右栏上下分割比例均配备原生光标反馈（`resizeLeftRight` / `resizeUpDown`）的拖拽分割条并自动持久化。
- **真正懂中文输入法与桌面剪贴板的输入框（`PastingTextView`）**：基于子类化 `NSTextView` 定制——中文输入法拼音选词按 `Enter` 只上屏绝不误发送，无候选词时 `Enter` 发送、`Shift/Option/Control + Enter` 换行，高度随行数在 1~8 行间平滑伸缩；在输入框按下 `⌘V` 时，无论是刚截的屏幕截图（自动转码保存为时间戳 PNG）还是在 Finder 里复制的任意文件，都会直接变成待发附件上传；同时也支持把文件直接拖进聊天窗口任意位置松手上传。
- **常驻保活、Dock 角标与全键盘流**：默认关闭主窗口后继续在后台安静保活监听通知（点 Dock 图标瞬时唤回主窗口），支持开机自启（`SMAppService`）、Dock 红色未读数字角标、点击系统通知横幅深链直达对应服务器的对应 Bot，退出前还会主动通知各关联主机立即清理跨服中继通讯录。
- **全套原生快捷键**：
  - 模式与导航：`⌘1` 切 Bot 对话模式、`⌘2` 切 Coding 工作台、`⌘[` / `⌘]` 会话与模式历史栈前进后退、`⌘⌥S` / `⌘⌥I` 展开收起左右边栏、`⌘0` 唤起主窗口。
  - 高频操作：`⌘N` 新建 Bot、`⌘⇧N` 添加服务器/粘贴连接码、`⌘J` 打开当前 Bot 自动调度器、`⌘K` 直达右侧专属资料库、`⌘R` 并发刷新全部主机、`⌘S` 保存资料库文档、`Esc` 停止当前流式回复。

#### 2. 毫秒级本机自动发现与零配置加密接入
- **启动即连本机**：打开 App 后后台以 `0.75s` 超时并发扫描 `127.0.0.1:8080..8089`，一旦发现本机正在运行的 `frog` 实例，无需填任何地址自动在侧边栏置顶生成「本机」入口（免密模式直接拉出所有 Bot）。
- **多主机与 `froge2ee://` 隧道透明复用**：支持同时挂载多台本机、局域网或远程服务器（每台服务器拥有权限 `0600` 独立隔离的 Cookie 保险箱与最高 64 并发的专用 SSE 流连接池，彻底杜绝多 Bot 挂流耗尽默认连接数）。粘贴一串 `froge2ee://...` 连接码即可隐藏账号密码框一键直连——内置纯原生 `CryptoKit` 隧道引擎自动优先在 **600ms 内探测局域网直连**，不在同局域网则无感切入 443 WSS 盲中继。

#### 3. 三栏双核工作台全功能拆解

**（1）左侧导航栏（`SidebarView`）**
- 顶栏集成 `Bot / Coding` 胶囊模式切换器、全文搜索框（同时搜 Bot 名称、职责与最近消息）、新建按钮，以及**实时 CLI 剩余额度弹出面板（`SidebarOptionsPopover`）**——用绿/黄/红三色迷你圆环直观展示宿主机上 Antigravity、Codex 等已登录工具的 5 小时窗口与周窗口真实剩余额度百分比。
- **Bot 模式下**：汇总本机与对端互联设备上的所有 Bot，支持「置顶 / 最近」折叠分组、`全部 / 仅看未读 / 运行中` 筛选，头像角标与副标题实时反映「`N 个操作等你确认`」、「`正在回复…`」或正在执行的任务名。
- **Coding 模式下**：呈现**「项目文件夹 → CLI Agent 分组 → 对话会话」三级树**，自动把宿主机终端里跑过的孤儿原生会话与多 Worktree 会话按 Git 仓库根路径聚合进来；当仓库存在多个分支或 Worktree 时，点一下项目行右侧的分支胶囊，二级目录立刻切换为**「按 Git 分支 / Worktree 分组」**视图。
- 底栏常驻主机状态切换器（直达添加主机、官方 CLI 远程登录、前置账号反代网关）与设置按钮。

**（2）中间工作区 · Bot 对话模式**
- **无闪烁流式时间线**：连接建立先批量缓冲重放历史直到 `replay.done` 再一次性上屏，杜绝刷屏闪烁；助理普通长回复按句末标点自然拆成连续圆角气泡，思考过程输出时自动展开实时跳秒、正文开始后自动收起为 `已思考 N 秒` 折叠条；支持一键复制与 6 种快捷 Emoji 回应。
- **三类零信任内联卡片**：① 胶囊选项询问卡；② 命令与代码修改审批卡（`edit_file` 原生渲染红删 `-` 绿增 `+` 逐行 Diff，命令中的 `{{secret:NAME}}` 自动高亮为 `🔑NAME`；遇到 `run_as_root` 提权命令时内嵌管理员密码框与「10 分钟内免输密码」授权开关）；③ 盲写密钥输入卡（明暗文切换直传加密库）。
- **常驻工作条（`TaskDock`）与任务托盘（`TaskTray`）**：实时秒级跳动展示后台任务每一步动作与可展开终端输出，超 15 秒无事件给予定心提示，疑似卡死自动弹黄条提供「停止并重试」；支持暂停、恢复、插队置顶（「下一个做」）、取消与重试，并**直接内嵌了 V2 多 Agent 并行子任务卡片**——点一下就能看外部 CLI 改出的 Git Diff、一键合并分支或清理临时 Worktree。
- **右上角核心编排中枢（`BotAgentControlPopover`）**：
  - 一键切换当前 Bot 用 **`API` 模型**还是 **`CLI` 纯大脑模式**（点选已装的 Antigravity / Claude Code、一键重置大脑会话、弹出带红紫渐变拖拽滑块的 **`Effort` 推理强度与模型家族选择器**）；
  - 逐个开关当前 Bot 允许在后台调用哪些外部 Coding CLI，并分别为每个 CLI 设定执行权限（`Auto / Edits / Full / Ask / Plan`）、模型与推理强度；
  - 一键勾选允许当前 Bot 联系哪些本机或跨设备伙伴 Bot。
- 按 `⌘J` 可将中间栏切换为全屏**自动调度器视图**，集中启停、删除或立即运行一次该 Bot 的定时任务。

**（3）中间工作区 · Coding 工作台模式（`CodingWorkspaceView`）**
- **去气泡沉浸式 IDE 文档流**：用户提问化为左侧带竖线的 `>` 指令块，AI 回复全宽渲染平坦 Markdown 代码文档，所有工具执行以左侧带垂直时间线的 `MacToolTimeline` 串联（点击任意一步展开命令参数与滚动终端输出），敏感操作在流底部弹出原生多选项权限确认框（`MacPermCallout`）。
- **顶栏热配与斜杠命令**：顶栏实时展示当前 CLI 图标、项目路径、Git 分支、上下文 Token 用量（如 `24k / 200k`），支持会话中途直接下拉热切权限模式与模型；输入框左侧 `/` 按钮一键展开当前 CLI 原生支持的全部斜杠命令芯片。
- **运行中「排队追问」与「闪电抢占」双按钮**：当 CLI 正在跑任务且你在输入框敲了新指令时，右侧同时提供两个动作——按回车或点时钟图标作为 **`follow_up` 排入队尾**（上方队列条随时可撤回），点旁边的琥珀色闪电图标则作为 **`steer` 立即打断当前步骤掉头执行**！
- **本机 Finder + 远端目录双栖项目选择器**：连接本机时可直接调起 macOS 原生 `NSOpenPanel` 选文件夹；连接远端服务器时提供完整的可视化远程目录树浏览、自动发现 Git 仓库横向卡片流与原地新建文件夹。

**（4）右侧检查栏 + 顶栏盾牌 V2 总控台**
- **Bot 模式下（上下可拖拽分栏）**：
  - 上半区含三个标签页：**「日程」**（7 日周历条 + 未来 7 天连续议程流，同屏融合全机所有 Bot 定时计划与个人日程，支持新建编辑与原地启停）、**「连接器」**（扩展目录预览）、**「专属资料库（`⌘K`）」**（支持从 Finder 一键导入 `.md/.txt/.json/.csv/.yaml` 文档、220ms 防抖全文检索、分类标签过滤、内嵌 Markdown 全文阅读与 `⌘S` 弹窗编辑）。
  - 下半区**常驻「目标与规划（`FOCUS.md`）」面板**：600 字实时计数守卫，Bot 在聊天里自己改了目标后右侧面板也会在回合结束时静默自动同步。
  - 点击聊天顶栏盾牌图标呼出 **`V2ControlDrawerView` 五合一高级总控台**：集中处理 **SecurityGateway 污点敏感动作审批与域名加白**、**Ready-to-Verify 远程无头浏览器实时画面点击与滑块拖拽过验证**、**多 Agent 并行池实时终端日志流与分支 Diff 合并**、**Hermes 双层记忆（`USER.md` & `MEMORY.md`）只读透视**，以及 **FrogLink Mesh 跨服节点拓扑状态**。
- **Coding 模式下（全高展示）**：切换 **「文件树」**（支持多项目与多 Git Worktree 分支胶囊秒切目录根路径、懒加载目录树、`M/A/D` 彩色 Git 状态徽标、680×520 内联代码预览复制与一键在访达中打开）与 **「项目列表」**（按是否有未提交改动或是否已关联 Bot 筛选，点开 `ProjectLinkedBotsPopover` 即可把该代码仓库授权绑定给指定的 Bot）。

**（5）偏好设置中心（`⌘,`）**
统一管理开机自启与保活、四项细分通知开关、客户端跨服 Bot 互联矩阵、服务器管理员改密（改完本机无缝用新密码重登）、三列卡片网格的**整机共享 API 渠道池**（增量拉取新模型默认折叠防刷屏、一键实测毫秒级连通延迟）、**官方 Coding CLI 远程无头账号登录**、带强制免责声明门禁的**前置账号反代网关进程托管**，以及**服务端正式版/Beta 通道在线一键升级**。

---

### 4.2 iOS 原生移动客户端（`clients/ios/`，通用适配 iPhone & iPad）

基于 **Swift 5 + SwiftUI + UIKit** 构建（部署目标 iOS 18+，iPhone 竖屏单手优化、iPad 全向旋转自适应宽屏阅读版心），集成了自编译的 **`FrogBox.xcframework`（Go C-Archive 隧道库）**、**`Citadel`（纯 Swift 原生 SSHv2）** 与 **`SwiftTerm`（VT100 终端引擎）**。

#### 1. Local-First 0ms 冷启动秒开与离线 CRDT 冲突合并
手机在地铁、电梯里切网断连是家常便饭，iOS 端为此专门实现了一套本地优先数据底座（`LocalCache.swift`）：
- **零白屏冷启动**：设备组、Bot 列表、每个会话最近 300 条时间线与游标 `lastSeq`、Coding 会话、最多 120 个远程目录树快照、日程与未发出的输入框草稿全部采用 `0700/0600` 权限防抖原子落盘（退入后台瞬间强制同步刷盘）。点开 App 的第 0 毫秒直接渲染完整界面，后台离开超 20 秒切回前台时自动带 `?after=<lastSeq>` 增量续传事件流。
- **Obsidian / Linear 风格离线 Outbox 同步与无损冲突解决（`SyncConflictResolver`）**：断网时增改个人日程或调整 Bot 的 Agent/项目绑定立即在本地生效并入队；恢复联网重放时：
  - 若同一条个人日程在离线期间被电脑端改过，**绝不粗暴覆盖**，而是保留云端最新版的同时把手机上的修改自动另存为 `标题（冲突副本）` 并横幅提醒；
  - 若手机和电脑同时改了同一个 Bot 的工作区配置，自动执行 **3-Way CRDT 三方字段与集合差集合并**——手机绑的新项目、电脑开的新 Agent 两边同时完整保留。

#### 2. 免系统 VPN 签名的双引擎零信任穿透与扫码即连
- **双穿透引擎并存**：一方面内置与 macOS 同源的纯 Swift `CryptoKit` **`E2EETunnel`**（默认 600ms 抢先探测同 Wi-Fi 局域网直连、超时秒切 443 WSS 盲中继、支持中继优先切换与 Cloudflare DO 25 秒零唤醒心跳）；另一方面通过 `FrogBoxBridge` 在 App 进程内直接调用 Go 核心拉起 **`vless://`（VLESS-REALITY）** 或 **`frogp2p://`（UDP 打洞）** 本地回环代理并仅注入当前 `URLSession`——**既不需要折腾付费 Apple 企业/个人 NetworkExtension 权限签名，也不会顶掉手机上正在开着的其他系统 VPN**。
- **全屏相机扫码与剪贴板识别**：内置基于 `AVCaptureSession` 的原生二维码扫描器，对着电脑终端 `frog pair` 扫一下或点「粘贴连接码」即可一步连上；手机同时连多台服务器时同样支持充当跨主机 Bot 互联信使（退后台申请系统短时任务体面挂起）。

#### 3. 专为大屏手机打磨的悬浮毛玻璃单手导航
- **全屏去顶栏 + 原生右滑返回共存**：在聊天、远程写代码、项目详情和 SSH 终端页隐藏死板的系统导航栏，改用带渐变高光细描边（`.glassControl`）的悬浮毛玻璃圆钮与胶囊，同时通过底层 `InteractivePopEnabler` 完整保留 iOS 屏幕左边缘右滑返回手势。
- **顶部弹簧伸展四胶囊切换栏**：左上角设置圆钮（长按弹连接新主机 / SSH 快捷菜单）右侧并排 **Bot / Coding / 日程 / 项目** 四个模式按钮——未选中的收成 `44×44` 图标圆钮，当前选中的通过弹簧动画横向伸展铺满剩余宽度显示中文标题，单手大拇指盲点极准。
- **底部三段式悬浮栏与左下角状态栏式额度菜单**：左下筛选圆钮点开即见当前视图的动态过滤器，以及与 macOS 状态栏同款的 **CLI 订阅剩余额度迷你圆环列表**（自动隐藏未安装工具，支持 5h+周双窗口并排展示与一键刷新）；中间为全局搜索毛玻璃胶囊；右下为支持长按快捷菜单的 `+` 新建圆钮。

#### 4. 微信级呼吸感聊天、原位长按气泡浮层与右滑控制抽屉
- **自然分句气泡与 iOS 原生 QuickLook 全屏预览**：助理回复按句拆分独立不对称圆角气泡；支持相册多选（最多 8 张自动转 JPEG）、系统「文件」导入与剪贴板贴图；点开聊天里的图片、文档或后台任务产出的代码文件，直接调起系统 **QuickLook** 全屏预览、分享或存到手机。
- **iMessage / 微信风格原位长按气泡交互浮层（`BubbleLongPressOverlay`）**：长按任意单句气泡 `0.34s`，背景平滑暗化为半透明毛玻璃，**目标气泡带触觉反馈原位放大浮起**——正上方弹出毛玻璃表情条（6 个常用 + 可展开第二排 6 个扩展表情），正下方弹出**「回复（挂起引用条追问） / 精准复制该句 / 回复表情」**菜单。
- **掌上审批与多 Agent 分支合并托盘**：在手机上直接看红删绿增 Diff 点允许、输入管理员密码批准 `run_as_root` 提权命令、填写盲存密钥卡；点开输入框上方的 `TaskDock` 弹出半屏任务托盘，不仅能暂停/插队后台任务，还能直接查看外部 Coding CLI 子任务的 **Git Diff 补丁并一键点击「合并分支」**。
- **右滑跟手控制抽屉（`BotSettingsDrawer`）**：点右上角或向右拖拽即可开关该 Bot 的定时任务、一键切换 **API / CLI 纯大脑模式**、编辑 `FOCUS.md` 并展开透视 Hermes 已记住的用户偏好与经验、为该 Bot 绑定外部 Coding CLI 权限及开关伙伴 Bot 互联。

#### 5. 装进口袋的远程 Coding IDE（`AgyViews.swift`）
出门在外用手机应急改 Bug 或审代码时，iOS 端提供了毫不缩水的完整工作台：
- **桌面原生会话无缝接力**：完整覆盖全部 **7 大官方 Coding CLI**，电脑终端里没聊完的 Claude Code、Codex、Antigravity 会话在手机上点开直接接着聊，支持一键把二级列表切换为「按 Git 分支/Worktree 聚合」。
- **带触觉反馈的渐变 Effort 拖拽滑轨与条件式 Fast 模式（`CodingModelPickerSheet`）**：自动合并冗长的模型后缀变体，底部常驻红紫渐变推理强度滑轨，手指按住左右连续滑动每跨一档都有清脆震动反馈；当选中 **Codex（GPT-5/Codex 非 mini）** 或 **Claude Opus** 等支持机型时，自动浮现闪电图标的 **「Fast 高速通道」** 开关。
- **右滑项目树与 Git Worktree 秒切抽屉（`CodingSidebarDrawer`）**：在 Coding 对话页滑出右侧栏，可实时查看并一键切换该仓库的所有 **Git Worktree 分区**，下方的宿主机真实目录树随之秒切根路径并显示 `M / A / D / ?` Git 变更胶囊；点任意文件即可作为 `@相对路径` 插入输入框让 CLI 修改，或在「项目」页直接用 QuickLook 阅读源码。
- **躺在手机上完成远端无头 VPS 的官方 CLI 登录（`CLIAuthView`）**：远端 Linux 服务器上的 Codex / Claude / Gemini / Antigravity 没登录时，在手机上点发起授权会自动跳去系统 Safari 登录官方账号，跳到打不开的 `http://localhost:xxxx/...` 页面后，复制 Safari 地址栏链接切回 App 点一下**「粘贴剪贴板 -> 回传完成」**，远端服务器瞬间登录成功。

#### 6. 彩蛋级纯原生 SSH 终端（连点版本号 7 次解锁开发者模式）
为了不给普通用户增加界面负担，iOS 端把一套专业级原生 SSH 客户端藏在了「设置 › 关于」**连续点击版本号 7 次**解锁的开发者模式里（`SSHViews.swift`）：
- **纯原生协议与全能密钥管理**：基于 `Citadel` 直连任意服务器（不依赖 `frog` 服务端中转），支持**手机本机一键生成标准 OpenSSH Ed25519 密钥对**，或导入 OpenSSH Ed25519/RSA（含带口令加密私钥）与 ECDSA 私钥；提供**一键复制 `mkdir -p ~/.ssh && ... >> ~/.ssh/authorized_keys` 完整服务端授权命令**、一键从已连主机导入地址，以及配置**登录后自动执行命令**（如 `tmux attach || tmux`）。
- **系统钥匙串 + Face ID 面容锁 + TOFU 防中间人校验**：所有私钥原文、口令与密码 **100% 存入 iOS 系统 Keychain（`WhenUnlockedThisDeviceOnly`，绝不进 iCloud 备份）**，每把密钥可独立开启 **Face ID / 锁屏密码验证**；首次连接或服务器公钥变更时弹出无握手超时风险的 **TOFU SHA256 指纹核验/告警全屏弹窗**。
- **双指无级缩放与移动端专属编码键盘栏**：封装 `SwiftTerm` 呈现纯净深色 `xterm-256color` 终端（彻底关闭 iOS 自动大写/纠错/智能标点，默认防息屏常亮，双指捏合在 `9~22pt` 间无级缩放字号并实时通知远端 PTY 重排行列）；软键盘上方专为敲命令定制了水平快捷栏：**`ESC`、`TAB`、粘滞 `CTRL`（点亮后配合软键盘敲任意组合键自动复位）、`^C`、`^D`、上下左右四向键，以及 `| / ~ - _ HOME END`**。

#### 7. Notion Calendar 风格双模日程中心与移动资料库
- **「日程」Tab（`ScheduleTabView`）**：同屏聚合全机所有 Bot 自动化计划与个人日程，底部胶囊一键切换 **7 日左右滑翻页议程列表** 与 **3 日 24 小时时间轴网格（带每分钟实时走动的珊瑚红当前时间标尺线）**，支持在手机上直接新建、启停或让某个 Bot 计划「立即运行一次」。
- **专属资料库页（`KnowledgeView`）**：支持直接从 iPhone「文件」导入本地 Markdown/JSON/CSV/YAML 文档喂给指定 Bot，按分类胶囊与防抖关键词秒搜阅读。

---

### 4.3 macOS 与 iOS 双端核心体验对照一览

| 维度 | macOS 原生桌面端 (`clients/macos`) | iOS 原生移动端 (`clients/ios`, iPhone & iPad) |
| :--- | :--- | :--- |
| **底层框架** | Swift 5.9 + SwiftUI + AppKit（零第三方源码依赖 + 可选 Sparkle） | Swift 5 + SwiftUI + UIKit + `FrogBox.xcframework` + `Citadel` + `SwiftTerm` |
| **窗口与导航骨架** | 无边框同心交通灯可拖拽三栏工作台（左导航 ｜ 中主区 ｜ 右检查栏）+ 16 组全局快捷键 | 顶部弹簧动态伸展四胶囊栏（Bot/Coding/日程/项目）+ 底部悬浮搜索/额度栏 + 右滑抽屉 |
| **主机接入与穿透** | 启动毫秒级自动扫描本机 `8080..8089` + URL 登录 + 粘贴 `froge2ee://`（CryptoKit 隧道） | 相机全屏扫二维码 + 剪贴板一键识别 + CryptoKit `E2EETunnel` + `FrogBox` 免 VPN 双穿透（含 VLESS-REALITY & P2P 打洞） |
| **离线与弱网能力** | 双连接池隔离（64 并发 SSE）+ `replay.done` 无闪烁重放 + 断线 2s 自动续传 | **Local-First 0ms 冷启动秒开** + 退后台同步刷盘 + **离线 Outbox（日程冲突副本 + 配置 3-Way CRDT 自动合并）** |
| **Bot 聊天交互** | 分句气泡、拖拽/截图直贴上传、6 种快捷表情、顶栏 `BotAgentControlPopover`、盾牌五合一 `V2ControlDrawerView` | 分句不对称气泡、**iMessage/微信级原位长按浮起菜单（引用回复/单句复制/12 表情）**、原生 QuickLook 预览、右滑跟手控制抽屉 |
| **远程 Coding 工作台** | 去气泡 IDE 平坦文档流、垂直工具时间线、`/` 斜杠命令面板、**`follow_up` 排队 + `steer` 闪电抢占双发送键**、Finder 原生选目录 | 7 大 CLI 桌面会话无缝接力、**触觉反馈渐变 Effort 滑轨 + 条件式 Fast 闪电开关**、`follow_up` 队列、右滑秒切 Git Worktree 与 `@文件` 引用 |
| **日程与资料库** | 右栏上半区常驻 7 日周条议程 + `⌘K` 资料库内嵌阅读/Finder 导入 + 下半区常驻 `FOCUS.md` | 独立「日程」Tab（**7 日滑页议程 + 3 日 24 小时实时红线网格双视图**）+ 手机「文件」导入资料库 |
| **平台独占利器** | 本机守护零感联动、访达/默认应用直开远端与工作区文件、`V2ControlDrawer` 鼠标拖拽过远程验证码与看实时多 Agent 终端流 | **7 连点彩蛋解锁纯原生 SSH 终端**（本机生成密钥、系统 Keychain + Face ID 保护、TOFU 指纹防中间人、双指缩放与定制编码键盘栏）、手机 Safari 复制回传一键完成远端 VPS CLI 登录 |

---

## 五、总结：为什么这套架构立得住？

回看整个项目的代码细节，你会发现 `frog` 最难得的地方在于**没有一处是为了堆概念而写的花架子，所有设计都是被真实日常使用“逼”出来的闭环**：

- 因为讨厌聊天被慢任务卡住，所以拆出了**快聊天层 + 0 Token 确定性监工 + 安全点无损暂停检查点**；
- 因为心疼每轮对话打碎大模型缓存烧钱又变慢，所以做出了**字节级冻结静态前缀 + 尾部动态挂载 `FOCUS.md` + 1200 字超长输出自动指针化 + 纯 Go SQLite `trigram` 中文归档**；
- 因为不想浪费手里现成的 Claude Code、Codex、Antigravity 包月订阅，所以打通了**纯大脑 CLI 模式（Loopback MCP 剥离本地写权限）+ 宿主机原生历史会话零导入手机接力 + Git Worktree 多 Agent 真并行开发与冲突自动回滚 + 手机 Safari 回放 `localhost` 登录远程 VPS**；
- 因为想在 2G 小内存机器上 7×24 小时省心挂自动化，所以做出了**闲置 0 MB 内存浏览器池 + 永不过期 CDP 实时推流滑块接管 + DOM 改版自动派 CLI 修代码自愈 + Cloudflare Workers 休眠零计费 E2EE 盲中继**；
- 因为深知给 AI 开放本地执行权限的危险，所以一层不落地补齐了 **`PR_SET_DUMPABLE` 防调试、Linux Landlock 反向树裁剪内核沙箱、`rootd` 内核 `SO_PEERCRED` 独立提权、外部输入全链路污点追踪（防二阶记忆/定时投毒）以及连 Base64 偏移拼接都不放过的盲密钥脱敏体系**。

它既可以只是你 Mac 上双击即用、零配置扫个码就能在被窝里用 iPhone 接着改代码的轻量工具，也可以扩展成横跨家庭工作站与多台云服务器、由几十个各司其职的 AI 助理全天候协同运转的私人数字底座。
