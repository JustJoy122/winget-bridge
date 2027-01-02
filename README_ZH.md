# Winget Bridge
[![许可证: MITNC-1.1](https://img.shields.io/badge/License-MITNC--1.1-red.svg)](https://github.com/the-shop/mitnc/blob/v1.1/LICENSE)

**简体中文** | [English](README.md)

一个全自动化的 GitHub Actions 桥接仓库，旨在将上游 GitHub 发布同步到 Microsoft WinGet 包仓库。

本项目作为一个集中管理多个开源 Windows 软件更新的中继站。你不再需要每次开发者发布新版本时手动提交 WinGet 清单，本仓库会自动检测更新、防重复提交，并向主仓库发起 Pull Request。

## 📊 自动化状态面板

**最后检查时间：** <!-- TIMESTAMP_START -->2027-01-02 17:29:57 (UTC)<!-- TIMESTAMP_END -->

<!-- TABLE_START -->
| 软件包 | 版本 | 状态 | PR 链接 |
| --- | --- | --- | --- |
| AhmedNefzaoui.MisterDownloadManager | 0.6.1 | ✅ 已是最新 | - |
| AnywhereLabs.AgentsAnywhere | 3.0.1 | ⏳ PR 等待审核 | [查看 PR](https://github.com/microsoft/winget-pkgs/pull/523921) |
| AnywhereLabs.DSHDesktop | 2.0.32-next | ✅ 已是最新 | - |
| LocalSend.LocalSend.CLI | 1.19.1 | ✅ 已是最新 | - |
| LocalSend.LocalSend | 1.19.1 | ✅ 已是最新 | - |
| luolangaga.tubatools | 2.0.1 | ✅ 已是最新 | - |
| Nlitesoft.NTLite | 2026.12.13757 | ✅ 已是最新 | - |
| Rainmeter.Rainmeter | 5.0.4.5450 | ⏳ PR 等待审核 | [查看 PR](https://github.com/microsoft/winget-pkgs/pull/523922) |
| Ray-lea.Argus | 0.10.1 | ⏳ PR 等待审核 | [查看 PR](https://github.com/microsoft/winget-pkgs/pull/521132) |
| ScottSloan.Bili23Downloader | 2.22.1 | ✅ 已是最新 | - |
| Tianyu199509.DeskBox | 1.6.5 | ⏳ PR 等待审核 | [查看 PR](https://github.com/microsoft/winget-pkgs/pull/515013) |
| valinet.ExplorerPatcher | 26100.9711.71.3 | ✅ 已是最新 | - |

<!-- TABLE_END -->

## ✨ 核心机制
- **全自动闭环：** 每日定时触发，利用 [Komac](https://github.com/russellbanks/Komac) 自动提交更新。
- **防重复提交：** 内置智能查重逻辑，若该包已有处于 Open 状态的 PR，将自动跳过，避免骚扰审核员。
- **并发与隔离：** 使用 GitHub Actions Matrix 策略，多包同时独立处理，互不干扰。
- **状态自动回写：** 运行结束后，自动将最新时间戳和包状态更新至本 README，同时防止仓库触发 60 天休眠。
- **单仓库架构：** 只需在 JSON 配置中添加一行，即可纳管新软件。

## 🚀 如何添加新的追踪包
要开始追踪新软件，请编辑根目录下的 `packages.json` 文件，并在数组中添加新对象。写法如下：
```json
[
  {
    "id": "Publisher.AppName",
    "repo": "Owner/Repository",
    "assetRegex": "_x64\\.exe$"
  }
]
```
- **id**: 在 WinGet 中的唯一包标识符（如 `AstralSightStudios.AstroBox`）。
- **repo**: 上游 GitHub 仓库地址（`用户名/仓库名`）。
- **assetRegex**: 匹配 GitHub Release 资产的正则表达式。

*注意：该包必须已经存在于 `winget-pkgs` 主仓库中（首次提交需手动完成）。*

## ⚙️ 配置要求
1. 创建一个带有 `workflow` 权限的 Classic PAT。
2. 在仓库 **Settings -> Secrets and variables -> Actions** 中新建名为 `WINGET_TOKEN` 的 Secret。

## 📄 开源协议
本仓库基于 [MIT + No Capture License (MITNC-1.1)](https://github.com/JustJoy122/winget-bridge/blob/main/LICENSE) 开源。





































































































































































































































