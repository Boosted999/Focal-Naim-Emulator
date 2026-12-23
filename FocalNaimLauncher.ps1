# Control only the lifetime of the official app's dedicated Android virtual device.
$ErrorActionPreference = 'Stop'
$uiLang = [Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName
function L([string]$Ko, [string]$Ja, [string]$Fr, [string]$De, [string]$En) {
    if ($uiLang -eq 'ko') { return $Ko }
    if ($uiLang -eq 'ja') { return $Ja }
    if ($uiLang -eq 'fr') { return $Fr }
    if ($uiLang -eq 'de') { return $De }
    return $En
}
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

$launcherTitle = L 'Focal & Naim 실행기' 'Focal & Naim ランチャー' 'Lanceur Focal & Naim' 'Focal & Naim Starter' 'Focal & Naim Launcher'

$instance = [Threading.Mutex]::new($false, 'Local\FocalNaimControlWindow')
try { $ownsInstance = $instance.WaitOne(0) }
catch [Threading.AbandonedMutexException] { $ownsInstance = $true }
if (-not $ownsInstance) {
    $shell = New-Object -ComObject WScript.Shell
    $emu = Get-Process | Where-Object { $_.MainWindowTitle -like '*Android Emulator - BathysControl:*' } | Select-Object -First 1
    if ($emu) {
        $shell.AppActivate($emu.Id) | Out-Null
    } else {
        $shell.AppActivate($launcherTitle) | Out-Null
    }
    $instance.Dispose()
    return
}

$form = [Windows.Forms.Form]::new()
$form.Text = $launcherTitle
$iconFile = Join-Path $PSScriptRoot '.runtime\focal-naim.ico'
if (Test-Path -LiteralPath $iconFile) {
    try { $form.Icon = [Drawing.Icon]::new($iconFile) } catch {}
}
$form.StartPosition = 'Manual'
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.ClientSize = [Drawing.Size]::new(325, 140)
$form.Font = [Drawing.Font]::new('Malgun Gothic', 10)
$workArea = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$form.Location = [Drawing.Point]::new($workArea.Right - $form.Width - 22, $workArea.Bottom - $form.Height - 28)

$status = [Windows.Forms.Label]::new()
$status.Location = [Drawing.Point]::new(14, 10)
$status.Size = [Drawing.Size]::new(297, 44)
$status.TextAlign = 'MiddleLeft'
$status.Text = L '실행 준비 중… (0%)' '起動準備中… (0%)' 'Préparation… (0 %)' 'Vorbereitung… (0 %)' 'Preparing… (0%)'
$form.Controls.Add($status)

$progress = [Windows.Forms.ProgressBar]::new()
$progress.Location = [Drawing.Point]::new(14, 58)
$progress.Size = [Drawing.Size]::new(297, 16)
$progress.Minimum = 0
$progress.Maximum = 100
$progress.Value = 0
$progress.Style = 'Continuous'
$form.Controls.Add($progress)

$button = [Windows.Forms.Button]::new()
$button.Location = [Drawing.Point]::new(14, 84)
$button.Size = [Drawing.Size]::new(297, 41)
$button.Text = L '앱 끄기' 'アプリを終了' 'Fermer l''application' 'App beenden' 'Stop App'
$form.Controls.Add($button)

$timer = [Windows.Forms.Timer]::new()
$timer.Interval = 200
$watchTimer = [Windows.Forms.Timer]::new()
$watchTimer.Interval = 3000
$stageFile = Join-Path $PSScriptRoot '.runtime\launcher-stage.txt'

function Read-LauncherStage {
    if (-not (Test-Path -LiteralPath $stageFile)) { return $null }
    try {
        $raw = (Get-Content -Raw -LiteralPath $stageFile -Encoding UTF8 -ErrorAction SilentlyContinue)
        if (-not $raw) { return $null }
        $parts = $raw.Trim().Split('|', 2)
        if ($parts.Count -eq 2) {
            return [pscustomobject]@{ Percent = [int]$parts[0]; Message = $parts[1] }
        }
    } catch {}
    return $null
}

$session = [pscustomobject]@{
    Phase = 'Stopped'
    Child = $null
    ErrorLog = $null
    OutputLog = $null
    StartedAt = [DateTime]::UtcNow
    StopRequested = $false
    CloseRequested = $false
    AutoRetried = $false
    BridgeAutoRetried = $false
    LastErrorStamp = $null
}
$portableScript = Join-Path $PSScriptRoot 'BathysPortable.ps1'

function Get-DiagnosticLog([string]$PrimaryDetail) {
    $parts = New-Object System.Collections.Generic.List[string]
    if ($PrimaryDetail) {
        $parts.Add($PrimaryDetail.Trim())
    }
    if ($PrimaryDetail -match '(?i)(boot|emulator|unauthorized|AVD)') {
        $androidLog = Join-Path $PSScriptRoot '.runtime\android-launch.log'
        if (Test-Path -LiteralPath $androidLog) {
            $tailAndroid = (Get-Content -LiteralPath $androidLog -Tail 10 -Encoding UTF8 -ErrorAction SilentlyContinue) -join "`r`n"
            if ($tailAndroid) {
                $parts.Add("--- android-launch.log (최근) ---`r`n$tailAndroid")
            }
        }
    }
    $bridgeLog = Join-Path $PSScriptRoot '.runtime\bridge\bridge.log'
    if (Test-Path -LiteralPath $bridgeLog) {
        $tail = (Get-Content -LiteralPath $bridgeLog -Tail 20 -Encoding UTF8 -ErrorAction SilentlyContinue) -join "`r`n"
        if ($tail) {
            $parts.Add("--- bridge.log (최근) ---`r`n$tail")
        }
    }
    $bridgeErr = Join-Path $PSScriptRoot '.runtime\bridge\bridge.err.log'
    if (Test-Path -LiteralPath $bridgeErr) {
        $tailErr = (Get-Content -LiteralPath $bridgeErr -Tail 10 -Encoding UTF8 -ErrorAction SilentlyContinue) -join "`r`n"
        if ($tailErr) {
            $parts.Add("--- bridge.err.log (최근) ---`r`n$tailErr")
        }
    }
    if ($parts.Count -eq 0) {
        return '(표시할 로그 없음)'
    }
    return ($parts -join "`r`n`r`n")
}

function Analyze-ErrorLog([string]$CombinedText, [string]$FallbackSummary) {
    if ($CombinedText -match '(?i)(device unauthorized|ADB_VENDOR_KEYS)') {
        return [pscustomobject]@{
            Diagnosis = L 'Android 에뮬레이터 ADB 인증 키(adbkey)가 일치하지 않습니다.' 'Android Emulator の ADB 認証キー (adbkey) が一致しません。' 'La clé d''authentification ADB (adbkey) de l''émulateur ne correspond pas.' 'Der ADB-Authentifizierungsschlüssel (adbkey) des Emulators stimmt nicht überein.' 'Android Emulator ADB authentication key (adbkey) mismatch.'
            Actions   = L "1. .runtime\emulator-home\adbkey 파일이 있는지 확인하세요.`r`n2. [재시도]를 누르면 키를 자동 복구한 뒤 다시 연결합니다." "1. .runtime\emulator-home\adbkey が存在するか確認してください。`r`n2. [再試行] を押すとキーを自動復元して再接続します。" "1. Vérifiez que le fichier .runtime\emulator-home\adbkey est bien présent.`r`n2. Cliquez sur [Réessayer] pour restaurer la clé automatiquement et reconnecter." "1. Prüfen Sie, ob .runtime\emulator-home\adbkey vorhanden ist.`r`n2. Klicken Sie auf [Erneut versuchen], um den Schlüssel automatisch wiederherzustellen." "1. Check that .runtime\emulator-home\adbkey exists.`r`n2. Click [Retry] to restore the key automatically and reconnect."
        }
    }
    if ($CombinedText -match '(?i)(hardware acceleration|WHPX|HAXM|VT-x|virtualization)') {
        return [pscustomobject]@{
            Diagnosis = L '이 PC에서 에뮬레이터 하드웨어 가속(WHPX)을 사용할 수 없습니다.' 'このPCではエミュレーターのハードウェアアクセラレーション (WHPX) を使用できません。' 'L''accélération matérielle (WHPX) n''est pas disponible sur ce PC.' 'Die Hardwarebeschleunigung (WHPX) ist auf diesem PC nicht verfügbar.' 'Hardware acceleration (WHPX) is unavailable on this PC.'
            Actions   = L "1. Windows 기능 켜기/끄기에서 [Windows 하이퍼바이저 플랫폼]을 켜고 재부팅하세요.`r`n2. BIOS에서 가상화(Intel VT-x / AMD-V)가 활성화되어 있는지 확인하세요." "1. Windowsの機能の有効化/無効化で [Windows ハイパーバイザープラットフォーム] を有効にして再起動してください。`r`n2. BIOSで仮想化 (Intel VT-x / AMD-V) が有効か確認してください。" "1. Activez [Plateforme de l'hyperviseur Windows] dans les fonctionnalités Windows puis redémarrez.`r`n2. Vérifiez que la virtualisation (Intel VT-x / AMD-V) est activée dans le BIOS." "1. Aktivieren Sie [Windows-Hypervisor-Plattform] in den Windows-Features und starten Sie neu.`r`n2. Prüfen Sie im BIOS, ob die Virtualisierung (Intel VT-x / AMD-V) aktiviert ist." "1. Enable [Windows Hypervisor Platform] in Windows Features and reboot.`r`n2. Verify virtualization (Intel VT-x / AMD-V) is enabled in BIOS."
        }
    }
    if ($CombinedText -match '(?i)(-2147020577|bluetooth.*not available|radio.*off|not ready for use|WinError 1167)') {
        return [pscustomobject]@{
            Diagnosis = L 'PC의 Windows 블루투스 어댑터가 꺼져 있거나 응답하지 않습니다.' 'PCの Windows Bluetooth アダプターがオフか応答していません。' 'L''adaptateur Bluetooth Windows est désactivé ou ne répond pas.' 'Der Windows-Bluetooth-Adapter ist deaktiviert oder antwortet nicht.' 'The Windows Bluetooth adapter is turned off or not responding.'
            Actions   = L "1. Windows 설정 → [Bluetooth 및 장치]에서 블루투스가 켜져 있는지 확인하세요.`r`n2. USB 블루투스 동글이라면 뽑았다가 다시 꽂은 뒤 [재시도]를 누르세요." "1. Windows 設定 → [Bluetooth とデバイス] で Bluetooth がオンになっているか確認してください。`r`n2. USB Bluetooth ドングルの場合は抜き差ししてから [再試行] を押してください。" "1. Activez le Bluetooth dans Paramètres Windows → Bluetooth et appareils.`r`n2. Si vous utilisez un dongle USB Bluetooth, débranchez-le puis rebranchez-le, puis cliquez sur [Réessayer]." "1. Aktivieren Sie Bluetooth unter Windows-Einstellungen -> Bluetooth und Geräte.`r`n2. Bei einem USB-Bluetooth-Dongle kurz abziehen, wieder einstecken und [Erneut versuchen] klicken." "1. Turn Bluetooth ON in Windows Settings -> Bluetooth & devices.`r`n2. If using a USB Bluetooth dongle, unplug and reconnect it, then click [Retry]."
        }
    }
    if ($CombinedText -match '(?i)(BleakDeviceNotFoundError|Bathys BLE advertisement was not found|No Bathys BLE)') {
        return [pscustomobject]@{
            Diagnosis = L '실물 Bathys의 블루투스(BLE) 신호를 찾지 못했습니다.' '実機 Bathys の Bluetooth (BLE) 信号が見つかりませんでした。' 'Signal Bluetooth (BLE) du casque Bathys introuvable.' 'Bluetooth-Signal (BLE) des Bathys nicht gefunden.' 'Could not find the physical Bathys Bluetooth (BLE) signal.'
            Actions   = L "1. Bathys 전원이 켜져 있고 PC 근처에 있는지 확인하세요.`r`n2. 스마트폰 블루투스가 켜져 있다면 잠시 꺼주세요 (폰이 BLE를 점유하면 PC에서 안 보입니다).`r`n3. 확인 후 아래 [재시도] 버튼을 누르세요." "1. Bathys の電源がオンで、PCの近くにあることを確認してください。`r`n2. スマートフォンの Bluetooth がオンの場合は一時的にオフにしてください（スマホがBLEを保持するとPCから見えません）。`r`n3. 確認後、下の [再試行] を押してください。" "1. Assurez-vous que votre Bathys est allumé et proche du PC.`r`n2. Désactivez temporairement le Bluetooth de votre smartphone (s'il maintient la liaison BLE, le PC ne voit plus le casque).`r`n3. Cliquez ensuite sur [Réessayer] ci-dessous." "1. Stellen Sie sicher, dass der Bathys eingeschaltet und in der Nähe des PCs ist.`r`n2. Deaktivieren Sie Bluetooth am Smartphone vorübergehend (belegt es die BLE-Verbindung, sieht der PC den Kopfhörer nicht).`r`n3. Klicken Sie anschließend auf [Erneut versuchen]." "1. Make sure your Bathys is powered ON and near your PC.`r`n2. Temporarily turn off Bluetooth on your smartphone (if it holds the BLE link, PC cannot see it).`r`n3. Click [Retry] below."
        }
    }
    if ($CombinedText -match '(?i)(GAIA service was not found|BleakError|not connected|TimeoutError)') {
        return [pscustomobject]@{
            Diagnosis = L 'Bathys와 블루투스(BLE) 통신 도중 연결이 끊어졌습니다.' 'Bathys との Bluetooth (BLE) 通信が切断されました。' 'La communication Bluetooth (BLE) avec le Bathys a été interrompue.' 'Die Bluetooth-Verbindung (BLE) zum Bathys wurde unterbrochen.' 'Bluetooth (BLE) communication with Bathys was interrupted.'
            Actions   = L "1. Bathys 전원을 껐다가 3초 뒤 다시 켜세요.`r`n2. 헤드폰이 켜진 상태에서 아래 [재시도] 버튼을 누르세요." "1. Bathys の電源をオフにし、3秒待ってから再度オンにしてください。`r`n2. 電源が入った状態で下の [再試行] を押してください。" "1. Éteignez votre Bathys, attendez 3 secondes puis rallumez-le.`r`n2. Une fois rallumé, cliquez sur [Réessayer] ci-dessous." "1. Schalten Sie den Bathys aus, warten Sie 3 Sekunden und schalten Sie ihn wieder ein.`r`n2. Klicken Sie anschließend auf [Erneut versuchen]." "1. Power off your Bathys, wait 3 seconds, and power it back on.`r`n2. Click [Retry] below."
        }
    }
    if ($CombinedText -match '(?i)(did not finish booting within three minutes)') {
        return [pscustomobject]@{
            Diagnosis = L 'Android 에뮬레이터 부팅이 3분 안에 완료되지 않았습니다.' 'Android Emulator の起動が3分以内に完了しませんでした。' 'L''émulateur Android n''a pas terminé son démarrage en moins de 3 minutes.' 'Der Android-Emulator ist nicht innerhalb von 3 Minuten gestartet.' 'Android Emulator did not finish booting within 3 minutes.'
            Actions   = L "1. 다른 무거운 프로그램을 잠시 닫고 [재시도]를 누르세요.`r`n2. 계속 반복되면 아래 상세 로그에 unauthorized나 WHPX 오류가 있는지 확인하세요." "1. 他の重いプログラムを閉じてから [再試行] を押してください。`r`n2. 繰り返す場合は下の詳細ログで unauthorized や WHPX エラーがないか確認してください。" "1. Fermez les autres logiciels gourmands puis cliquez sur [Réessayer].`r`n2. Si le problème persiste, vérifiez la présence d'erreurs unauthorized ou WHPX dans le journal ci-dessous." "1. Schließen Sie andere speicherintensive Programme und klicken Sie auf [Erneut versuchen].`r`n2. Prüfen Sie bei Wiederholung das Protokoll unten auf unauthorized- oder WHPX-Fehler." "1. Close other heavy programs and click [Retry].`r`n2. If it repeats, check the Details log below for unauthorized or WHPX errors."
        }
    }
    if ($CombinedText -match '(?i)(블루투스 중계기를 다시 시작하지 못했습니다|bathys_app_bridge\.py process exited|netsim|ModuleNotFoundError)') {
        return [pscustomobject]@{
            Diagnosis = L '에뮬레이터와 Windows 블루투스를 연결하는 중계기가 정상 동작하지 않습니다.' 'エミュレーターと Windows Bluetooth をつなぐ中継器が正常に動作していません。' 'Le relais Bluetooth entre l''émulateur et Windows s''est arrêté.' 'Das Bluetooth-Relay zwischen Emulator und Windows wurde beendet.' 'The Bluetooth relay connecting the emulator and Windows stopped working.'
            Actions   = L "1. 다른 Android 에뮬레이터가 동시에 켜져 있다면 닫아주세요.`r`n2. [재시도]로도 해결되지 않으면 에뮬레이터를 닫고 바탕화면 바로가기로 새로 실행하세요." "1. 他の Android Emulator が同時に起動している場合は閉じてください。`r`n2. [再試行] でも解決しない場合はエミュレーターを閉じてデスクトップのショートカットから起動し直してください。" "1. Fermez tout autre émulateur Android éventuellement ouvert.`r`n2. Si [Réessayer] ne suffit pas, fermez l'émulateur et relancez-le depuis le raccourci du Bureau." "1. Schließen Sie eventuell andere laufende Android-Emulatoren.`r`n2. Hilft [Erneut versuchen] nicht, schließen Sie den Emulator und starten Sie ihn über die Desktop-Verknüpfung neu." "1. Close any other running Android Emulator instances.`r`n2. If [Retry] fails, close the emulator and reopen via the Desktop shortcut."
        }
    }
    if ($CombinedText -match '(?i)(Run InstallAndroid first|Java runtime is missing|project AVD is missing)') {
        return [pscustomobject]@{
            Diagnosis = L '포터블 실행에 필요한 .runtime 내부 파일이 누락되었습니다.' 'ポータブル実行に必要な .runtime 内のファイルが不足しています。' 'Des fichiers requis dans .runtime sont manquants.' 'Erforderliche Dateien im Ordner .runtime fehlen.' 'Required files inside .runtime are missing.'
            Actions   = L "1. 폴더를 이동할 때 .runtime 폴더 전체가 함께 복사되었는지 확인하세요.`r`n2. 백업 원본에서 .runtime 폴더를 다시 복사한 뒤 실행하세요." "1. フォルダー移動時に .runtime フォルダー全体がコピーされたか確認してください。`r`n2. バックアップから .runtime を復元するか Setup-FirstTime.cmd を再実行してください。" "1. Vérifiez que l'intégralité du dossier .runtime a bien été copiée lors du déplacement.`r`n2. Restaurez .runtime depuis une sauvegarde ou relancez Setup-FirstTime.cmd." "1. Stellen Sie sicher, dass beim Verschieben der gesamte Ordner .runtime kopiert wurde.`r`n2. Stellen Sie .runtime aus einem Backup wieder her oder starten Sie Setup-FirstTime.cmd erneut." "1. Make sure the entire .runtime folder was copied when moving the folder.`r`n2. Restore .runtime from backup or re-run Setup-FirstTime.cmd."
        }
    }
    $fallback = if ($FallbackSummary -and $FallbackSummary.Trim()) { ($FallbackSummary.Trim() -split "\r?\n")[0] } else { L '예상하지 못한 오류가 발생했습니다.' '予期しないエラーが発生しました。' 'Une erreur inattendue s''est produite.' 'Ein unerwarteter Fehler ist aufgetreten.' 'An unexpected error occurred.' }
    return [pscustomobject]@{
        Diagnosis = $fallback
        Actions   = L "1. 아래 상세 로그의 마지막 오류 메시지를 확인하세요.`r`n2. Bathys 전원 및 PC 블루투스 상태를 확인한 뒤 [재시도]를 누르세요." "1. 下の詳細ログの最後のエラー行を確認してください。`r`n2. Bathys の電源と PC の Bluetooth 状態を確認してから [再試行] を押してください。" "1. Consultez la dernière ligne d'erreur du journal détaillé ci-dessous.`r`n2. Vérifiez l'alimentation du Bathys et le Bluetooth du PC, puis cliquez sur [Réessayer]." "1. Prüfen Sie die letzte Fehlerzeile im Protokoll unten.`r`n2. Überprüfen Sie Stromversorgung des Bathys und Bluetooth am PC, dann [Erneut versuchen] klicken." "1. Check the last error line in the Details log below.`r`n2. Verify Bathys power and PC Bluetooth status, then click [Retry]."
    }
}

function Show-ErrorDialog([string]$Title, [string]$Summary, [string]$LogText, [string]$SecondaryText = '') {
    if (-not $SecondaryText) { $SecondaryText = L '닫기' '閉じる' 'Fermer' 'Schließen' 'Close' }
    $analysis = Analyze-ErrorLog "$Summary`n$LogText" $Summary

    $dlg = [Windows.Forms.Form]::new()
    $dlg.Text = $Title
    if (Test-Path -LiteralPath $iconFile) {
        try { $dlg.Icon = [Drawing.Icon]::new($iconFile) } catch {}
    }
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterScreen'
    $dlg.TopMost = $true
    $dlg.ClientSize = [Drawing.Size]::new(560, 440)
    $dlg.Font = [Drawing.Font]::new('Malgun Gothic', 9.5)

    $lbl = [Windows.Forms.Label]::new()
    $lbl.Location = [Drawing.Point]::new(14, 12)
    $lbl.Size = [Drawing.Size]::new(532, 34)
    $lbl.Font = [Drawing.Font]::new('Malgun Gothic', 10, [Drawing.FontStyle]::Bold)
    $lbl.Text = "$(L '진단' '診断' 'Diagnostic' 'Diagnose' 'Diagnosis'): $($analysis.Diagnosis)"
    $dlg.Controls.Add($lbl)

    $actLbl = [Windows.Forms.Label]::new()
    $actLbl.Location = [Drawing.Point]::new(14, 50)
    $actLbl.Size = [Drawing.Size]::new(532, 20)
    $actLbl.Font = [Drawing.Font]::new('Malgun Gothic', 9, [Drawing.FontStyle]::Bold)
    $actLbl.ForeColor = [Drawing.Color]::FromArgb(24, 78, 152)
    $actLbl.Text = L '[권장 조치]' '[推奨される対処]' '[Actions recommandées]' '[Empfohlene Maßnahmen]' '[Recommended Actions]'
    $dlg.Controls.Add($actLbl)

    $actBox = [Windows.Forms.TextBox]::new()
    $actBox.Location = [Drawing.Point]::new(14, 72)
    $actBox.Size = [Drawing.Size]::new(532, 86)
    $actBox.Multiline = $true
    $actBox.ReadOnly = $true
    $actBox.TabStop = $false
    $actBox.BorderStyle = 'FixedSingle'
    $actBox.BackColor = [Drawing.Color]::FromArgb(240, 246, 255)
    $actBox.ForeColor = [Drawing.Color]::FromArgb(20, 35, 60)
    $actBox.WordWrap = $true
    $actBox.Font = [Drawing.Font]::new('Malgun Gothic', 9.25)
    $actBox.Text = ($analysis.Actions -replace '\r?\n', "`r`n")
    $actBox.SelectionStart = 0
    $actBox.SelectionLength = 0
    $dlg.Controls.Add($actBox)

    $logLbl = [Windows.Forms.Label]::new()
    $logLbl.Location = [Drawing.Point]::new(14, 166)
    $logLbl.Size = [Drawing.Size]::new(532, 20)
    $logLbl.Font = [Drawing.Font]::new('Malgun Gothic', 9, [Drawing.FontStyle]::Bold)
    $logLbl.ForeColor = [Drawing.Color]::FromArgb(70, 70, 70)
    $logLbl.Text = L '[상세 로그]' '[詳細ログ]' '[Journal détaillé]' '[Ausführliches Protokoll]' '[Details]'
    $dlg.Controls.Add($logLbl)

    $box = [Windows.Forms.TextBox]::new()
    $box.Location = [Drawing.Point]::new(14, 188)
    $box.Size = [Drawing.Size]::new(532, 194)
    $box.Multiline = $true
    $box.ReadOnly = $true
    $box.TabStop = $false
    $box.BackColor = [Drawing.Color]::White
    $box.ScrollBars = 'Vertical'
    $box.WordWrap = $true
    $box.Font = [Drawing.Font]::new('Consolas', 9)
    $box.Text = ($LogText -replace '\r?\n', "`r`n")
    $box.SelectionStart = 0
    $box.SelectionLength = 0
    $dlg.Controls.Add($box)

    $retryBtn = [Windows.Forms.Button]::new()
    $retryBtn.Location = [Drawing.Point]::new(326, 394)
    $retryBtn.Size = [Drawing.Size]::new(106, 34)
    $retryBtn.Text = L '재시도' '再試行' 'Réessayer' 'Erneut versuchen' 'Retry'
    $retryBtn.DialogResult = [Windows.Forms.DialogResult]::Retry
    $dlg.Controls.Add($retryBtn)

    $cancelBtn = [Windows.Forms.Button]::new()
    $cancelBtn.Location = [Drawing.Point]::new(440, 394)
    $cancelBtn.Size = [Drawing.Size]::new(106, 34)
    $cancelBtn.Text = $SecondaryText
    $cancelBtn.DialogResult = [Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($cancelBtn)

    $dlg.AcceptButton = $retryBtn
    $dlg.CancelButton = $cancelBtn
    $dlg.ActiveControl = $retryBtn
    try {
        if ($dlg.ShowDialog() -eq [Windows.Forms.DialogResult]::Retry) {
            return 'Retry'
        }
        return 'Cancel'
    } finally {
        $dlg.Dispose()
    }
}

function Start-LauncherAction([string]$Action) {
    try {
        $runtime = Join-Path $PSScriptRoot '.runtime'
        $session.OutputLog = Join-Path $runtime 'launcher-action.out.log'
        $session.ErrorLog = Join-Path $runtime 'launcher-action.err.log'
        $arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}" {1}' -f $portableScript, $Action
        $session.Child = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $arguments -WindowStyle Hidden -PassThru -RedirectStandardOutput $session.OutputLog -RedirectStandardError $session.ErrorLog
        if ($Action -eq 'StartFocal') {
            Remove-Item -LiteralPath $stageFile -Force -ErrorAction SilentlyContinue
            $session.Phase = 'Starting'
            $session.StartedAt = [DateTime]::UtcNow
            $progress.Value = 5
            $status.Text = L "실행 준비 중…`n(5% · 0초)" "起動準備中…`n(5% · 0秒)" "Préparation…`n(5 % · 0 s)" "Vorbereitung…`n(5 % · 0 s)" "Preparing…`n(5% · 0s)"
            $button.Text = L '앱 끄기' 'アプリを終了' 'Fermer l''application' 'App beenden' 'Stop App'
            $button.Enabled = $true
        } elseif ($Action -eq 'RestartBridge') {
            $session.Phase = 'RestartingBridge'
            $progress.Value = 50
            $status.Text = L '블루투스 중계기 재연결 중…' 'Bluetooth中継器を再接続中…' 'Reconnexion du relais Bluetooth…' 'Bluetooth-Relay wird neu verbunden…' 'Reconnecting Bluetooth relay…'
            $button.Enabled = $false
            $form.ShowInTaskbar = $true
            $form.Show()
            $form.Activate()
        } else {
            $session.Phase = 'Stopping'
            $progress.Value = 0
            $status.Text = L '공식 앱과 Android를 종료하는 중…' 'アプリと Android を終了中…' 'Fermeture de l''application et d''Android…' 'App und Android werden beendet…' 'Closing app and Android…'
            $button.Enabled = $false
        }
        $timer.Start()
    } catch {
        $session.Phase = if ($Action -eq 'StartFocal') { 'Stopped' } else { 'Running' }
        $status.Text = L '실행기를 시작하지 못했습니다.' 'ランチャーを起動できませんでした。' 'Impossible de démarrer le lanceur.' 'Starter konnte nicht gestartet werden.' 'Could not start launcher.'
        $button.Text = if ($session.Phase -eq 'Stopped') { L '앱 열기' 'アプリを開く' 'Ouvrir l''application' 'App öffnen' 'Open App' } else { L '앱 끄기' 'アプリを終了' 'Fermer l''application' 'App beenden' 'Stop App' }
        $button.Enabled = $true
        $t = L 'Focal & Naim 실행 오류' 'Focal & Naim 起動エラー' 'Erreur de lancement Focal & Naim' 'Focal & Naim Startfehler' 'Focal & Naim Launch Error'
        $s = L '실행기를 시작하지 못했습니다. 아래 로그를 확인해주세요.' 'ランチャーを起動できませんでした。下のログを確認してください。' 'Impossible de démarrer le lanceur. Consultez le journal ci-dessous.' 'Der Starter konnte nicht gestartet werden. Prüfen Sie das Protokoll unten.' 'Could not start the launcher. Check the log below.'
        $b = L '닫기' '閉じる' 'Fermer' 'Schließen' 'Close'
        [void](Show-ErrorDialog $t $s (Get-DiagnosticLog $_.Exception.Message) $b)
    }
}

function Request-LauncherStop {
    if ($session.Phase -in @('Starting', 'RestartingBridge')) {
        $session.StopRequested = $true
        $status.Text = L '시작이 끝나면 앱을 종료합니다.' '起動完了後にアプリを終了します。' 'Fermeture prévue après le démarrage.' 'App wird nach dem Start beendet.' 'App will close after startup finishes.'
        $button.Enabled = $false
    } elseif ($session.Phase -eq 'Running') {
        Start-LauncherAction 'StopFocal'
    }
}

$timer.Add_Tick({
    if (-not $session.Child) { $timer.Stop(); return }
    if (-not $session.Child.HasExited) {
        if ($session.Phase -eq 'Starting' -and -not $session.StopRequested) {
            $elapsed = [int][Math]::Floor(([DateTime]::UtcNow - $session.StartedAt).TotalSeconds)
            $stage = Read-LauncherStage
            $unit = L '초' '秒' ' s' ' s' 's'
            if ($stage) {
                $pct = [Math]::Min(99, [Math]::Max($progress.Value, $stage.Percent))
                $progress.Value = $pct
                $status.Text = "$($stage.Message)`n(${pct}% · ${elapsed}${unit})"
            } else {
                $prep = L '실행 준비 중…' '起動準備中…' 'Préparation…' 'Vorbereitung…' 'Preparing…'
                $status.Text = "${prep}`n($($progress.Value)% · ${elapsed}${unit})"
            }
        }
        return
    }
    $timer.Stop()
    $starting = $session.Phase -eq 'Starting'
    $restartingBridge = $session.Phase -eq 'RestartingBridge'
    $exitCode = $session.Child.ExitCode
    $errRaw = Get-Content -Raw -LiteralPath $session.ErrorLog -ErrorAction SilentlyContinue
    $outRaw = Get-Content -Raw -LiteralPath $session.OutputLog -ErrorAction SilentlyContinue
    $detail = if ($errRaw) { $errRaw.Trim() } else { '' }
    if (-not $detail -and $outRaw) { $detail = $outRaw.Trim() }
    $session.Child.Dispose()
    $session.Child = $null
    $button.Enabled = $true

    if ($restartingBridge) {
        if ($session.StopRequested -or $session.CloseRequested) {
            $session.StopRequested = $false
            Start-LauncherAction 'StopFocal'
            return
        }
        if ($exitCode -eq 0) {
            $session.Phase = 'Running'
            $session.BridgeAutoRetried = $false
            $form.ShowInTaskbar = $false
            $form.Hide()
            $watchTimer.Start()
        } else {
            $t = L 'Focal & Naim 중계기 오류' 'Focal & Naim 中継器エラー' 'Erreur du relais Focal & Naim' 'Focal & Naim Relay-Fehler' 'Focal & Naim Relay Error'
            $s = L '블루투스 중계기 재연결에 실패했습니다. 문제 해결 후 [재시도]를 눌러주세요.' 'Bluetooth中継器の再接続に失敗しました。問題を解決してから [再試行] を押してください。' 'Échec de reconnexion du relais Bluetooth. Corrigez le problème puis cliquez sur [Réessayer].' 'Neuverbindung des Bluetooth-Relays fehlgeschlagen. Beheben Sie das Problem und klicken Sie auf [Erneut versuchen].' 'Failed to reconnect the Bluetooth relay. Resolve the issue and click [Retry].'
            $b = L '닫기' '閉じる' 'Fermer' 'Schließen' 'Close'
            $choice = Show-ErrorDialog $t $s (Get-DiagnosticLog $detail) $b
            if ($choice -eq 'Retry') {
                Start-LauncherAction 'RestartBridge'
            } else {
                $session.Phase = 'Running'
                $form.ShowInTaskbar = $false
                $form.Hide()
                $watchTimer.Start()
            }
        }
        return
    }

    if ($exitCode) {
        if ($starting -and ($session.StopRequested -or $session.CloseRequested)) {
            $session.StopRequested = $false
            Start-LauncherAction 'StopFocal'
            return
        }
        if ($starting) {
            if (-not $session.AutoRetried) {
                $session.AutoRetried = $true
                $status.Text = L '실행 실패 — 1회 자동 재시도 중…' '起動失敗 — 1回自動リトライ中…' 'Échec — nouvelle tentative automatique…' 'Start fehlgeschlagen — automatischer Neuversuch…' 'Launch failed — retrying once…'
                Start-LauncherAction 'StartFocal'
                return
            }
            $session.Phase = 'Stopped'
            $status.Text = L '공식 앱을 열지 못했습니다.' '公式アプリを開けませんでした。' 'Impossible d''ouvrir l''application officielle.' 'Die offizielle App konnte nicht geöffnet werden.' 'Could not open the official app.'
            $button.Text = L '앱 열기' 'アプリを開く' 'Ouvrir l''application' 'App öffnen' 'Open App'
            $session.CloseRequested = $false
            $t = L 'Focal & Naim 실행 오류' 'Focal & Naim 起動エラー' 'Erreur de lancement Focal & Naim' 'Focal & Naim Startfehler' 'Focal & Naim Launch Error'
            $s = L '1회 자동 재시도 후에도 실행에 실패했습니다. 아래 로그를 확인하고 해결 후 [재시도]를 눌러주세요.' '1回の自動リトライ後も起動に失敗しました。下のログを確認し、解決後 [再試行] を押してください。' 'Échec du lancement après une nouvelle tentative. Consultez le journal et cliquez sur [Réessayer].' 'Start nach einem automatischen Neuversuch fehlgeschlagen. Prüfen Sie das Protokoll und klicken Sie auf [Erneut versuchen].' 'Launch failed after one automatic retry. Check the log below and click [Retry].'
            $b = L '종료' '終了' 'Quitter' 'Beenden' 'Exit'
            $choice = Show-ErrorDialog $t $s (Get-DiagnosticLog $detail) $b
            if ($choice -eq 'Retry') {
                $session.AutoRetried = $false
                Start-LauncherAction 'StartFocal'
            } else {
                $session.CloseRequested = $true
                Start-LauncherAction 'StopFocal'
            }
            return
        }
        $session.Phase = 'Running'
        $status.Text = L '종료를 확인하지 못했습니다.' '終了を確認できませんでした。' 'Impossible de confirmer la fermeture.' 'Beenden konnte nicht bestätigt werden.' 'Could not confirm shutdown.'
        $button.Text = L '앱 끄기' 'アプリを終了' 'Fermer l''application' 'App beenden' 'Stop App'
        $session.CloseRequested = $false
        $t = L 'Focal & Naim 종료 오류' 'Focal & Naim 終了エラー' 'Erreur de fermeture Focal & Naim' 'Focal & Naim Beendungsfehler' 'Focal & Naim Shutdown Error'
        $s = L '종료를 확인하지 못했습니다. 아래 로그를 확인해주세요.' '終了を確認できませんでした。下のログを確認してください。' 'Impossible de confirmer la fermeture. Consultez le journal ci-dessous.' 'Beenden konnte nicht bestätigt werden. Prüfen Sie das Protokoll unten.' 'Could not confirm shutdown. Check the log below.'
        $b = L '닫기' '閉じる' 'Fermer' 'Schließen' 'Close'
        $choice = Show-ErrorDialog $t $s (Get-DiagnosticLog $detail) $b
        if ($choice -eq 'Retry') {
            Start-LauncherAction 'StopFocal'
        }
        return
    }

    if ($starting) {
        if ($session.StopRequested -or $session.CloseRequested) {
            $session.StopRequested = $false
            Start-LauncherAction 'StopFocal'
        } else {
            $progress.Value = 100
            $session.Phase = 'Running'
            $session.AutoRetried = $false
            $session.BridgeAutoRetried = $false
            $status.Text = L '공식 앱 실행 중 (100%)' '公式アプリ実行中 (100%)' 'Application officielle en cours (100 %)' 'Offizielle App läuft (100 %)' 'Official app running (100%)'
            $form.ShowInTaskbar = $false
            $form.Hide()
            $watchTimer.Start()
        }
        return
    }

    $session.Phase = 'Stopped'
    $status.Text = L '공식 앱과 Android가 종료됐습니다.' 'アプリと Android が終了しました。' 'Application et Android fermés.' 'App und Android wurden beendet.' 'App and Android stopped.'
    $button.Text = L '앱 열기' 'アプリを開く' 'Ouvrir l''application' 'App öffnen' 'Open App'
    if ($session.CloseRequested) { $form.Close() }
})

$watchTimer.Add_Tick({
    if ($session.Phase -ne 'Running') { $watchTimer.Stop(); return }
    $procs = @(Get-CimInstance Win32_Process -Filter "Name='qemu-system-x86_64.exe' OR Name='emulator.exe' OR Name='python.exe'" -ErrorAction SilentlyContinue)
    $emuRunning = @($procs | Where-Object {
        $_.Name -in @('qemu-system-x86_64.exe', 'emulator.exe') -and
        $_.CommandLine -match '(?:^|\s)-avd\s+(?:"BathysControl"|BathysControl)(?=\s|$)'
    }).Count -gt 0
    if (-not $emuRunning) {
        $watchTimer.Stop()
        $session.CloseRequested = $true
        Start-LauncherAction 'StopFocal'
        return
    }

    $bridgeErrFile = Join-Path $PSScriptRoot '.runtime\bridge\bridge-error.txt'
    if (Test-Path -LiteralPath $bridgeErrFile) {
        $item = Get-Item -LiteralPath $bridgeErrFile -ErrorAction SilentlyContinue
        if ($item -and $item.LastWriteTimeUtc -ne $session.LastErrorStamp) {
            $watchTimer.Stop()
            $session.LastErrorStamp = $item.LastWriteTimeUtc
            $rawErr = Get-Content -Raw -LiteralPath $bridgeErrFile -Encoding UTF8 -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $bridgeErrFile -Force -ErrorAction SilentlyContinue
            $errSummary = L 'Bathys 블루투스 연결에 문제가 발생했습니다.' 'Bathys の Bluetooth 接続に問題が発生しました。' 'Un problème de connexion Bluetooth avec le Bathys est survenu.' 'Bei der Bluetooth-Verbindung zum Bathys ist ein Problem aufgetreten.' 'A Bathys Bluetooth connection problem occurred.'
            $errDetail = ''
            if ($rawErr) {
                $split = $rawErr -split "\r?\n---\r?\n", 2
                if ($split.Count -ge 1 -and $split[0].Trim()) { $errSummary = $split[0].Trim() }
                if ($split.Count -ge 2) { $errDetail = $split[1].Trim() }
            }
            $t = L 'Focal & Naim 연결 문제' 'Focal & Naim 接続エラー' 'Problème de connexion Focal & Naim' 'Focal & Naim Verbindungsproblem' 'Focal & Naim Connection Issue'
            $b = L '닫기' '閉じる' 'Fermer' 'Schließen' 'Close'
            $choice = Show-ErrorDialog $t $errSummary (Get-DiagnosticLog $errDetail) $b
            if ($choice -eq 'Retry') {
                Start-LauncherAction 'RestartBridge'
            } else {
                $watchTimer.Start()
            }
            return
        }
    }

    $bridgeRunning = @($procs | Where-Object {
        $_.Name -eq 'python.exe' -and
        $_.CommandLine -and
        $_.CommandLine.IndexOf('bathys_app_bridge.py', [StringComparison]::OrdinalIgnoreCase) -ge 0
    }).Count -gt 0
    if (-not $bridgeRunning) {
        $watchTimer.Stop()
        if (-not $session.BridgeAutoRetried) {
            $session.BridgeAutoRetried = $true
            Start-LauncherAction 'RestartBridge'
        } else {
            $t = L 'Focal & Naim 중계기 중단' 'Focal & Naim 中継器停止' 'Relais Focal & Naim arrêté' 'Focal & Naim Relay beendet' 'Focal & Naim Relay Stopped'
            $s = L '블루투스 중계기가 1회 자동 재시도 후에도 중단되었습니다. 로그 확인 후 [재시도]를 눌러주세요.' 'Bluetooth中継器が1回の自動リトライ後も停止しました。ログ確認後 [再試行] を押してください。' 'Le relais Bluetooth s''est arrêté après une tentative automatique. Consultez le journal et cliquez sur [Réessayer].' 'Das Bluetooth-Relay wurde nach einem automatischen Neuversuch beendet. Prüfen Sie das Protokoll und klicken Sie auf [Erneut versuchen].' 'The Bluetooth relay stopped after one automatic retry. Check the log and click [Retry].'
            $b = L '닫기' '閉じる' 'Fermer' 'Schließen' 'Close'
            $choice = Show-ErrorDialog $t $s (Get-DiagnosticLog 'bathys_app_bridge.py process exited.') $b
            if ($choice -eq 'Retry') {
                $session.BridgeAutoRetried = $false
                Start-LauncherAction 'RestartBridge'
            } else {
                $watchTimer.Start()
            }
        }
    }
})

$button.Add_Click({
    if ($session.Phase -eq 'Stopped') {
        Start-LauncherAction 'StartFocal'
    } else {
        $session.CloseRequested = $true
        Request-LauncherStop
    }
})
$form.Add_Shown({ Start-LauncherAction 'StartFocal' })
$form.Add_FormClosing({
    param($sender, $eventArgs)
    if ($session.Phase -ne 'Stopped') {
        $eventArgs.Cancel = $true
        $session.CloseRequested = $true
        $watchTimer.Stop()
        Request-LauncherStop
    }
})

try {
    [Windows.Forms.Application]::Run($form)
} finally {
    $watchTimer.Dispose()
    $timer.Dispose()
    $form.Dispose()
    $instance.ReleaseMutex()
    $instance.Dispose()
}

