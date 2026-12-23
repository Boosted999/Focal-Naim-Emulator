# One-click portable installer for Focal & Naim (Bathys OG PC Control).
# Everything is installed strictly inside this folder's .runtime directory.
$ErrorActionPreference = 'Stop'
$uiLang = [Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName
try { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false) } catch {}

function Msg([string]$Ko, [string]$Ja, [string]$Fr, [string]$De, [string]$En) {
    if ($uiLang -eq 'ko') { return $Ko }
    if ($uiLang -eq 'ja') { return $Ja }
    if ($uiLang -eq 'fr') { return $Fr }
    if ($uiLang -eq 'de') { return $De }
    return $En
}

$root = $PSScriptRoot
$runtime = Join-Path $root '.runtime'
$downloads = Join-Path $runtime 'downloads'
$javaDir = Join-Path $runtime 'java'
$pythonDir = Join-Path $runtime 'python'
$bleakDir = Join-Path $runtime 'diagnostics\bleak'
$sdkDir = Join-Path $runtime 'sdk'
$cmdlineDir = Join-Path $sdkDir 'cmdline-tools\latest'
$scrcpyDir = Join-Path $runtime 'scrcpy'
$portableScript = Join-Path $root 'BathysPortable.ps1'
$requirementsFile = Join-Path $root 'requirements.lock.txt'
$curl = Join-Path $env:WINDIR 'System32\curl.exe'
$tar = Join-Path $env:WINDIR 'System32\tar.exe'

function Write-Step([int]$Index, [int]$Total, [string]$Message) {
    Write-Host ""
    Write-Host "[$Index/$Total] $Message" -ForegroundColor Cyan
}

function Invoke-Download([string]$Url, [string]$Destination) {
    $parent = Split-Path -Parent $Destination
    New-Item -ItemType Directory -Force -Path $parent | Out-Null
    & $curl -fL --retry 2 --retry-delay 2 --progress-bar -o $Destination $Url
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $Destination)) {
        throw (Msg "다운로드에 실패했습니다: $Url" "ダウンロードに失敗しました: $Url" "Échec du téléchargement : $Url" "Download fehlgeschlagen: $Url" "Download failed: $Url")
    }
}

function Test-PythonImport([string]$PyExe, [string]$Code) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $PyExe -c $Code 2>$null | Out-Null
        return ($LASTEXITCODE -eq 0)
    } finally {
        $ErrorActionPreference = $prev
    }
}

Write-Host "=====================================================" -ForegroundColor DarkCyan
Write-Host (Msg " Focal & Naim 포터블 (Bathys OG) 최초 1회 자동 설치 " " Focal & Naim ポータブル (Bathys OG) 初回セットアップ " " Configuration initiale — Focal & Naim Portable (Bathys OG) " " Ersteinrichtung — Focal & Naim Portable (Bathys OG) " " Focal & Naim Portable (Bathys OG) First-Time Setup ") -ForegroundColor White
Write-Host "=====================================================" -ForegroundColor DarkCyan
Write-Host (Msg "설치 위치: $runtime" "インストール先: $runtime" "Dossier d'installation : $runtime" "Installationspfad: $runtime" "Install path: $runtime")
Write-Host (Msg "(레지스트리 및 '프로그램 추가/제거'에 등록되지 않습니다)" "(レジストリや「プログラムの追加と削除」には登録されません)" "(Aucune modification du registre ni de « Ajouter ou supprimer des programmes »)" "(Keine Einträge in der Registry oder unter Programme und Features)" "(Does not modify Windows Registry or Add/Remove Programs)")

