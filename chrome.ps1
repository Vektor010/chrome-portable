#Requires -Version 5.1
# ============================================================================
# Портативный Google Chrome — чистый ежедневный запуск (v5)
# ============================================================================
[CmdletBinding()]
param(
	[switch]$Update,
	[switch]$NoUpdate,
	[switch]$Clean,
	[switch]$DryRun,
	[switch]$TempProfile,
	[switch]$Restore,
	[switch]$Export,
	[switch]$Status,
	[switch]$Doctor,
	[switch]$Proxy,
	[switch]$NoProxy,
	[Parameter(ValueFromRemainingArguments=$true)][string[]]$PassArgs
)

$Script:_SelfPath = if ($PSCommandPath) { $PSCommandPath } else { $MyInvocation.MyCommand.Path }

# ================== ВИДИМОСТЬ ОКНА ==================
$Script:_SelfDir    = if ($Script:_SelfPath) { Split-Path -Parent $Script:_SelfPath } else { $null }
$Script:_BrowserExe = if ($Script:_SelfDir) { Join-Path $Script:_SelfDir 'App\chrome.exe' } else { $null }
$Script:FirstInstall = -not ($Script:_BrowserExe -and [IO.File]::Exists($Script:_BrowserExe))

# Прямой запуск без перезапуска: консоль прячем в текущем процессе.
function Initialize-NativeWin {
	if (-not ([Management.Automation.PSTypeName]'Native.Win').Type) {
		try { Add-Type -Name Win -Namespace Native -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
'@ -EA 0 } catch {}
	}
}
function Set-ConsoleWindow { param([int]$State) Initialize-NativeWin; try { [Native.Win]::ShowWindow([Native.Win]::GetConsoleWindow(), $State) | Out-Null } catch {} }
$Script:_StartedHidden = ([Environment]::CommandLine -match '(?i)(?:-WindowStyle|-w)\s+(?:Hidden|1)\b')
if ($Script:FirstInstall -or $Update) { Set-ConsoleWindow 5 }
elseif (-not $Script:_StartedHidden) { Set-ConsoleWindow 0 }   # при запуске с ярлыка (-WindowStyle Hidden) не тратим ~0.4 с на Add-Type

# ================== НАСТРОЙКИ ==================
$CheckInterval  = 7             # дней между проверками обновления браузера и version.dll (0 = каждый запуск, <0 = выключено)
$CleanInterval  = 30           # дней между чистками мусора профиля (0 = каждый запуск, <0 = выключено)
$CacheCleanInterval = 30      # дней между чистками ТЯЖЁЛОГО кэша (0 = каждый запуск, <0 = выключено)
$ConfigData     = '%app%\..\User Data'   # папка профиля; %app% = папка App
$ConfigCache    = '%app%\..\Cache'       # папка дискового кэша; %app% = папка App
$CacheSizeMB    = 250          # лимит дискового кэша (0 = без лимита)
$UseProxy       = 0            # 0=выкл, 1=только браузер, 2=браузер+обновления
$ProxyPath      = ''           # пусто = App\opera-proxy.exe
$ProxyArg       = @('-bind-address 127.0.0.1:18087', '-country AM')
$RunMode        = 0            # 0=обычный, 1=без обновления, 2=только обновление
$CreateShortcut = $true        # ярлык на рабочем столе при запуске, если его ещё нет
$AskUpdate      = $false       # спрашивать перед обновлением ($false = обновлять автоматически)
$SilentMode     = $false       # $true = не рисовать прогресс-бар
$Edition        = 0            # 0=Stable 1=Beta 2=Dev 3=Canary. Дефолт = 0 (обычный Google Chrome)
$Bitness        = 'x64'        # x64 | x86
$VersionDll     = 1            # источник version.dll: 0=Bush2021/chrome_plus (setdll.7z), 1=ca-x/vivaldi_plus (windows_<разрядность>.zip)
$SevenZipPath   = ''           # путь к 7zr.exe (пусто = скачать во временную папку)
$ShowBench      = $false       # строки [BENCH] (профилирование) в логе: $false = чистый лог
$LogMode        = 'ErrorsAndUpdates'   # 'All' = писать лог всегда | 'ErrorsAndUpdates' = файл только при ошибках/обновлении/сервисе
$LogMaxSizeMB   = 3            # лимит размера chrome.log в МБ
$ApplyPolicies  = 1            # применять политики браузера: 1 = да, 0 = нет
$EnableAI       = 0            # ИИ-функции Chrome (Gemini, AI Mode, Lens, ИИ-анализ форм): 0 = выкл (по умолчанию), 1 = вкл (вернуть работу ИИ)
$RegisterDefaultBrowser = 1   # регистрация портативного Chrome в «Приложения по умолчанию» Windows: 1 = да (можно выбрать по умолчанию), 0 = нет (заблокировать политикой)
$DisableSystemGoogleUpdate = 1 # отключать системные службы/задачи обычного Google Update (gupdate/gupdatem), если есть права админа: 1 = да, 0 = нет
$AddHomeBookmark = $true       # закладка-bookmarklet «на главную (origin)» в панели закладок ($false = убрать)
$HomeBookmarkName = 'На главную'   # имя закладки
$HomeBookmarkUrl  = 'javascript:location.href=location.origin'   # её адрес (bookmarklet)

# ================== ПОЛИТИКИ БРАУЗЕРА (chrome://policy) ==================
# Пишутся в HKLM\SOFTWARE\Policies\Google\Chrome (нужны права администратора). Все имена — штатные политики Google Chrome.
#   On=1; Value=<вкл/выкл>  форсить и залокить;  On=0  не трогать (дефолт Chrome)
$Policies = [ordered]@{
	# --- Телеметрия и сбор данных ---
	'MetricsReportingEnabled'                 = @{ On=1; Type='DWord';  Value=0 }
	'UrlKeyedAnonymizedDataCollectionEnabled' = @{ On=1; Type='DWord';  Value=0 }
	'BackgroundModeEnabled'                   = @{ On=1; Type='DWord';  Value=0 }
	'EnterpriseHardwarePlatformAPIEnabled'    = @{ On=1; Type='DWord';  Value=0 }
	'FeedbackSurveysEnabled'                  = @{ On=1; Type='DWord';  Value=0 }
	# --- Подсказки ---
	'SearchSuggestEnabled'                    = @{ On=1; Type='DWord';  Value=0 }
	# --- Пароли и безопасность ---
	'PasswordLeakDetectionEnabled'            = @{ On=1; Type='DWord';  Value=0 }
	'SafeBrowsingExtendedReportingEnabled'    = @{ On=1; Type='DWord';  Value=0 }
	'SpellCheckServiceEnabled'                = @{ On=1; Type='DWord';  Value=0 }
	# --- Реклама и навязчивость ---
	'ShoppingListEnabled'                     = @{ On=1; Type='DWord';  Value=0 }
	# --- Сеть ---
	'NetworkPredictionOptions'                = @{ On=1; Type='DWord';  Value=2 }
	# --- Доступ сайтов к железу и приватность ---
	'PaymentMethodQueryEnabled'               = @{ On=1; Type='DWord';  Value=0 }
	'AutofillCreditCardEnabled'               = @{ On=0; Type='DWord';  Value=1 }
	'AutofillAddressEnabled'                  = @{ On=0; Type='DWord';  Value=1 }
	'SyncDisabled'                            = @{ On=0; Type='DWord';  Value=0 }
	'DefaultWebUsbGuardSetting'               = @{ On=1; Type='DWord';  Value=2 }
	'DefaultWebBluetoothGuardSetting'         = @{ On=1; Type='DWord';  Value=2 }
	'DefaultSensorsSetting'                   = @{ On=1; Type='DWord';  Value=2 }
	'DefaultGeolocationSetting'               = @{ On=1; Type='DWord';  Value=2 }
	'DefaultNotificationsSetting'             = @{ On=1; Type='DWord';  Value=2 }
	# --- Переводчик / печать (не навязываем) ---
	'TranslateEnabled'                        = @{ On=0; Type='DWord';  Value=1 }
	'PrintingEnabled'                         = @{ On=0; Type='DWord';  Value=1 }
	# --- Скорость и производительность ---
	'HardwareAccelerationModeEnabled'         = @{ On=1; Type='DWord';  Value=1 }
	'HighEfficiencyModeEnabled'               = @{ On=1; Type='DWord';  Value=0 }
	'BatterySaverModeAvailability'            = @{ On=1; Type='DWord';  Value=0 }
	# --- DNS ---
	'DnsOverHttpsMode'                        = @{ On=1; Type='String'; Value='off' }
	'DNSInterceptionChecksEnabled'            = @{ On=1; Type='DWord';  Value=0 }
	# --- Стандартная Chromium ---
	'AlternateErrorPagesEnabled'              = @{ On=1; Type='DWord';  Value=0 }
	'ComponentUpdatesEnabled'                 = @{ On=0; Type='DWord';  Value=0 }
	# --- Расширения (форс-установка uBlock Origin Lite, MV3) ---
	'ExtensionInstallForcelist'               = @{ On=1; Type='List';   Value=@('ddkjiahejlhfcafbddmgiahcphecmpfh;https://clients2.google.com/service/update2/crx') }
	# --- Отключение ИИ-функций Chrome (Gemini, AI Mode, локальная модель, ИИ-фичи; управляется через $EnableAI) ---
	'GenAiDefaultSettings'                    = @{ On=$(if ($EnableAI -eq 0) { 1 } else { 0 }); Type='DWord';  Value=2 }
	'GeminiSettings'                          = @{ On=$(if ($EnableAI -eq 0) { 1 } else { 0 }); Type='DWord';  Value=1 }
	'AIModeSettings'                          = @{ On=$(if ($EnableAI -eq 0) { 1 } else { 0 }); Type='DWord';  Value=1 }
	'GenAILocalFoundationalModelSettings'     = @{ On=$(if ($EnableAI -eq 0) { 1 } else { 0 }); Type='DWord';  Value=1 }
	'CreateThemesSettings'                    = @{ On=0; Type='DWord';  Value=2 }
	'HistorySearchSettings'                   = @{ On=$(if ($EnableAI -eq 0) { 1 } else { 0 }); Type='DWord';  Value=2 }
	'TabCompareSettings'                      = @{ On=$(if ($EnableAI -eq 0) { 1 } else { 0 }); Type='DWord';  Value=2 }
	'HelpMeWriteSettings'                     = @{ On=$(if ($EnableAI -eq 0) { 1 } else { 0 }); Type='DWord';  Value=2 }
	'DevToolsGenAiSettings'                   = @{ On=$(if ($EnableAI -eq 0) { 1 } else { 0 }); Type='DWord';  Value=2 }
	'BuiltInAIAPIsEnabled'                    = @{ On=$(if ($EnableAI -eq 0) { 1 } else { 0 }); Type='DWord';  Value=0 }
	'SearchContentSharingSettings'            = @{ On=$(if ($EnableAI -eq 0) { 1 } else { 0 }); Type='DWord';  Value=1 }
	'LensOverlaySettings'                     = @{ On=$(if ($EnableAI -eq 0) { 1 } else { 0 }); Type='DWord';  Value=1 }
	'AutofillPredictionSettings'              = @{ On=$(if ($EnableAI -eq 0) { 1 } else { 0 }); Type='DWord';  Value=2 }
	# --- Навязчивость интерфейса ---
	'DefaultBrowserSettingEnabled'            = @{ On=$(if ($RegisterDefaultBrowser -eq 1) { 0 } else { 1 }); Type='DWord';  Value=0 }
	'BrowserLabsEnabled'                      = @{ On=1; Type='DWord';  Value=0 }
	'RelaunchNotification'                    = @{ On=1; Type='DWord';  Value=0 }
	'PromotionsEnabled'                       = @{ On=1; Type='DWord';  Value=0 }
	'UserFeedbackAllowed'                     = @{ On=1; Type='DWord';  Value=0 }
	'SuppressUnsupportedOSWarning'            = @{ On=1; Type='DWord';  Value=1 }
	# --- Privacy Sandbox (отключение рекламных тем и всплывающих окон) ---
	'PrivacySandboxPromptEnabled'             = @{ On=1; Type='DWord';  Value=0 }
	'PrivacySandboxAdTopicsEnabled'           = @{ On=1; Type='DWord';  Value=0 }
	'PrivacySandboxSiteEnabledAdsEnabled'     = @{ On=1; Type='DWord';  Value=0 }
	'PrivacySandboxAdMeasurementEnabled'      = @{ On=1; Type='DWord';  Value=0 }
	# --- Чистая новая вкладка и сохранение вкладок ---
	'MediaRecommendationsEnabled'             = @{ On=1; Type='DWord';  Value=0 }
	'NTPContentSuggestionsEnabled'            = @{ On=1; Type='DWord';  Value=0 }
	'RestoreOnStartup'                        = @{ On=1; Type='DWord';  Value=1 }
}

$Switches = @(
	'--no-default-browser-check'
	'--disable-breakpad'
	'--disable-crash-reporter'
	'--disable-background-mode'
	'--disable-domain-reliability'
	'--no-pings'
	'--disable-logging'
	'--metrics-recording-only'
	# --- Фон/троттлинг: не тормозить неактивное/перекрытое окно и не резать качество видео в фоне (Twitch) ---
	'--disable-background-timer-throttling'
	'--disable-backgrounding-occluded-windows'
	'--disable-renderer-backgrounding'
	'--disable-background-media-suspend'
	'--enable-font-antialiasing'
	'--enable-features=VaapiVideoDecoder,AutoPictureInPictureForVideoPlayback,BrowserInitiatedAutomaticPictureInPicture,ParallelDownloading,FluentOverlayScrollbar,BackForwardCache'
	("--disable-features=MediaRouter,DialMediaRouteProvider,GlobalMediaControlsCastStartStop,{0}InterestFeedContentSuggestions,PrivacySandboxSettings4,ChromeTipsInMainMenu,CalculateNativeWinOcclusion,IntensiveWakeUpThrottling,UseEcoQoSForBackgroundProcess,BackgroundVideoTrackOptimization,BackgroundVideoPauseOptimization" -f $(if ($EnableAI -eq 0) { 'OptimizationHints,OptimizationGuideModelDownloading,OptimizationGuideOnDeviceModel,' } else { '' }))
	# --- Экономия ОЗУ: вкладки одного домена в одном процессе ---
	'--process-per-site'
)

$RootDelDirs = @(
	'Crashpad','Crowd Deny','component_crx_cache','extensions_crx_cache',
	'Local Traces','*BrowserMetrics','segmentation_platform','Safe Browsing',
	'Subresource Filter','FileTypePolicies','OriginTrials','PKIMetadata',
	'Floc','MEIPreload','SSLErrorAssistant','TpcdMetadata','TrustTokenKeyCommitments',
	'ZxcvbnData','OnDeviceHeadSuggestModel','PnaclTranslationCache','pnacl','HibernateSnapshots',
	'ActorSafetyLists','AmountExtractionHeuristicRegexes','CaptchaProviders','FirstPartySetsPreloaded',
	'PrivacySandboxAttestationsPreloaded','RecoveryImproved','SafetyTips','WasmTtsEngine',
	'ScreenAI','LiveCaption','SpeechRecognition','OnDeviceSpeechRecognition','hyphen-data','SODA',
	'MaskedDomainList','ProbabilisticRevealTokenRegistry','OpenCookieDatabase','CertificateRevocation',
	'WidevineCdm','MediaFoundationWidevineCdm','SwReporter','AutofillRegex','DesktopSharingHub'
)
if ($EnableAI -eq 0) { $RootDelDirs += @('Optimization*','OptGuideOnDeviceModel') }
$RootDelCacheDirs = @(
	'GPUCache','GPUPersistentCache','ShaderCache','GrShaderCache','DawnCache','DawnGraphiteCache','DawnWebGPUCache','GraphiteDawnCache'
)
$RootDelFiles = @(
	'*.log','*.tmp','*.old','BrowserMetrics*','first_party_sets.db','first_party_sets.db-journal','chrome_shutdown_ms*',
	'Variations*','Default Stats'
)
# применяется к КАЖДОМУ профилю (Default, Profile N, Guest Profile, System Profile)
$ProfDelDirs = @(
	'Download Service','Feature Engagement Tracker','Segmentation Platform','optimization_guide*',
	'Network\Reporting and NEL*','Network\Trust Tokens','Network\SCT Auditing Pending Reports',
	'TabPreviewScreenshots','VideoDecodeStats','WebrtcVideoStats','JumpListIcons*',
	'chrome_cart_db','coupon_db','discount*','commerce_subscription_db','parcel_tracking_db',
	'Shared Dictionary','PersistentOriginTrials','AutofillStrikeDatabase','BudgetDatabase',
	'shared_proto_db','Safe Browsing Network',
	'Platform Notifications','Notification Resources','WebrtcLogs'
)
$ProfDelFiles = @(
	'*.tmp','*.log','*.bak','DIPS','DIPS-shm','DIPS-wal','BrowsingTopics*','Conversions','InterestGroups',
	'PrivateAggregation*','BeaconQueue*','SharedStorage','Reporting and NEL','heavy_ad_intervention_opt_out*',
	'Network Action Predictor*','DownloadMetadata','Tabs Log','Session Log','Bookmarks Log','Bookmarks Log-journal'
)
$ProfDelCacheDirs = @(
	'Cache','Code Cache','GPUCache','ShaderCache','GrShaderCache','DawnCache','DawnGraphiteCache','GraphiteDawnCache','DawnWebGPUCache',
	'Service Value Store\Binary Cache','blob_storage','Service Worker\CacheStorage','Media Cache','AutofillAiModelCache'
)
$ProtectRoot = @('Local State','First Run')
# защита применяется к КАЖДОМУ профилю
$ProfProtect = @(
	'Login Data','Login Data-journal','Login Data For Account','Login Data For Account-journal',
	'Web Data','Web Data-journal','Account Web Data','Account Web Data-journal','Cookies','Cookies-journal','Network\Cookies','Network\Cookies-journal',
	'Preferences','Secure Preferences','Bookmarks','Bookmarks.bak','History','History-journal',
	'Favicons','Favicons-journal','Local Storage','Session Storage','IndexedDB','Storage',
	'Sync Data','Sync App Settings','Sync Extension Settings','trusted_vault.pb','Token Service','Affiliation Database','GCM Store',
	'Service Worker\Database','Service Worker\ScriptCache',
	'Extensions','Extension State','Extension Rules','Extension Scripts','DNR Extension Rules',
	'Local Extension Settings','Managed Extension Settings','ClientCertificates','Sessions'
)
# Лишние файлы/папки, вырезаемые из дистрибутива при установке/обновлении (numver = папка версии)
$SetupExclude = @(
	'chrome_proxy.exe'
	'chrome.VisualElementsManifest.xml'
	'numver\IwaKeyDistribution'
	'numver\MEIPreload'
	'numver\PrivacySandboxAttestationsPreloaded'
	'numver\FirstPartySetsPreloaded'
	'numver\WidevineCdm'
	'numver\VisualElements'
	'numver\Installer'
	'numver\Extensions'
	'numver\chrome.dll.sig'
	'numver\chrome.exe.sig'
	'numver\chrome_proxy.exe'
	'numver\chrome_pwa_launcher.exe'
	'numver\chrome_wer.dll'
	'numver\dxcompiler.dll'
	'numver\dxil.dll'
	'numver\elevated_tracing_service.exe'
	'numver\elevation_service.exe'
	'numver\eventlog_provider.dll'
	'numver\notification_helper.exe'
	'numver\optimization_guide_internal.dll'
	'numver\os_update_handler.exe'
)
$Trash = @("$env:TEMP\scoped_dir*")

# ================== ПУТИ И ПЕРЕМЕННЫЕ ==================
$ExeName = 'chrome.exe'
$EditionNames = @{
	0 = @{ Name = 'Google Chrome';        Shortcut = 'Google Chrome' }
	1 = @{ Name = 'Google Chrome Beta';   Shortcut = 'Google Chrome Beta' }
	2 = @{ Name = 'Google Chrome Dev';    Shortcut = 'Google Chrome Dev' }
	3 = @{ Name = 'Google Chrome Canary'; Shortcut = 'Google Chrome Canary' }
}
$EditionInfo  = if ($EditionNames.ContainsKey($Edition)) { $EditionNames[$Edition] } else { $EditionNames[0] }
$BrowserName  = "$($EditionInfo.Name) $Bitness"
$ShortcutName = $EditionInfo.Shortcut
if (-not $Script:_SelfPath) { Write-Host 'Не удалось определить путь скрипта' -ForegroundColor Red; return }
$ScriptDir  = Split-Path -Parent $Script:_SelfPath
$ScriptFile = $Script:_SelfPath
$AppDir     = Join-Path $ScriptDir 'App'
$Script:BrowserExe = [IO.Path]::Combine($AppDir, $ExeName)
$StateFile  = Join-Path $ScriptDir 'state.json'
$LogDir     = Join-Path $ScriptDir 'logs'
$LogFile    = Join-Path $LogDir ("chrome_{0}_{1}.log" -f (Get-Date -Format 'yyyyMMdd_HHmmss'), $PID)
$Script:TempRoot = Join-Path $ScriptDir '.tmp'
if (-not [IO.Directory]::Exists($AppDir)) { New-Item -Path $AppDir -ItemType Directory -Force | Out-Null }
$PathProfile = [IO.Path]::GetFullPath([IO.Path]::Combine($AppDir, ($ConfigData  -replace '%app%','.')))
$PathCache   = if ($ConfigCache -ne 'nul') { [IO.Path]::GetFullPath([IO.Path]::Combine($AppDir, ($ConfigCache -replace '%app%','.'))) } else { $null }
if (-not $ProxyPath) { $ProxyPath = Join-Path $AppDir 'opera-proxy.exe' }
$Script:AppServiceFiles = @('version.dll','lz32.dll','config.ini','chrome++.ini','initial_preferences','debug.log','Temp','7zr.exe','launcher.vbs','ChromeLauncher.exe', (Split-Path -Leaf $ProxyPath))
function New-CISet { param([string[]]$Items) $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); foreach ($i in $Items) { [void]$set.Add($i) }; return ,$set }
$Script:AppServiceSet = $null
$Script:KeepLocSet    = $null
$Script:Utf8NoBom      = [Text.UTF8Encoding]::new($false)
$Script:Utf8Bom        = [Text.UTF8Encoding]::new($true)
$Script:UserAgent      = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/149.0.0.0 Safari/537.36'
$Script:SessionTimer   = [Diagnostics.Stopwatch]::StartNew()
$Script:ProxyProcessId = $null
$Script:ProxyReady     = $false
$Script:TempPaths      = New-Object 'System.Collections.Generic.List[string]'
$Script:StateCache     = $null
$Script:StateDirty     = $false
$Script:LatestVersion  = $null
$Script:Removed        = 0
$Script:FreedBytes     = 0L
$Script:ProgressEma       = 0.0
$Script:ProgressLastBytes = 0L
$Script:ProgressLastSec   = 0.0
$Script:ProgressActive    = $false
$Script:CurrentOperation  = 'Инициализация'
$Script:StageTotal        = 0
$Script:StageIndex        = 0
$Script:LogStats          = @{ Ok = 0; Warn = 0; Error = 0; Skip = 0 }
$Script:LogWriter         = $null
$Script:LogBuffer         = [System.Collections.Generic.List[string]]::new()
$Script:LogToFile         = $false
$Script:HttpClient        = $null
$Script:ReachCache        = @{}
$Script:LatestSha256      = $null
$Script:TlsReady          = $false
$Script:IsAdmin           = $null
$Script:Protected = $null
$Script:ProtectedAncestors = $null
$Script:LockedPaths = $null
$DefaultDir = Join-Path $PathProfile 'Default'
$Script:ProfileDirs = $null

