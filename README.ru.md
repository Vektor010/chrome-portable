<div align="center">

![Chrome Portable — Cyber-Obsidian Core](docs/media/hero_cover.jpg)

# Chrome Portable

### Автономный переносимый Google Chrome для Windows 10/11 (PowerShell 5.1): чистый профиль, 48 политик против ИИ и телеметрии, портативный `version.dll` и мгновенный запуск без окна консоли

[![Версия](https://img.shields.io/badge/Версия-v12-00F0FF.svg?style=flat-square)](chrome.ps1)
[![Платформа](https://img.shields.io/badge/Windows-10_%2F_11_x64-38BDF8.svg?style=flat-square&logo=windows)](chrome.ps1)
[![Стек](https://img.shields.io/badge/PowerShell_5.1_%2B_.NET_4.8-8B5CF6.svg?style=flat-square)](chrome.ps1)
[![Политики](https://img.shields.io/badge/Политики-48_HKLM%2FHKCU_%2B_Переключатель_ИИ-10B981.svg?style=flat-square)](#policies)
[![Лицензия](https://img.shields.io/badge/Лицензия-MIT-F59E0B.svg?style=flat-square)](LICENSE)

<br>

[![English](https://img.shields.io/badge/Language-English-00F0FF.svg?style=flat-square)](README.md)
[![Русский](https://img.shields.io/badge/Язык-Русский-8B5CF6.svg?style=flat-square)](README.ru.md)

<br>

![Потоковый разделитель](docs/media/cyber_divider.svg)

</div>

## 📑 Содержание

- [✨ Почему это удобно](#why)
- [🚀 Быстрый старт](#quick-start)
- [⚙️ Основные настройки в шапке скрипта](#config)
- [🛡️ Политики и переключатель ИИ (`$EnableAI`)](#policies)
- [💻 Команды запуска и диагностика (`-Doctor`)](#cli)
- [📁 Структура папки](#files)
- [⚖️ Лицензия и компоненты](#license)

---

<a id="why"></a>
## ✨ Почему это удобно

Обычный установщик Google Chrome ставит в Windows фоновые службы (`gupdate`/`gupdatem`), задачи в планировщике, загружает многогигабайтные локальные модели ИИ (`OptGuideOnDeviceModel`) и разбрасывает данные в `%LocalAppData%`. **Chrome Portable** собирает всё в одной папке:

- **📦 Полная изоляция в одной папке:** профиль (`User Data\`), дисковый кэш (`Cache\`), бинарники (`App\`) и бэкапы (`Backup\`) лежат рядом со скриптом `chrome.ps1`.
- **🔇 Запуск без мигания окна PowerShell:** скрипт сам собирает мини-лаунчер `App\ChromeLauncher.exe` (с запасом `launcher.vbs`) — ярлык на рабочем столе запускает Chrome мгновенно и без чёрного окна консоли.
- **🤖 Удобный рубильник ИИ (`$EnableAI = 0 | 1`):** по умолчанию (`0`) вырезаны Gemini/Glic, AI Mode, Lens Overlay, Built-in AI APIs, ИИ-анализ форм и телеметрия через 48 официальных политик — при этом **Google-автозаполнение и синхронизация работают всегда**. Поставь `$EnableAI = 1`, и вся работа ИИ вернётся автоматически.
- **⚡ Заточено под игры и видео:** отключено усыпление фоновых/перекрытых вкладок (стримы на Twitch не падают в 160p в фоне), включены `Auto-PiP`, тонкие скроллбары `FluentOverlayScrollbar`, `BackForwardCache`, `ParallelDownloading` и сглаживание шрифтов `DirectWrite`.
- **🛡️ Чистая настройка без сброса HMAC (`App\initial_preferences`):** при чистой установке настройки передаются через `initial_preferences` до создания `First Run` — Chrome сам их подписывает без окна «Эти настройки сброшены в Chrome».
- **🩺 Диагностика `-Doctor` и защита бэкапа:** `-Doctor` за ~0.3 сек проверяет файлы, JSON, политики и диск; при обновлении используется атомарная подмена `stage`/`old_app`, а `Backup\last` обновляется только при нормальном выходе (`exit_type = Normal`).

---

<a id="quick-start"></a>
## 🚀 Быстрый старт

1. Положи `chrome.ps1` в пустую папку (например, `C:\Users\<Имя>\Documents\chrome\chrome.ps1`).
2. Запусти один раз:
   ```powershell
   powershell -ExecutionPolicy Bypass -File ".\chrome.ps1"
   ```
3. Скрипт сам скачает официальный Google Chrome, вычистит лишние локали (оставит `ru` и `en-US`), поставит портативный `version.dll` (`vivaldi_plus`), применит политики и создаст тихий ярлык на рабочем столе.

---

<a id="config"></a>
## ⚙️ Основные настройки в шапке скрипта

Все настройки вынесены в начало `chrome.ps1` и подписаны по-русски (легко найти через `Ctrl+F`):

| Параметр | По умолчанию | Что делает |
|---|---:|---|
| `$EnableAI` | `0` | `0` = выкл весь ИИ (Gemini/Glic/AI Mode/Lens/Built-in AI), `1` = вернуть всю работу ИИ |
| `$RegisterDefaultBrowser` | `1` | `1` = регистрация `GoogleChromePortable` в «Приложениях по умолчанию» Windows, `0` = запретить политикой |
| `$DisableSystemGoogleUpdate` | `1` | `1` = при запуске от админа отключает системные службы/задачи `gupdate`/`gupdatem` |
| `$ApplyPolicies` | `1` | `1` = применять политики (`HKLM` при правах админа, иначе `HKCU`), `0` = выкл |
| `$CheckInterval` | `7` | Раз в сколько дней проверять обновления (`0` = каждый запуск, `< 0` = выкл) |
| `$CleanInterval` | `30` | Раз в сколько дней чистить мусор `User Data` (включая `OptGuideOnDeviceModel`) |
| `$CacheCleanInterval` | `30` | Раз в сколько дней чистить тяжёлый GPU/Shader/Code кэш |
| `$CacheSizeMB` | `250` | Лимит дискового кэша в МБ (`0` = без лимита) |
| `$LogMode` | `'ErrorsAndUpdates'` | `'ErrorsAndUpdates'` = писать лог только при ошибках/обновлении (бережно к SSD) \| `'All'` = всегда |
| `$UseProxy` | `0` | `0` = выкл, `1` = браузер через `opera-proxy`, `2` = браузер + обновления через прокси |

---

<a id="policies"></a>
## 🛡️ Политики и переключатель ИИ (`$EnableAI`)

- **Телеметрия и мусор (всегда выкл при `$ApplyPolicies = 1`):** `MetricsReportingEnabled=0`, `UrlKeyedAnonymizedDataCollectionEnabled=0`, `FeedbackSurveysEnabled=0`, `EnterpriseHardwarePlatformAPIEnabled=0`, `PrivacySandbox*Enabled=0`, `ShoppingListEnabled=0`, `PromotionsEnabled=0`, `AlternateErrorPagesEnabled=0`, `HighEfficiencyModeEnabled=0`, `BatterySaverModeAvailability=0`.
- **Управляются через `$EnableAI` (`0` = вырезано, `1` = возвращено):** `GenAiDefaultSettings`, `GeminiSettings`, `AIModeSettings`, `GenAILocalFoundationalModelSettings`, `HistorySearchSettings`, `TabCompareSettings`, `HelpMeWriteSettings`, `DevToolsGenAiSettings`, `BuiltInAIAPIsEnabled`, `SearchContentSharingSettings`, `LensOverlaySettings`, `AutofillPredictionSettings`.
- **Всегда работают:** Google-синхронизация, менеджер паролей, обычное Google-автозаполнение и `uBlock Origin Lite` (MV3 через `ExtensionInstallForcelist`).

---

<a id="cli"></a>
## 💻 Команды запуска и диагностика (`-Doctor`)

| Ключ | Назначение |
|---|---|
| `-Doctor` | Быстрая диагностика за ~0.3 сек (PE-целостность, JSON, политики HKLM/HKCU, регистрация по умолчанию, место на диске) |
| `-Status` | Сводка по версии Chrome, `version.dll`, размеру профиля/кэша и настройкам |
| `-Update` | Принудительно проверить и обновить Chrome + `version.dll` без запуска браузера |
| `-NoUpdate` | Мгновенный запуск без проверки обновлений |
| `-Clean` (`-DryRun`) | Очистка профиля и кэша (`-DryRun` показывает расчёт без удаления) |
| `-Export` | Архивация `User Data` (без кэша) в `Backup\UserData_*.7z` |
| `-Restore` | Откат `Bookmarks` / `Preferences` из `Backup\last` или `Backup\prev` |
| `-TempProfile` | Запуск во временном чистом гостевом профиле |

---

<a id="files"></a>
## 📁 Структура папки

```text
chrome-portable/
├── chrome.ps1                 # Единый скрипт запуска, обновления, политик и очистки
├── App/                       # Бинарники Chrome, version.dll, ChromeLauncher.exe, 7zr.exe, initial_preferences
├── User Data/                 # Изолированный профиль (закладки, сессии, расширения, Local State)
├── Cache/                     # Изолированный дисковый кэш (с лимитом $CacheSizeMB)
├── Backup/                    # Снимки last/prev и архивы -Export (.7z)
└── logs/                      # Создаётся только при ошибках/обновлении ($LogMode)
```

---

<a id="license"></a>
## ⚖️ Лицензия и компоненты

- Лицензия: [MIT](LICENSE).
- Модуль портативности: [ca-x/vivaldi_plus](https://github.com/ca-x/vivaldi_plus) / [Bush2021/chrome_plus](https://github.com/Bush2021/chrome_plus).
- Опциональный прокси: [Alexey71/opera-proxy](https://github.com/Alexey71/opera-proxy).
- Архиватор: [7-Zip](https://7-zip.org/) (`7zr.exe`).