# [1/6] Environment check
Write-Step 1 6 (Msg 'PC 환경 점검 중…' 'PC環境を確認中…' 'Vérification de l''environnement PC…' 'PC-Umgebung wird geprüft…' 'Checking PC environment…')
if (-not [Environment]::Is64BitOperatingSystem) {
    throw (Msg '64비트 Windows 10/11 환경이 필요합니다.' '64ビット版 Windows 10/11 が必要です。' 'Windows 10/11 64 bits est requis.' '64-Bit-Windows 10/11 ist erforderlich.' '64-bit Windows 10/11 is required.')
}
if ($root -match '[^\x00-\x7F]') {
    Write-Host (Msg '  [중단] 현재 폴더 경로에 한글(또는 비영문 문자)이 포함되어 있습니다:' '  [停止] 現在のフォルダーパスに日本語（非ASCII文字）が含まれています:' '  [ARRÊT] Le chemin du dossier contient des caractères accentués ou non ASCII :' '  [STOPP] Der Ordnerpfad enthält Umlaute oder Nicht-ASCII-Zeichen:' '  [STOP] The current folder path contains non-ASCII characters:') -ForegroundColor Red
    Write-Host "         $root" -ForegroundColor Yellow
    Write-Host (Msg '         Android 에뮬레이터는 한글 경로에서 부팅 오류가 발생할 수 있습니다.' '         Android Emulator は日本語パスで起動に失敗する場合があります。' '         L''émulateur Android peut échouer à démarrer depuis un chemin accentué (ex. Téléchargements).' '         Der Android-Emulator kann bei Umlauten oder Sonderzeichen im Pfad fehlschlagen.' '         Android Emulator may fail to boot from non-ASCII paths.') -ForegroundColor Yellow
    Write-Host (Msg '         예: C:\FocalNaim 또는 D:\FocalNaim 같은 영문 경로로 폴더를 옮긴 뒤 다시 실행해주세요.' '         例: C:\FocalNaim や D:\FocalNaim など英数字のみのパスに移動して再実行してください。' '         Déplacez ce dossier vers un chemin sans accents (ex. C:\FocalNaim) puis relancez.' '         Verschieben Sie den Ordner in einen reinen ASCII-Pfad (z. B. C:\FocalNaim) und starten Sie erneut.' '         Move this folder to an ASCII-only path (e.g. C:\FocalNaim) and run again.') -ForegroundColor Yellow
    exit 1
}
if (-not (Test-Path -LiteralPath $curl) -or -not (Test-Path -LiteralPath $tar)) {
    throw (Msg 'Windows 내장 curl.exe 또는 tar.exe를 찾을 수 없습니다. (Windows 10/11 최신 업데이트 필요)' 'Windows 標準の curl.exe または tar.exe が見つかりません。' 'curl.exe ou tar.exe intégré à Windows introuvable.' 'Integriertes curl.exe oder tar.exe wurde nicht gefunden (Windows 10/11 erforderlich).' 'Built-in curl.exe or tar.exe not found (Windows 10/11 required).')
}
$btDevices = @(Get-PnpDevice -Class Bluetooth -Status OK -ErrorAction SilentlyContinue)
if ($btDevices.Count -eq 0) {
    Write-Host (Msg '  [경고] 활성화된 Windows 블루투스 어댑터를 찾지 못했습니다.' '  [警告] 有効な Windows Bluetooth アダプターが見つかりませんでした。' '  [AVERT.] Aucun adaptateur Bluetooth Windows actif détecté.' '  [WARNUNG] Kein aktiver Windows-Bluetooth-Adapter gefunden.' '  [WARN] No active Windows Bluetooth adapter was found.') -ForegroundColor Yellow
    Write-Host (Msg '         설치는 계속 진행하지만, 사용 전에 PC 블루투스를 켜거나 동글을 연결해주세요.' '         セットアップは続行しますが、使用前にPCのBluetoothをオンにするか汎用ドングルを接続してください。' '         L''installation continue, mais activez le Bluetooth ou branchez un dongle générique avant usage.' '         Das Setup läuft weiter, aber aktivieren Sie Bluetooth oder stecken Sie vor Nutzung einen BT-Dongle an.' '         Setup will continue, but enable PC Bluetooth or plug in a generic BT dongle before use.') -ForegroundColor Yellow
} else {
    Write-Host (Msg "  - Windows 블루투스 장치 $($btDevices.Count)개 확인됨 (OK)" "  - Windows Bluetooth デバイス $($btDevices.Count) 件を確認 (OK)" "  - $($btDevices.Count) périphérique(s) Bluetooth Windows détecté(s) (OK)" "  - $($btDevices.Count) Windows-Bluetooth-Gerät(e) erkannt (OK)" "  - Found $($btDevices.Count) Windows Bluetooth device(s) (OK)") -ForegroundColor Green
}

