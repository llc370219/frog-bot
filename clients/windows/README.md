# frog（Windows 桌面端）

Windows 桌面客户端，技术栈为 TypeScript、React、Electron（`electron-vite`），功能与界面对齐 macOS 客户端，直接对接 Go 后端。

## 核心能力

- **多种接入方式**：本机自动发现（`127.0.0.1:8080–8089`）、HTTP/HTTPS 直连（支持 Cookie 会话与 DPAPI 加密持久化）、`froge2ee://` 端到端加密穿透隧道（X25519 + HKDF-SHA256 + AES-256-GCM，支持 LAN/Relay 自动切换及 HTTP / SSE / WebSocket 多路复用）。
- **Bot 对话模式**：多 Bot 列表（置顶/未读/运行中筛选、官方 CLI 剩余额度环）、SSE 实时流式输出与思考折叠块、附件拖拽/粘贴上传与图片预览、交互选项卡、Blind Vault 加密密钥输入卡、审批卡片（含 root 特权授权）、后台任务卡与任务托盘、Bot 大脑（API/CLI）与可用 Agent/模型/思考强度选择器。
- **V2 总控中心**：`/api/v2/ws` 实时连接，支持 V2 安全审批与加白名单、CDP 远程浏览器过验证画布（点击/拖拽/输入）、Agent CLI 协同日志与 Diff/Merge/Cleanup、目标与记忆查看、FrogLink Mesh 节点互联状态。
- **Coding 工作台**：项目 → Agent / Git Worktree 分支双视图树、全宽流式编程对话、工具调用时间线、权限审批条、斜杠命令、执行中排队追问与插话（Steer）、右侧懒加载文件树（含 Git 状态与文件预览）及项目关联 Bot 管理。
- **右侧工作面板**：Bot 模式集成 7 日日程（Bot 自动化 + 个人日程 CRUD）、连接器目录、专属资料库（搜索/分类/导入本地文档/Markdown 编辑）及底部常驻 `FOCUS.md` 目标与规划面板。
- **完整设置**：通用与深浅/跟随系统主题、后台托盘常驻、桌面通知与任务栏未读角标、跨服务器客户端 Bot 互联（Relay）、API 渠道与路由管理、官方 Coding CLI 账号登录、前置反代网关及服务端版本更新。

## 开发与构建

需要 Node.js 20 或更新版本。

```powershell
cd clients\windows
npm install
npm run dev
```

类型检查与构建：

```powershell
npm run typecheck
npm run build
```
