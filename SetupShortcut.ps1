$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms

$projectRoot = $PSScriptRoot
$vbsPath = Join-Path $projectRoot 'Start Focal and Naim.vbs'
$cmdPath = Join-Path $projectRoot 'Start Focal and Naim.cmd'
$icoPath = Join-Path $projectRoot '.runtime\focal-naim.ico'
$wscript = Join-Path $env:WINDIR 'System32\wscript.exe'
$desktop = [Environment]::GetFolderPath('Desktop')

$wsh = New-Object -ComObject WScript.Shell
$targets = @(
    (Join-Path $projectRoot 'Focal & Naim.lnk'),
    (Join-Path $desktop 'Focal & Naim.lnk')
)

foreach ($lnkPath in $targets) {
    $sc = $wsh.CreateShortcut($lnkPath)
    if (Test-Path -LiteralPath $vbsPath) {
        $sc.TargetPath = $wscript
        $sc.Arguments = "`"$vbsPath`""
        $sc.WindowStyle = 1
    } else {
        $sc.TargetPath = $cmdPath
        $sc.Arguments = ''
        $sc.WindowStyle = 7
    }
    $sc.WorkingDirectory = $projectRoot
    if (Test-Path -LiteralPath $icoPath) {
        $sc.IconLocation = "$icoPath,0"
    }
    $sc.Description = 'Focal & Naim (Bathys PC Control)'
    $sc.Save()
}

$uiLang = [Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName
$msg = switch ($uiLang) {
    'ko' { "바로가기가 현재 위치에 맞춰 생성되었습니다!`n`n- 바탕화면: Focal & Naim`n- 현재 폴더: Focal & Naim" }
    'ja' { "現在のフォルダーに合わせてショートカットを作成しました！`n`n- デスクトップ: Focal & Naim`n- 現在のフォルダー: Focal & Naim" }
    'fr' { "Les raccourcis ont été créés pour ce dossier !`n`n- Bureau : Focal & Naim`n- Dossier actuel : Focal & Naim" }
    'de' { "Die Verknüpfungen wurden für diesen Ordner erstellt!`n`n- Desktop: Focal & Naim`n- Aktueller Ordner: Focal & Naim" }
    default { "Shortcuts have been created for the current folder!`n`n- Desktop: Focal & Naim`n- Current folder: Focal & Naim" }
}
$title = switch ($uiLang) {
    'ko' { 'Focal & Naim 바로가기 설정' }
    'ja' { 'Focal & Naim ショートカット設定' }
    'fr' { 'Configuration des raccourcis Focal & Naim' }
    'de' { 'Focal & Naim Verknüpfungseinrichtung' }
    default { 'Focal & Naim Shortcut Setup' }
}
[void][Windows.Forms.MessageBox]::Show(
    $msg,
    $title,
    [Windows.Forms.MessageBoxButtons]::OK,
    [Windows.Forms.MessageBoxIcon]::Information
)