foreach ($dir in @($runtime, $downloads, $javaDir, $pythonDir, $bleakDir, $sdkDir, $scrcpyDir)) {
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
}

# [2/6] Portable JRE 21
Write-Step 2 6 (Msg 'Portable Java (Temurin JRE 21) 확인/설치 중…' 'Portable Java (Temurin JRE 21) を確認/インストール中…' 'Vérification / installation de Java portable (Temurin JRE 21)…' 'Portables Java (Temurin JRE 21) wird geprüft/installiert…' 'Checking/installing Portable Java (Temurin JRE 21)…')
$javaExe = Get-ChildItem -Directory -Path $javaDir -ErrorAction SilentlyContinue |
    Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'bin\java.exe') } |
    Select-Object -First 1
if (-not $javaExe) {
    $jreZip = Join-Path $downloads 'jre21.zip'
    $jreUrl = 'https://api.adoptium.net/v3/binary/latest/21/ga/windows/x64/jre/hotspot/normal/eclipse'
    Invoke-Download $jreUrl $jreZip
    & $tar -xf $jreZip -C $javaDir
    if ($LASTEXITCODE -ne 0) { throw (Msg 'JRE 21 압축 해제에 실패했습니다.' 'JRE 21 の展開に失敗しました。' 'Échec de l''extraction de JRE 21.' 'Entpacken von JRE 21 fehlgeschlagen.' 'Failed to extract JRE 21.') }
    $javaExe = Get-ChildItem -Directory -Path $javaDir -ErrorAction SilentlyContinue |
        Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'bin\java.exe') } |
        Select-Object -First 1
    if (-not $javaExe) { throw (Msg 'JRE 21 설치 결과를 확인할 수 없습니다.' 'JRE 21 のインストールを確認できませんでした。' 'Impossible de vérifier l''installation de JRE 21.' 'JRE-21-Installation konnte nicht überprüft werden.' 'JRE 21 installation could not be verified.') }
    Write-Host (Msg "  - JRE 21 설치 완료: $($javaExe.Name)" "  - JRE 21 インストール完了: $($javaExe.Name)" "  - JRE 21 installé : $($javaExe.Name)" "  - JRE 21 installiert: $($javaExe.Name)" "  - Installed JRE 21: $($javaExe.Name)") -ForegroundColor Green
} else {
    Write-Host (Msg "  - 이미 설치됨: $($javaExe.Name)" "  - インストール済み: $($javaExe.Name)" "  - Déjà installé : $($javaExe.Name)" "  - Bereits installiert: $($javaExe.Name)" "  - Already installed: $($javaExe.Name)") -ForegroundColor Green
}

