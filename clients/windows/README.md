# frog（Windows）

frog 的纯原生 Windows 客户端（C# / .NET 8 + WPF，无任何 WebView / Electron），完整对齐新版 macOS 客户端架构：

- **三栏可拖拽首页布局**：左侧 iOS 风格 Bot 列表 / Coding 三级树（底部为机器切换器 + 设置）、中间 Bot 对话与无气泡 Coding 工作台、右侧上半区日程 / 文件树与项目列表、右侧下半区 Obsidian 2D 链路关系图谱（展示真实 Bot 圆形头像与 Agent 官方图标）。
- **直连与端到端加密**：支持本机 `127.0.0.1:8080–8089` 自动探测、常规 HTTP/HTTPS，以及原生 C# 实现的 `froge2ee://`（X25519 + HKDF-SHA256 + AES-256-GCM）零配置加密隧道。
- **离线资源与更新**：打包仓库 `assets/` 下的 224 张 Bot 涂鸦头像和官方 Agent 图标（通过 SkiaSharp 原生解码，Windows 10/11 免装系统 WebP 扩展）；设置页内置 GitHub Releases 客户端更新检查。

## 本地运行与打包（Windows 10 / 11）

需要 [.NET 8 SDK](https://dotnet.microsoft.com/download/dotnet/8.0)。

```powershell
cd clients\windows
dotnet run --project Frog\Frog.csproj
```

打包独立单文件安装包（`build/frog-windows-x64.zip`）：

```powershell
cd clients\windows
powershell -ExecutionPolicy Bypass -File scripts\build-win.ps1
```
