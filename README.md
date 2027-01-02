# Winget Bridge
[![License: MITNC-1.1](https://img.shields.io/badge/License-MITNC--1.1-red.svg)](https://github.com/the-shop/mitnc/blob/v1.1/LICENSE)

[简体中文](README_ZH.md) | **English**

A fully automated GitHub Actions bridge that keeps Microsoft WinGet packages in sync with upstream GitHub releases.

This repository acts as a centralized maintenance hub for multiple open-source Windows packages. It automatically detects upstream updates, prevents duplicate submissions, and opens Pull Requests to the official `winget-pkgs` repository.

## 📊 Automation Status Dashboard

**Last Checked:** <!-- TIMESTAMP_START -->2027-01-02 17:29:57 (UTC)<!-- TIMESTAMP_END -->

<!-- TABLE_START -->
| Package | Version | Status | PR Link |
| --- | --- | --- | --- |
| AhmedNefzaoui.MisterDownloadManager | 0.6.1 | ✅ Up to date | - |
| AnywhereLabs.AgentsAnywhere | 3.0.1 | ⏳ PR Pending | [View PR](https://github.com/microsoft/winget-pkgs/pull/523921) |
| AnywhereLabs.DSHDesktop | 2.0.32-next | ✅ Up to date | - |
| LocalSend.LocalSend.CLI | 1.19.1 | ✅ Up to date | - |
| LocalSend.LocalSend | 1.19.1 | ✅ Up to date | - |
| luolangaga.tubatools | 2.0.1 | ✅ Up to date | - |
| Nlitesoft.NTLite | 2026.12.13757 | ✅ Up to date | - |
| Rainmeter.Rainmeter | 5.0.4.5450 | ⏳ PR Pending | [View PR](https://github.com/microsoft/winget-pkgs/pull/523922) |
| Ray-lea.Argus | 0.10.1 | ⏳ PR Pending | [View PR](https://github.com/microsoft/winget-pkgs/pull/521132) |
| ScottSloan.Bili23Downloader | 2.22.1 | ✅ Up to date | - |
| Tianyu199509.DeskBox | 1.6.5 | ⏳ PR Pending | [View PR](https://github.com/microsoft/winget-pkgs/pull/515013) |
| valinet.ExplorerPatcher | 26100.9711.71.3 | ✅ Up to date | - |

<!-- TABLE_END -->

## ✨ Core Mechanisms
- **Fully Automated:** Daily triggers using [Komac](https://github.com/russellbanks/Komac) to submit updates.
- **Duplicate Prevention:** Built-in API checks skip packages that already have an open PR, reducing moderator workload.
- **Concurrency & Isolation:** Uses GitHub Actions Matrix strategy to process multiple packages simultaneously and independently.
- **Status Write-back:** Automatically updates this README with the latest timestamp and package status, preventing repository dormancy.
- **Monorepo Architecture:** Add a single JSON entry to onboard a new software.

## 🚀 How to Add a New Package
To start tracking new software, edit the `packages.json` file in the root directory and add a new object. Example:
```json
[
  {
    "id": "Publisher.AppName",
    "repo": "Owner/Repository",
    "assetRegex": "_x64\\.exe$"
  }
]
```
- **id**: The unique Package Identifier in WinGet (e.g., `AstralSightStudios.AstroBox`).
- **repo**: The upstream GitHub repository (`Username/RepoName`).
- **assetRegex**: Regex to match the specific installer asset from the GitHub Release.

*Note: The package must already exist in the `winget-pkgs` repository (initial submission must be done manually).*

## ⚙️ Setup Requirements
1. Create a Classic Personal Access Token (PAT) with `workflow` scope.
2. Go to **Settings -> Secrets and variables -> Actions** and create a secret named `WINGET_TOKEN`.

## 📄 License
This repository is licensed under the [MIT + No Capture License (MITNC-1.1)](https://github.com/JustJoy122/winget-bridge/blob/main/LICENSE).






































































































































































































































