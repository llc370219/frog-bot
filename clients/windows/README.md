# frog（Windows 桌面端 · Beta）

Windows 桌面客户端，技术栈为 TypeScript、React、Electron（`electron-vite`），直接对接 Go 后端。

## 核心能力

- **多种接入方式**：本机自动发现（`127.0.0.1:8080–8089`）、HTTP/HTTPS 直连（支持 Cookie 会话与 DPAPI 加密持久化）、`froge2ee://` 端到端加密穿透隧道（X25519 + HKDF-SHA256 + AES-256-GCM，支持 LAN/Relay 自动切换及 HTTP / SSE / WebSocket 多路复用）。
- **Bot 对话模式**：多 Bot 列表（置顶/未读/运行中筛选、官方 CLI 剩余额度环）、SSE 实时流式输出与思考折叠块、附件拖拽/粘贴上传与图片预览、交互选项卡、Blind Vault 加密密钥输入卡、审批卡片（含 root 特权授权）、后台任务卡与任务托盘、Bot 大脑（API/CLI）与可用 Agent/模型/思考强度选择器。
- **V2 总控中心**：`/api/v2/ws` 实时连接，支持 V2 安全审批与加白名单、CDP 远程浏览器过验证画布（点击/拖拽/输入）、Agent CLI 协同日志与 Diff/Merge/Cleanup、目标与记忆查看、FrogLink Mesh 节点互联状态。
- **Coding 工作台**：项目 → Agent / Git Worktree 分支双视图树；用户消息以气泡展示、CLI 回复采用无边框富文本 Markdown 渲染（支持代码块、Diff、表格、任务列表与本地文件链接）；完整支持附件选择/拖拽/粘贴上传、工具调用时间线、权限审批条、斜杠命令、排队追问与插话（Steer）、右侧懒加载文件树及项目关联 Bot 管理。
- **右侧工作面板**：
  - **个人日程**：Notion 风格 24 小时时间轴日程表，支持周/多日展开视图、拖拽创建/移动/缩放与 6 种柔和配色，并与 AI 个人日程工具实时联动。
  - **Bot 定时任务**：独立自动化面板，支持单次、每天、每周、每月、间隔（可配置生效时段与星期）和 Cron 表达式 6 种触发模式。
  - **连接器与专属资料库**：连接器目录，以及支持检索、分类、本地导入与 Markdown 编辑的 Bot 专属资料库。
  - **全局备忘录**：右下角常驻面板，支持置顶、自动保存与逐条控制 AI 读写权限（只读 / 可读写）。
- **显示与设置**：柔和深灰极简主题（强制 sRGB 8-bit SDR 渲染以避免 Windows HDR 过曝）、后台托盘常驻、桌面通知与任务栏未读角标、跨服务器客户端 Bot 互联（Relay）、API 渠道与路由管理、官方 Coding CLI 账号登录、前置反代网关及版本检查。

## 开发与构建

需要 Node.js 20 或更新版本（CI 使用 Node 22）。

```powershell
cd clients\windows
npm ci
npm run dev
```

类型检查与打包：

```powershell
npm run typecheck
npm run build
npm run dist:dir   # 生成免解压目录 release\win-unpacked\
npm run dist:win   # 生成单文件便携版 release\frog-<version>-win-x64.exe
```
