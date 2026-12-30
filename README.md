<div align="center">

![Chrome Portable — Cyber-Obsidian Core](docs/media/hero_cover.jpg)

# Chrome Portable

### Autonomous, Zero-Bloat Portable Google Chrome Launcher for Windows 10/11 (PowerShell 5.1): Clean Profile, 48 Privacy & Anti-AI Policies, Portable `version.dll`, and Instant Silent Launch

[![Release](https://img.shields.io/badge/Version-v12-00F0FF.svg?style=flat-square)](chrome.ps1)
[![Platform](https://img.shields.io/badge/Windows-10_%2F_11_x64-38BDF8.svg?style=flat-square&logo=windows)](chrome.ps1)
[![Stack](https://img.shields.io/badge/PowerShell_5.1_%2B_.NET_4.8-8B5CF6.svg?style=flat-square)](chrome.ps1)
[![Policies](https://img.shields.io/badge/Policies-48_HKLM%2FHKCU_%2B_Toggleable_AI-10B981.svg?style=flat-square)](#policies)
[![License](https://img.shields.io/badge/License-MIT-F59E0B.svg?style=flat-square)](LICENSE)

<br>

[![English](https://img.shields.io/badge/Language-English-00F0FF.svg?style=flat-square)](README.md)
[![Русский](https://img.shields.io/badge/Язык-Русский-8B5CF6.svg?style=flat-square)](README.ru.md)

<br>

![Cyber Divider](docs/media/cyber_divider.svg)

</div>

## 📑 Table of Contents

- [✨ Why Chrome Portable?](#why)
- [🚀 Quick Start](#quick-start)
- [⚙️ Top-Level Configuration](#config)
- [🛡️ Policies & AI Toggle (`$EnableAI`)](#policies)
- [💻 CLI Commands & Diagnostics (`-Doctor`)](#cli)
- [📁 Directory Layout](#files)
- [⚖️ License & Credits](#license)

---

<a id="why"></a>
## ✨ Why Chrome Portable?

Standard Google Chrome installers leave background update services (`gupdate`/`gupdatem`), scheduled tasks, telemetry bloat, multi-gigabyte local AI models (`OptGuideOnDeviceModel`), and tie user data to `%LocalAppData%`. **Chrome Portable** keeps everything clean and self-contained in a single folder:

- **📦 True Folder Isolation:** Profile (`User Data\`), heavy cache (`Cache\`), binaries (`App\`), and snapshots (`Backup\`) live side-by-side next to `chrome.ps1`.
- **🔇 Zero Console Flash:** Automatically builds a tiny native GUI launcher `App\ChromeLauncher.exe` (with `launcher.vbs` fallback) so desktop shortcuts open Chrome with zero PowerShell window flicker.
- **🤖 Toggleable AI & Telemetry (`$EnableAI = 0 | 1`):** By default (`0`), disables Gemini/Glic, AI Mode, Lens Overlay, Built-in AI APIs, AI form analysis, and telemetry via 48 official Chrome Enterprise policies—while keeping **Google Autofill & Chrome Sync 100% functional**. Switch `$EnableAI = 1` anytime to restore all AI features.
- **⚡ Gaming & Media Optimized:** Disables background tab/occlusion throttling (keeps Twitch/streams sharp in background), enables `Auto-PiP`, `FluentOverlayScrollbar`, `BackForwardCache`, `ParallelDownloading`, and `DirectWrite` font smoothing.
- **🛡️ Safe Clean-Install Seeding (`App\initial_preferences`):** Seeds clean profile preferences on first run so Chrome signs them natively without triggering HMAC reset warnings.
- **🩺 Built-in Diagnostics & Atomic Rollback:** `-Doctor` verifies binary/DLL integrity, JSON files, registry policies, and disk space in ~0.3s; atomic `stage`/`old_app` updates + `Backup\last` (only saved on `exit_type = Normal`).

---

<a id="quick-start"></a>
## 🚀 Quick Start

1. Download `chrome.ps1` into an empty folder (e.g. `C:\Users\<Name>\Documents\chrome\chrome.ps1`).
2. Run it once from PowerShell:
   ```powershell
   powershell -ExecutionPolicy Bypass -File ".\chrome.ps1"
   ```
3. The script will automatically download the official Google Chrome build, strip unused locales (keeping `ru` & `en-US`), install portable `version.dll` (`vivaldi_plus`), configure policies, and create a silent desktop shortcut (`ChromeLauncher.exe`).

---

<a id="config"></a>
## ⚙️ Top-Level Configuration

All main options sit at the top of `chrome.ps1` with clear inline comments:

| Variable | Default | Description |
|---|---:|---|
| `$EnableAI` | `0` | `0` = disable Chrome AI (Gemini/Glic/AI Mode/Lens/Built-in AI), `1` = restore all AI features |
| `$RegisterDefaultBrowser` | `1` | `1` = register `GoogleChromePortable` in Windows Default Apps (`HKCU`), `0` = block via policy |
| `$DisableSystemGoogleUpdate` | `1` | `1` = disable leftover `gupdate`/`gupdatem` services & scheduled tasks (when elevated) |
| `$ApplyPolicies` | `1` | `1` = enforce Chrome Enterprise policies (`HKLM` when admin, `HKCU` fallback), `0` = off |
| `$CheckInterval` | `7` | Days between update checks (`0` = every launch, `< 0` = disabled) |
| `$CleanInterval` | `30` | Days between safe `User Data` junk cleanup (`OptGuideOnDeviceModel`, logs, temp metrics) |
| `$CacheCleanInterval` | `30` | Days between heavy GPU/Shader/Code cache cleanup |
| `$CacheSizeMB` | `250` | Disk cache size limit in MB (`0` = unlimited) |
| `$LogMode` | `'ErrorsAndUpdates'` | `'ErrorsAndUpdates'` = write log file only on warnings/errors/updates (SSD-friendly) \| `'All'` = always |
| `$UseProxy` | `0` | `0` = off, `1` = browser via `opera-proxy`, `2` = browser + updates via proxy |

---

<a id="policies"></a>
## 🛡️ Policies & AI Toggle (`$EnableAI`)

- **Always Active (Telemetry & Bloat):** `MetricsReportingEnabled=0`, `UrlKeyedAnonymizedDataCollectionEnabled=0`, `FeedbackSurveysEnabled=0`, `EnterpriseHardwarePlatformAPIEnabled=0`, `PrivacySandbox*Enabled=0`, `ShoppingListEnabled=0`, `PromotionsEnabled=0`, `AlternateErrorPagesEnabled=0`, `HighEfficiencyModeEnabled=0`, `BatterySaverModeAvailability=0`.
- **Controlled by `$EnableAI` (`0` = Blocked, `1` = Restored):** `GenAiDefaultSettings`, `GeminiSettings`, `AIModeSettings`, `GenAILocalFoundationalModelSettings`, `HistorySearchSettings`, `TabCompareSettings`, `HelpMeWriteSettings`, `DevToolsGenAiSettings`, `BuiltInAIAPIsEnabled`, `SearchContentSharingSettings`, `LensOverlaySettings`, `AutofillPredictionSettings`.
- **Preserved:** Google Account Sync, Password Manager, standard Google Autofill, and `uBlock Origin Lite` (MV3 via `ExtensionInstallForcelist`).

---

<a id="cli"></a>
## 💻 CLI Commands & Diagnostics (`-Doctor`)

| Flag | Action |
|---|---|
| `-Doctor` | Run 1-second health check (PE integrity, JSON validation, HKLM/HKCU policies, Default Apps, disk space) |
| `-Status` | Show current Chrome version, `version.dll`, profile/cache sizes, update & policy status |
| `-Update` | Force check and update Chrome + `version.dll` without launching the browser |
| `-NoUpdate` | Launch immediately without checking updates |
| `-Clean` (`-DryRun`) | Run profile & cache cleanup (`-DryRun` previews without deleting) |
| `-Export` | Archive `User Data` (excluding caches) into `Backup\UserData_*.7z` |
| `-Restore` | Restore `Bookmarks` / `Preferences` from `Backup\last` or `Backup\prev` |
| `-TempProfile` | Launch a disposable guest profile |

---

<a id="files"></a>
## 📁 Directory Layout

```text
chrome-portable/
├── chrome.ps1                 # Single-file portable launcher, updater & optimizer
├── App/                       # Chrome binaries, version.dll, ChromeLauncher.exe, 7zr.exe, initial_preferences
├── User Data/                 # Isolated profile (Bookmarks, Sessions, Extensions, Local State)
├── Cache/                     # Isolated disk cache (capped at $CacheSizeMB)
├── Backup/                    # Automatic last/prev JSON snapshots & -Export .7z archives
└── logs/                      # Created only on errors, warnings, or updates ($LogMode)
```

---

<a id="license"></a>
## ⚖️ License & Credits

- Licensed under the [MIT License](LICENSE).
- Portable enhancement DLLs: [ca-x/vivaldi_plus](https://github.com/ca-x/vivaldi_plus) / [Bush2021/chrome_plus](https://github.com/Bush2021/chrome_plus).
- Optional built-in proxy: [Alexey71/opera-proxy](https://github.com/Alexey71/opera-proxy).
- Archiver: [7-Zip](https://7-zip.org/) (`7zr.exe`).
