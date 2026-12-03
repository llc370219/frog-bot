<div align="center">
  
  <p>
    <img src="https://github.com/user-attachments/assets/3dcbd9b6-c708-4c39-8aeb-deced72f48f3" alt="Frogbot CLI Logo" height="56" align="middle" />
    &nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;
    <img src="https://github.com/user-attachments/assets/e4e875a4-511f-4c9a-8b57-29f77ea02380" alt="Frogbot App Logo" height="88" align="middle" />
  </p>

  <h1 translate="no">Frogbot</h1>

  <p>
    <strong>A self-hosted personal AI assistant system that turns your server or home computer into a 24/7 private assistant.</strong>
  </p>

  <p>
   <a href="https://frog.632219.xyz">Official Website</a> •
    <a href="https://github.com/llc370219/frog-bot/releases">Downloads</a> •
    <a href="https://t.me/+pKQYEaxzidU4ZjZh">Telegram Community</a> •
    <a href="./README_zh.md">简体中文</a>
  </p>

</div>

---

Frogbot combines persistent background autonomy, multi-agent orchestration, and zero-config cross-device encrypted communication. It operates both as an always-on personal secretary for daily tasks and DevOps monitoring, and as a pure native Coding CLI collaboration environment when you prefer to bypass the conversational bot layer.

## Core Features

* **24/7 Personal Assistant**: Automates scheduled tasks, monitors information feeds of interest, manages personal routines, and assists with software development and server operations.
* **Long-Term Memory & Habit Adaptation**: Continuously accumulates context and learns user preferences through ongoing interactions, evolving into a tailored personal assistant over time.
* **Peer-to-Peer Multi-Bot Collaboration**: Multiple bot instances communicate and coordinate as peers to tackle complex multi-step workflows, or operate with a primary bot acting as a secretary to plan schedules and dispatch tasks.
* **Heterogeneous Multi-Agent Workflows**: Routes different types of work to the most suitable AI models—for example, assigning frontend implementation to Claude and backend logic to Codex.
* **Seamless Cross-Device Connectivity**: Built-in cross-device and cross-server bot communication eliminates context loss and collaboration friction across multiple machines.
* **Mobile Remote Control**: Dispatch tasks, manage daily schedules, and receive real-time monitoring alerts and execution reports anytime from the mobile client.
* **Privacy Credential Vault**: Isolates third-party API credentials inside a secure vault where AI models can invoke authorized tools without ever reading plaintext keys, protecting sensitive user data.
* **Zero-Config Encrypted Communication**: Provides an out-of-the-box end-to-end encrypted communication channel with no account registration, public server setup, NAT traversal, or reverse proxy required—while still supporting full custom network configuration.
* **Native Coding Mode (Zero Account Risk)**: Prefer working without a conversational bot layer? Switch directly to Coding Mode with full multi-agent collaboration and cross-device communication, powered natively by official provider CLIs to eliminate account suspension risks associated with unofficial API wrappers.

---

## Architecture Overview

<div align="center">
  <img src="https://github.com/user-attachments/assets/57581bb0-71f1-4454-bc35-fb2a7939c841" alt="Frogbot Architecture Overview" width="800" />
</div>

Frogbot is structured around three core layers:
1. **Host & Orchestration Layer**: Runs on your home computer or private server to handle scheduled triggers, cross-device routing, long-term memory storage, and multi-agent task orchestration.
2. **Security & Isolation Layer**: Manages encrypted communication tunnels and the local credential vault, ensuring API keys and message payloads remain inaccessible to unauthorized parties and underlying models alike.
3. **Interaction & Execution Layer**: Connects desktop and mobile client apps at the top with official Coding CLIs and local system toolchains underneath.

---

## Server & Client Support

Frogbot pairs a self-hosted server runtime with native client applications across major platforms:

| Platform | Supported Role | Installation Notes |
| :--- | :--- | :--- |
| **Windows** | Server / Desktop Client | Standalone installer and portable executable available. |
| **macOS** | Server / Desktop Client | Requires local self-signing or Gatekeeper bypass (see note below). |
| **iOS** | Mobile Remote Client | `.ipa` package provided; install via sideloading tools. |
| **Linux** | Server / CLI | Supports standard CLI deployment and background daemon execution. |

> **Installation Note for Apple Platforms (macOS / iOS)**
>
> As an independent open-source project, Frogbot is not currently enrolled in the Apple Developer Program, so the macOS and iOS clients do not include official commercial code signing:
> * **iOS Users**: Download the `.ipa` file from Releases and sideload it using free signing tools such as AltStore, SideStore, or Sideloadly.
> * **macOS Users**: If macOS displays an "unidentified developer" or "app is damaged" prompt on first launch, allow it manually under *System Settings -> Privacy & Security*, or clear the quarantine attribute in Terminal: `sudo xattr -r -d com.apple.quarantine /Applications/Frogbot.app`.
>
> Once the project gains enough community traction, an official Apple Developer membership will be funded to provide signed builds and TestFlight distribution. Consider starring the repository if you find Frogbot useful.

### Screenshots

**Server & CLI Interface**

<div align="center">
  <img src="https://github.com/user-attachments/assets/0c449252-f446-4e1e-964a-2edd0edfa4fe" alt="Server and CLI Screenshot" width="800" />
</div>

**Desktop & Mobile Client Interface**

<div align="center">

  <img src="https://github.com/user-attachments/assets/e46a7ce3-4837-4947-be60-ce24d2bdebbd" alt="Desktop Client Screenshot" width="800" />
  &nbsp;&nbsp;
  <img src="https://github.com/user-attachments/assets/daf923fa-9c66-4f8a-8a6d-72f16d1b558a" alt="Mobile Client Screenshot" width="800" />
</div>

---

## Community

- [Telegram Group](https://t.me/+pKQYEaxzidU4ZjZh): Usage discussions, troubleshooting, and updates on new releases.
- [LINUX DO](https://linux.do/): A sincere, friendly, united, and professional tech community.

---

## Quick Start

### 1. Install the Server / CLI

```bash
curl -fsSL https://raw.githubusercontent.com/llc370219/frog-bot/main/scripts/install.sh | sudo bash
```

### 2. Connect a Client

1. Download the client package for your platform from the [Releases](https://github.com/llc370219/frog-bot/releases) page.
2. Launch the app and scan the encrypted pairing QR code (or enter the pairing code) displayed in your terminal—no public IP or port forwarding needed.

---

## License

Released under the [MIT License](./LICENSE).