# [3/6] Portable Python 3.13 + bumble / bleak
Write-Step 3 6 (Msg 'Portable Python 3.13 및 블루투스 라이브러리 설치 중…' 'Portable Python 3.13 と Bluetooth ライブラリをインストール中…' 'Installation de Python 3.13 portable et des bibliothèques Bluetooth…' 'Portables Python 3.13 und Bluetooth-Bibliotheken werden installiert…' 'Installing Portable Python 3.13 and Bluetooth libraries…')
$pythonExe = Join-Path $pythonDir 'tools\python.exe'
if (-not (Test-Path -LiteralPath $pythonExe)) {
    $indexJson = (& $curl -fsSL 'https://api.nuget.org/v3-flatcontainer/python/index.json') -join "`n"
    if ($LASTEXITCODE -ne 0 -or -not $indexJson) { throw (Msg 'Python 패키지 목록 조회에 실패했습니다.' 'Python パッケージ一覧の取得に失敗しました。' 'Impossible de récupérer la liste des versions de Python.' 'Python-Versionsliste konnte nicht abgerufen werden.' 'Failed to fetch Python version index.') }
    $pyVer = ($indexJson | ConvertFrom-Json).versions |
        Where-Object { $_ -match '^3\.13\.\d+$' } |
        Select-Object -Last 1
    if (-not $pyVer) { throw (Msg '안정 Python 3.13 버전을 찾지 못했습니다.' '安定版 Python 3.13 が見つかりませんでした。' 'Aucune version stable de Python 3.13 trouvée.' 'Keine stabile Python-3.13-Version gefunden.' 'Could not find a stable Python 3.13 release.') }
    $pyNupkg = Join-Path $downloads 'python.nupkg'
    $pyUrl = "https://api.nuget.org/v3-flatcontainer/python/$pyVer/python.$pyVer.nupkg"
    Invoke-Download $pyUrl $pyNupkg
    & $tar -xf $pyNupkg -C $pythonDir
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $pythonExe)) {
        throw (Msg 'Portable Python 3.13 압축 해제에 실패했습니다.' 'Portable Python 3.13 の展開に失敗しました。' 'Échec de l''extraction de Python 3.13 portable.' 'Entpacken von Portable Python 3.13 fehlgeschlagen.' 'Failed to extract Portable Python 3.13.')
    }
    Write-Host (Msg "  - Python $pyVer 설치 완료" "  - Python $pyVer インストール完了" "  - Python $pyVer installé" "  - Python $pyVer installiert" "  - Installed Python $pyVer") -ForegroundColor Green
} else {
    Write-Host (Msg '  - Python 런타임 이미 설치됨' '  - Python ランタイムはインストール済み' '  - Python déjà installé' '  - Python bereits installiert' '  - Python runtime already installed') -ForegroundColor Green
}

if (-not (Test-PythonImport $pythonExe 'import bumble')) {
    Write-Host (Msg '  - bumble 의존성 설치 중…' '  - bumble の依存関係をインストール中…' '  - Installation des dépendances bumble…' '  - bumble-Abhängigkeiten werden installiert…' '  - Installing bumble dependencies…')
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $pythonExe -m pip install --no-warn-script-location -r $requirementsFile
        $pipRc = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prev
    }
    if ($pipRc -ne 0) { throw (Msg 'bumble 패키지 설치에 실패했습니다.' 'bumble のインストールに失敗しました。' 'Échec de l''installation de bumble.' 'Installation von bumble fehlgeschlagen.' 'Failed to install bumble.') }
} else {
    Write-Host (Msg '  - bumble 패키지 이미 설치됨' '  - bumble はインストール済み' '  - bumble déjà installé' '  - bumble bereits installiert' '  - bumble already installed') -ForegroundColor Green
}

if (-not (Test-PythonImport $pythonExe "import sys; sys.path.insert(0, r'$bleakDir'); import bleak")) {
    Write-Host (Msg '  - bleak 패키지 설치 중…' '  - bleak をインストール中…' '  - Installation de bleak…' '  - bleak wird installiert…' '  - Installing bleak…')
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $pythonExe -m pip install --no-warn-script-location --target $bleakDir bleak==3.1.0
        $pipRc = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prev
    }
    if ($pipRc -ne 0) { throw (Msg 'bleak 패키지 설치에 실패했습니다.' 'bleak のインストールに失敗しました。' 'Échec de l''installation de bleak.' 'Installation von bleak fehlgeschlagen.' 'Failed to install bleak.') }
} else {
    Write-Host (Msg '  - bleak 패키지 이미 설치됨' '  - bleak はインストール済み' '  - bleak déjà installé' '  - bleak bereits installiert' '  - bleak already installed') -ForegroundColor Green
}

