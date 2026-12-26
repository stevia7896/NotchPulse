<div align="center">
  <img src="assets/icon.png" width="128" height="128" alt="NotchPulse Icon" />

  <h1>NotchPulse</h1>

  <p>A lightweight, native macOS Dynamic Island for Spotify &amp; AI coding agents (Claude Code / Codex).</p>

  <p>
    <a href="https://github.com/stevia7896/NotchPulse/releases/latest">
      <img src="https://img.shields.io/github/v/release/stevia7896/NotchPulse?style=flat-square&color=007AFF" alt="Latest Release" />
    </a>
    <img src="https://img.shields.io/badge/macOS-14.0%2B-black?style=flat-square&logo=apple" alt="macOS 14.0+" />
    <img src="https://img.shields.io/badge/Swift-5.9%2B-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift" />
    <a href="LICENSE">
      <img src="https://img.shields.io/badge/License-MIT-green?style=flat-square" alt="MIT License" />
    </a>
  </p>
</div>

---

<!-- =========================================================
     TODO: 中间内容留给你来写（功能介绍、演示截图/GIF、设计思路等）
     ========================================================= -->

## ✨ 介绍

> TODO

---

## 📦 下载与安装

### 方式一：直接下载 Release（推荐）

1. 前往 [**Releases 页面**](https://github.com/stevia7896/NotchPulse/releases/latest) 下载最新的 `NotchPulse-v1.0.0.dmg`（或 `NotchPulse-v1.0.0.zip`）。
2. 将 `NotchPulse.app` 拖入 `/Applications` 文件夹。
3. 由于应用使用本地签名（未购买 Apple Developer 证书公证），首次打开前请在终端执行一次去除隔离属性：
   ```bash
   xattr -cr /Applications/NotchPulse.app
   ```
4. 打开 `NotchPulse.app`，首次控制 Spotify 时点击允许自动化权限即可。

### 方式二：从源码编译（无需 Xcode，仅需 Command Line Tools）

```bash
git clone https://github.com/stevia7896/NotchPulse.git
cd NotchPulse
./scripts/build-app.sh
open /Applications/NotchPulse.app
```

---

## 🔔 接入 Claude Code / Codex 完成提醒（可选）

NotchPulse 监听本地 Unix Socket `/tmp/notchpulse.sock`，在终端发送 JSON 即可触发刘海提醒：

```bash
./scripts/install-hooks.sh
```

或者手动触发测试：

```bash
"/Users/$USER/Library/Application Support/NotchPulse/notify.sh" claude done "MyProject" "任务已完成"
```

---

## 📄 开源协议

本项目基于 [MIT License](LICENSE) 开源。