function Initialize-ProtectionSets {
	if (-not $Script:LockedPaths) { $Script:LockedPaths = New-CISet @() }
	$Script:Protected = New-CISet @()
	foreach ($r in $ProtectRoot) { [void]$Script:Protected.Add([IO.Path]::GetFullPath((Join-Path $PathProfile $r))) }
	$Script:ProfileDirs = New-Object System.Collections.Generic.List[string]
	foreach ($pn in @('Default','Guest Profile','System Profile')) { $pp = Join-Path $PathProfile $pn; if ([IO.Directory]::Exists($pp)) { [void]$Script:ProfileDirs.Add([IO.Path]::GetFullPath($pp)) } }
	try { foreach ($pp in [IO.Directory]::EnumerateDirectories($PathProfile, 'Profile *')) { [void]$Script:ProfileDirs.Add([IO.Path]::GetFullPath($pp)) } } catch {}
	foreach ($pd in $Script:ProfileDirs) { foreach ($d in $ProfProtect) { [void]$Script:Protected.Add([IO.Path]::GetFullPath((Join-Path $pd $d))) } }
	$Script:ProtectedAncestors = New-CISet @()
	foreach ($prot in $Script:Protected) { $a = [IO.Path]::GetDirectoryName($prot); while ($a) { if (-not $Script:ProtectedAncestors.Add($a)) { break }; $a = [IO.Path]::GetDirectoryName($a) } }
}
function Initialize-Tls {
	if ($Script:TlsReady) { return }
	$Script:TlsReady = $true
	try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13 } catch { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 }
	try { [Net.ServicePointManager]::DefaultConnectionLimit = 16 } catch {}
}
function Test-IsElevated {
	if ($null -ne $Script:IsAdmin) { return $Script:IsAdmin }
	$adm = $false
	try {
		$id = [Security.Principal.WindowsIdentity]::GetCurrent()
		if (([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { $adm = $true }
	} catch {}
	if (-not $adm) {
		try { $k = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SOFTWARE\Policies', $true); if ($k) { $k.Dispose(); $adm = $true } } catch {}
	}
	$Script:IsAdmin = $adm
	return $adm
}

# ================== ЛОГИРОВАНИЕ И CLI-ИНТЕРФЕЙС ==================
$Script:LogStyle = @{
	INFO  = @{ Tag='INFO '; Color='Gray';       Mark='[INFO ]' }
	RUN   = @{ Tag='RUN  '; Color='Cyan';       Mark='[RUN  ]' }
	OK    = @{ Tag='OK   '; Color='Green';      Mark='[OK   ]' }
	WARN  = @{ Tag='WARN '; Color='Yellow';     Mark='[WARN ]' }
	ERROR = @{ Tag='ERROR'; Color='Red';        Mark='[ERROR]' }
	SKIP  = @{ Tag='SKIP '; Color='DarkYellow'; Mark='[SKIP ]' }
	DONE  = @{ Tag='DONE '; Color='Green';      Mark='[DONE ]' }
}

function Get-ConsoleWidth {
	try {
		if (-not [Console]::IsOutputRedirected) {
			$w = [Console]::WindowWidth
			if ($w -ge 40) { return $w }
		}
	} catch {}
	return 80
}

function Enable-FileLog {
	if ($Script:LogToFile) { return }
	$Script:LogToFile = $true
	Rotate-LogFile
	try {
		if (-not [IO.Directory]::Exists($LogDir)) { [IO.Directory]::CreateDirectory($LogDir) | Out-Null }
		$Script:LogWriter = [IO.StreamWriter]::new($LogFile, $false, $Script:Utf8Bom, 4096)
		foreach ($bl in $Script:LogBuffer) { $Script:LogWriter.WriteLine($bl) }
		$Script:LogBuffer.Clear()
	} catch { $Script:LogWriter = $null }
}

function Write-LogRaw {
	param([string]$Text,[switch]$Flush)
	try {
		if (-not $Script:LogToFile) {
			$Script:LogBuffer.Add($Text)
			return
		}
		if ($Script:LogWriter) {
			$Script:LogWriter.WriteLine($Text)
			if ($Flush) { $Script:LogWriter.Flush() }
			return
		}
		if (-not [IO.Directory]::Exists($LogDir)) { [IO.Directory]::CreateDirectory($LogDir) | Out-Null }
		if (-not [IO.File]::Exists($LogFile)) {
			[IO.File]::WriteAllText($LogFile, ($Text + "`r`n"), $Script:Utf8Bom)
		} else {
			[IO.File]::AppendAllText($LogFile, ($Text + "`r`n"), $Script:Utf8NoBom)
		}
	} catch {}
}

function Write-Log {
	param(
		[string]$Message,
		[ValidateSet('INFO','WARN','ERROR','OK','RUN','SKIP','DONE')][string]$Level='INFO',
		[string]$Operation=$Script:CurrentOperation,
		[string]$Details='',
		[switch]$ConsoleOnly,
		[switch]$FileOnly
	)
	$s = $Script:LogStyle[$Level]
	switch ($Level) {
		'OK'    { $Script:LogStats.Ok++ }
		'WARN'  { $Script:LogStats.Warn++ }
		'ERROR' { $Script:LogStats.Error++ }
		'SKIP'  { $Script:LogStats.Skip++ }
	}
	if (-not $ConsoleOnly) {
		$ts = [DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss.fff')
		$op = if ($Operation) { $Operation } else { 'Общее' }
		$needFlush = ($Level -eq 'ERROR' -or $Level -eq 'WARN')
		if ($needFlush -and -not $Script:LogToFile) { Enable-FileLog }
		Write-LogRaw ('{0} | {1} | {2,-22} | {3}' -f $ts, $s.Mark, $op, $Message) -Flush:$needFlush
		if ($Details) { Write-LogRaw ('{0} | [TRACE] | {1,-22} | {2}' -f $ts, $op, $Details) -Flush:$true }
	}
	if (-not $FileOnly -and -not $SilentMode) {
		if ($Script:ProgressActive) { Complete-Progress }
		try {
			$t = [DateTime]::Now.ToString('HH:mm:ss')
			Write-Host ('  {0} ' -f $t) -NoNewline -ForegroundColor DarkGray
			Write-Host ('{0} ' -f $s.Mark) -NoNewline -ForegroundColor $s.Color
			Write-Host $Message -ForegroundColor $(if ($Level -eq 'INFO') { 'DarkGray' } elseif ($Level -eq 'ERROR') { 'Red' } elseif ($Level -eq 'WARN') { 'Yellow' } else { 'Gray' })
		} catch {}
	}
}

function Write-LogLine { param([string]$Message,[ValidateSet('INFO','WARN','ERROR','OK','RUN','SKIP')][string]$Level='INFO',[string]$Details='') Write-Log -Message $Message -Level $Level -Details $Details -FileOnly }
function Write-Bench { param([string]$Name,[Diagnostics.Stopwatch]$Timer) $Timer.Stop(); if ($ShowBench) { Write-LogLine ("[BENCH] {0}: {1:N1} мс" -f $Name, $Timer.Elapsed.TotalMilliseconds) 'INFO' } }

function Rotate-LogFile {
	try {
		if (-not [IO.Directory]::Exists($LogDir)) { return }
		$files = [IO.Directory]::GetFiles($LogDir, 'chrome_*.log')
		if ($files.Length -gt 30) {
			[Array]::Sort($files)
			$delCount = $files.Length - 30
			for ($i = 0; $i -lt $delCount; $i++) { try { [IO.File]::Delete($files[$i]) } catch {} }
		}
	} catch {}
}

function Open-LogSession {
	$Script:LogBuffer.Clear()
	$forceFile = ($LogMode -eq 'All') -or $Script:FirstInstall -or $Update -or $Clean -or $Export -or $Restore -or $Status -or ($RunMode -eq 2)
	if ($forceFile) { Enable-FileLog }
	$line = '=' * 76
	$header = ('  ЗАПУСК {0}  |  {1}  |  v12' -f ([DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss')), $BrowserName)
	$dir = ('  Каталог: {0}' -f $ScriptDir)
	Write-LogRaw ($line + "`r`n" + $header + "`r`n" + $dir + "`r`n" + $line + "`r`n")
}

function Set-StagePlan {
	param([int]$Total)
	$Script:StageTotal = $Total
	$Script:StageIndex = 0
}

function Write-Header {
	if ($SilentMode) { return }
	try {
		try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
		$w = [Math]::Min(74, (Get-ConsoleWidth) - 2)
		if ($w -lt 40) { $w = 40 }
		$sep = '-' * $w
		$modeLabel = switch ($RunMode) { 1 { 'Без обновления' } 2 { 'Обновление' } default { 'Обычный' } }
		Write-Host ''
		Write-Host ('  ' + $sep) -ForegroundColor DarkCyan
		Write-Host ('  {0}  |  v12  |  {1}  |  {2}' -f $BrowserName, $modeLabel, (Get-Date -Format 'HH:mm:ss')) -ForegroundColor White
		Write-Host ('  ' + $sep) -ForegroundColor DarkCyan
	} catch {}
}

function Write-Stage {
	param([string]$m)
	$Script:CurrentOperation = $m
	if ($Script:StageTotal -gt 0) {
		$Script:StageIndex++
		$prefix = '[{0}/{1}] ' -f $Script:StageIndex, $Script:StageTotal
	} else {
		$prefix = ''
	}
	if (-not $SilentMode) {
		if ($Script:ProgressActive) { Complete-Progress }
		try {
			Write-Host ''
			Write-Host ('  ' + (Get-Date -Format 'HH:mm:ss') + ' ') -NoNewline -ForegroundColor DarkGray
			Write-Host '[RUN  ] ' -NoNewline -ForegroundColor Cyan
			Write-Host ($prefix + $m) -ForegroundColor White
		} catch {}
	}
	Write-LogLine ($prefix + $m) 'RUN'
}

function Write-StageDone {
	param([string]$Message,[double]$Seconds)
	$txt = '{0} ({1:N1} с)' -f $Message, $Seconds
	Write-Log -Message $txt -Level 'OK'
}

function Close-LogSession {
	$elapsed = $Script:SessionTimer.Elapsed.TotalSeconds
	$totalOps = $Script:LogStats.Ok + $Script:LogStats.Warn + $Script:LogStats.Error + $Script:LogStats.Skip
	$summaryLine = 'Операций: {0} | Успешно: {1} | Предупр.: {2} | Ошибок: {3} | Пропущено: {4}' -f $totalOps, $Script:LogStats.Ok, $Script:LogStats.Warn, $Script:LogStats.Error, $Script:LogStats.Skip
	$nowStr = [DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss.fff')
	if ($Script:LogToFile) {
		Write-LogRaw ('-' * 76)
		Write-LogRaw ('{0} | [DONE ] | Итоги                  | {1}' -f $nowStr, $summaryLine)
		Write-LogRaw ('{0} | [DONE ] | Время                  | {1:N1} с' -f $nowStr, $elapsed)
		Write-LogRaw ('=' * 76) -Flush
		if ($Script:LogWriter) { try { $Script:LogWriter.Dispose() } catch {}; $Script:LogWriter = $null }
	} else {
		$Script:LogBuffer.Clear()
	}
	if (-not $SilentMode) {
		if ($Script:ProgressActive) { Complete-Progress }
		try {
			$w = [Math]::Min(74, (Get-ConsoleWidth) - 2)
			if ($w -lt 40) { $w = 40 }
			$sep = '-' * $w
			Write-Host ''
			Write-Host ('  ' + $sep) -ForegroundColor DarkGray
			Write-Host '  [DONE ] ' -NoNewline -ForegroundColor Green
			Write-Host ('Завершено за {0:N1} с' -f $elapsed) -ForegroundColor White
			Write-Host ('          ' + $summaryLine) -ForegroundColor Gray
			Write-Host ('          Лог: {0}' -f $LogFile) -ForegroundColor DarkGray
			Write-Host ('  ' + $sep) -ForegroundColor DarkGray
		} catch {}
	}
}

function Write-Info { param([string]$m,[string]$Op=$Script:CurrentOperation) Write-Log -Message $m -Level 'INFO' -Operation $Op }
function Write-Run  { param([string]$m,[string]$Op=$Script:CurrentOperation) Write-Log -Message $m -Level 'RUN'  -Operation $Op }
function Write-Warn { param([string]$m,[string]$Op=$Script:CurrentOperation,[string]$Details='') Write-Log -Message $m -Level 'WARN' -Operation $Op -Details $Details }
function Write-Err  { param([string]$m,[string]$Op=$Script:CurrentOperation,[string]$Details='') Write-Log -Message $m -Level 'ERROR' -Operation $Op -Details $Details }
function Write-Ok   { param([string]$m,[string]$Op=$Script:CurrentOperation) Write-Log -Message $m -Level 'OK'   -Operation $Op }
function Write-Skip { param([string]$m,[string]$Op=$Script:CurrentOperation) Write-Log -Message $m -Level 'SKIP' -Operation $Op }
function Format-Size { param([double]$Bytes) if ($Bytes -ge 1MB) { '{0:N1} МБ' -f ($Bytes/1MB) } elseif ($Bytes -ge 1KB) { '{0:N0} КБ' -f ($Bytes/1KB) } else { '{0:N0} Б' -f $Bytes } }
function Format-Speed { param([double]$Bps) if ($Bps -ge 1MB) { '{0:N1} МБ/с' -f ($Bps/1MB) } else { '{0:N0} КБ/с' -f ($Bps/1KB) } }

function Format-Eta {
	param([double]$Seconds)
	if ($Seconds -le 0 -or $Seconds -gt 86400) { return '--:--' }
	$ts = [TimeSpan]::FromSeconds([Math]::Ceiling($Seconds))
	if ($ts.TotalHours -ge 1) { return ('{0:D2}:{1:D2}:{2:D2}' -f [int]$ts.TotalHours, $ts.Minutes, $ts.Seconds) }
	return ('{0:D2}:{1:D2}' -f $ts.Minutes, $ts.Seconds)
}

function Show-Progress {
	param([string]$Label,[long]$Read,[long]$Total,[double]$Seconds)
	$inst = if ($Seconds -gt $Script:ProgressLastSec) { ($Read - $Script:ProgressLastBytes) / ($Seconds - $Script:ProgressLastSec) } else { 0 }
	if ($Script:ProgressEma -le 0) { $Script:ProgressEma = $inst } elseif ($inst -gt 0) { $Script:ProgressEma = (0.3 * $inst) + (0.7 * $Script:ProgressEma) }
	$Script:ProgressLastBytes = $Read; $Script:ProgressLastSec = $Seconds
	$speed = if ($Script:ProgressEma -gt 0) { $Script:ProgressEma } elseif ($Seconds -gt 0) { $Read / $Seconds } else { 0 }
	$winW = (Get-ConsoleWidth) - 1
	$nameW = if ($winW -ge 95) { 16 } else { 12 }
	$nameCol = if ($Label.Length -gt $nameW) { $Label.Substring(0, $nameW) } else { $Label.PadRight($nameW) }
	if ($Total -gt 0) {
		$pct = [int](($Read / $Total) * 100); if ($pct -gt 100) { $pct = 100 }
		$etaSec = if ($speed -gt 1024 -and $Read -lt $Total) { ($Total - $Read) / $speed } else { 0 }
		$barW = if ($winW -ge 95) { 20 } elseif ($winW -ge 80) { 12 } else { 8 }
		$fill = [int]($barW * $Read / $Total); if ($fill -gt $barW) { $fill = $barW } elseif ($fill -lt 0) { $fill = 0 }
		$bar = ('=' * $fill) + ('-' * ($barW - $fill))
		$line = '  [RUN  ] {0} [{1}] {2,3}% | {3}/{4} | {5} | ETA {6}' -f $nameCol, $bar, $pct, (Format-Size $Read), (Format-Size $Total), (Format-Speed $speed), (Format-Eta $etaSec)
	} else {
		$spin = @('|','/','-','\')[[int]($Seconds * 4) % 4]
		$line = '  [RUN  ] {0} [{1}] {2} | {3} | {4}' -f $nameCol, $spin, (Format-Size $Read), (Format-Speed $speed), (Format-Eta $Seconds)
	}
	if ($line.Length -gt $winW) { $line = $line.Substring(0, $winW) }
	else { $line = $line.PadRight($winW) }
	$Script:ProgressActive = $true
	try { Write-Host ("`r" + $line) -NoNewline -ForegroundColor Cyan } catch {}
}

function Complete-Progress {
	if (-not $Script:ProgressActive) { return }
	$Script:ProgressActive = $false
	try {
		$winW = (Get-ConsoleWidth) - 1
		Write-Host ("`r" + (' ' * $winW) + "`r") -NoNewline
	} catch {}
}

# ================== УТИЛИТЫ ==================
function Add-TempPath { param([string]$Path) if ($Path -and -not $Script:TempPaths.Contains($Path)) { [void]$Script:TempPaths.Add($Path) } }
function Clear-TempPaths {
	foreach ($t in @($Script:TempPaths)) { try { if (Test-Path -LiteralPath $t) { Remove-Item -LiteralPath $t -Recurse -Force -EA 0 } } catch {} }
	$Script:TempPaths.Clear()
	try { if ($Script:TempRoot -and [IO.Directory]::Exists($Script:TempRoot) -and -not @([IO.Directory]::EnumerateFileSystemEntries($Script:TempRoot)).Count) { [IO.Directory]::Delete($Script:TempRoot, $false) } } catch {}
}

function New-TempFolder {
	param([string]$Prefix)
	$base = $Script:TempRoot
	if (-not [IO.Directory]::Exists($base)) {
		$di = New-Item -ItemType Directory -Path $base -Force -EA 0
		try { $di.Attributes = $di.Attributes -bor [IO.FileAttributes]::Hidden } catch {}
	}
	$path = Join-Path $base ($Prefix + '_' + (Get-Random))
	New-Item -ItemType Directory -Path $path -Force -EA 0 | Out-Null
	Add-TempPath $path
	return $path
}

function Get-PathSize {
	param([string]$Path,[bool]$IsDir)
	try {
		if (-not $IsDir) { return [IO.FileInfo]::new($Path).Length }
		$sum = 0L
		foreach ($f in [IO.Directory]::EnumerateFiles($Path, '*', [IO.SearchOption]::AllDirectories)) {
			try { $sum += [IO.FileInfo]::new($f).Length } catch {}
		}
		return $sum
	} catch { return 0L }
}

function Remove-Force {
	param([string]$LiteralPath,[Nullable[bool]]$IsDir=$null,[switch]$DryRun)
	if ($null -eq $IsDir) {
		if ([IO.Directory]::Exists($LiteralPath)) { $IsDir = $true }
		elseif ([IO.File]::Exists($LiteralPath)) { $IsDir = $false }
		else { return $false }
	}
	if (-not (Test-SafeDeletePath $LiteralPath)) { Write-Warn ("Пропущен небезопасный путь удаления: {0}" -f $LiteralPath); return $false }
	if (-not $IsDir -and (Test-FileLocked $LiteralPath)) { Write-LogLine ("Файл занят другим процессом, пропуск: {0}" -f $LiteralPath) 'WARN'; return $false }
	$sz = Get-PathSize -Path $LiteralPath -IsDir $IsDir
	if ($DryRun) { $Script:FreedBytes += $sz; return $true }
	try {
		if ($IsDir) { [IO.Directory]::Delete($LiteralPath, $true) } else { [IO.File]::Delete($LiteralPath) }
		$Script:FreedBytes += $sz
		return $true
	} catch {
		try { Remove-Item -LiteralPath $LiteralPath -Recurse -Force -EA 0; if (-not (Test-Path -LiteralPath $LiteralPath)) { $Script:FreedBytes += $sz; return $true } } catch {}
	}
	return $false
}

function Test-SafeDeletePath {
	param([string]$Path)
	try {
		$full = [IO.Path]::GetFullPath($Path)
		$sep = [IO.Path]::DirectorySeparatorChar
		foreach ($root in @($PathProfile, $PathCache, $Script:TempRoot, $LogDir)) {
			if (-not $root) { continue }
			$r = [IO.Path]::GetFullPath($root).TrimEnd($sep)
			if ($full.StartsWith($r + $sep, [StringComparison]::OrdinalIgnoreCase)) { return $true }
		}
		if ($env:TEMP) {
			$tRoot = [IO.Path]::GetFullPath($env:TEMP).TrimEnd($sep) + $sep + 'scoped_dir'
			if ($full.StartsWith($tRoot, [StringComparison]::OrdinalIgnoreCase)) { return $true }
		}
	} catch {}
	return $false
}

function Test-FileLocked {
	param([string]$Path)
	if (-not [IO.File]::Exists($Path)) { return $false }
	try {
		$fs = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
		$fs.Dispose()
		return $false
	} catch { return $true }
}

function Copy-Robust {
	param([string]$Src,[string]$Dst,[string[]]$Files,[switch]$Recurse,[string[]]$ExcludeDirs)
	$rc = [System.Collections.Generic.List[string]]::new()
	$rc.Add($Src); $rc.Add($Dst)
	if ($Files) { foreach ($f in $Files) { $rc.Add($f) } }
	if ($Recurse) { $rc.Add('/E') } else { $rc.Add('/J') }
	if ($ExcludeDirs) { $rc.Add('/XD'); foreach ($d in $ExcludeDirs) { $rc.Add($d) } }
	foreach ($o in @('/MT:32','/R:1','/W:1','/NP','/NFL','/NDL','/NJH','/NJS','/NC','/NS')) { $rc.Add($o) }
	$rcArgs = $rc.ToArray()
	& robocopy.exe @rcArgs > $null 2>&1
	if ($LASTEXITCODE -ge 8) { throw "robocopy завершился с кодом $LASTEXITCODE" }
}

function Test-IsWildcard { param([string]$Pattern) return ($Pattern -match '[*?]') }

function Test-IsProtected {
	param([string]$FullPath)
	try { $p = [IO.Path]::GetFullPath($FullPath) } catch { $p = $FullPath }
	if ($Script:ProtectedAncestors.Contains($p)) { return $true }
	$cur = $p
	while ($cur) {
		if ($Script:Protected.Contains($cur)) { return $true }
		$parent = [IO.Path]::GetDirectoryName($cur)
		if (-not $parent -or $parent -eq $cur) { break }
		$cur = $parent
	}
	return $false
}

function Get-ProxyBindAddress { param([string[]]$ProxyArgs) foreach ($a in @($ProxyArgs)) { if ($a -match '-bind-address\s+(\S+)') { return $Matches[1] } }; return $null }

function Get-ProxyEndpoint {
	param([string[]]$ProxyArgs)
	$bind = Get-ProxyBindAddress -ProxyArgs $ProxyArgs
	if (-not $bind) { return $null }
	$h = $null; $pt = $null
	if ($bind -match '^\[?([^\]]+)\]?:(\d+)$') { $h = $Matches[1]; $pt = [int]$Matches[2] }
	if (-not $h -or -not $pt) { return $null }
	return [PSCustomObject]@{ Bind = $bind; Host = $h; Port = $pt }
}

function Wait-Port {
	param([string]$TargetHost,[int]$Port,[int]$TimeoutSec=12)
	$deadline = (Get-Date).AddSeconds($TimeoutSec)
	while ((Get-Date) -lt $deadline) {
		$c = $null
		try { $c = New-Object Net.Sockets.TcpClient; $iar = $c.BeginConnect($TargetHost, $Port, $null, $null); if ($iar.AsyncWaitHandle.WaitOne(700, $false)) { $c.EndConnect($iar); return $true } } catch {} finally { if ($c) { $c.Close() } }
		Start-Sleep -Milliseconds 400
	}
	return $false
}

function Get-BrowserProcesses { param([string]$ProcessName,[string]$BrowserExe) try { return @(Get-Process -Name $ProcessName -EA 0 | Where-Object { try { $_.Path -eq $BrowserExe } catch { $false } }) } catch { return @() } }

function Stop-BrowserProcesses {
	$killed = $false
	foreach ($pr in Get-BrowserProcesses -ProcessName 'chrome' -BrowserExe ($Script:BrowserExe)) {
		try { $pr.CloseMainWindow() | Out-Null; if (-not $pr.WaitForExit(4000)) { $pr.Kill(); $killed = $true; try { $pr.WaitForExit(2000) | Out-Null } catch {} } } catch { Write-LogLine ("Не удалось завершить процесс браузера (PID {0}): {1}" -f $pr.Id, $_.Exception.Message) 'WARN' }
	}
	if ($killed) { Start-Sleep -Milliseconds 400 }
}

function Hide-Console { if (-not $Script:_StartedHidden -or ([Management.Automation.PSTypeName]'Native.Win').Type) { Set-ConsoleWindow 0 } }
function Show-Console { Set-ConsoleWindow 5 }

function Get-BrowserArgs {
	param([bool]$ProxyReady)
	$sw = @($Switches)
	$sw += "--user-data-dir=`"$PathProfile`""
	if ($PathCache) { $sw += "--disk-cache-dir=`"$PathCache`"" }
	if ($CacheSizeMB -gt 0) { $sw += "--disk-cache-size=$([long]($CacheSizeMB * 1MB))" }
	if ($UseProxy -ne 0) {
		$hasProxy = $false
		foreach ($s in $Switches) { if ($s -like '--proxy-server=*') { $hasProxy = $true; break } }
		if (-not $hasProxy) {
			$ep = if ($ProxyReady) { Get-ProxyEndpoint -ProxyArgs $ProxyArg } else { $null }
			if ($ep) { $sw += "--proxy-server=$($ep.Bind)" } else { $sw += '--no-proxy-server' }
		}
	} else {
		$sw += '--no-proxy-server'
	}
	return ,$sw
}

function Test-Config {
	$ok = $true
	if ($Bitness -ne 'x64' -and $Bitness -ne 'x86') { Write-Err 'Bitness: x64|x86'; $ok = $false }
	if ($Edition -lt 0 -or $Edition -gt 3)          { Write-Err 'Edition: 0..3'; $ok = $false }
	if ($RunMode -lt 0 -or $RunMode -gt 2)          { Write-Err 'RunMode: 0..2'; $ok = $false }
	if ($UseProxy -lt 0 -or $UseProxy -gt 2)        { Write-Err 'UseProxy: 0..2'; $ok = $false }
	if ($ApplyPolicies -ne 0 -and $ApplyPolicies -ne 1) { Write-Err 'ApplyPolicies: 0|1'; $ok = $false }
	return $ok
}

# ================== СОСТОЯНИЕ (state.json) ==================
function New-State { [PSCustomObject]@{ schemaVersion = 6; browser = [PSCustomObject]@{ lastcheck = '01012000'; lastexe = ''; lastproxycheck = '01012000'; lastpolicy = ''; autopip = ''; perfoff = ''; shortcutok = ''; regdef = ''; sysgup = '' }; cleanup = [PSCustomObject]@{ lastclean = '01012000'; lastcacheclean = ([DateTime]::Now.ToString('ddMMyyyy')) } } }

function Get-State {
	if ($Script:StateCache) { return $Script:StateCache }
	$s = New-State
	if ([IO.File]::Exists($StateFile)) {
		try {
			$raw = [IO.File]::ReadAllText($StateFile, $Script:Utf8NoBom)
			foreach ($m in [regex]::Matches($raw, '"([a-zA-Z0-9_]+)"\s*:\s*"((?:[^"\\]|\\.)*)"')) {
				$k = $m.Groups[1].Value
				$v = $m.Groups[2].Value.Replace('\"', '"').Replace('\\', '\')
				switch ($k) {
					'lastcheck'      { $s.browser.lastcheck = $v }
					'lastexe'        { $s.browser.lastexe = $v }
					'lastproxycheck' { $s.browser.lastproxycheck = $v }
					'lastpolicy'     { $s.browser.lastpolicy = $v }
					'autopip'        { $s.browser.autopip = $v }
					'perfoff'        { $s.browser.perfoff = $v }
					'shortcutok'     { $s.browser.shortcutok = $v }
					'regdef'         { $s.browser.regdef = $v }
					'sysgup'         { $s.browser.sysgup = $v }
					'lastclean'      { $s.cleanup.lastclean = $v }
					'lastcacheclean' { $s.cleanup.lastcacheclean = $v }
				}
			}
		} catch { Write-LogLine "Ошибка чтения состояния: $($_.Exception.Message)" 'WARN' }
	}
	$Script:StateCache = $s
	return $s
}

function Set-StateValue { param([string]$Section,[string]$Key,[string]$Value) $s = Get-State; if ($s.$Section.$Key -ne $Value) { $s.$Section.$Key = $Value; $Script:StateDirty = $true } }

function Save-State {
	if (-not $Script:StateDirty -or -not $Script:StateCache) { return }
	try {
		$b = $Script:StateCache.browser; $c = $Script:StateCache.cleanup
		$esc = { param([string]$x) if (-not $x) { return '' }; return $x.Replace('\','\\').Replace('"','\"') }
		$json = '{{"schemaVersion":6,"browser":{{"lastcheck":"{0}","lastexe":"{1}","lastproxycheck":"{2}","lastpolicy":"{3}","autopip":"{4}","perfoff":"{5}","shortcutok":"{6}","regdef":"{7}","sysgup":"{8}"}},"cleanup":{{"lastclean":"{9}","lastcacheclean":"{10}"}}}}' -f (& $esc $b.lastcheck), (& $esc $b.lastexe), (& $esc $b.lastproxycheck), (& $esc $b.lastpolicy), (& $esc $b.autopip), (& $esc $b.perfoff), (& $esc $b.shortcutok), (& $esc $b.regdef), (& $esc $b.sysgup), (& $esc $c.lastclean), (& $esc $c.lastcacheclean)
		$tmp = "$StateFile.tmp"
		[IO.File]::WriteAllText($tmp, $json, $Script:Utf8NoBom)
		if ([IO.File]::Exists($StateFile)) { [IO.File]::Delete($StateFile) }
		[IO.File]::Move($tmp, $StateFile)
		$Script:StateDirty = $false
	} catch { Write-LogLine "Ошибка записи состояния: $($_.Exception.Message)" 'WARN' }
}

function ConvertTo-StateDate { param([string]$Value) try { [datetime]::ParseExact($Value,'ddMMyyyy',$null) } catch { [datetime]::MinValue } }

function Get-ExeIdentity {
	$bp = $Script:BrowserExe
	if (-not [IO.File]::Exists($bp)) { return '' }
	try {
		$fi  = [IO.FileInfo]::new($bp)
		$ver = try { [Diagnostics.FileVersionInfo]::GetVersionInfo($bp).FileVersionRaw.ToString() } catch { '' }
		return ('{0}|{1}|{2}' -f $ver, $fi.Length, $fi.LastWriteTimeUtc.Ticks)
	} catch { return '' }
}

function Sync-IconCacheOnExeChange {
	$id = Get-ExeIdentity
	if (-not $id) { return }
	$prev = (Get-State).browser.lastexe
	if ($prev -ne $id) {
		if ($prev) { Write-Info 'chrome.exe сменился с прошлого запуска — сбрасываю кэш иконок Windows'; Update-IconCache }
		Set-StateValue -Section 'browser' -Key 'lastexe' -Value $id
	}
}

# ================== ЕДИНСТВЕННЫЙ ЭКЗЕМПЛЯР ==================
$Script:AppMutex = $null
$Script:MutexName = "Global\ChromePortable_$($AppDir -replace '[\\:]','')"
function Enter-SingleInstance { try { $new = $false; $Script:AppMutex = [Threading.Mutex]::new($true, $Script:MutexName, [ref]$new); if (-not $new) { if (-not $Script:AppMutex.WaitOne(500)) { try { $Script:AppMutex.Dispose() } catch {}; $Script:AppMutex = $null; return $false } }; return $true } catch { return $true } }
function Exit-SingleInstance { if ($Script:AppMutex) { try { $Script:AppMutex.ReleaseMutex() } catch {}; try { $Script:AppMutex.Dispose() } catch {}; $Script:AppMutex = $null } }

# ================== СЕТЬ И ЗАГРУЗКА ==================
function New-WebRequest {
	param([string]$Url,[int]$TimeoutSec=15)
	Initialize-Tls
	$req = [Net.HttpWebRequest]::Create($Url)
	$req.UserAgent = $Script:UserAgent
	$req.Timeout = $TimeoutSec*1000
	if ($UseProxy -eq 2 -and [Net.WebRequest]::DefaultWebProxy) { $req.Proxy = [Net.WebRequest]::DefaultWebProxy }
	else { $req.Proxy = $null }
	return $req
}

function Get-Redirect {
	param([string]$Url,[int]$TimeoutSec=15,[int]$MaxHops=5)
	$current = $Url
	for ($hop = 0; $hop -lt $MaxHops; $hop++) {
		$resp = $null
		foreach ($method in @('HEAD','GET')) {
			$req = New-WebRequest -Url $current -TimeoutSec $TimeoutSec; $req.Method = $method; $req.AllowAutoRedirect = $false
			try { $resp = $req.GetResponse(); break } catch { $resp = $null; if ($method -eq 'GET') { throw } }
		}
		if (-not $resp) { return $current }
		try {
			$code = [int]$resp.StatusCode
			$loc = $resp.Headers['Location']
			if ($code -lt 300 -or $code -ge 400 -or -not $loc) { return $current }
			try { $current = ([Uri]::new([Uri]$current, $loc)).AbsoluteUri } catch { $current = $loc }
		} finally { if ($resp) { $resp.Close() } }
	}
	return $current
}

# Ссылка на дистрибутив Google Chrome через официальный сервис обновлений Google (Omaha update2).
# Возвращает прямую ссылку на офлайн-установщик chrome (7z SFX с chrome.7z → Chrome-bin) и сразу пишет $Script:LatestVersion.
function Test-HostReachable {
	param([string]$TargetHost,[int]$Port=443,[int]$TimeoutMs=2000)
	$key = "${TargetHost}:${Port}"
	if ($Script:ReachCache.ContainsKey($key)) { return $Script:ReachCache[$key] }
	$ok = $false
	$c = $null
	try {
		$c = New-Object Net.Sockets.TcpClient
		$iar = $c.BeginConnect($TargetHost, $Port, $null, $null)
		if ($iar.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) { $c.EndConnect($iar); $ok = $true }
	} catch {} finally { if ($c) { $c.Close() } }
	$Script:ReachCache[$key] = $ok
	return $ok
}

function Get-HttpClient {
	param([int]$TimeoutSec=60)
	if ($Script:HttpClient) { return $Script:HttpClient }
	Initialize-Tls
	Add-Type -AssemblyName System.Net.Http
	$handler = [System.Net.Http.HttpClientHandler]::new()
	$handler.AllowAutoRedirect = $true
	$handler.AutomaticDecompression = [System.Net.DecompressionMethods]::GZip -bor [System.Net.DecompressionMethods]::Deflate
	if ($UseProxy -eq 2 -and [Net.WebRequest]::DefaultWebProxy) {
		$handler.UseProxy = $true; $handler.Proxy = [Net.WebRequest]::DefaultWebProxy
	} else {
		$handler.UseProxy = $false
	}
	$client = [System.Net.Http.HttpClient]::new($handler)
	$client.Timeout = [TimeSpan]::FromSeconds([Math]::Max($TimeoutSec, 120))
	$null = $client.DefaultRequestHeaders.TryAddWithoutValidation('User-Agent', $Script:UserAgent)
	$Script:HttpClient = $client
	return $client
}

function Test-FileSha256 {
	param([string]$Path,[string]$Expected)
	if (-not $Expected) { return $true }
	$sha = [Security.Cryptography.SHA256]::Create()
	$fs = [IO.File]::OpenRead($Path)
	try {
		$hash = $sha.ComputeHash($fs)
		$exp = $Expected.Trim()
		if ($exp.Length -eq 44 -and $exp -match '^[A-Za-z0-9+/=]+$') {
			$actualB64 = [Convert]::ToBase64String($hash)
			return ($actualB64 -eq $exp)
		}
		$actualHex = ([BitConverter]::ToString($hash)).Replace('-','')
		return $actualHex.Equals($exp, [StringComparison]::OrdinalIgnoreCase)
	} finally { $fs.Dispose(); $sha.Dispose() }
}

function Get-InstallerLink {
	Initialize-Tls
	if (-not (Test-HostReachable 'tools.google.com' 443 2000)) { Write-Warn 'update2: tools.google.com недоступен (быстрый таймаут)'; return $null }
	switch ($Edition) {
		1 { $appid = '{8237E44A-0054-442C-B6B6-EA0509993955}'; $channel = 'beta' }
		2 { $appid = '{401C381F-E0DE-4B85-8BD8-3F3F14FBDA57}'; $channel = 'dev' }
		3 { $appid = '{4EA16AC7-FD5A-47C3-875B-DBF4A2008C20}'; $channel = 'canary' }
		default { $appid = '{8A69D345-D564-463C-AFF1-A69D9E530F96}'; $channel = 'stable' }
	}
	$arch = if ($Bitness -eq 'x86') { 'x86' } else { 'x64' }
	$body = '<?xml version="1.0" encoding="UTF-8"?><request protocol="3.0" ismachine="1" installsource="ondemand" dedup="cr"><hw physmemory="4" sse3="1"/><os platform="win" version="10.0" arch="' + $arch + '"/><app appid="' + $appid + '" release_channel="' + $channel + '"><updatecheck/></app></request>'
	Write-LogLine ("Запрос к сервису Google update2 (канал {0}, arch {1})" -f $channel, $arch) 'INFO'
	try {
		$req = [Net.HttpWebRequest]::Create('https://tools.google.com/service/update2')
		$req.Method = 'POST'; $req.ContentType = 'application/xml'; $req.UserAgent = $Script:UserAgent; $req.Timeout = 20000
		if ($UseProxy -eq 2 -and [Net.WebRequest]::DefaultWebProxy) { $req.Proxy = [Net.WebRequest]::DefaultWebProxy } else { $req.Proxy = $null }
		$bytes = [Text.Encoding]::UTF8.GetBytes($body)
		$req.ContentLength = $bytes.Length
		$rs = $req.GetRequestStream(); try { $rs.Write($bytes, 0, $bytes.Length) } finally { $rs.Close() }
		$resp = $req.GetResponse()
		$sr = New-Object IO.StreamReader($resp.GetResponseStream())
		try { $xmlText = $sr.ReadToEnd() } finally { $sr.Close(); $resp.Close() }
		[xml]$xml = $xmlText
		$uc = $xml.response.app.updatecheck
		if (-not $uc) { Write-Warn 'update2: пустой ответ'; return $null }
		$ver = [string]$uc.manifest.version
		$bases = @($uc.urls.url | ForEach-Object { $_.codebase } | Where-Object { $_ -like 'http*' })
		$base = ($bases | Where-Object { $_ -like 'https://dl.google.com/*' } | Select-Object -First 1)
		if (-not $base) { $base = ($bases | Where-Object { $_ -like 'https://*' } | Select-Object -First 1) }
		if (-not $base -and $bases.Count -gt 0) { $base = $bases[0] }
		$pkgNode = @($uc.manifest.packages.package | Select-Object -First 1)
		$pkg  = @($uc.manifest.actions.action | ForEach-Object { $_.run } | Where-Object { $_ })[0]
		if (-not $pkg -and $pkgNode.Count -gt 0) { $pkg = [string]$pkgNode[0].name }
		if ($pkgNode.Count -gt 0 -and $pkgNode[0].hash_sha256) { $Script:LatestSha256 = [string]$pkgNode[0].hash_sha256 } else { $Script:LatestSha256 = $null }
		if (-not $base -or -not $pkg) { Write-Warn 'update2: нет ссылки на дистрибутив'; return $null }
		if ($ver) { try { $Script:LatestVersion = [version]$ver } catch {} }
		$link = $base.TrimEnd('/') + '/' + $pkg
		Write-LogLine ("Ссылка на дистрибутив: {0} (версия {1})" -f $link, $ver) 'INFO'
		return $link
	} catch {
		Write-Warn ("update2: {0}" -f $_.Exception.Message)
		return $null
	}
}

function Get-VersionFromUrl { param([string]$Url) if ($Url -match '/(\d+_\d+_\d+_\d+)_\d+/') { return [version]($Matches[1].Replace('_','.')) }; if ($Url -match '(\d+\.\d+\.\d+\.\d+)') { return [version]$Matches[1] }; return $null }

function Test-ValidPE {
	param([string]$Path,[long]$MinBytes=1024)
	if (-not [IO.File]::Exists($Path)) { return $false }
	try {
		$fi = [IO.FileInfo]::new($Path)
		if ($fi.Length -lt $MinBytes) { return $false }
		$b = New-Object byte[] 2
		$fs = [IO.File]::OpenRead($Path)
		try { if ($fs.Read($b, 0, 2) -lt 2) { return $false } } finally { $fs.Dispose() }
		return ($b[0] -eq 0x4D -and $b[1] -eq 0x5A)
	} catch { return $false }
}

function Get-BrowserVersion {
	param([switch]$Strict)
	$bp = $Script:BrowserExe
	$dll = Join-Path $AppDir 'chrome.dll'
	if (-not [IO.File]::Exists($bp) -or -not [IO.File]::Exists($dll)) { return $null }
	if (-not $Strict) {
		$prev = (Get-State).browser.lastexe
		if ($prev) {
			$parts = $prev.Split('|')
			if ($parts.Length -eq 3) {
				try {
					$fi = [IO.FileInfo]::new($bp)
					if ([string]$fi.Length -eq $parts[1] -and [string]$fi.LastWriteTimeUtc.Ticks -eq $parts[2]) {
						return [version]$parts[0]
					}
				} catch {}
			}
		}
	}
	if (-not (Test-ValidPE $bp 102400) -or -not (Test-ValidPE $dll 102400)) { return $null }
	try { return [Diagnostics.FileVersionInfo]::GetVersionInfo($bp).FileVersionRaw } catch { return $null }
}

function Download-File {
	param([string]$Url,[string]$Dest,[string]$Name,[int]$TimeoutSec=60,[long]$MinBytes=0,[int]$Retries=3,[scriptblock]$Validate=$null,[string]$Sha256='',[switch]$Quiet)
	$curlExe = Join-Path $env:SystemRoot 'System32\curl.exe'
	$useCurl = ($MinBytes -ge 10MB -and [IO.File]::Exists($curlExe))
	$part = "$Dest.part"
	for ($attempt = 1; $attempt -le $Retries; $attempt++) {
		$resp=$null; $in=$null; $out=$null; $cp=$null
		$timer=[Diagnostics.Stopwatch]::StartNew()
		try {
			if ([IO.File]::Exists($part)) { [IO.File]::Delete($part) }
			if ($useCurl) {
				$cArgs = @('-sS', '-L', '--fail', '--connect-timeout', '15', '--max-time', [string]$TimeoutSec, '-A', $Script:UserAgent, '-o', $part)
				if ($UseProxy -eq 2 -and [Net.WebRequest]::DefaultWebProxy) {
					try { $pu = [Net.WebRequest]::DefaultWebProxy.GetProxy([Uri]$Url); if ($pu -and $pu.AbsoluteUri -ne $Url) { $cArgs += @('--proxy', $pu.AbsoluteUri) } } catch {}
				} else {
					$cArgs += @('--noproxy', '*')
				}
				$cArgs += $Url
				$argLine = ($cArgs | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"','\"') + '"' } else { $_ } }) -join ' '
				$Script:ProgressEma = 0.0; $Script:ProgressLastBytes = 0L; $Script:ProgressLastSec = 0.0
				$psi = [Diagnostics.ProcessStartInfo]::new($curlExe, $argLine)
				$psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
				$psi.RedirectStandardError = $true; $psi.RedirectStandardOutput = $true
				$cp = [Diagnostics.Process]::Start($psi)
				$errTask = $cp.StandardError.ReadToEndAsync()
				$null = $cp.StandardOutput.ReadToEndAsync()
				while (-not $cp.WaitForExit(200)) {
					if (-not $SilentMode -and -not $Quiet) {
						$cur = if ([IO.File]::Exists($part)) { try { [IO.FileInfo]::new($part).Length } catch { 0L } } else { 0L }
						Show-Progress -Label $Name -Read $cur -Total 0 -Seconds $timer.Elapsed.TotalSeconds
					}
				}
				$cp.WaitForExit(); $ec = $cp.ExitCode; $timer.Stop()
				if (-not $SilentMode -and -not $Quiet) { Complete-Progress }
				$errMsg = try { $errTask.GetAwaiter().GetResult().Trim() } catch { '' }
				$cp.Dispose(); $cp = $null
				if ($ec -ne 0) {
					if ($ec -eq 22 -or $errMsg -match '404|403|400') { throw [System.InvalidOperationException]::new("HTTP ошибка ($errMsg)") }
					throw "curl код $ec $(if ($errMsg) { "($errMsg)" })"
				}
			} else {
				$client = Get-HttpClient -TimeoutSec $TimeoutSec
				$resp = $client.GetAsync($Url, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
				$sc = [int]$resp.StatusCode
				if ($sc -ge 400 -and $sc -lt 500) { throw [System.InvalidOperationException]::new("HTTP $sc ($($resp.ReasonPhrase))") }
				$null = $resp.EnsureSuccessStatusCode()
				$total = if ($resp.Content.Headers.ContentLength) { [long]$resp.Content.Headers.ContentLength } else { 0L }
				$in = $resp.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
				$out = [IO.File]::Create($part)
				$buf = New-Object byte[] 131072; $read = 0L; $lastDraw = [DateTime]::MinValue
				$Script:ProgressEma = 0.0; $Script:ProgressLastBytes = 0L; $Script:ProgressLastSec = 0.0
				while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
					$out.Write($buf, 0, $n); $read += $n
					if (-not $SilentMode -and -not $Quiet) {
						$now = [DateTime]::UtcNow
						if (($now - $lastDraw).TotalMilliseconds -ge 200) {
							$lastDraw = $now
							Show-Progress -Label $Name -Read $read -Total $total -Seconds $timer.Elapsed.TotalSeconds
						}
					}
				}
				$out.Close(); $in.Close(); $resp.Dispose(); $timer.Stop()
				$out = $null; $in = $null; $resp = $null
				if (-not $SilentMode -and -not $Quiet) { Complete-Progress }
			}
			$len = (Get-Item -LiteralPath $part -EA Stop).Length; if ($len -le 0) { throw 'пустой файл' }
			if ($MinBytes -gt 0 -and $len -lt $MinBytes) { throw ("файл слишком мал ({0:N0} Б) — вероятно, это не инсталлятор" -f $len) }
			if ($Validate -and -not (& $Validate $part)) { throw 'файл не прошёл проверку целостности (повреждён или это не установщик)' }
			if ($Sha256 -and -not (Test-FileSha256 -Path $part -Expected $Sha256)) { throw 'ошибка контрольной суммы SHA-256 — файл повреждён' }
			if ([IO.File]::Exists($Dest)) { [IO.File]::Delete($Dest) }
			[IO.File]::Move($part, $Dest)
			$elapsed = $timer.Elapsed.TotalSeconds; $avg = if ($elapsed -gt 0) { $len / $elapsed } else { 0 }; Write-Ok ("{0} · {1} за {2:N1} с ({3})" -f $Name, (Format-Size $len), $elapsed, (Format-Speed $avg)); return $true
		} catch {
			if (-not $SilentMode -and -not $Quiet) { Complete-Progress }
			try { if ($cp -and -not $cp.HasExited) { $cp.Kill(); $cp.Dispose() } } catch {}
			try { if ($out) { $out.Dispose(); $out = $null } } catch {}
			try { if ($in) { $in.Dispose(); $in = $null } } catch {}
			try { if ($resp) { $resp.Dispose(); $resp = $null } } catch {}
			try { if ([IO.File]::Exists($part)) { [IO.File]::Delete($part) } } catch {}
			$ex = if ($_.Exception.InnerException) { $_.Exception.InnerException } else { $_.Exception }
			$noRetry = ($ex -is [System.InvalidOperationException])
			if (-not $noRetry -and $attempt -lt $Retries) { $pause = $attempt * 2; if (-not $Quiet) { Write-Warn ("Загрузка '{0}' не удалась ({1}/{2}): {3}. Повтор через {4} с" -f $Name, $attempt, $Retries, $ex.Message, $pause) -Details $ex.ToString() }; Start-Sleep -Seconds $pause }
			else { if (-not $Quiet) { Write-Err ("Ошибка загрузки '{0}' после {1} попыток: {2}" -f $Name, $attempt, $ex.Message) -Details $ex.ToString() }; break }
		}
	}
	return $false
}

function Test-Distributive {
	param([string]$Path,[string]$Ext)
	if (-not [IO.File]::Exists($Path)) { Write-Warn 'Целостность: файл дистрибутива не найден'; return $false }
	try {
		$head = New-Object byte[] 8; $n = 0
		$fs = [IO.File]::OpenRead($Path)
		try { $n = $fs.Read($head, 0, 8) } finally { $fs.Dispose() }
		if ($n -lt 4) { Write-Warn 'Целостность: файл слишком короткий — повреждён'; return $false }
		$isMz  = ($head[0] -eq 0x4D -and $head[1] -eq 0x5A)
		$is7z  = ($head[0] -eq 0x37 -and $head[1] -eq 0x7A -and $head[2] -eq 0xBC -and $head[3] -eq 0xAF -and $head[4] -eq 0x27 -and $head[5] -eq 0x1C)
		$isMsi = ($head[0] -eq 0xD0 -and $head[1] -eq 0xCF -and $head[2] -eq 0x11 -and $head[3] -eq 0xE0)
		$ok = switch ($Ext) { 'msi' { $isMsi } 'arc' { $is7z -or $isMz } default { $isMz -or $is7z } }
		$sig = ''
		$last = [Math]::Min(5, $n-1)
		for ($i = 0; $i -le $last; $i++) { if ($i -gt 0) { $sig += ' ' }; $sig += $head[$i].ToString('X2') }
		if ($ok) { Write-LogLine ("Целостность дистрибутива: ОК (сигнатура {0})" -f $sig) 'INFO' }
		else { Write-Warn ("Целостность дистрибутива: неожиданная сигнатура {0} (ожидался тип {1}) — файл повреждён или это не установщик" -f $sig, $Ext) }
		return $ok
	} catch { Write-Warn ("Целостность дистрибутива: {0}" -f $_.Exception.Message); return $false }
}

# ================== ПРОКСИ ==================
function Get-ProxyVersion {
	if (-not [IO.File]::Exists($ProxyPath)) { return $null }
	$outFile = [IO.Path]::GetTempFileName(); $errFile = [IO.Path]::GetTempFileName(); try { $p = Start-Process -FilePath $ProxyPath -ArgumentList '-version' -NoNewWindow -PassThru -RedirectStandardOutput $outFile -RedirectStandardError $errFile; if (-not $p.WaitForExit(8000)) { try { $p.Kill() } catch {}; return $null }; $out = ''; try { $out = [IO.File]::ReadAllText($outFile) } catch {}; if ([string]::IsNullOrWhiteSpace($out)) { try { $out = [IO.File]::ReadAllText($errFile) } catch {} }; if ($out -match '(\d+\.\d+\.\d+)') { return $Matches[1] } } catch {} finally { Remove-Item -LiteralPath $outFile, $errFile -Force -EA 0 }
	return $null
}

function Get-LatestProxyVersion {
	try { $loc = Get-Redirect -Url 'https://github.com/Alexey71/opera-proxy/releases/latest' -TimeoutSec 15; if ($loc -and $loc -match 'tag/v?([0-9][0-9.]*)') { return $Matches[1] } } catch {}
	return $null
}

function Get-Proxy {
	if (-not $ProxyPath) { $ProxyPath = Join-Path $AppDir 'opera-proxy.exe' }
	$directUrl = 'https://github.com/Alexey71/opera-proxy/releases/latest/download/opera-proxy.windows-amd64.exe'
	$need = $false
	if (-not [IO.File]::Exists($ProxyPath)) { $need = $true }
	else {
		try {
			$last = ConvertTo-StateDate (Get-State).browser.lastproxycheck
			if (((Get-Date) - $last).TotalDays -ge 1) {
				$latest = Get-LatestProxyVersion
				Set-StateValue -Section 'browser' -Key 'lastproxycheck' -Value (Get-Date -Format 'ddMMyyyy')
				if ($latest) {
					$current = Get-ProxyVersion
					if (-not $current -or ([string]$latest -ne [string]$current)) { Write-Info "Прокси: обновление '$current' -> '$latest'"; $need = $true } else { Write-Info "Прокси: актуальная версия $current" }
				}
			}
		} catch {}
	}
	if ($need) {
		$work = New-TempFolder 'proxy'
		try {
			$tmpExe = Join-Path $work 'opera-proxy.exe'
			Write-Info 'Прокси: загрузка opera-proxy'
			if (Download-File $directUrl $tmpExe 'opera-proxy' 60) { try { [IO.File]::Copy($tmpExe, $ProxyPath, $true) } catch { Write-Warn "Прокси: не удалось переместить ($($_.Exception.Message))" } }
		} finally { Remove-Force $work | Out-Null }
	}
	return [IO.File]::Exists($ProxyPath)
}

function Stop-Proxy { if ($Script:ProxyProcessId) { try { Stop-Process -Id $Script:ProxyProcessId -Force -EA 0 } catch { Write-LogLine ("Не удалось остановить прокси (PID {0}): {1}" -f $Script:ProxyProcessId, $_.Exception.Message) 'WARN' }; $Script:ProxyProcessId = $null }; $Script:ProxyReady = $false }

function Restart-Proxy {
	if ($UseProxy -eq 0 -or -not $Script:ProxyReady) { return }
	$alive = $false
	if ($Script:ProxyProcessId) { try { if (Get-Process -Id $Script:ProxyProcessId -EA 0) { $alive = $true } } catch {} }
	if ($alive) { return }
	$ep = Get-ProxyEndpoint -ProxyArgs $ProxyArg
	if (-not $ep) { return }
	try {
		$pp = Start-Process -FilePath $ProxyPath -ArgumentList ($ProxyArg -join ' ') -WindowStyle Hidden -PassThru
		$Script:ProxyProcessId = $pp.Id
		if (Wait-Port -TargetHost $ep.Host -Port $ep.Port -TimeoutSec 8) { Write-Ok 'Прокси перезапущен' } else { Write-Warn 'Прокси не поднялся после перезапуска' }
	} catch { Write-Warn "Перезапуск прокси: $($_.Exception.Message)" }
}

# ================== ПРОФИЛЬ И ТЕЛЕМЕТРИЯ ==================
function Initialize-Profile {
	$__bench = [Diagnostics.Stopwatch]::StartNew()
	if (-not (Test-Path -LiteralPath $PathProfile)) { New-Item -ItemType Directory -Path $PathProfile -Force -EA 0 | Out-Null }
	if ($PathCache -and -not (Test-Path -LiteralPath $PathCache)) { New-Item -ItemType Directory -Path $PathCache -Force -EA 0 | Out-Null }
	$firstRun = Join-Path $PathProfile 'First Run'
	$hasPrefs = [IO.File]::Exists((Join-Path $DefaultDir 'Preferences'))
	if ($hasPrefs -and -not [IO.File]::Exists($firstRun)) { try { [IO.File]::Create($firstRun).Dispose() } catch {} }
	$local = Join-Path $PathProfile 'Local State'
	if (-not [IO.File]::Exists($local)) {
		try {
			$labWanted = @('enable-quic@2','enable-tls13-kyber@2','browser-initiated-automatic-picture-in-picture@1','auto-picture-in-picture-for-video-playback@1','ignore-gpu-blocklist@1','enable-gpu-rasterization@1','enable-zero-copy@1','smooth-scrolling@2','horizontal-tab-strip-combo-button@2')
			$ls = [PSCustomObject]@{
				background_mode         = [PSCustomObject]@{ enabled = $false }
				user_experience_metrics = [PSCustomObject]@{ reporting_enabled = $false }
				browser                 = [PSCustomObject]@{ enabled_labs_experiments = $labWanted }
				performance_tuning      = [PSCustomObject]@{
					high_efficiency_mode      = [PSCustomObject]@{ state = 0 }
					battery_saver_mode        = [PSCustomObject]@{ state = 0 }
					discard_ring_treatment    = [PSCustomObject]@{ enabled = $false }
					intervention_notification = [PSCustomObject]@{ enabled = $false }
				}
			}
			[IO.File]::WriteAllText($local, ($ls | ConvertTo-Json -Depth 20 -Compress), $Script:Utf8NoBom)
			Set-StateValue -Section 'browser' -Key 'perfoff' -Value '1'
			Write-LogLine 'Создан чистый Local State и применены флаги chrome://flags' 'INFO'
		} catch { Write-Warn "Профиль/флаги: $($_.Exception.Message)" }
	} elseif ((Get-State).browser.perfoff -ne '1') {
		try {
			$ls = [IO.File]::ReadAllText($local, $Script:Utf8NoBom) | ConvertFrom-Json
			if (-not $ls.performance_tuning) { $ls | Add-Member -NotePropertyName performance_tuning -NotePropertyValue ([PSCustomObject]@{}) -Force }
			$ls.performance_tuning | Add-Member -NotePropertyName high_efficiency_mode      -NotePropertyValue ([PSCustomObject]@{ state = 0 }) -Force
			$ls.performance_tuning | Add-Member -NotePropertyName battery_saver_mode        -NotePropertyValue ([PSCustomObject]@{ state = 0 }) -Force
			$ls.performance_tuning | Add-Member -NotePropertyName discard_ring_treatment    -NotePropertyValue ([PSCustomObject]@{ enabled = $false }) -Force
			$ls.performance_tuning | Add-Member -NotePropertyName intervention_notification -NotePropertyValue ([PSCustomObject]@{ enabled = $false }) -Force
			[IO.File]::WriteAllText($local, ($ls | ConvertTo-Json -Depth 20 -Compress), $Script:Utf8NoBom)
			Set-StateValue -Section 'browser' -Key 'perfoff' -Value '1'
			Write-LogLine 'Local State: отключена экономия памяти и энергии' 'INFO'
		} catch { Write-Warn "Local State (performance_tuning): $($_.Exception.Message)" }
	}
	Initialize-Preferences
	Set-HomeBookmark
	Write-Bench 'Initialize-Profile' $__bench
}

function Initialize-Preferences {
	$prefsFile = Join-Path $DefaultDir 'Preferences'
	if ([IO.File]::Exists($prefsFile)) { return }
	try {
		if (-not [IO.Directory]::Exists($AppDir)) { New-Item -ItemType Directory -Path $AppDir -Force -EA 0 | Out-Null }
		$ipFile = Join-Path $AppDir 'initial_preferences'
		$prefs = [PSCustomObject]@{
			distribution = [PSCustomObject]@{
				skip_first_run_ui                       = $true
				show_welcome_page                       = $false
				import_bookmarks                        = $false
				import_history                          = $false
				import_search_engine                    = $false
				make_chrome_default                     = $false
				do_not_create_desktop_shortcut          = $true
				do_not_create_taskbar_shortcut          = $true
				suppress_first_run_default_browser_prompt = $true
			}
			search                = [PSCustomObject]@{ suggest_enabled = $false }                                # подсказки поиска в адресной строке (true = вкл)
			translate             = [PSCustomObject]@{ enabled = $false }                                        # встроенный переводчик (true = вкл)
			alternate_error_pages = [PSCustomObject]@{ enabled = $false }                                        # веб-сервис подсказок при ошибках загрузки (true = вкл)
			spellcheck            = [PSCustomObject]@{ use_spelling_service = $false }                           # облачная проверка орфографии Google (true = вкл)
			net                   = [PSCustomObject]@{ network_prediction_options = 2 }                          # предзагрузка страниц: 2 = выкл (0 = всегда)
			payments              = [PSCustomObject]@{ can_make_payment_enabled = $false }                       # проверка способов оплаты сайтами (true = вкл)
			safebrowsing          = [PSCustomObject]@{ extended_reporting_enabled = $false; scout_reporting_enabled = $false; surveys_enabled = $false } # расширенные отчёты и опросы Safe Browsing
			profile               = [PSCustomObject]@{ password_manager_leak_detection = $false; default_content_setting_values = [PSCustomObject]@{ geolocation = 2; auto_picture_in_picture = 1; background_sync = 2 } } # геолокация=блок(2), Auto-PiP=разр(1), фоновая синхронизация сайтов=блок(2; 1=разр)
			webrtc                = [PSCustomObject]@{ ip_handling_policy = 'default_public_interface_only' }    # защита от утечки локального IP через WebRTC
			preloading            = [PSCustomObject]@{ prefetch_with_service_worker_enabled = $false }           # фоновая предзагрузка через Service Worker (true = вкл)
			worker                = [PSCustomObject]@{ service_worker_auto_preload_enabled = $false }            # авто-предзагрузка Service Worker (true = вкл)
			side_search           = [PSCustomObject]@{ enabled = $false }                                        # боковая панель поиска Google (true = вкл)
			media_router          = [PSCustomObject]@{ enable_media_router = $false; media_remoting = [PSCustomObject]@{ enabled = $false }; show_cast_sessions_started_by_other_devices = [PSCustomObject]@{ enabled = $false } } # трансляция Cast/ТВ в локальной сети (true = вкл)
			devtools              = [PSCustomObject]@{ discover_tcp_targets = $false; discover_usb_devices = $false } # фоновый поиск USB/TCP-устройств для отладки (true = вкл)
			history_clusters      = [PSCustomObject]@{ visible = $false }                                        # группировка «Путешествия» в истории (true = вкл)
			privacy_sandbox       = [PSCustomObject]@{ first_party_sets_enabled = $false }                       # связанные наборы сайтов Privacy Sandbox (true = вкл)
			home                  = [PSCustomObject]@{ module = [PSCustomObject]@{ tips = [PSCustomObject]@{ enabled = $false }; tab_resumption = [PSCustomObject]@{ enabled = $false }; safety_check = [PSCustomObject]@{ enabled = $false } } } # советы, продолжение вкладок и проверка безопасности (true = вкл)
			omnibox               = [PSCustomObject]@{ show_google_lens_shortcut = $false }                      # значок Google Lens в адресной строке (true = показать)
			should_show_price_track_fue_bubble_fue = $false                                                      # всплывающие подсказки отслеживания цен (true = вкл)
			ntp                   = [PSCustomObject]@{ animated_doodles_enabled = $false; doodle_murals_enabled = $false } # анимированные дудлы на Новой вкладке (true = вкл)
			tab_search            = [PSCustomObject]@{ pinned_to_tabstrip = $false }                             # стрелочка «Поиск по вкладкам» слева вверху (true = показать)
			everything_menu       = [PSCustomObject]@{ pinned_to_tabstrip = $false }                             # кнопка меню приложений в панели вкладок (true = показать)
			bookmark_bar          = [PSCustomObject]@{ show_on_all_tabs = $true; show_tab_groups = $false }      # панель закладок на всех вкладках; группы вкладок на панели
			session               = [PSCustomObject]@{ restore_on_startup = 1 }                                  # 1 = открывать ранее открытые вкладки (5 = новая вкладка)
			NewTabPage            = [PSCustomObject]@{ ModulesVisible = $false; FooterVisible = $false; ToolChipsVisible = $false } # карточки Drive/Outlook, подвал и чипсы Новой вкладки (true = показать)
			browser               = [PSCustomObject]@{ has_seen_welcome_page = $true; show_home_button = $false } # пропуск приветствия; кнопка «Домой» (true = показать)
		}
		if ($EnableAI -eq 0) {
			# Отключение хвостов ИИ/Glic/Autofill AI/Omnibox AI при $EnableAI = 0 (для возврата задайте $EnableAI = 1 вверху скрипта)
			$prefs.browser | Add-Member -NotePropertyName pin_contextual_task_button -NotePropertyValue $false -Force
			$prefs.omnibox | Add-Member -NotePropertyName show_ai_mode_omnibox_button -NotePropertyValue $false -Force
			$prefs | Add-Member -NotePropertyName omnibox_everywhere -NotePropertyValue ([PSCustomObject]@{ show_ai_mode = $false }) -Force
			$prefs | Add-Member -NotePropertyName organizer_panel -NotePropertyValue ([PSCustomObject]@{ pinned_to_tabstrip = $false }) -Force
			$prefs | Add-Member -NotePropertyName glic -NotePropertyValue ([PSCustomObject]@{ pinned_to_tabstrip = $false; default_tab_context_enabled = $false; media_understanding_enabled = $false; keep_sidepanel_open_on_new_tabs_enabled = $false }) -Force
			$prefs | Add-Member -NotePropertyName autofill -NotePropertyValue ([PSCustomObject]@{ autofill_ai = [PSCustomObject]@{ private_inference_opt_in_status = $false; identity_entities_enabled = $false; shopping_entities_enabled = $false; travel_entities_enabled = $false }; personal_context = [PSCustomObject]@{ settings_toggle_status = $false; notice_should_be_shown = $false } }) -Force
		}
		[IO.File]::WriteAllText($ipFile, ($prefs | ConvertTo-Json -Depth 10 -Compress), $Script:Utf8NoBom)
		Set-StateValue -Section 'browser' -Key 'autopip' -Value '1'
		Write-LogLine 'Засеяны App\initial_preferences (чистая установка)' 'INFO'
	} catch { Write-Warn "initial_preferences: $($_.Exception.Message)" }
}

function Set-HomeBookmark {
	try {
		$bmFile = Join-Path $DefaultDir 'Bookmarks'
		if ([IO.File]::Exists($bmFile) -or -not $AddHomeBookmark) { return }
		$now = [string]([long]([DateTime]::UtcNow.ToFileTimeUtc() / 10))
		if (-not (Test-Path -LiteralPath $DefaultDir)) { New-Item -ItemType Directory -Path $DefaultDir -Force -EA 0 | Out-Null }
		$node = [PSCustomObject]@{
			date_added = $now
			guid       = [guid]::NewGuid().ToString()
			id         = [string]([long]([DateTime]::UtcNow.ToFileTimeUtc() % 1000000000))
			name       = $HomeBookmarkName
			type       = 'url'
			url        = $HomeBookmarkUrl
		}
		$bm = [PSCustomObject]@{
			roots = [PSCustomObject]@{
				bookmark_bar = [PSCustomObject]@{ children = @($node); date_added = $now; date_modified = $now; guid = [guid]::NewGuid().ToString(); id = '1'; name = 'Bookmarks bar'; type = 'folder' }
				other        = [PSCustomObject]@{ children = @(); date_added = $now; date_modified = $now; guid = [guid]::NewGuid().ToString(); id = '2'; name = 'Other bookmarks'; type = 'folder' }
				synced       = [PSCustomObject]@{ children = @(); date_added = $now; date_modified = $now; guid = [guid]::NewGuid().ToString(); id = '3'; name = 'Mobile bookmarks'; type = 'folder' }
			}
			version = 1
		}
		[IO.File]::WriteAllText($bmFile, ($bm | ConvertTo-Json -Depth 10 -Compress), $Script:Utf8NoBom)
		Write-LogLine 'Закладка «на главную» добавлена (чистая установка)' 'INFO'
	} catch { Write-Warn "Bookmarks: $($_.Exception.Message)" }
}


function Get-IniParams {
	if ($VersionDll -eq 1) {
		return [PSCustomObject]@{ Name = 'config.ini'; Section = '[dir_setting]'; DataKey = 'data'; CacheKey = 'cache'; Unicode = $false }
	}
	return [PSCustomObject]@{ Name = 'chrome++.ini'; Section = '[general]'; DataKey = 'data_dir'; CacheKey = 'cache_dir'; Unicode = $true }
}

function Set-Ini {
	$cfg = Get-IniParams
	$ini = Join-Path $AppDir $cfg.Name
	$enc = if ($cfg.Unicode) { [Text.Encoding]::Unicode } else { $Script:Utf8NoBom }
	try {
		if ([IO.File]::Exists($ini)) {
			$raw = [IO.File]::ReadAllText($ini, $enc)
			$okKeep = ($VersionDll -ne 0) -or $raw.Contains('keep_last_tab=1')
			if ($raw.Contains("$($cfg.DataKey)=$ConfigData") -and $raw.Contains("$($cfg.CacheKey)=$ConfigCache") -and $okKeep) { return }
		}
		$lines = if ([IO.File]::Exists($ini)) { @([IO.File]::ReadAllLines($ini)) } else { @($cfg.Section) }
		if ($lines -notcontains $cfg.Section) { $lines += $cfg.Section }
		$want = [ordered]@{ $cfg.DataKey = $ConfigData; $cfg.CacheKey = $ConfigCache }
		$changed = $false
		foreach ($key in @($want.Keys)) {
			$entry = "$key=$($want[$key])"; $found = $false
			for ($i = 0; $i -lt $lines.Count; $i++) {
				if ($lines[$i] -match "^\s*$([regex]::Escape($key))\s*=") {
					$found = $true
					if ($lines[$i] -ne $entry) { $lines[$i] = $entry; $changed = $true }
					break
				}
			}
			if (-not $found) {
				$nl = New-Object 'System.Collections.Generic.List[string]'
				foreach ($l in $lines) { $nl.Add($l); if ($l -eq $cfg.Section) { $nl.Add($entry) } }
				$lines = $nl.ToArray(); $changed = $true
			}
		}
		if ($VersionDll -eq 0) {
			if ($lines -notcontains '[tabs]') { $lines += '[tabs]'; $changed = $true }
			$hasKeep = $false
			for ($i = 0; $i -lt $lines.Count; $i++) {
				if ($lines[$i] -match '^\s*keep_last_tab\s*=') {
					$hasKeep = $true
					if ($lines[$i] -ne 'keep_last_tab=1') { $lines[$i] = 'keep_last_tab=1'; $changed = $true }
					break
				}
			}
			if (-not $hasKeep) {
				$nl = New-Object 'System.Collections.Generic.List[string]'
				foreach ($l in $lines) { $nl.Add($l); if ($l -eq '[tabs]') { $nl.Add('keep_last_tab=1') } }
				$lines = $nl.ToArray(); $changed = $true
			}
		}
		if ($changed -or -not [IO.File]::Exists($ini)) { [IO.File]::WriteAllLines($ini, $lines, $enc); Write-Info "Настроен $($cfg.Name)" }
	} catch { Write-Warn "$($cfg.Name): $($_.Exception.Message)" }
}

function Disable-Telemetry {
	$__bench = [Diagnostics.Stopwatch]::StartNew()
	Set-Ini
	$debugLog = Join-Path $AppDir 'debug.log'
	if (-not [IO.Directory]::Exists($debugLog)) {
		Remove-Item -LiteralPath $debugLog -Recurse -Force -EA 0
		New-Item -Path $debugLog -ItemType Directory -Force -EA 0 | Out-Null
		try { Set-ItemProperty -LiteralPath $debugLog -Name Attributes -Value 'ReadOnly,Hidden' } catch { Write-LogLine "Телеметрия: атрибуты debug.log не заданы: $($_.Exception.Message)" 'WARN' }
	}
	$tempFile = Join-Path $AppDir 'Temp'
	if (-not [IO.File]::Exists($tempFile)) {
		Remove-Item -LiteralPath $tempFile -Recurse -Force -EA 0
		New-Item -Path $tempFile -ItemType File -Force -EA 0 | Out-Null
		try { Set-ItemProperty -LiteralPath $tempFile -Name Attributes -Value 'ReadOnly' } catch { Write-LogLine "Телеметрия: атрибуты Temp не заданы: $($_.Exception.Message)" 'WARN' }
	}
	Write-Bench 'Disable-Telemetry' $__bench
}

# ================== ПОЛИТИКИ БРАУЗЕРА ==================
function Get-PolicyHash {
	param([string]$HiveName)
	$sb = [System.Text.StringBuilder]::new()
	[void]$sb.Append("v3|$HiveName|$ApplyPolicies|")
	foreach ($k in $Policies.Keys) {
		$d = $Policies[$k]
		$v = if ($d.Value -is [array]) { $d.Value -join ',' } else { [string]$d.Value }
		[void]$sb.Append("$k=$($d.On):$($d.Type):$v;")
	}
	$sha = [System.Security.Cryptography.SHA256]::Create()
	try {
		$bytes = [System.Text.Encoding]::UTF8.GetBytes($sb.ToString())
		return ([BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-','')
	} finally { $sha.Dispose() }
}

function Set-DefaultBrowserRegistration {
	$__bench = [Diagnostics.Stopwatch]::StartNew()
	if (-not $Script:BrowserExe -or -not [IO.File]::Exists($Script:BrowserExe)) { return }
	$sig = "$RegisterDefaultBrowser|$($Script:BrowserExe)|$PathProfile"
	if ((Get-State).browser.regdef -eq $sig) {
		Write-Bench 'Set-DefaultBrowserRegistration' $__bench
		return
	}
	$hkcu = [Microsoft.Win32.Registry]::CurrentUser
	$appKey = 'GoogleChromePortable'
	$progId = 'ChromePortableHTML'
	$smiPath = "Software\Clients\StartMenuInternet\$appKey"
	$clsPath = "Software\Classes\$progId"
	try {
		if ($RegisterDefaultBrowser -eq 1) {
			$exe = $Script:BrowserExe
			$icon = "`"$exe`",0"
			$openCmd = "`"$exe`" --user-data-dir=`"$PathProfile`" --no-default-browser-check"
			$urlCmd  = "`"$exe`" --user-data-dir=`"$PathProfile`" --no-default-browser-check -- `"%1`""
			$setVal = {
				param([string]$Sub,[string]$Name,[object]$Val)
				$k = $hkcu.CreateSubKey($Sub)
				try { $k.SetValue($Name, $Val) } finally { $k.Dispose() }
			}
			& $setVal $smiPath '' 'Google Chrome Portable'
			& $setVal "$smiPath\DefaultIcon" '' $icon
			& $setVal "$smiPath\shell\open\command" '' $openCmd
			& $setVal "$smiPath\Capabilities" 'ApplicationName' 'Google Chrome Portable'
			& $setVal "$smiPath\Capabilities" 'ApplicationIcon' $icon
			& $setVal "$smiPath\Capabilities" 'ApplicationDescription' 'Google Chrome Portable'
			& $setVal "$smiPath\Capabilities" 'Hidden' 0
			& $setVal "$smiPath\Capabilities\StartMenu" 'StartMenuInternet' $appKey
			& $setVal "$smiPath\Capabilities\URLAssociations" 'http' $progId
			& $setVal "$smiPath\Capabilities\URLAssociations" 'https' $progId
			foreach ($ext in @('.htm','.html','.shtml','.xht','.xhtml','.svg','.webp','.pdf')) {
				& $setVal "$smiPath\Capabilities\FileAssociations" $ext $progId
			}
			& $setVal 'Software\RegisteredApplications' $appKey "$smiPath\Capabilities"
			& $setVal $clsPath '' 'Chrome Portable Document'
			& $setVal "$clsPath\DefaultIcon" '' $icon
			& $setVal "$clsPath\shell\open\command" '' $urlCmd
			Write-LogLine 'Портативный Chrome зарегистрирован в Приложениях по умолчанию Windows (HKCU)' 'INFO'
		} else {
			try { $hkcu.DeleteSubKeyTree($smiPath, $false) } catch {}
			try { $hkcu.DeleteSubKeyTree($clsPath, $false) } catch {}
			$ra = $hkcu.OpenSubKey('Software\RegisteredApplications', $true)
			if ($ra) { try { $ra.DeleteValue($appKey, $false) } finally { $ra.Dispose() } }
			Write-LogLine 'Регистрация портативного Chrome в Приложениях по умолчанию удалена (HKCU)' 'INFO'
		}
		Set-StateValue -Section 'browser' -Key 'regdef' -Value $sig
	} catch { Write-Warn "Регистрация браузера: $($_.Exception.Message)" }
	Write-Bench 'Set-DefaultBrowserRegistration' $__bench
}

function Set-Policies {
	$__bench = [Diagnostics.Stopwatch]::StartNew()
	$isAdm = Test-IsElevated
	$hive = if ($isAdm) { [Microsoft.Win32.Registry]::LocalMachine } else { [Microsoft.Win32.Registry]::CurrentUser }
	$hiveName = if ($isAdm) { 'HKLM' } else { 'HKCU' }
	$subPath = 'SOFTWARE\Policies\Google\Chrome'
	$legacy = @('StatisticsReportingEnabled','WebRtcIPHandlingPolicy','PromotionalTabsEnabled')
	$enable = ($ApplyPolicies -eq 1)
	try {
		$hasEnabled = ($enable -and (@($Policies.Values | Where-Object { $_.On -eq 1 }).Count -gt 0))
		$pHash = Get-PolicyHash -HiveName $hiveName
		if ((Get-State).browser.lastpolicy -eq $pHash) {
			$chk = $hive.OpenSubKey($subPath, $false)
			if ($chk -or -not $hasEnabled) {
				if ($chk) { $chk.Dispose() }
				Write-LogLine ("Политики ({0}): актуальны (кэш)" -f $hiveName) 'INFO'
				Write-Bench 'Set-Policies' $__bench
				return
			}
		}
		$key = $hive.OpenSubKey($subPath, $true)
		if (-not $key) {
			if ($hasEnabled) { $key = $hive.CreateSubKey($subPath) }
			else { Set-StateValue -Section 'browser' -Key 'lastpolicy' -Value $pHash; if (-not $enable) { Write-Info 'Политики отключены в настройках ($ApplyPolicies=0) — нечего откатывать' }; Write-Bench 'Set-Policies' $__bench; return }
		}
		try {
			$curNames = New-CISet $key.GetValueNames()
			$curSubs  = New-CISet $key.GetSubKeyNames()
			$applied = 0; $rolledBack = 0; $writes = 0; $deletes = 0
			foreach ($name in $legacy) {
				if ($curNames.Contains($name)) { $key.DeleteValue($name, $false); $deletes++ }
				if ($curSubs.Contains($name))  { $key.DeleteSubKeyTree($name, $false); $deletes++ }
			}
			foreach ($name in $Policies.Keys) {
				$d = $Policies[$name]
				$apply = ($enable -and $d.On -eq 1)
				if ($apply -and $d.Type -eq 'List') {
					$want = @($d.Value)
					$ok = $curSubs.Contains($name)
					if ($ok) {
						$sub = $key.OpenSubKey($name, $false)
						try {
							$vals = @($sub.GetValueNames())
							if ($vals.Count -ne $want.Count) { $ok = $false }
							else { for ($i = 0; $i -lt $want.Count; $i++) { $vn = [string]($i + 1); $cv = $sub.GetValue($vn, $null); if ($null -eq $cv -or [string]$cv -ne [string]$want[$i]) { $ok = $false; break } } }
						} catch { $ok = $false } finally { if ($sub) { $sub.Dispose() } }
					}
					if ($curNames.Contains($name)) { $key.DeleteValue($name, $false); $deletes++ }
					if (-not $ok) {
						if ($curSubs.Contains($name)) { $key.DeleteSubKeyTree($name, $false) }
						$sub = $key.CreateSubKey($name)
						try { $idx = 1; foreach ($item in $want) { $sub.SetValue([string]$idx, [string]$item, [Microsoft.Win32.RegistryValueKind]::String); $idx++ } } finally { if ($sub) { $sub.Dispose() } }
						$writes++
					}
					$applied++
				} elseif ($apply) {
					$kind = if ($d.Type -eq 'DWord') { [Microsoft.Win32.RegistryValueKind]::DWord } else { [Microsoft.Win32.RegistryValueKind]::String }
					if ($curSubs.Contains($name)) { $key.DeleteSubKeyTree($name, $false); $deletes++ }
					$same = $false
					if ($curNames.Contains($name)) {
						try {
							$cur = $key.GetValue($name, $null)
							if ($null -ne $cur -and $key.GetValueKind($name) -eq $kind) {
								if ($kind -eq [Microsoft.Win32.RegistryValueKind]::DWord) { $same = ([int]$cur -eq [int]$d.Value) } else { $same = ([string]$cur -eq [string]$d.Value) }
							}
						} catch { $same = $false }
					}
					if (-not $same) {
						$val = if ($kind -eq [Microsoft.Win32.RegistryValueKind]::DWord) { [int]$d.Value } else { [string]$d.Value }
						$key.SetValue($name, $val, $kind); $writes++
					}
					$applied++
				} else {
					if ($curNames.Contains($name)) { $key.DeleteValue($name, $false); $deletes++ }
					if ($curSubs.Contains($name))  { $key.DeleteSubKeyTree($name, $false); $deletes++ }
					$rolledBack++
				}
			}
			Set-StateValue -Section 'browser' -Key 'lastpolicy' -Value $pHash
			if ($enable) { Write-Ok ("Политики ({0}): {1} активно, {2} снято; записей {3}, удалений {4}" -f $hiveName, $applied, $rolledBack, $writes, $deletes) }
			else { Write-Ok ("Политики ({0}) отключены в настройках (`$ApplyPolicies=0): снято {1}, удалений {2} — стандартные значения" -f $hiveName, $rolledBack, $deletes) }
		} finally { if ($key) { $key.Dispose() } }
		# Снимаем прежние ограничения Google Update, чтобы обновления серверов работали
		$updPath = 'SOFTWARE\Policies\Google\Update'
		$uk = $hive.OpenSubKey($updPath, $true)
		if ($uk) { try { foreach ($vn in @('AutoUpdateCheckPeriodMinutes','UpdateDefault','Update{8A69D345-D564-463C-AFF1-A69D9E530F96}')) { $uk.DeleteValue($vn, $false) } } finally { $uk.Dispose() } }
	} catch { Write-Warn "Политики: $($_.Exception.Message)" }
	Write-Bench 'Set-Policies' $__bench
}

# ================== ОЧИСТКА ПРОФИЛЯ ==================
function Remove-ByPattern {
	param([string]$BaseDir,[string[]]$Patterns,[bool]$FilesOnly=$false,[switch]$DryRun)
	$__bench = [Diagnostics.Stopwatch]::StartNew()
	if (-not [IO.Directory]::Exists($BaseDir)) { Write-Bench 'Remove-ByPattern' $__bench; return }
	$parentExists = @{}
	foreach ($pat in $Patterns) {
		$full = Join-Path $BaseDir $pat
		$parent = Split-Path $full -Parent
		$leaf = Split-Path $full -Leaf
		$pe = $parentExists[$parent]
		if ($null -eq $pe) { $pe = [IO.Directory]::Exists($parent); $parentExists[$parent] = $pe }
		if (-not $pe) { continue }
		if (Test-IsWildcard $leaf) {
			$paths = try { @([IO.Directory]::EnumerateFileSystemEntries($parent, $leaf)) } catch { @() }
			foreach ($itPath in $paths) {
				$isDir = [IO.Directory]::Exists($itPath)
				if ($FilesOnly -and $isDir) { continue }
				if (Test-IsProtected $itPath) { continue }
				if (Remove-Force -LiteralPath $itPath -IsDir $isDir -DryRun:$DryRun) { $Script:Removed++ }
			}
		} else {
			$p = Join-Path $parent $leaf
			$isDir = [IO.Directory]::Exists($p)
			if (-not $isDir -and -not [IO.File]::Exists($p)) { continue }
			if ($FilesOnly -and $isDir) { continue }
			if (Test-IsProtected $p) { continue }
			if (Remove-Force -LiteralPath $p -IsDir $isDir -DryRun:$DryRun) { $Script:Removed++ }
		}
	}
	Write-Bench 'Remove-ByPattern' $__bench
}

function Remove-TrashPath {
	param([string]$Path,[int]$MinAgeMinutes=60,[switch]$DryRun)
	if (Test-IsProtected $Path) { return }
	$full = try { [IO.Path]::GetFullPath($Path) } catch { $Path }
	if ($Script:LockedPaths.Contains($full)) { return }
	if ($MinAgeMinutes -gt 0) {
		try {
			$age = ([DateTime]::UtcNow - [IO.Directory]::GetLastWriteTimeUtc($full)).TotalMinutes
			if ($age -lt $MinAgeMinutes) { return }
		} catch {}
	}
	if ([IO.Directory]::Exists($full)) {
		$sep = [IO.Path]::DirectorySeparatorChar
		$hasLockedDesc = $false
		foreach ($lk in $Script:LockedPaths) { if ($lk.StartsWith($full + $sep, [StringComparison]::OrdinalIgnoreCase)) { $hasLockedDesc = $true; break } }
		if ($hasLockedDesc) {
			foreach ($child in @([IO.Directory]::EnumerateFileSystemEntries($full))) { Remove-TrashPath -Path $child -MinAgeMinutes 0 -DryRun:$DryRun }
			return
		}
	}
	if (Remove-Force $full -DryRun:$DryRun) { $Script:Removed++ }
}

function Clear-Profile {
	param([bool]$IncludeCache = $true,[switch]$DryRun)
	$__bench = [Diagnostics.Stopwatch]::StartNew()
	if (-not [IO.Directory]::Exists($PathProfile)) { Write-Skip 'Профиль ещё не создан — очистка пропущена'; Write-Bench 'Clear-Profile' $__bench; return }
	if (@(Get-BrowserProcesses -ProcessName 'chrome' -BrowserExe $Script:BrowserExe).Count -gt 0) { Write-Warn 'Очистка пропущена: браузер ещё запущен'; Write-Bench 'Clear-Profile' $__bench; return }
	if (-not $DryRun) { Backup-ProfileSnapshot }
	Initialize-ProtectionSets
	Write-Stage $(if ($DryRun) { 'Очистка (DryRun)' } else { 'Очистка' })
	$swStage = [Diagnostics.Stopwatch]::StartNew()
	$Script:Removed = 0
	$Script:FreedBytes = 0L
	Remove-ByPattern -BaseDir $PathProfile -Patterns $RootDelDirs  -FilesOnly:$false -DryRun:$DryRun
	Remove-ByPattern -BaseDir $PathProfile -Patterns $RootDelFiles -FilesOnly:$true  -DryRun:$DryRun
	foreach ($pd in $Script:ProfileDirs) { if ([IO.Directory]::Exists($pd)) { Remove-ByPattern -BaseDir $pd -Patterns $ProfDelDirs -FilesOnly:$false -DryRun:$DryRun; Remove-ByPattern -BaseDir $pd -Patterns $ProfDelFiles -FilesOnly:$true -DryRun:$DryRun } }
	if ($IncludeCache) {
		Remove-ByPattern -BaseDir $PathProfile -Patterns $RootDelCacheDirs -FilesOnly:$false -DryRun:$DryRun
		foreach ($pd in $Script:ProfileDirs) { if ([IO.Directory]::Exists($pd)) { Remove-ByPattern -BaseDir $pd -Patterns $ProfDelCacheDirs -FilesOnly:$false -DryRun:$DryRun } }
		if ($PathCache -and [IO.Directory]::Exists($PathCache)) { foreach ($e in [IO.Directory]::EnumerateFileSystemEntries($PathCache)) { if (-not (Test-IsProtected $e)) { if (Remove-Force $e -DryRun:$DryRun) { $Script:Removed++ } } } }
	}
	foreach ($t in $Trash) {
		try {
			if ($t -match '[*?]') {
				$tp = Split-Path $t -Parent; $tl = Split-Path $t -Leaf
				if ([IO.Directory]::Exists($tp)) { foreach ($ep in [IO.Directory]::EnumerateFileSystemEntries($tp, $tl)) { Remove-TrashPath -Path $ep -MinAgeMinutes 60 -DryRun:$DryRun } }
			} elseif ([IO.Directory]::Exists($t) -or [IO.File]::Exists($t)) { Remove-TrashPath -Path $t -MinAgeMinutes 60 -DryRun:$DryRun }
		} catch {}
	}
	if (-not $DryRun -and $Script:Removed -gt 0) {
		foreach ($pd in $Script:ProfileDirs) {
			foreach ($sub in @('Network','Service Worker','Service Value Store')) {
				$sp = Join-Path $pd $sub
				if ([IO.Directory]::Exists($sp)) {
					try { if (-not @([IO.Directory]::EnumerateFileSystemEntries($sp)).Count) { [IO.Directory]::Delete($sp, $false) } } catch {}
				}
			}
		}
	}
	$msg = if ($DryRun) { 'DryRun: к удалению {0} объектов ({1})' -f $Script:Removed, (Format-Size $Script:FreedBytes) } else { 'Удаление временных файлов ({0} объектов, {1})' -f $Script:Removed, (Format-Size $Script:FreedBytes) }
	Write-StageDone $msg $swStage.Elapsed.TotalSeconds
	Write-LogLine $msg 'OK'
	if (-not $DryRun) {
		Set-StateValue -Section 'cleanup' -Key 'lastclean' -Value ([DateTime]::Now.ToString('ddMMyyyy'))
		if ($IncludeCache) { Set-StateValue -Section 'cleanup' -Key 'lastcacheclean' -Value ([DateTime]::Now.ToString('ddMMyyyy')) }
	}
	Write-Bench 'Clear-Profile' $__bench
}

# ================== ПОДТВЕРЖДЕНИЕ ОБНОВЛЕНИЯ ==================
function Confirm-Update {
	try {
		$wsh = New-Object -ComObject WScript.Shell
		return ($wsh.Popup("Доступно обновление: $($Script:LatestVersion).`nОбновить?", 30, $BrowserName, 4 + 32 + 4096) -eq 6)
	} catch { return $true }
}

# Резервная прямая ссылка на офлайн-установщик Google Chrome (evergreen — всегда последняя стабильная сборка).
# Используется, если запрос к update2 не вернул ссылку. Это 7z SFX с chrome.7z → Chrome-bin, как и ожидает распаковщик.
function Get-FallbackLink {
	$u = if ($Bitness -eq 'x86') { 'https://dl.google.com/chrome/install/standalonesetup.exe' } else { 'https://dl.google.com/chrome/install/standalonesetup64.exe' }
	Write-LogLine ("Резервная ссылка на офлайн-установщик Google Chrome: {0}" -f $u) 'INFO'
	return $u
}

# ================== ОБНОВЛЕНИЕ БРАУЗЕРА ==================
function Test-Update {
	$__bench = [Diagnostics.Stopwatch]::StartNew()
	$installed = Get-BrowserVersion
	Write-Stage 'Проверка обновлений'
	$sw = [Diagnostics.Stopwatch]::StartNew()
	$Script:InstallerLink = Get-InstallerLink
	if (-not $Script:InstallerLink) { $Script:InstallerLink = Get-FallbackLink }
	if (-not $Script:InstallerLink) {
		Write-StageDone 'Ссылка на дистрибутив не получена' $sw.Elapsed.TotalSeconds
		Write-Bench 'Test-Update' $__bench
		return ($null -eq $installed)
	}
	if (-not $Script:LatestVersion) { $Script:LatestVersion = Get-VersionFromUrl $Script:InstallerLink }
	$latest = $Script:LatestVersion
	Write-StageDone ("Установлено: {0}; доступно: {1}" -f ($(if ($installed) { $installed } else { 'нет' })), ($(if ($latest) { $latest } else { '?' }))) $sw.Elapsed.TotalSeconds
	Write-Bench 'Test-Update' $__bench
	if (-not $installed) { return $true }
	if (-not $latest) { return $false }
	return ($latest -gt $installed)
}

function Get-SevenZip {
	if ($SevenZipPath -and (Test-ValidPE $SevenZipPath 102400)) { return $SevenZipPath }
	if ($Script:SevenZipResolved -and (Test-ValidPE $Script:SevenZipResolved 102400)) { return $Script:SevenZipResolved }
	$cached = Join-Path $AppDir '7zr.exe'
	if (Test-ValidPE $cached 102400) { $Script:SevenZipResolved = $cached; return $cached }
	$work = New-TempFolder '7z'
	$tmp = Join-Path $work '7zr.exe'
	Write-Info 'Загрузка 7zr.exe'
	if (Download-File 'https://7-zip.org/a/7zr.exe' $tmp '7zr.exe' 60) {
		try {
			if (-not [IO.Directory]::Exists($AppDir)) { New-Item -ItemType Directory -Path $AppDir -Force -EA 0 | Out-Null }
			[IO.File]::Copy($tmp, $cached, $true)
			$Script:SevenZipResolved = $cached
			return $cached
		} catch {
			$Script:SevenZipResolved = $tmp
			return $tmp
		}
	}
	return $null
}

function Backup-ProfileSnapshot {
	try {
		if (-not [IO.Directory]::Exists($DefaultDir)) { return }
		$bkRoot = Join-Path $ScriptDir 'Backup'
		$bkLast = Join-Path $bkRoot 'last'
		$bkPrev = Join-Path $bkRoot 'prev'
		$validFiles = @()
		foreach ($fn in @('Bookmarks','Preferences','Secure Preferences')) {
			$src = Join-Path $DefaultDir $fn
			if ([IO.File]::Exists($src)) {
				try {
					$raw = [IO.File]::ReadAllText($src, $Script:Utf8NoBom)
					if ($raw.Length -gt 2 -and $raw.TrimStart().StartsWith('{')) {
						$obj = $raw | ConvertFrom-Json
						if ($fn -eq 'Preferences' -and $obj.profile -and $obj.profile.exit_type -and $obj.profile.exit_type -ne 'Normal') {
							Write-LogLine ("Бэкап пропущен: предыдущий выход Chrome был аварийным (exit_type={0})" -f $obj.profile.exit_type) 'WARN'
							return
						}
						$validFiles += $fn
					}
				} catch { Write-LogLine ("Бэкап: {0} повреждён, пропуск" -f $fn) 'WARN' }
			}
		}
		if ($validFiles.Count -eq 0) { return }
		if ([IO.Directory]::Exists($bkLast)) {
			if ([IO.Directory]::Exists($bkPrev)) { Remove-Item -LiteralPath $bkPrev -Recurse -Force -EA 0 }
			try { Move-Item -LiteralPath $bkLast -Destination $bkPrev -Force -EA 0 } catch {}
		}
		if (-not [IO.Directory]::Exists($bkLast)) { New-Item -ItemType Directory -Path $bkLast -Force -EA 0 | Out-Null }
		foreach ($fn in $validFiles) { [IO.File]::Copy((Join-Path $DefaultDir $fn), (Join-Path $bkLast $fn), $true) }
		Write-LogLine ('Сделана резервная копия профиля (Backup\last: {0})' -f ($validFiles -join ', ')) 'INFO'
	} catch { Write-LogLine "Бэкап профиля: $($_.Exception.Message)" 'WARN' }
}

function Update-IconCache {
	try {
		Start-Process -FilePath 'ie4uinit.exe' -ArgumentList '-show' -WindowStyle Hidden -EA 0 | Out-Null
		Write-LogLine 'Кэш иконок Windows обновлён' 'INFO'
	} catch { Write-LogLine "Кэш иконок: $($_.Exception.Message)" 'WARN' }
}

function Expand-Distributive {
	param([string]$Installer,[string]$WorkDir)
	# Офлайн-установщик Chrome — это 7z SFX. Распаковываем через 7zr.
	$sevenZip = Get-SevenZip
	if (-not $sevenZip) { throw '7zr недоступен — нечем распаковать дистрибутив' }
	$extract = Join-Path $WorkDir 'x'
	New-Item -ItemType Directory -Path $extract -Force -EA 0 | Out-Null
	& $sevenZip x "-o$extract" $Installer -y > $null 2>&1
	if ($LASTEXITCODE -ne 0) { throw "распаковка установщика не удалась (код $LASTEXITCODE)" }
	# Внутри лежит chrome.7z (или chrome.packed.7z) → распаковываем его.
	$inner = @(Get-ChildItem -Path $extract -Recurse -Include 'chrome.7z','chrome.packed.7z' -File -EA 0 | Select-Object -First 1)
	if ($inner.Count -gt 0) {
		$innerOut = Join-Path $WorkDir 'bin'
		New-Item -ItemType Directory -Path $innerOut -Force -EA 0 | Out-Null
		& $sevenZip x "-o$innerOut" $inner[0].FullName -y > $null 2>&1
		if ($LASTEXITCODE -ne 0) { throw "распаковка chrome.7z не удалась (код $LASTEXITCODE)" }
		$extract = $innerOut
	}
	# Ищем папку Chrome-bin с chrome.exe.
	$exe = @(Get-ChildItem -Path $extract -Recurse -Filter 'chrome.exe' -File -EA 0 | Select-Object -First 1)
	if ($exe.Count -eq 0) { throw 'в дистрибутиве не найден chrome.exe' }
	return (Split-Path $exe[0].FullName -Parent)
}

function Update-Browser {
	$__bench = [Diagnostics.Stopwatch]::StartNew()
	if (-not $Script:InstallerLink) { $Script:InstallerLink = Get-InstallerLink; if (-not $Script:InstallerLink) { $Script:InstallerLink = Get-FallbackLink } }
	if (-not $Script:InstallerLink) { Write-Err 'Нет ссылки на дистрибутив'; Write-Bench 'Update-Browser' $__bench; return $false }
	if ($AskUpdate -and -not $SilentMode -and (Get-BrowserVersion) -and -not (Confirm-Update)) { Write-Info 'Обновление отменено пользователем'; Write-Bench 'Update-Browser' $__bench; return $false }
	Stop-BrowserProcesses
	try {
		$drive = [IO.DriveInfo]::new(([IO.Path]::GetPathRoot($AppDir)))
		if ($drive.AvailableFreeSpace -lt 524288000L) { Write-Err 'Недостаточно места на диске для обновления (нужно минимум 500 МБ)'; Write-Bench 'Update-Browser' $__bench; return $false }
	} catch {}
	$work = New-TempFolder 'upd'
	try {
		$ext = 'exe'
		$installer = Join-Path $work "chrome.$ext"
		Write-Stage 'Загрузка'
		if (-not (Download-File $Script:InstallerLink $installer 'Google Chrome' 120 ([long]20MB) -Sha256 $Script:LatestSha256)) { throw 'загрузка не удалась' }
		if (-not (Test-Distributive -Path $installer -Ext 'arc')) { throw 'дистрибутив повреждён' }
		Write-Stage 'Распаковка'
		$swx = [Diagnostics.Stopwatch]::StartNew()
		$appRoot = Expand-Distributive -Installer $installer -WorkDir $work
		Write-StageDone 'Файлы распакованы' $swx.Elapsed.TotalSeconds
		Write-Stage 'Установка'
		$swc = [Diagnostics.Stopwatch]::StartNew()
		if (-not (Test-Path -LiteralPath $AppDir)) { New-Item -ItemType Directory -Path $AppDir -Force -EA 0 | Out-Null }
		# Папка номерной версии внутри Chrome-bin (та, где лежит chrome.dll)
		$verDir  = @(Get-ChildItem -Path $appRoot -Directory -EA 0 | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'chrome.dll') } | Select-Object -First 1)
		$verName = if ($verDir.Count -gt 0) { $verDir[0].Name } else { '' }
		# Чистка дистрибутива от лишних файлов ($SetupExclude) перед установкой
		foreach ($pat in $SetupExclude) {
			$rel = if ($verName) { $pat -replace 'numver', $verName } else { $pat }
			foreach ($it in @(Get-Item -Path (Join-Path $appRoot $rel) -Force -EA 0)) { try { Remove-Item -LiteralPath $it.FullName -Recurse -Force -EA 0 } catch {} }
		}
		if (-not $Script:KeepLocSet) { $Script:KeepLocSet = New-CISet @('ru.pak','en-US.pak') }
		if (-not $Script:AppServiceSet) { $Script:AppServiceSet = New-CISet $Script:AppServiceFiles }
		# Чистка локалей: оставляем только нужные .pak
		if ($verName) {
			$locDir = Join-Path (Join-Path $appRoot $verName) 'Locales'
			if (Test-Path -LiteralPath $locDir) { foreach ($pak in @(Get-ChildItem -Path $locDir -Filter '*.pak' -File -EA 0)) { if (-not $Script:KeepLocSet.Contains($pak.Name)) { try { Remove-Item -LiteralPath $pak.FullName -Force -EA 0 } catch {} } } }
		}
		# Сначала собираем новую версию во временной папке stage, чтобы не удалить рабочий Chrome при сбое
		$stageDir = Join-Path $work 'stage'
		New-Item -ItemType Directory -Path $stageDir -Force -EA 0 | Out-Null
		if ($verName) {
			Copy-Robust -Src $appRoot -Dst $stageDir -Recurse -ExcludeDirs @($verDir[0].FullName)
			Copy-Robust -Src $verDir[0].FullName -Dst $stageDir -Recurse
		} else {
			Copy-Robust -Src $appRoot -Dst $stageDir -Recurse
		}
		if (-not [IO.File]::Exists((Join-Path $stageDir $ExeName))) { throw "в распакованном образе не найден $ExeName" }
		Backup-ProfileSnapshot
		# Переносим старые не-служебные файлы в backup (быстрый откат при сбое копирования)
		$bkApp = Join-Path $work 'old_app'
		New-Item -ItemType Directory -Path $bkApp -Force -EA 0 | Out-Null
		foreach ($it in @(Get-ChildItem -LiteralPath $AppDir -Force -EA 0)) {
			if (-not $Script:AppServiceSet.Contains($it.Name)) {
				try { Move-Item -LiteralPath $it.FullName -Destination (Join-Path $bkApp $it.Name) -Force -EA Stop } catch { Remove-Item -LiteralPath $it.FullName -Recurse -Force -EA 0 }
			}
		}
		try {
			Copy-Robust -Src $stageDir -Dst $AppDir -Recurse
		} catch {
			foreach ($it in @(Get-ChildItem -LiteralPath $bkApp -Force -EA 0)) { try { Move-Item -LiteralPath $it.FullName -Destination (Join-Path $AppDir $it.Name) -Force -EA 0 } catch {} }
			throw
		}
		Write-StageDone 'Файлы установлены' $swc.Elapsed.TotalSeconds
		if (-not [IO.File]::Exists($Script:BrowserExe)) { throw "после установки не найден $($Script:BrowserExe)" }
		$ver = Get-BrowserVersion
		Set-StateValue -Section 'browser' -Key 'lastcheck' -Value (Get-Date -Format 'ddMMyyyy')
		Write-Ok ("Google Chrome установлен: версия {0}" -f ($(if ($ver) { $ver } else { '?' })))
		Write-LogLine ("Обновление завершено: версия {0}" -f $ver) 'OK'
		return $true
	} catch {
		Write-Err "Обновление: $($_.Exception.Message)"
		return $false
	} finally { Remove-Force $work | Out-Null; Write-Bench 'Update-Browser' $__bench }
}

# ================== version.dll (chrome++/chrome_plus) ==================
function Install-VersionDllFile {
	param([string]$Src,[string]$Dll,[bool]$Exists)
	if (-not $Src) { return }
	if ($Exists) {
		$cur = $null; $new = $null
		try { $cur = [Diagnostics.FileVersionInfo]::GetVersionInfo($Dll).FileVersionRaw } catch {}
		try { $new = [Diagnostics.FileVersionInfo]::GetVersionInfo($Src).FileVersionRaw } catch {}
		if ($cur -and $new -and -not ($new -gt $cur)) { Write-Info ("version.dll: уже последняя версия ({0})" -f $cur); return }
		if ($cur -and $new) { Write-Info ("version.dll: обновление {0} -> {1}" -f $cur, $new) }
	}
	try { [IO.File]::Copy($Src, $Dll, $true); Write-Ok 'version.dll установлен' } catch { Write-Warn "version.dll: $($_.Exception.Message)" }
}

function Get-PlusDllPath {
	if ($VersionDll -eq 0) {
		foreach ($n in @('lz32.dll','version.dll','winmm.dll')) {
			$p = Join-Path $AppDir $n
			if (Test-ValidPE $p 10240) { return $p }
		}
		return (Join-Path $AppDir 'lz32.dll')
	}
	return (Join-Path $AppDir 'version.dll')
}

function Update-VersionDll {
	param([switch]$Scheduled)
	# VersionDll = 0 (chrome_plus: lz32.dll) или 1 (vivaldi_plus: version.dll)
	$dll = Get-PlusDllPath
	$exists = Test-ValidPE $dll 10240
	if ($exists -and -not $Scheduled) { return }
	$work = New-TempFolder 'vdll'
	try {
		if ($VersionDll -eq 1) {
			$bitNum = if ($Bitness -eq 'x86') { '32' } else { '64' }; $bitX = if ($Bitness -eq 'x86') { 'x86' } else { 'x64' }; $vAssets = @("windows_$bitX.zip", "windows_$bitNum.zip")
			$got = $false
			$zip = Join-Path $work 'vplus.zip'
			Write-Info 'version.dll: загрузка (vivaldi_plus)'
			foreach ($va in $vAssets) { if (Download-File "https://github.com/ca-x/vivaldi_plus/releases/latest/download/$va" $zip 'version.dll' 60 -Retries 1 -Quiet) { $got = $true; break } }; if (-not $got) { Write-Warn 'version.dll: подходящий ассет не найден на vivaldi_plus (пропуск)' }; if ($got) {
				$ex = Join-Path $work 'x'; New-Item -ItemType Directory -Path $ex -Force -EA 0 | Out-Null
				try { Add-Type -AssemblyName System.IO.Compression.FileSystem; [IO.Compression.ZipFile]::ExtractToDirectory($zip, $ex) } catch {}
				$src = @(Get-ChildItem -Path $ex -Recurse -Filter 'version.dll' -File -EA 0 | Select-Object -First 1)
				if ($src.Count -gt 0) { Install-VersionDllFile -Src $src[0].FullName -Dll $dll -Exists $exists }
			}
		} else {
			$url = 'https://github.com/Bush2021/chrome_plus/releases/latest/download/setdll.7z'
			$arc = Join-Path $work 'setdll.7z'
			Write-Info 'version.dll: загрузка (chrome_plus)'
			if (Download-File $url $arc 'version.dll' 60) {
				$sevenZip = Get-SevenZip
				if ($sevenZip) {
					$ex = Join-Path $work 'x'; New-Item -ItemType Directory -Path $ex -Force -EA 0 | Out-Null
					& $sevenZip x "-o$ex" $arc -y > $null 2>&1
					$archSub = if ($Bitness -eq 'x86') { 'x86' } else { 'x64' }
					$lz = $null
					foreach ($dn in @('lz32.dll','version.dll','winmm.dll')) {
						$cand = Join-Path (Join-Path $ex $archSub) $dn
						if ([IO.File]::Exists($cand)) { $lz = $cand; break }
					}
					if (-not $lz) {
						$f = @(Get-ChildItem -Path $ex -Recurse -Include 'lz32.dll','version.dll','winmm.dll' -File -EA 0 | Select-Object -First 1)
						if ($f.Count -gt 0) { $lz = $f[0].FullName }
					}
					if ($lz -and [IO.File]::Exists($lz)) {
						$dllName = Split-Path $lz -Leaf
						$targetDll = Join-Path $AppDir $dllName
						Install-VersionDllFile -Src $lz -Dll $targetDll -Exists (Test-ValidPE $targetDll 10240)
						$setdll = Join-Path $ex 'setdll.exe'
						if ([IO.File]::Exists($setdll) -and [IO.File]::Exists($Script:BrowserExe)) {
							try { & $setdll "/d:$dllName" "$($Script:BrowserExe)" > $null 2>&1; Remove-Item -LiteralPath "$($Script:BrowserExe).bak" -Force -EA 0 } catch {}
						}
					}
				}
			}
		}
	} catch { Write-Warn "version.dll: $($_.Exception.Message)" } finally { Remove-Force $work | Out-Null }
}

# ================== ЯРЛЫК ==================
function Set-ExeLauncher {
	$exe = Join-Path $AppDir 'ChromeLauncher.exe'
	if (Test-ValidPE $exe 2048) { return $exe }
	try {
		$code = @'
using System;
using System.Diagnostics;
using System.IO;
using System.Text;
static class Program {
    [STAThread]
    static void Main(string[] args) {
        string appDir = AppDomain.CurrentDomain.BaseDirectory;
        string rootDir = Directory.GetParent(appDir.TrimEnd('\\', '/')).FullName;
        string ps1 = Path.Combine(rootDir, "chrome.ps1");
        var sb = new StringBuilder();
        sb.Append("-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"").Append(ps1).Append("\"");
        foreach (string a in args) {
            sb.Append(" \"").Append(a.Replace("\"", "\\\"")).Append("\"");
        }
        var psi = new ProcessStartInfo("powershell.exe", sb.ToString());
        psi.UseShellExecute = false;
        psi.CreateNoWindow = true;
        psi.WindowStyle = ProcessWindowStyle.Hidden;
        psi.WorkingDirectory = rootDir;
        Process.Start(psi);
    }
}
'@
		Add-Type -TypeDefinition $code -OutputAssembly $exe -OutputType WindowsApplication -ErrorAction Stop
		if (Test-ValidPE $exe 2048) { return $exe }
	} catch { Write-LogLine ("ChromeLauncher.exe: {0}" -f $_.Exception.Message) 'WARN' }
	return $null
}

function Set-VbsLauncher {
	$vbs = Join-Path $AppDir 'launcher.vbs'
	$need = -not [IO.File]::Exists($vbs)
	if (-not $need) { try { if (([IO.File]::ReadAllText($vbs)) -notmatch '-WindowStyle Hidden') { $need = $true } } catch { $need = $true } }
	if (-not $need) { return $vbs }
	try {
		$body = @'
Set fso = CreateObject("Scripting.FileSystemObject")
Set ws = CreateObject("WScript.Shell")
psPath = fso.GetParentFolderName(fso.GetParentFolderName(WScript.ScriptFullName)) & "\chrome.ps1"
args = ""
For i = 0 To WScript.Arguments.Count - 1
    args = args & " " & WScript.Arguments(i)
Next
ws.Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & psPath & """" & args, 0, False
'@
		[IO.File]::WriteAllText($vbs, $body, [Text.Encoding]::Default)
		return $vbs
	} catch { return $null }
}

function New-LauncherShortcut {
	param([string]$LnkPath,[string]$ExtraArgs,[string]$Desc,[switch]$SilentVbs)
	if ([IO.File]::Exists($LnkPath)) { return }
	$wsh = New-Object -ComObject WScript.Shell
	$sc = $wsh.CreateShortcut($LnkPath)
	$exe = if ($SilentVbs) { Set-ExeLauncher } else { $null }
	if ($exe) {
		$sc.TargetPath = $exe
		$sc.Arguments = $ExtraArgs
	} else {
		$vbs = if ($SilentVbs) { Set-VbsLauncher } else { $null }
		if ($vbs) {
			$sc.TargetPath = 'wscript.exe'
			$sc.Arguments = if ($ExtraArgs) { "`"$vbs`" $ExtraArgs" } else { "`"$vbs`"" }
		} else {
			$argStr = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$ScriptFile`""
			if ($ExtraArgs) { $argStr += " $ExtraArgs" }
			$sc.TargetPath = 'powershell.exe'; $sc.Arguments = $argStr; $sc.WindowStyle = 7
		}
	}
	$sc.WorkingDirectory = $ScriptDir
	$sc.IconLocation = "$($Script:BrowserExe),0"
	$sc.Description = $Desc
	$sc.Save()
}

function Set-Shortcut {
	try {
		$lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) "$ShortcutName.lnk"
		$subDir = Join-Path $ScriptDir 'Ярлыки'
		$updLnk = Join-Path $subDir 'Обновить Chrome.lnk'
		if ((Get-State).browser.shortcutok -eq '1' -and [IO.File]::Exists($lnk) -and [IO.File]::Exists($updLnk) -and [IO.File]::Exists((Join-Path $AppDir 'ChromeLauncher.exe'))) {
			return
		}
		$needDesk = -not [IO.File]::Exists($lnk)
		if (-not $needDesk) {
			try {
				$wsh = New-Object -ComObject WScript.Shell
				$cur = $wsh.CreateShortcut($lnk)
				if ($cur.TargetPath -notlike '*ChromeLauncher.exe') { Remove-Item -LiteralPath $lnk -Force -EA 0; $needDesk = $true }
			} catch {}
		}
		if ($needDesk) {
			New-LauncherShortcut -LnkPath $lnk -ExtraArgs '' -Desc $ShortcutName -SilentVbs
			Write-Ok 'Ярлык на рабочем столе создан (без окна консоли)'
		}
		if (-not [IO.Directory]::Exists($subDir)) { New-Item -ItemType Directory -Path $subDir -Force -EA 0 | Out-Null }
		New-LauncherShortcut -LnkPath $updLnk                                         -ExtraArgs '-Update'      -Desc 'Обновить Google Chrome'
		New-LauncherShortcut -LnkPath (Join-Path $subDir 'Очистить профиль Chrome.lnk') -ExtraArgs '-Clean'       -Desc 'Очистить профиль и кэш Chrome'
		New-LauncherShortcut -LnkPath (Join-Path $subDir 'Экспорт профиля Chrome.lnk')  -ExtraArgs '-Export'      -Desc 'Архивировать весь профиль в Backup\'
		New-LauncherShortcut -LnkPath (Join-Path $subDir 'Гостевой Chrome.lnk')         -ExtraArgs '-TempProfile' -Desc 'Запуск Chrome без следов' -SilentVbs
		Set-StateValue -Section 'browser' -Key 'shortcutok' -Value '1'
	} catch { Write-LogLine "Ярлык: $($_.Exception.Message)" 'WARN' }
}

function Export-ProfileArchive {
	if (-not [IO.Directory]::Exists($PathProfile)) { Write-Err 'Папка User Data не найдена'; return }
	$sevenZip = Get-SevenZip
	if (-not $sevenZip) { Write-Err '7zr.exe недоступен — экспорт невозможен'; return }
	if (@(Get-BrowserProcesses -ProcessName 'chrome' -BrowserExe $Script:BrowserExe).Count -gt 0) { Stop-BrowserProcesses }
	$bkRoot = Join-Path $ScriptDir 'Backup'
	if (-not [IO.Directory]::Exists($bkRoot)) { New-Item -ItemType Directory -Path $bkRoot -Force -EA 0 | Out-Null }
	$arc = Join-Path $bkRoot ("UserData_{0}.7z" -f (Get-Date -Format 'yyyyMMdd_HHmmss'))
	Write-Stage 'Экспорт профиля'
	$sw = [Diagnostics.Stopwatch]::StartNew()
	$exArgs = @('a','-t7z','-mx=5','-xr!Cache','-xr!Code Cache','-xr!GPUCache','-xr!ShaderCache','-xr!GrShaderCache','-xr!DawnCache','-xr!DawnGraphiteCache','-xr!DawnWebGPUCache','-xr!GraphiteDawnCache','-xr!CacheStorage',$arc,$PathProfile)
	& $sevenZip @exArgs > $null 2>&1
	if ($LASTEXITCODE -eq 0 -and [IO.File]::Exists($arc)) {
		$sz = Format-Size ([IO.FileInfo]::new($arc).Length)
		Write-StageDone ("Архив создан: {0} ({1})" -f (Split-Path $arc -Leaf), $sz) $sw.Elapsed.TotalSeconds
	} else {
		Write-Err "Экспорт не удался (код $LASTEXITCODE)"
	}
}

function Restore-ProfileSnapshot {
	$bkRoot = Join-Path $ScriptDir 'Backup'
	$srcDir = Join-Path $bkRoot 'last'
	if (-not [IO.Directory]::Exists($srcDir)) { $srcDir = Join-Path $bkRoot 'prev' }
	if (-not [IO.Directory]::Exists($srcDir)) { Write-Err 'Резервная копия профиля не найдена (Backup\last)'; return }
	if (@(Get-BrowserProcesses -ProcessName 'chrome' -BrowserExe $Script:BrowserExe).Count -gt 0) { Stop-BrowserProcesses }
	if (-not [IO.Directory]::Exists($DefaultDir)) { New-Item -ItemType Directory -Path $DefaultDir -Force -EA 0 | Out-Null }
	$restored = 0
	foreach ($fn in @('Bookmarks','Preferences','Secure Preferences')) {
		$src = Join-Path $srcDir $fn
		if ([IO.File]::Exists($src)) {
			try {
				$raw = [IO.File]::ReadAllText($src, $Script:Utf8NoBom)
				if ($raw.Length -gt 2 -and $raw.TrimStart().StartsWith('{')) {
					$null = $raw | ConvertFrom-Json
					[IO.File]::Copy($src, (Join-Path $DefaultDir $fn), $true)
					$restored++
				}
			} catch { Write-Warn ("Восстановление {0}: файл повреждён ({1})" -f $fn, $_.Exception.Message) }
		}
	}
	if ($restored -gt 0) { Write-Ok ("Профиль восстановлен из бэкапа ({0} файлов)" -f $restored) }
	else { Write-Warn 'Не удалось восстановить ни одного файла из бэкапа' }
}

# ================== ЗАПУСК БРАУЗЕРА ==================
function Wait-BrowserExit {
	param([Diagnostics.Process]$Proc)
	Write-Info 'Ожидание завершения браузера...'
	while ($true) {
		if ($Proc -and -not $Proc.HasExited) { [void]$Proc.WaitForExit(3000) }
		$alive = @(Get-BrowserProcesses -ProcessName 'chrome' -BrowserExe ($Script:BrowserExe))
		if ($alive.Count -eq 0) { break }
		if ($UseProxy -ne 0) { Restart-Proxy }
		if (-not $Proc -or $Proc.HasExited) { Start-Sleep -Milliseconds 300 }
	}
	Write-LogLine 'Браузер закрыт' 'INFO'
}

function Start-Browser {
	param([string[]]$PassArgs,[switch]$NoWait,[switch]$ReturnProc)
	if (-not [IO.File]::Exists($Script:BrowserExe)) { Write-Err "Не найден исполняемый файл: $($Script:BrowserExe)"; return $null }
	$ready = $false
	if ($UseProxy -ne 0) {
		$ready = $Script:ProxyReady
		if (-not $ready -and $NoWait) {
			$ep = Get-ProxyEndpoint -ProxyArgs $ProxyArg
			if ($ep -and (Wait-Port -TargetHost $ep.Host -Port $ep.Port -TimeoutSec 1)) { $ready = $true }
		}
	}
	$cmdArgs = Get-BrowserArgs -ProxyReady $ready
	if ($PassArgs) { $cmdArgs += $PassArgs }
	try {
		Write-LogLine ("Запуск: {0} {1}" -f $Script:BrowserExe, ($cmdArgs -join ' ')) 'INFO'
		$proc = Start-Process -FilePath $Script:BrowserExe -ArgumentList $cmdArgs -WorkingDirectory $AppDir -PassThru
		Sync-IconCacheOnExeChange
		Hide-Console   # окно консоли скрывается сразу после старта браузера
		if ($ReturnProc) { return $proc }
		if ($RunMode -eq 0 -and -not $NoWait) { Wait-BrowserExit -Proc $proc }
	} catch { Write-Err "Запуск браузера: $($_.Exception.Message)" }
	return $null
}

# ================== ГЛАВНЫЙ БЛОК ==================
function Disable-SystemGoogleUpdate {
	$__bench = [Diagnostics.Stopwatch]::StartNew()
	if ($DisableSystemGoogleUpdate -ne 1) { return }
	if ((Get-State).browser.sysgup -eq '1') { Write-Bench 'Disable-SystemGoogleUpdate' $__bench; return }
	if (-not (Test-IsElevated)) { Write-Bench 'Disable-SystemGoogleUpdate' $__bench; return }
	$changed = 0
	try {
		foreach ($svc in @(Get-Service -Name 'gupdate','gupdatem','GoogleUpdaterService*','GoogleUpdaterInternalService*' -EA 0)) {
			if ($svc.Status -eq 'Running') { try { Stop-Service -Name $svc.Name -Force -EA 0 } catch {} }
			if ($svc.StartType -ne 'Disabled') { try { Set-Service -Name $svc.Name -StartupType Disabled -EA 0; $changed++ } catch {} }
		}
	} catch {}
	try {
		$sch = New-Object -ComObject 'Schedule.Service'
		$sch.Connect()
		$root = $sch.GetFolder('\')
		foreach ($t in @($root.GetTasks(1))) {
			if ($t.Name -like 'GoogleUpdateTask*' -and $t.Enabled) {
				try { $t.Enabled = $false; $changed++ } catch {}
			}
		}
	} catch {}
	Set-StateValue -Section 'browser' -Key 'sysgup' -Value '1'
	if ($changed -gt 0) { Write-LogLine ("Отключены системные службы/задачи Google Update ({0})" -f $changed) 'INFO' }
	Write-Bench 'Disable-SystemGoogleUpdate' $__bench
}

function Invoke-Doctor {
	Write-Stage 'Диагностика сборки (-Doctor)'
	$issues = 0
	# 1. Бинарник и version.dll
	$ver = Get-BrowserVersion
	if ($ver -and (Test-ValidPE $Script:BrowserExe 102400)) { Write-Ok ("chrome.exe:   {0} ({1})" -f $ver, $Bitness) }
	else { Write-Err 'chrome.exe:   отсутствует или повреждён'; $issues++ }
	$dll = Get-PlusDllPath; $dllName = Split-Path $dll -Leaf
	if (Test-ValidPE $dll 10240) { Write-Ok ("{0,-12}  ОК" -f ($dllName + ':')) }
	else { Write-Warn ("{0,-12}  отсутствует или повреждён" -f ($dllName + ':')); $issues++ }

	# 2. JSON-файлы профиля и состояния
	foreach ($jf in @(
		@{ Name='state.json'; Path=$StateFile; Req=$false },
		@{ Name='Local State'; Path=(Join-Path $PathProfile 'Local State'); Req=$false },
		@{ Name='Preferences'; Path=(Join-Path $DefaultDir 'Preferences'); Req=$false },
		@{ Name='Bookmarks'; Path=(Join-Path $DefaultDir 'Bookmarks'); Req=$false }
	)) {
		if (-not [IO.File]::Exists($jf.Path)) {
			Write-Skip ("{0,-12}  ещё не создан" -f ($jf.Name + ':'))
		} else {
			try {
				$raw = [IO.File]::ReadAllText($jf.Path, $Script:Utf8NoBom)
				$null = $raw | ConvertFrom-Json
				Write-Ok ("{0,-12}  валидный JSON" -f ($jf.Name + ':'))
			} catch { Write-Err ("{0,-12}  повреждён JSON" -f ($jf.Name + ':')); $issues++ }
		}
	}

	# 3. Политики в реестре
	$hiveName = if (Test-IsElevated) { 'HKLM' } else { 'HKCU' }
	$polPath = "$($hiveName):\SOFTWARE\Policies\Google\Chrome"
	if ($ApplyPolicies -eq 1) {
		$pol = Get-ItemProperty $polPath -EA 0
		if ($pol) {
			$okTel = ($pol.MetricsReportingEnabled -eq 0)
			$okAi = if ($EnableAI -eq 0) { ($pol.GenAiDefaultSettings -eq 2 -and $pol.BuiltInAIAPIsEnabled -eq 0) } else { ($null -eq $pol.GenAiDefaultSettings -and $null -eq $pol.BuiltInAIAPIsEnabled) }
			if ($okTel -and $okAi) { Write-Ok ("Политики:     активны в {0} (телеметрия выкл, ИИ: {1})" -f $hiveName, ($(if ($EnableAI -eq 0) { 'выкл' } else { 'вкл' }))) }
			else { Write-Warn ("Политики:     устарели в {0} — применятся при следующем запуске" -f $hiveName); $issues++ }
		} else { Write-Warn ("Политики:     не найдены в {0}" -f $hiveName); $issues++ }
	} else { Write-Skip 'Политики:     отключены ($ApplyPolicies=0)' }

	# 4. Регистрация браузера по умолчанию
	if ($RegisterDefaultBrowser -eq 1) {
		$regCmd = (Get-ItemProperty 'HKCU:\Software\Clients\StartMenuInternet\GoogleChromePortable\shell\open\command' -EA 0).'(default)'
		if ($regCmd) { Write-Ok 'По умолчанию: зарегистрирован в HKCU (GoogleChromePortable)' }
		else { Write-Warn 'По умолчанию: ещё не зарегистрирован (пропишется при запуске)'; $issues++ }
	} else { Write-Skip 'По умолчанию: отключено ($RegisterDefaultBrowser=0)' }

	# 5. Локальная ИИ-модель и процессы
	$ogDir = Join-Path $PathProfile 'OptGuideOnDeviceModel'
	if ($EnableAI -eq 0 -and [IO.Directory]::Exists($ogDir)) { Write-Warn 'ИИ-модель:    найдена OptGuideOnDeviceModel (удалится при очистке)'; $issues++ }
	elseif ($EnableAI -eq 1) { Write-Ok 'ИИ-модель:    разрешена ($EnableAI=1)' }
	else { Write-Ok 'ИИ-модель:    чисто (OptGuideOnDeviceModel отсутствует)' }

	$procs = @(Get-BrowserProcesses -ProcessName 'chrome' -BrowserExe $Script:BrowserExe)
	if ($procs.Count -gt 0) { Write-Info ("Процессы:     запущено {0} шт. chrome.exe" -f $procs.Count) }
	else { Write-Ok 'Процессы:     нет висящих chrome.exe' }

	# 6. Место на диске
	try {
		$drv = [IO.Path]::GetPathRoot($ScriptDir)
		$freeMB = [math]::Round(([IO.DriveInfo]::new($drv).AvailableFreeSpace / 1MB), 0)
		if ($freeMB -ge 500) { Write-Ok ("Диск {0,-7}  свободно {1} МБ" -f $drv, $freeMB) }
		else { Write-Warn ("Диск {0,-7}  мало места ({1} МБ)" -f $drv, $freeMB); $issues++ }
	} catch {}

	if ($issues -eq 0) { Write-Ok 'Итог:         сборка полностью здорова' }
	else { Write-Warn ("Итог:         найдено замечаний: {0}" -f $issues) }
}

function Show-BrowserStatus {
	$ver = Get-BrowserVersion
	$dll = Get-PlusDllPath
	$dllName = Split-Path $dll -Leaf
	$dllVer = if (Test-ValidPE $dll 10240) { try { [Diagnostics.FileVersionInfo]::GetVersionInfo($dll).FileVersion } catch { 'ОК' } } else { 'отсутствует/повреждён' }
	$udSize = if ([IO.Directory]::Exists($PathProfile)) { Format-Size (Get-PathSize -Path $PathProfile -IsDir $true) } else { '0 Б' }
	$caSize = if ($PathCache -and [IO.Directory]::Exists($PathCache)) { Format-Size (Get-PathSize -Path $PathCache -IsDir $true) } else { '0 Б' }
	$st = Get-State
	$hiveName = if (Test-IsElevated) { 'HKLM' } else { 'HKCU' }
	Write-Stage 'Состояние сборки'
	Write-Ok ("Chrome:       {0} ({1})" -f ($(if ($ver) { $ver } else { 'не установлен' })), $Bitness)
	Write-Ok ("{0,-12}  {1}" -f ($dllName + ':'), $dllVer)
	Write-Ok ("User Data:    {0} (очистка: {1}, интервал: {2} дн.)" -f $udSize, $st.cleanup.lastclean, $CleanInterval)
	Write-Ok ("Cache:        {0} (очистка: {1}, интервал: {2} дн., лимит: {3} МБ)" -f $caSize, $st.cleanup.lastcacheclean, $CacheCleanInterval, $CacheSizeMB)
	Write-Ok ("Обновления:   интервал {0} дн. (RunMode={1})" -f $CheckInterval, $RunMode)
	Write-Ok ("Политики:     {0} (ветка {1})" -f ($(if ($ApplyPolicies -eq 1) { 'включены' } else { 'выключены' })), $hiveName)
	Write-Ok ("Прокси:       режим {0} ({1})" -f $UseProxy, ($(if ([IO.File]::Exists($ProxyPath)) { 'opera-proxy.exe есть' } else { 'нет файла' })))
}

function Invoke-Main {
	param([string[]]$PassArgs,[switch]$CleanMode,[switch]$DryRunMode,[switch]$UseTempProfile,[switch]$RestoreMode,[switch]$ExportMode,[switch]$StatusMode,[switch]$DoctorMode)
	$Script:ScriptTimer = [Diagnostics.Stopwatch]::StartNew()
	try {
		Open-LogSession
		Write-Header
		Write-LogLine ('=== {0} запущен (канал {1}, {2}) ===' -f $BrowserName, $EditionInfo.Name, $Bitness) 'INFO'
		if ([IO.Directory]::Exists($Script:TempRoot)) {
			$cut = (Get-Date).ToUniversalTime().AddDays(-1)
			foreach ($td in [IO.Directory]::EnumerateDirectories($Script:TempRoot)) {
				try { if ([IO.Directory]::GetLastWriteTimeUtc($td) -lt $cut) { Remove-Item -LiteralPath $td -Recurse -Force -EA 0 } } catch {}
			}
		}
		if (-not (Test-Config)) { throw 'Некорректная конфигурация' }
		if ($StatusMode) {
			Show-Console
			Show-BrowserStatus
			return
		}
		if ($DoctorMode) {
			Show-Console
			Invoke-Doctor
			return
		}
		if ($ExportMode) {
			Show-Console
			Export-ProfileArchive
			return
		}
		if ($RestoreMode) {
			Show-Console
			Restore-ProfileSnapshot
			return
		}
		if ($CleanMode -and -not $Update) {
			Show-Console
			if (-not $DryRunMode -and @(Get-BrowserProcesses -ProcessName 'chrome' -BrowserExe $Script:BrowserExe).Count -gt 0) { Stop-BrowserProcesses }
			Clear-Profile -IncludeCache:$true -DryRun:$DryRunMode
			return
		}
		if ($UseTempProfile) {
			$PathProfile = New-TempFolder 'guest'
			$DefaultDir  = Join-Path $PathProfile 'Default'
			$PathCache   = $null
			Write-Info 'Запуск во временном чистом профиле (-TempProfile)'
		}
		if (-not $UseTempProfile -and -not (Enter-SingleInstance)) { Write-Warn 'Уже запущен другой экземпляр'; Start-Browser -PassArgs $PassArgs -NoWait; return }
		$needUpdate = $false; $doCheck = $false
		$last = ConvertTo-StateDate (Get-State).browser.lastcheck
		if (-not (Get-BrowserVersion)) { $needUpdate = $true }
		elseif ($RunMode -eq 1) { Write-Skip 'Режим «без обновления» (RunMode=1): проверка обновлений пропущена' }
		elseif ($RunMode -eq 2 -or ($CheckInterval -ge 0 -and ((Get-Date) - $last).TotalDays -ge $CheckInterval)) { $doCheck = $true; if (-not $Script:FirstInstall) { Show-Console }; $needUpdate = Test-Update; if ($Script:LatestVersion) { Set-StateValue -Section 'browser' -Key 'lastcheck' -Value (Get-Date -Format 'ddMMyyyy') } }
		if ($needUpdate) { Enable-FileLog; Set-StagePlan 4; if (-not $Script:FirstInstall) { Show-Console }; if (Update-Browser) { Update-VersionDll -Scheduled } }
		else { Write-Skip ('Обновление не требуется (версия {0})' -f (Get-BrowserVersion)) }
		# version.dll / lz32.dll проверяется по тому же расписанию ($CheckInterval), либо докачивается если отсутствует/повреждён
		if ($doCheck -and -not $needUpdate -and $RunMode -ne 1) { Update-VersionDll -Scheduled }
		elseif (-not (Test-ValidPE (Get-PlusDllPath) 10240) -and $RunMode -ne 1) { Update-VersionDll }
		Initialize-Profile
		if ($ApplyPolicies -ne $null) { Set-Policies }
		if ($RunMode -ne 2 -and -not $UseTempProfile) { Set-DefaultBrowserRegistration }
		Disable-SystemGoogleUpdate
		Disable-Telemetry
		# Прокси
		if ($UseProxy -ne 0) {
			if (Get-Proxy) {
				$ep = Get-ProxyEndpoint -ProxyArgs $ProxyArg
				if ($ep) {
					try {
						$pp = Start-Process -FilePath $ProxyPath -ArgumentList ($ProxyArg -join ' ') -WindowStyle Hidden -PassThru
						$Script:ProxyProcessId = $pp.Id
						if (Wait-Port -TargetHost $ep.Host -Port $ep.Port -TimeoutSec 10) { $Script:ProxyReady = $true; Write-Ok ('Прокси запущен на {0}' -f $ep.Bind) } else { Write-Warn 'Прокси не поднялся — запуск без прокси' }
					} catch { Write-Warn "Прокси: $($_.Exception.Message)" }
				}
			} else { Write-Warn 'Прокси недоступен — запуск без прокси' }
		}
		# Стартуем браузер сразу, а ярлыки и state.json доделываем в фоне пока Chrome открывается
		$launchedProc = $null
		if ($RunMode -ne 2) { $launchedProc = Start-Browser -PassArgs $PassArgs -ReturnProc }
		if ($CreateShortcut) { Set-Shortcut }
		Save-State
		if ($RunMode -eq 0 -and $launchedProc) { Wait-BrowserExit -Proc $launchedProc }
		# Очистка профиля ПОСЛЕ закрытия браузера — иначе Chrome пересоздаёт удалённые папки при запуске
		if (-not $UseTempProfile) {
			$doClean = $false; $doCacheClean = $false
			if ($CleanInterval -ge 0) { $lc = ConvertTo-StateDate (Get-State).cleanup.lastclean; if ($CleanInterval -eq 0 -or ((Get-Date) - $lc).TotalDays -ge $CleanInterval) { $doClean = $true } }
			if ($CacheCleanInterval -ge 0) { $lcc = ConvertTo-StateDate (Get-State).cleanup.lastcacheclean; if ($CacheCleanInterval -eq 0 -or ((Get-Date) - $lcc).TotalDays -ge $CacheCleanInterval) { $doCacheClean = $true } }
			if (($doClean -or $doCacheClean) -and $RunMode -ne 2) { Clear-Profile -IncludeCache:$doCacheClean }
		}
	} catch {
		Write-Err $_.Exception.Message -Details $_.Exception.ToString()
		if (-not $SilentMode) { try { (New-Object -ComObject WScript.Shell).Popup($_.Exception.Message, 15, $BrowserName, 16) | Out-Null } catch {} }
	} finally {
		if ($UseProxy -ne 0 -and $RunMode -eq 0) { Stop-Proxy }
		if ($Script:HttpClient) { try { $Script:HttpClient.Dispose() } catch {}; $Script:HttpClient = $null }
		Save-State
		Clear-TempPaths
		Exit-SingleInstance
		if ($Script:ScriptTimer) { Write-LogLine ("=== Завершено за {0:N1} с ===" -f $Script:ScriptTimer.Elapsed.TotalSeconds) 'INFO' }
		Close-LogSession
	}
}

if ($Update)   { $RunMode = 2; $AskUpdate = $false; Show-Console }
if ($NoUpdate) { $RunMode = 1 }
if ($Proxy)    { $UseProxy = 1 }
if ($NoProxy)  { $UseProxy = 0 }
Invoke-Main -PassArgs $PassArgs -CleanMode:$Clean -DryRunMode:$DryRun -UseTempProfile:$TempProfile -RestoreMode:$Restore -ExportMode:$Export -StatusMode:$Status -DoctorMode:$Doctor