# [4/6] Android Command-line Tools
Write-Step 4 6 (Msg 'Android Command-line Tools 확인/설치 중…' 'Android Command-line Tools を確認/インストール中…' 'Vérification / installation d''Android Command-line Tools…' 'Android Command-line Tools werden geprüft/installiert…' 'Checking/installing Android Command-line Tools…')
$sdkManagerBat = Join-Path $cmdlineDir 'bin\sdkmanager.bat'
$sdkManagerExe = Join-Path $cmdlineDir 'bin\android.exe'
if (-not (Test-Path -LiteralPath $sdkManagerBat) -and -not (Test-Path -LiteralPath $sdkManagerExe)) {
    $cmdZip = Join-Path $downloads 'commandlinetools.zip'
    $urls = @(
        'https://dl.google.com/android/repository/commandlinetools-win-15859902_latest.zip',
        'https://dl.google.com/android/repository/commandlinetools-win-13114758_latest.zip'
    )
    $downloaded = $false
    foreach ($u in $urls) {
        try {
            Invoke-Download $u $cmdZip
            $downloaded = $true
            break
        } catch {
            Write-Host (Msg '  - 기본 주소 실패, 대체 주소로 재시도 중…' '  - 既定URLに失敗、代替URLで再試行中…' '  - URL principale indisponible, nouvelle tentative…' '  - Primäre URL fehlgeschlagen, versuche Ausweich-URL…' '  - Primary URL failed, trying fallback URL…') -ForegroundColor Yellow
        }
    }
    if (-not $downloaded) { throw (Msg 'Android Command-line Tools 다운로드에 실패했습니다.' 'Android Command-line Tools のダウンロードに失敗しました。' 'Échec du téléchargement d''Android Command-line Tools.' 'Download der Android Command-line Tools fehlgeschlagen.' 'Failed to download Android Command-line Tools.') }

    $extractDir = Join-Path $downloads 'cmdline-extract'
    if (Test-Path -LiteralPath $extractDir) { Remove-Item -LiteralPath $extractDir -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $extractDir | Out-Null
    & $tar -xf $cmdZip -C $extractDir
    if ($LASTEXITCODE -ne 0) { throw (Msg 'Android Command-line Tools 압축 해제에 실패했습니다.' 'Android Command-line Tools の展開に失敗しました。' 'Échec de l''extraction d''Android Command-line Tools.' 'Entpacken der Android Command-line Tools fehlgeschlagen.' 'Failed to extract Android Command-line Tools.') }

    New-Item -ItemType Directory -Force -Path $cmdlineDir | Out-Null
    $extractedInner = Join-Path $extractDir 'cmdline-tools'
    if (-not (Test-Path -LiteralPath $extractedInner)) {
        throw (Msg '압축 해제 결과에서 cmdline-tools 폴더를 찾지 못했습니다.' '展開結果に cmdline-tools フォルダーが見つかりませんでした。' 'Le dossier cmdline-tools est introuvable dans l''archive.' 'Der Ordner cmdline-tools wurde im Archiv nicht gefunden.' 'Extracted archive did not contain cmdline-tools.')
    }
    Get-ChildItem -LiteralPath $extractedInner -Force | Move-Item -Destination $cmdlineDir -Force
    Write-Host (Msg '  - Android Command-line Tools 설치 완료' '  - Android Command-line Tools インストール完了' '  - Android Command-line Tools installé' '  - Android Command-line Tools installiert' '  - Android Command-line Tools installed') -ForegroundColor Green
} else {
    Write-Host (Msg '  - Android Command-line Tools 이미 설치됨' '  - Android Command-line Tools はインストール済み' '  - Android Command-line Tools déjà installé' '  - Android Command-line Tools bereits installiert' '  - Android Command-line Tools already installed') -ForegroundColor Green
}

$scrcpyExe = Get-ChildItem -LiteralPath $scrcpyDir -Filter 'scrcpy.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $scrcpyExe) {
    Write-Host (Msg '  - 오디오 포워더(scrcpy) 확인/설치 중…' '  - オーディオ転送ツール (scrcpy) を確認/インストール中…' '  - Vérification / installation du relais audio (scrcpy)…' '  - Audio-Weiterleitung (scrcpy) wird geprüft/installiert…' '  - Checking/installing portable audio forwarder (scrcpy)…')
    try {
        $scrcpyZip = Join-Path $downloads 'scrcpy-win64.zip'
        $scrcpyUrl = $null
        try {
            $prevEap = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            try {
                $relJson = (& $curl -fsSL -H 'User-Agent: FocalNaim-Portable' 'https://api.github.com/repos/Genymobile/scrcpy/releases/latest' 2>$null) -join "`n"
            } finally {
                $ErrorActionPreference = $prevEap
            }
            if ($relJson) {
                $relObj = $relJson | ConvertFrom-Json
                $asset = $relObj.assets | Where-Object { $_.name -match '^scrcpy-win64-v.*\.zip$' } | Select-Object -First 1
                if ($asset -and $asset.browser_download_url) { $scrcpyUrl = $asset.browser_download_url }
            }
        } catch {}
        if (-not $scrcpyUrl) {
            $scrcpyUrl = 'https://github.com/Genymobile/scrcpy/releases/download/v5.2/scrcpy-win64-v5.2.zip'
        }
        Invoke-Download $scrcpyUrl $scrcpyZip
        & $tar -xf $scrcpyZip -C $scrcpyDir
        if ($LASTEXITCODE -ne 0) { throw 'scrcpy extract failed' }
        $scrcpyExe = Get-ChildItem -LiteralPath $scrcpyDir -Filter 'scrcpy.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $scrcpyExe) { throw 'scrcpy.exe missing after extract' }
        Write-Host (Msg "  - scrcpy 설치 완료: $($scrcpyExe.Directory.Name)" "  - scrcpy インストール完了: $($scrcpyExe.Directory.Name)" "  - scrcpy installé : $($scrcpyExe.Directory.Name)" "  - scrcpy installiert: $($scrcpyExe.Directory.Name)" "  - Installed scrcpy: $($scrcpyExe.Directory.Name)") -ForegroundColor Green
    } catch {
        Write-Host (Msg '  [경고] scrcpy 오디오 포워더 설치에 실패했습니다. (EQ/ANC/LED 제어는 정상 동작합니다)' '  [警告] scrcpy オーディオ転送ツールのインストールに失敗しました。(EQ/ANC/LED操作は正常に動作します)' '  [AVERT.] Échec de l''installation de scrcpy. (Le contrôle EQ/ANC/LED reste fonctionnel)' '  [WARNUNG] Installation von scrcpy fehlgeschlagen. (EQ/ANC/LED-Steuerung funktioniert weiterhin)' '  [WARN] Failed to install portable scrcpy. (EQ/ANC/LED control still works)') -ForegroundColor Yellow
    }
} else {
    Write-Host (Msg "  - scrcpy 이미 설치됨: $($scrcpyExe.Directory.Name)" "  - scrcpy はインストール済み: $($scrcpyExe.Directory.Name)" "  - scrcpy déjà installé : $($scrcpyExe.Directory.Name)" "  - scrcpy bereits installiert: $($scrcpyExe.Directory.Name)" "  - scrcpy already installed: $($scrcpyExe.Directory.Name)") -ForegroundColor Green
}

# [5/6] Android Emulator, Google Play image, clean AVD creation & check
Write-Step 5 6 (Msg 'Android Emulator · Google Play 이미지 설치 및 가상 기기(AVD) 생성 중…' 'Android Emulator・Google Play イメージをインストールして AVD を作成中…' 'Installation de l''émulateur Android, de Google Play et création de l''AVD…' 'Android-Emulator, Google-Play-Image und AVD werden eingerichtet…' 'Installing Android Emulator, Google Play image, and creating AVD…')
Write-Host (Msg '  (인터넷 속도에 따라 약 2~5분 정도 걸릴 수 있습니다)' '  (回線速度により約2〜5分かかる場合があります)' '  (Environ 2 à 5 minutes selon votre connexion internet)' '  (Dauert je nach Internetverbindung ca. 2-5 Minuten)' '  (This may take 2-5 minutes depending on internet speed)') -ForegroundColor DarkGray
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $portableScript InstallAndroid
if ($LASTEXITCODE -ne 0) { throw (Msg 'Android SDK/이미지 설치에 실패했습니다.' 'Android SDK/イメージのインストールに失敗しました。' 'Échec de l''installation du SDK ou de l''image Android.' 'Installation des Android-SDK/System-Images fehlgeschlagen.' 'Failed to install Android SDK/system image.') }

& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $portableScript CreateAvd
if ($LASTEXITCODE -ne 0) { throw (Msg '가상 기기(AVD) 생성에 실패했습니다.' '仮想デバイス (AVD) の作成に失敗しました。' 'Échec de la création de l''appareil virtuel (AVD).' 'Erstellung des virtuellen Geräts (AVD) fehlgeschlagen.' 'Failed to create AVD.') }

Write-Host (Msg '  - 환경 및 하드웨어 가속(WHPX) 점검 중…' '  - 環境およびハードウェアアクセラレーション (WHPX) を確認中…' '  - Vérification de l''accélération matérielle (WHPX)…' '  - Hardwarebeschleunigung (WHPX) wird geprüft…' '  - Checking environment and hardware acceleration (WHPX)…')
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $portableScript Check
if ($LASTEXITCODE -ne 0) {
    Write-Host ""
    Write-Host (Msg '  [주의] 하드웨어 가속(WHPX) 점검에 실패했습니다.' '  [警告] ハードウェアアクセラレーション (WHPX) の確認に失敗しました。' '  [AVERT.] Échec de la vérification de l''accélération matérielle (WHPX).' '  [WARNUNG] Prüfung der Hardwarebeschleunigung (WHPX) fehlgeschlagen.' '  [WARN] Hardware acceleration (WHPX) check failed.') -ForegroundColor Yellow
    Write-Host (Msg '         Windows 기능 켜기/끄기에서 [Windows 하이퍼바이저 플랫폼]을 켜고 재부팅하세요.' '         Windowsの機能の有効化/無効化で [Windows ハイパーバイザープラットフォーム] を有効にして再起動してください。' '         Activez [Plateforme de l''hyperviseur Windows] dans les fonctionnalités Windows puis redémarrez.' '         Aktivieren Sie [Windows-Hypervisor-Plattform] in den Windows-Features und starten Sie neu.' '         Enable [Windows Hypervisor Platform] in Windows Features and reboot.') -ForegroundColor Yellow
    Write-Host (Msg '         (BIOS에서 Intel VT-x 또는 AMD-V 가상화도 켜져 있어야 합니다.)' '         (BIOSで Intel VT-x または AMD-V 仮想化も有効にしてください。)' '         (La virtualisation Intel VT-x / AMD-V doit aussi être activée dans le BIOS.)' '         (Im BIOS muss zudem Intel VT-x oder AMD-V aktiviert sein.)' '         (Virtualization Intel VT-x / AMD-V must also be enabled in BIOS.)') -ForegroundColor Yellow
}

# [6/6] Clean temporary downloads and create shortcuts
Write-Step 6 6 (Msg '임시 다운로드 파일 정리 및 바로가기 생성 중…' '一時ダウンロードファイルを削除してショートカットを作成中…' 'Nettoyage des fichiers temporaires et création des raccourcis…' 'Temporäre Dateien werden bereinigt und Verknüpfungen erstellt…' 'Cleaning up temporary files and creating shortcuts…')
if (Test-Path -LiteralPath $downloads) {
    Remove-Item -LiteralPath $downloads -Recurse -Force -ErrorAction SilentlyContinue
}

$vbsPath = Join-Path $root 'Start Focal and Naim.vbs'
$icoPath = Join-Path $runtime 'focal-naim.ico'
$wscript = Join-Path $env:WINDIR 'System32\wscript.exe'
$desktop = [Environment]::GetFolderPath('Desktop')
$wsh = New-Object -ComObject WScript.Shell
foreach ($lnkPath in @((Join-Path $root 'Focal & Naim.lnk'), (Join-Path $desktop 'Focal & Naim.lnk'))) {
    $sc = $wsh.CreateShortcut($lnkPath)
    $sc.TargetPath = $wscript
    $sc.Arguments = "`"$vbsPath`""
    $sc.WindowStyle = 1
    $sc.WorkingDirectory = $root
    if (Test-Path -LiteralPath $icoPath) { $sc.IconLocation = "$icoPath,0" }
    $sc.Description = 'Focal & Naim (Bathys PC Control)'
    $sc.Save()
}

Write-Host ""
Write-Host "=====================================================" -ForegroundColor Green
Write-Host (Msg " 설치 완료! " " セットアップ完了！ " " Installation terminée ! " " Einrichtung abgeschlossen! " " Setup Complete! ") -ForegroundColor Green
Write-Host "=====================================================" -ForegroundColor Green
Write-Host (Msg "1. 바탕화면 또는 현재 폴더의 [Focal & Naim] 바로가기를 실행하세요." "1. デスクトップまたは現在のフォルダーの [Focal & Naim] ショートカットを実行してください。" "1. Lancez le raccourci [Focal & Naim] sur le Bureau ou dans ce dossier." "1. Starten Sie die Verknüpfung [Focal & Naim] auf dem Desktop oder in diesem Ordner." "1. Run the [Focal & Naim] shortcut on your Desktop or in this folder.")
Write-Host (Msg "2. 처음 실행 시 Google Play 스토어가 열리면 본인 계정으로 로그인해" "2. 初回起動時に Google Play ストアが開いたら、ご自身のアカウントでログインし" "2. Au premier lancement, connectez-vous à Google Play puis installez" "2. Melden Sie sich beim ersten Start bei Google Play an und installieren Sie" "2. On first launch, sign in to Google Play and install the")
Write-Host (Msg "   공식 [Focal & Naim] 앱을 1회 설치하세요." "   公式 [Focal & Naim] アプリを1回インストールしてください。" "   l'application officielle [Focal & Naim] une seule fois." "   einmalig die offizielle [Focal & Naim]-App." "   official [Focal & Naim] app once.")
Write-Host (Msg "3. 이후부터는 더블클릭만으로 자동 연결 및 실행됩니다." "3. 次回からはダブルクリックだけで自動接続・起動します。" "3. Ensuite, un double-clic suffit pour démarrer et connecter le Bathys." "3. Danach startet und verbindet sich alles per Doppelklick." "3. Afterward, double-clicking launches and connects automatically.")
Write-Host ""
Write-Host (Msg "삭제 방법: 이 폴더와 바탕화면의 [Focal & Naim] 바로가기만 삭제하면 됩니다." "削除方法: このフォルダーとデスクトップの [Focal & Naim] ショートカットを削除するだけです。" "Désinstallation : supprimez ce dossier et le raccourci [Focal & Naim] du Bureau." "Deinstallation: Löschen Sie einfach diesen Ordner und die Desktop-Verknüpfung [Focal & Naim]." "Uninstall: Delete this folder and the Desktop [Focal & Naim] shortcut.") -ForegroundColor DarkGray
Write-Host (Msg "폴더 이동: 이동 후 Setup-Shortcut.cmd 를 한 번 실행하세요." "移動方法: フォルダー移動後、Setup-Shortcut.cmd を1回実行してください。" "Déplacement : relancez Setup-Shortcut.cmd une fois après déplacement." "Verschieben: Nach dem Verschieben einmal Setup-Shortcut.cmd ausführen." "Moving folder: Run Setup-Shortcut.cmd once after moving.") -ForegroundColor DarkGray
