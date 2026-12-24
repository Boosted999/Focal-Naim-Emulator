[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('Check', 'InstallAndroid', 'CreateAvd', 'StartAppTest', 'OpenFocal', 'ProbeController', 'StartFocal', 'StopFocal', 'RestartBridge', 'ShowFirstRunGuide')]
    [string]$Action = 'StartFocal',
    [switch]$Headless
)

$ErrorActionPreference = 'Stop'
$uiLang = [Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName
function StageMsg([string]$Ko, [string]$Ja, [string]$Fr, [string]$De, [string]$En) {
    if ($uiLang -eq 'ko') { return $Ko }
    if ($uiLang -eq 'ja') { return $Ja }
    if ($uiLang -eq 'fr') { return $Fr }
    if ($uiLang -eq 'de') { return $De }
    return $En
}
try { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false) } catch {}
$runtime = Join-Path $PSScriptRoot '.runtime'
$sdk = Join-Path $runtime 'sdk'
$avdName = 'BathysControl'
$image = 'system-images;android-35;google_apis_playstore;x86_64'
$java = Get-ChildItem -Directory -Path (Join-Path $runtime 'java') -ErrorAction SilentlyContinue |
    Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'bin\java.exe') } |
    Select-Object -First 1

if (-not $java) {
    throw 'The project-local Java runtime is missing from .runtime\java.'
}

$env:JAVA_HOME = $java.FullName
$env:ANDROID_HOME = $sdk
$env:ANDROID_SDK_ROOT = $sdk
$env:ANDROID_USER_HOME = Join-Path $runtime 'android-user'
$env:ANDROID_EMULATOR_HOME = Join-Path $runtime 'emulator-home'
$env:ANDROID_AVD_HOME = Join-Path $runtime 'avd'
$env:ADB_VENDOR_KEYS = Join-Path $env:ANDROID_USER_HOME 'adbkey'
$env:ANDROID_ADB_SERVER_PORT = '5038'
$env:TEMP = Join-Path $runtime 'temp'
$env:TMP = $env:TEMP

foreach ($directory in @($env:ANDROID_USER_HOME, $env:ANDROID_EMULATOR_HOME, $env:ANDROID_AVD_HOME, $env:TEMP)) {
    New-Item -ItemType Directory -Force -Path $directory | Out-Null
}

foreach ($keyName in @('adbkey', 'adbkey.pub')) {
    $userKey = Join-Path $env:ANDROID_USER_HOME $keyName
    $emuKey = Join-Path $env:ANDROID_EMULATOR_HOME $keyName
    if (-not (Test-Path -LiteralPath $userKey) -and (Test-Path -LiteralPath $emuKey)) {
        Copy-Item -LiteralPath $emuKey -Destination $userKey -Force
    }
}

$tools = Join-Path $sdk 'cmdline-tools\latest\bin'
$sdkManagerExe = Join-Path $tools 'android.exe'
$sdkManagerBat = Join-Path $tools 'sdkmanager.bat'
$sdkManager = if (Test-Path -LiteralPath $sdkManagerExe) { $sdkManagerExe } else { $sdkManagerBat }
$avdManager = Join-Path $sdk 'cmdline-tools\latest\lib\avdmanager-classpath.jar'
$avdManagerBat = Join-Path $tools 'avdmanager.bat'
$emulator = Join-Path $sdk 'emulator\emulator.exe'
$adb = Join-Path $sdk 'platform-tools\adb.exe'
$avdIni = Join-Path $env:ANDROID_AVD_HOME "$avdName.ini"
$avdData = Join-Path $env:ANDROID_AVD_HOME "$avdName.avd"

function Repair-AvdLocation {
    if (-not (Test-Path -LiteralPath $avdIni) -or -not (Test-Path -LiteralPath $avdData -PathType Container)) {
        throw 'The project AVD is missing. Run CreateAvd first.'
    }

    $descriptor = Get-Content -Raw -LiteralPath $avdIni -Encoding UTF8
    if ($descriptor -notmatch '(?m)^path=') {
        throw 'The project AVD descriptor is missing its path entry.'
    }
    $lines = $descriptor -split '\r?\n' | Where-Object { $_ -notmatch '^path\.rel=' }
    $updated = ($lines | ForEach-Object {
        if ($_.StartsWith('path=')) { "path=$avdData" } else { $_ }
    }) -join "`n"

    if ($updated -cne $descriptor) {
        [IO.File]::WriteAllText($avdIni, $updated, [Text.UTF8Encoding]::new($false))
    }

    $avdConfig = Join-Path $avdData 'config.ini'
    if (Test-Path -LiteralPath $avdConfig) {
        $cfg = Get-Content -Raw -LiteralPath $avdConfig -Encoding UTF8
        $cfgUpdated = [regex]::Replace($cfg, '(?m)^hw\.audioInput=yes\r?$', 'hw.audioInput=no')
        if ($cfgUpdated -cne $cfg) {
            [IO.File]::WriteAllText($avdConfig, $cfgUpdated, [Text.UTF8Encoding]::new($false))
        }
    }
}

function Set-LauncherStage([int]$Percent, [string]$Message) {
    try {
        $stagePath = Join-Path $runtime 'launcher-stage.txt'
        [IO.File]::WriteAllText($stagePath, "$Percent|$Message", [Text.UTF8Encoding]::new($false))
    } catch {}
}

function Get-BathysSerial {
    if (-not (Test-Path -LiteralPath $adb)) { throw 'Run InstallAndroid first.' }

    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        foreach ($device in (& $adb -P 5038 devices 2>$null)) {
            if ($device -notmatch '^(emulator-\d+)\s+device\s*$') { continue }
            $serial = $Matches[1]
            $name = & $adb -P 5038 -s $serial emu avd name 2>$null | Select-Object -First 1
            if ($name -ceq $avdName) { return $serial }
        }
    } finally {
        $ErrorActionPreference = $prevEap
    }
}

function Test-GuestBootCompleted([string]$Serial) {
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & $adb -P 5038 -s $Serial shell getprop sys.boot_completed 2>$null
        return (($out | Select-Object -First 1) -eq '1')
    } finally {
        $ErrorActionPreference = $prevEap
    }
}

function Get-ProjectEmulator {
    $machine = Join-Path $sdk 'emulator\qemu\windows-x86_64\qemu-system-x86_64.exe'
    Get-CimInstance Win32_Process -Filter "Name='emulator.exe' OR Name='qemu-system-x86_64.exe'" |
        Where-Object {
            $_.ExecutablePath -in @($emulator, $machine) -and
            $_.CommandLine -match '(?:^|\s)-avd\s+(?:"BathysControl"|BathysControl)(?=\s|$)'
        }
}

function Get-ProjectBridge {
    $bridgeScript = Join-Path $PSScriptRoot 'bathys_app_bridge.py'
    $pythonExe = Join-Path $runtime 'python\tools\python.exe'
    Get-CimInstance Win32_Process -Filter "Name='python.exe'" |
        Where-Object {
            $_.ExecutablePath -ieq $pythonExe -and
            $_.CommandLine -and
            $_.CommandLine.IndexOf($bridgeScript, [StringComparison]::OrdinalIgnoreCase) -ge 0
        }
}

function Stop-ProjectBridge {
    foreach ($proc in @(Get-ProjectBridge)) {
        try { Stop-Process -Id $proc.ProcessId -Force -ErrorAction SilentlyContinue } catch {}
    }
}

function Get-ProjectAudio {
    $scrcpyRoot = Join-Path $runtime 'scrcpy'
    Get-CimInstance Win32_Process -Filter "Name='scrcpy.exe'" |
        Where-Object {
            $_.ExecutablePath -and
            $_.ExecutablePath.StartsWith($scrcpyRoot, [StringComparison]::OrdinalIgnoreCase)
        }
}

function Stop-ProjectAudio {
    foreach ($proc in @(Get-ProjectAudio)) {
        try { Stop-Process -Id $proc.ProcessId -Force -ErrorAction SilentlyContinue } catch {}
    }
}

function Get-ProjectGuide {
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object {
            $_.ProcessId -ne $PID -and
            $_.CommandLine -and
            $_.CommandLine -match 'BathysPortable\.ps1"?\s+-Action\s+ShowFirstRunGuide(?:\s|$)'
        }
}

function Stop-FirstRunGuide {
    foreach ($proc in @(Get-ProjectGuide)) {
        try { Stop-Process -Id $proc.ProcessId -Force -ErrorAction SilentlyContinue } catch {}
    }
}

function Start-FirstRunGuide {
    if (@(Get-ProjectGuide).Count -gt 0) { return }
    $args = @(
        '-NoProfile',
        '-STA',
        '-ExecutionPolicy', 'Bypass',
        '-WindowStyle', 'Hidden',
        '-File', "`"$PSCommandPath`"",
        '-Action', 'ShowFirstRunGuide'
    )
    Start-Process -FilePath 'powershell.exe' -ArgumentList $args -WindowStyle Hidden | Out-Null
}

function Start-ProjectAudio([string]$Serial) {
    $scrcpyRoot = Join-Path $runtime 'scrcpy'
    if (-not (Test-Path -LiteralPath $scrcpyRoot)) { return }
    $scrcpyExe = Get-ChildItem -LiteralPath $scrcpyRoot -Filter 'scrcpy.exe' -Recurse -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty FullName
    if (-not $scrcpyExe) { return }

    $existing = @(Get-ProjectAudio)
    if ($existing.Count -gt 0) {
        $sameSerial = @($existing | Where-Object { $_.CommandLine -match "-s\s+$([regex]::Escape($Serial))(?:\s|$)" })
        if ($sameSerial.Count -gt 0 -and $existing.Count -eq $sameSerial.Count) { return }
        Stop-ProjectAudio
    }

    $stateDir = Join-Path $runtime 'bridge'
    New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
    $outLog = Join-Path $stateDir 'audio.log'
    $errLog = Join-Path $stateDir 'audio.err.log'
    Remove-Item -LiteralPath $outLog, $errLog -Force -ErrorAction SilentlyContinue

    $prevAdbEnv = $env:ADB
    try {
        $env:ADB = $adb
        $args = @(
            '-s', $Serial,
            '--no-video',
            '--no-window',
            '--no-control',
            '--audio-source=playback',
            '--audio-codec=raw',
            '--audio-buffer=180',
            '--audio-output-buffer=20'
        )
        $audioProc = Start-Process -FilePath $scrcpyExe -ArgumentList $args -WindowStyle Hidden -PassThru -RedirectStandardOutput $outLog -RedirectStandardError $errLog
        try {
            if ($audioProc -and -not $audioProc.HasExited) {
                $audioProc.PriorityClass = 'AboveNormal'
            }
        } catch {}
    } finally {
        $env:ADB = $prevAdbEnv
    }
}

function Wait-ProjectBridgeReady {
    $outLog = Join-Path $runtime 'bridge\bridge.log'
    if (@(Get-ProjectBridge).Count -eq 0) { return }
    $readyUntil = [DateTime]::UtcNow.AddSeconds(20)
    while ([DateTime]::UtcNow -lt $readyUntil) {
        if ((Test-Path -LiteralPath $outLog) -and (Select-String -LiteralPath $outLog -SimpleMatch 'Bridge ready' -Quiet -ErrorAction SilentlyContinue)) {
            return
        }
        if (@(Get-ProjectBridge).Count -eq 0) { return }
        Start-Sleep -Milliseconds 150
    }
}

function Start-ProjectBridge {
    param([switch]$NoWaitReady)
    $pythonExe = Join-Path $runtime 'python\tools\python.exe'
    $bridgeScript = Join-Path $PSScriptRoot 'bathys_app_bridge.py'
    $modules = Join-Path $runtime 'diagnostics\bleak'
    $stateDir = Join-Path $runtime 'bridge'
    $discovery = Join-Path $env:LOCALAPPDATA 'Temp\netsim.ini'
    if (-not (Test-Path -LiteralPath $pythonExe) -or -not (Test-Path -LiteralPath $bridgeScript)) {
        return
    }

    $port = $null
    $waitUntil = [DateTime]::UtcNow.AddSeconds(20)
    while ([DateTime]::UtcNow -lt $waitUntil) {
        if (Test-Path -LiteralPath $discovery) {
            $line = Select-String -LiteralPath $discovery -Pattern '^grpc\.port=(\d+)$' -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($line) {
                $candidatePort = [int]$line.Matches[0].Groups[1].Value
                $listeners = @(Get-NetTCPConnection -LocalPort $candidatePort -State Listen -ErrorAction SilentlyContinue)
                if (($listeners | Where-Object LocalAddress -EQ '127.0.0.1') -and
                    -not ($listeners | Where-Object { $_.LocalAddress -notin @('127.0.0.1', '::1') })) {
                    $port = $candidatePort
                    break
                }
            }
        }
        Start-Sleep -Milliseconds 150
    }
    if (-not $port) { return }

    $existing = @(Get-ProjectBridge)
    if ($existing.Count -gt 0) {
        $samePort = @($existing | Where-Object { $_.CommandLine -match "--port\s+$port(?:\s|$)" })
        if ($samePort.Count -gt 0 -and $existing.Count -eq $samePort.Count) { return }
        Stop-ProjectBridge
    }

    New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
    $outLog = Join-Path $stateDir 'bridge.log'
    $errLog = Join-Path $stateDir 'bridge.err.log'
    Remove-Item -LiteralPath $outLog, $errLog -Force -ErrorAction SilentlyContinue

    $args = @(
        '-s', '-B', "`"$bridgeScript`"",
        '--packages', "`"$modules`"",
        '--port', $port,
        '--seconds', '0',
        '--state-dir', "`"$stateDir`""
    )
    $proc = Start-Process -FilePath $pythonExe -ArgumentList $args -WindowStyle Hidden -PassThru -RedirectStandardOutput $outLog -RedirectStandardError $errLog

    if (-not $NoWaitReady) {
        $readyUntil = [DateTime]::UtcNow.AddSeconds(20)
        while ([DateTime]::UtcNow -lt $readyUntil) {
            if ($proc.HasExited) { break }
            if ((Test-Path -LiteralPath $outLog) -and (Select-String -LiteralPath $outLog -SimpleMatch 'Bridge ready' -Quiet -ErrorAction SilentlyContinue)) {
                break
            }
            Start-Sleep -Milliseconds 150
        }
    }
}

function Read-GuestScreen([string]$Serial) {
    try {
        $xmlText = (& $adb -P 5038 -s $Serial exec-out uiautomator dump /dev/tty 2>$null) -join "`n"
        $start = $xmlText.IndexOf('<?xml')
        $end = $xmlText.LastIndexOf('</hierarchy>')
        if ($start -lt 0 -or $end -lt 0) { return $null }
        return [xml]($xmlText.Substring($start, $end + 12 - $start))
    } catch {
        return $null
    }
}

function Tap-GuestNode([string]$Serial, $Node) {
    if (-not $Node -or $Node.bounds -notmatch '^\[(\d+),(\d+)\]\[(\d+),(\d+)\]$') { return $false }
    $x = [int](([int]$Matches[1] + [int]$Matches[3]) / 2)
    $y = [int](([int]$Matches[2] + [int]$Matches[4]) / 2)
    & $adb -P 5038 -s $Serial shell input tap $x $y 2>$null | Out-Null
    return $true
}

function Get-GuestNodesByText([xml]$Doc, [string[]]$Text) {
    if (-not $Doc) { return @() }
    return @($Doc.SelectNodes('//node') |
        Where-Object { $_.text -cin $Text -or $_.'content-desc' -cin $Text })
}

function Tap-GuestText([string]$Serial, [string[]]$Text, $Doc = $null) {
    if (-not $Doc) { $Doc = Read-GuestScreen $Serial }
    if (-not $Doc) { return $false }
    $node = Get-GuestNodesByText $Doc $Text | Select-Object -First 1
    return (Tap-GuestNode $Serial $node)
}

function Test-BathysHfpConnected([string]$Serial) {
    $dump = (& $adb -P 5038 -s $Serial shell dumpsys bluetooth_manager 2>$null) -join "`n"
    return ($dump -match 'StateMachine: name=HeadsetStateMachine state=Connected')
}

function Ensure-BathysGuestPairedAndConnected([string]$Serial) {
    $prevErrorAction = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $bridgeLog = Join-Path $runtime 'bridge\bridge.log'
        if (-not (Test-Path -LiteralPath $bridgeLog)) { return }
        $readyLine = Select-String -LiteralPath $bridgeLog -Pattern 'Bridge ready \(virtual Classic=([0-9A-Fa-f:]+)\)' -ErrorAction SilentlyContinue | Select-Object -Last 1
        if (-not $readyLine) { return }
        $virtualAddress = $readyLine.Matches[0].Groups[1].Value

        $btDump = (& $adb -P 5038 -s $Serial shell dumpsys bluetooth_manager 2>$null) -join "`n"
        $isBonded = $btDump -match ([regex]::Escape($virtualAddress) + '.*Focal Bathys')
        if ($isBonded -and ($btDump -match 'StateMachine: name=HeadsetStateMachine state=Connected')) { return }

        # If already bonded, wait briefly in case Android's native boot auto-connect is finishing HFP SLC
        if ($isBonded) {
            $nativeDeadline = [DateTime]::UtcNow.AddSeconds(5)
            while ([DateTime]::UtcNow -lt $nativeDeadline) {
                if (Test-BathysHfpConnected $Serial) { return }
                Start-Sleep -Milliseconds 400
            }
        }

        & $adb -P 5038 -s $Serial shell am task lock stop 2>$null | Out-Null
        & $adb -P 5038 -s $Serial shell am start -a android.settings.BLUETOOTH_SETTINGS 2>&1 | Out-Null

        if (-not $isBonded) {
            $pairNewLabels = @('Pair new device', '새 기기 페어링', '新しいデバイスとペア設定する', 'Associer un nouvel appareil', 'Neues Gerät koppeln')
            $pairConfirmLabels = @('Pair', '페어링', 'ペア設定', 'Associer', 'Koppeln')

            $pairNewTapped = $false
            $pairNewDeadline = [DateTime]::UtcNow.AddSeconds(10)
            while ([DateTime]::UtcNow -lt $pairNewDeadline) {
                if (Tap-GuestText $Serial $pairNewLabels) {
                    $pairNewTapped = $true
                    break
                }
                Start-Sleep -Milliseconds 500
            }

            if ($pairNewTapped) {
                $bathysTapped = $false
                $scanDeadline = [DateTime]::UtcNow.AddSeconds(15)
                while ([DateTime]::UtcNow -lt $scanDeadline) {
                    if (Tap-GuestText $Serial 'Focal Bathys') {
                        $bathysTapped = $true
                        break
                    }
                    Start-Sleep -Seconds 1
                }

                if ($bathysTapped) {
                    $confirmDeadline = [DateTime]::UtcNow.AddSeconds(10)
                    while ([DateTime]::UtcNow -lt $confirmDeadline) {
                        if (Tap-GuestText $Serial $pairConfirmLabels) { break }
                        Start-Sleep -Milliseconds 500
                    }
                }
            }
        } else {
            $bondedBathysMatches = [regex]::Matches($btDump, '([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}\s+\[[^\]]+\].*Focal Bathys')
            $bondedBathysCount = @($bondedBathysMatches | ForEach-Object { $_.Value.Substring(0, 17).ToUpperInvariant() } | Select-Object -Unique).Count
            if ($bondedBathysCount -lt 1) { $bondedBathysCount = 1 }

            $seeAllLabels = @('See all', '모두 보기', 'すべて表示', 'Tout afficher', 'Alle ansehen')
            $disconnectLabels = @('Disconnect', '연결 해제', '切断', 'Déconnecter', 'Trennen')
            $connectLabels = @('Connect', '연결', '接続', 'Connecter', 'Verbinden')

            $doc = $null
            $nodes = @()
            $usedSeeAll = $false
            $listDeadline = [DateTime]::UtcNow.AddSeconds(8)
            while ([DateTime]::UtcNow -lt $listDeadline) {
                if (Test-BathysHfpConnected $Serial) { return }
                $doc = Read-GuestScreen $Serial
                if ($doc) {
                    $nodes = @(Get-GuestNodesByText $doc @('Focal Bathys'))
                    $seeAllNodes = @(Get-GuestNodesByText $doc $seeAllLabels)
                    if ($nodes.Count -gt 0 -or $seeAllNodes.Count -gt 0) { break }
                }
                Start-Sleep -Milliseconds 500
            }

            if ($doc -and ($nodes.Count -lt $bondedBathysCount -or $nodes.Count -eq 0)) {
                if (Tap-GuestText $Serial $seeAllLabels $doc) {
                    $usedSeeAll = $true
                    Start-Sleep -Seconds 1
                    $doc = Read-GuestScreen $Serial
                    $nodes = @(Get-GuestNodesByText $doc @('Focal Bathys'))
                }
            }

            for ($idx = 0; $idx -lt $nodes.Count; $idx++) {
                if (Test-BathysHfpConnected $Serial) { return }
                [void](Tap-GuestNode $Serial $nodes[$idx])
                Start-Sleep -Milliseconds 900
                if (Test-BathysHfpConnected $Serial) { return }

                $detailDoc = Read-GuestScreen $Serial
                if ($detailDoc) {
                    if (Tap-GuestText $Serial $disconnectLabels $detailDoc) {
                        Start-Sleep -Seconds 1
                        Tap-GuestText $Serial $connectLabels | Out-Null
                    } else {
                        [void](Tap-GuestText $Serial $connectLabels $detailDoc)
                    }
                }

                $tryDeadline = [DateTime]::UtcNow.AddSeconds(5)
                while ([DateTime]::UtcNow -lt $tryDeadline) {
                    if (Test-BathysHfpConnected $Serial) { return }
                    Start-Sleep -Milliseconds 400
                }

                if ($idx + 1 -lt $nodes.Count) {
                    & $adb -P 5038 -s $Serial shell am start -a android.settings.BLUETOOTH_SETTINGS 2>&1 | Out-Null
                    Start-Sleep -Milliseconds 900
                    if ($usedSeeAll) {
                        [void](Tap-GuestText $Serial $seeAllLabels)
                        Start-Sleep -Milliseconds 900
                    }
                    $doc = Read-GuestScreen $Serial
                    $nodes = @(Get-GuestNodesByText $doc @('Focal Bathys'))
                }
            }
        }

        # Block until Android reports HFP HeadsetStateMachine is fully Connected (SLC complete)
        $connectDeadline = [DateTime]::UtcNow.AddSeconds(20)
        while ([DateTime]::UtcNow -lt $connectDeadline) {
            if (Test-BathysHfpConnected $Serial) {
                break
            }
            Start-Sleep -Milliseconds 400
        }
    } finally {
        $ErrorActionPreference = $prevErrorAction
    }
}

function Center-EmulatorWindow([IntPtr]$Handle) {
    if ($Handle -eq [IntPtr]::Zero) { return }
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
        if (-not ('BathysWin32.WindowHelper' -as [type])) {
            Add-Type -Namespace BathysWin32 -Name WindowHelper -MemberDefinition @'
[System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool GetWindowRect(System.IntPtr hWnd, out RECT lpRect);
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool SetWindowPos(System.IntPtr hWnd, System.IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool SetProcessDpiAwarenessContext(System.IntPtr value);
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool ShowWindow(System.IntPtr hWnd, int nCmdShow);
'@
        }
        [void][BathysWin32.WindowHelper]::SetProcessDpiAwarenessContext([IntPtr](-4))
        $rect = New-Object BathysWin32.WindowHelper+RECT
        if (-not [BathysWin32.WindowHelper]::GetWindowRect($Handle, [ref]$rect)) { return }
        $w = $rect.Right - $rect.Left
        $h = $rect.Bottom - $rect.Top
        if ($w -le 0 -or $h -le 0) { return }

        $wa = [System.Windows.Forms.Screen]::FromPoint([System.Windows.Forms.Cursor]::Position).WorkingArea
        $maxH = $wa.Height - 96
        $newW = $w
        $newH = $h
        $flags = [uint32]0x0044 # SWP_NOZORDER | SWP_SHOWWINDOW
        if ($h -gt $maxH -and $maxH -gt 300) {
            $ratio = $maxH / [double]$h
            $newH = [int]$maxH
            $newW = [int][Math]::Round($w * $ratio)
        } else {
            $flags = $flags -bor [uint32]0x0001 # SWP_NOSIZE
        }
        $x = [int]($wa.Left + ($wa.Width - $newW) / 2)
        $y = [int][Math]::Max($wa.Top + 48, $wa.Top + ($wa.Height - $newH) / 2)
        [void][BathysWin32.WindowHelper]::SetWindowPos($Handle, [IntPtr]::Zero, $x, $y, $newW, $newH, $flags)
    } catch {}
}

function Set-EmulatorWindowVisible([IntPtr]$Handle, [bool]$Visible) {
    if ($Handle -eq [IntPtr]::Zero) { return }
    try {
        Center-EmulatorWindow ([IntPtr]::Zero)
        if (-not ('BathysWin32.WindowHelper' -as [type])) {
            Add-Type -Namespace BathysWin32 -Name WindowHelper -MemberDefinition @'
[System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool GetWindowRect(System.IntPtr hWnd, out RECT lpRect);
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool SetWindowPos(System.IntPtr hWnd, System.IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool SetProcessDpiAwarenessContext(System.IntPtr value);
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool ShowWindow(System.IntPtr hWnd, int nCmdShow);
'@
        }
        [void][BathysWin32.WindowHelper]::ShowWindow($Handle, $(if ($Visible) { 5 } else { 0 }))
    } catch {}
}

function Pin-BathysApp([string]$Serial) {
    $prevErrorAction = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $adb -P 5038 -s $Serial shell settings put system lock_to_app_enabled 1 2>$null | Out-Null
        $line = & $adb -P 5038 -s $Serial shell dumpsys activity recents 2>$null |
            Select-String 'Task\{[0-9a-f]+\s+#(\d+).*com\.naimaudio\.naim\.std' |
            Select-Object -First 1
        if ($line -and $line.Line -match 'Task\{[0-9a-f]+\s+#(\d+)') {
            & $adb -P 5038 -s $Serial shell am task lock $Matches[1] 2>$null | Out-Null
        }
    } finally {
        $ErrorActionPreference = $prevErrorAction
    }
}

function Open-BathysApp([string]$Serial) {
    $package = 'com.naimaudio.naim.std'
    $component = 'com.naimaudio.naim.std/com.naimaudio.nstream.LaunchActivity'
    $prevErrorAction = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        # Disable Android transition animations once for snappy UI switching on every user's PC
        & $adb -P 5038 -s $Serial shell "settings put global window_animation_scale 0; settings put global transition_animation_scale 0; settings put global animator_duration_scale 0; settings put system sound_effects_enabled 0; settings put system lockscreen_sounds_enabled 0; cmd media_session volume --stream 3 --set 15" 2>$null | Out-Null
        $out = (& $adb -P 5038 -s $Serial shell am start -W -f 0x10200000 -n $component 2>&1) -join "`n"
        $launchCode = $LASTEXITCODE
        $appNotInstalled = ($launchCode -ne 0 -or $out -match 'Error type 3|does not exist')
        if ($appNotInstalled) {
            & $adb -P 5038 -s $Serial shell am start -W -a android.intent.action.VIEW -d "market://details?id=$package" -p com.android.vending 2>&1 | Out-Null
            $launchCode = $LASTEXITCODE
        } elseif ($out -match 'Warning: Activity not started') {
            & $adb -P 5038 -s $Serial shell monkey -p $package -c android.intent.category.LAUNCHER 1 2>&1 | Out-Null
        }
        # Keep app unpinned so Focal/Mimi OAuth browser login and Bluetooth settings are never blocked.
    } finally {
        $ErrorActionPreference = $prevErrorAction
    }
    if ($launchCode) { throw 'Could not launch the official app or its Play Store listing.' }

    $window = Get-Process | Where-Object { $_.MainWindowTitle -like "*Android Emulator - ${avdName}:*" } | Select-Object -First 1
    if ($window) {
        Center-EmulatorWindow $window.MainWindowHandle
        Set-EmulatorWindowVisible $window.MainWindowHandle $true
        (New-Object -ComObject WScript.Shell).AppActivate($window.Id) | Out-Null
    }
    if ($appNotInstalled) {
        Start-FirstRunGuide
    }
}

switch ($Action) {
    'Check' {
        [pscustomobject]@{
            Project = $PSScriptRoot
            Java = $java.FullName
            SdkManager = Test-Path -LiteralPath $sdkManager
            Emulator = Test-Path -LiteralPath $emulator
            Adb = Test-Path -LiteralPath $adb
            Avd = (Test-Path -LiteralPath $avdIni) -and (Test-Path -LiteralPath $avdData -PathType Container)
        } | Format-List
        if (Test-Path -LiteralPath $emulator) {
            & (Join-Path $sdk 'emulator\emulator-check.exe') accel
            if ($LASTEXITCODE) { throw 'The Android Emulator hardware acceleration check failed.' }
        }
    }
    'InstallAndroid' {
        if (-not (Test-Path -LiteralPath $sdkManager)) {
            throw 'Android command-line tools are missing. Run Setup-FirstTime.cmd first.'
        }
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            if ($sdkManager -ieq $sdkManagerExe) {
                foreach ($package in @('platform-tools', 'emulator', $image)) {
                    & $sdkManager --no-metrics "--sdk=$sdk" sdk install $package
                    if ($LASTEXITCODE) { throw "Android SDK installation failed for $package." }
                }
            } else {
                1..30 | ForEach-Object { 'y' } | & $sdkManager "--sdk_root=$sdk" --licenses *> $null
                & $sdkManager "--sdk_root=$sdk" 'platform-tools' 'emulator' $image
                $rc = $LASTEXITCODE
                if ($rc) { throw 'Android SDK installation failed via sdkmanager.' }
            }
        } finally {
            $ErrorActionPreference = $prevEap
        }
        if (-not (Test-Path -LiteralPath $emulator) -or
            -not (Test-Path -LiteralPath $adb) -or
            -not (Test-Path -LiteralPath (Join-Path $sdk 'system-images\android-35\google_apis_playstore\x86_64\system.img'))) {
            throw 'Android packages are incomplete. Review the SDK manager messages and accepted licenses.'
        }
    }
    'CreateAvd' {
        if (-not (Test-Path -LiteralPath $avdIni) -and -not (Test-Path -LiteralPath $avdData)) {
            $prevEap = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            try {
                if (Test-Path -LiteralPath $avdManager) {
                    'no' | & (Join-Path $env:JAVA_HOME 'bin\java.exe') "-Dcom.android.sdkmanager.toolsdir=$(Split-Path -Parent $tools)" -cp $avdManager com.android.sdklib.tool.AvdManagerCli create avd --name $avdName --package $image --device pixel_7 --path $avdData
                    $rc = $LASTEXITCODE
                } elseif (Test-Path -LiteralPath $avdManagerBat) {
                    'no' | & $avdManagerBat create avd --force --name $avdName --package $image --device pixel_7 --path $avdData
                    $rc = $LASTEXITCODE
                } else {
                    throw 'Android avdmanager is missing. Run Setup-FirstTime.cmd first.'
                }
            } finally {
                $ErrorActionPreference = $prevEap
            }
            if ($rc) { throw 'Project AVD creation failed.' }
            $avdConfig = Join-Path $avdData 'config.ini'
            $configuration = Get-Content -Raw -LiteralPath $avdConfig -Encoding UTF8
            $configuration = [regex]::Replace($configuration, '(?m)^hw\.keyboard=no\r?$', 'hw.keyboard=yes')
            foreach ($setting in @(
                @{ Key = 'hw.ramSize'; Value = '3G' },
                @{ Key = 'hw.gpu.enabled'; Value = 'yes' },
                @{ Key = 'hw.gpu.mode'; Value = 'auto' }
            )) {
                $pattern = "(?m)^$([regex]::Escape($setting.Key))=.*\r?$"
                $replacement = "$($setting.Key)=$($setting.Value)"
                if ($configuration -match $pattern) {
                    $configuration = [regex]::Replace($configuration, $pattern, $replacement)
                } else {
                    $configuration = $configuration.TrimEnd() + "`n$replacement`n"
                }
            }
            [IO.File]::WriteAllText($avdConfig, $configuration, [Text.UTF8Encoding]::new($false))
        }
        Repair-AvdLocation
    }
    'ProbeController' {
        $python = Join-Path $runtime 'python\tools\python.exe'
        if (-not (Test-Path -LiteralPath $python)) { throw 'The project-local Bumble runtime is missing.' }
        & $python -I -m bumble.apps.usb_probe --hci-only
        if ($LASTEXITCODE) { throw 'Bluetooth HCI device enumeration failed.' }
    }
    'OpenFocal' {
        $serial = Get-BathysSerial
        if (-not $serial) { throw 'Start the BathysControl AVD first and wait for Android to boot.' }
        Open-BathysApp $serial
    }
    'StartFocal' {
        Repair-AvdLocation
        Remove-Item -LiteralPath (Join-Path $runtime 'bridge\bridge-error.txt') -Force -ErrorAction SilentlyContinue
        if (-not (Test-Path -LiteralPath $emulator)) { throw 'Run InstallAndroid first.' }

        $launcherMutex = [Threading.Mutex]::new($false, 'Local\BathysControlLauncher')
        $ownsLauncherMutex = $false
        try {
            try { $ownsLauncherMutex = $launcherMutex.WaitOne(0) }
            catch [Threading.AbandonedMutexException] { $ownsLauncherMutex = $true }
            if (-not $ownsLauncherMutex) { return }

            $serial = Get-BathysSerial
            if (-not $serial) {
                Stop-ProjectAudio
                Stop-ProjectBridge
                Set-LauncherStage 15 (StageMsg '에뮬레이터 시작 중…' 'エミュレーターを起動中…' 'Démarrage de l''émulateur…' 'Emulator wird gestartet…' 'Starting emulator…')
                if (-not @(Get-ProjectEmulator).Count) {
                    Get-ChildItem -LiteralPath $avdData -Filter '*.lock' -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
                }
                $log = Join-Path $runtime 'android-launch.log'
                $bootProcess = Start-Process -FilePath $emulator -ArgumentList @('-avd', $avdName, '-no-audio', '-no-snapshot-load', '-no-snapshot-save', '-no-boot-anim', '-no-metrics', '-camera-back', 'none', '-camera-front', 'none') -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError "$log.err" -PassThru
            }
            $deadline = [DateTime]::UtcNow.AddMinutes(3)
            $bridgeStarted = $false
            $bootStageSet = $false
            $hiddenHandle = [IntPtr]::Zero
            $isFreshBoot = ($null -ne $bootProcess)
            try {
                do {
                    if ($isFreshBoot -and $hiddenHandle -eq [IntPtr]::Zero) {
                        $emuWin = Get-Process | Where-Object { $_.MainWindowTitle -like "*Android Emulator - ${avdName}:*" -and $_.MainWindowHandle -ne [IntPtr]::Zero } | Select-Object -First 1
                        if ($emuWin) {
                            $hiddenHandle = $emuWin.MainWindowHandle
                            Set-EmulatorWindowVisible $hiddenHandle $false
                        }
                    }
                    if (-not $bridgeStarted -and (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA 'Temp\netsim.ini'))) {
                        Set-LauncherStage 35 (StageMsg '블루투스 중계기 준비 중…' 'Bluetooth中継器を準備中…' 'Préparation du relais Bluetooth…' 'Bluetooth-Relay wird vorbereitet…' 'Preparing Bluetooth relay…')
                        Start-ProjectBridge -NoWaitReady
                        $bridgeStarted = $true
                        Set-LauncherStage 55 (StageMsg 'Android 부팅 완료 대기 중…' 'Androidの起動完了を待機中…' 'Attente du démarrage d''Android…' 'Warten auf Android-Start…' 'Waiting for Android to boot…')
                        $bootStageSet = $true
                    }
                    if (-not $serial) { $serial = Get-BathysSerial }
                    if ($serial -and -not $bootStageSet -and $bridgeStarted) {
                        Set-LauncherStage 60 (StageMsg 'Android 부팅 완료 대기 중…' 'Androidの起動完了を待機中…' 'Attente du démarrage d''Android…' 'Warten auf Android-Start…' 'Waiting for Android to boot…')
                        $bootStageSet = $true
                    }
                    if ($serial -and (Test-GuestBootCompleted $serial)) {
                        if (-not $bridgeStarted) {
                            Set-LauncherStage 45 (StageMsg '블루투스 중계기 준비 중…' 'Bluetooth中継器を準備中…' 'Préparation du relais Bluetooth…' 'Bluetooth-Relay wird vorbereitet…' 'Preparing Bluetooth relay…')
                            Start-ProjectBridge
                            $bridgeStarted = $true
                        } else {
                            Wait-ProjectBridgeReady
                        }
                        Set-LauncherStage 75 (StageMsg 'Bathys 블루투스 연결 중…' 'BathysにBluetooth接続中…' 'Connexion Bluetooth au Bathys…' 'Bluetooth-Verbindung zum Bathys…' 'Connecting Bathys over Bluetooth…')
                        Ensure-BathysGuestPairedAndConnected $serial
                        Set-LauncherStage 90 (StageMsg '공식 앱 및 Bathys 화면 여는 중…' '公式アプリとBathys画面を開いています…' 'Ouverture de l''application officielle…' 'Offizielle App wird geöffnet…' 'Opening official app and Bathys…')
                        Open-BathysApp $serial
                        Start-ProjectAudio $serial
                        $tileDeadline = [DateTime]::UtcNow.AddSeconds(5)
                        while ([DateTime]::UtcNow -lt $tileDeadline) {
                            $doc = Read-GuestScreen $serial
                            if ($doc -and ($doc.SelectNodes('//node[@text="My Devices"]').Count -gt 0)) {
                                if (Tap-GuestText $serial 'Focal Bathys' $doc) { break }
                            }
                            Start-Sleep -Milliseconds 400
                        }
                        Set-LauncherStage 100 (StageMsg '공식 앱 실행 중' '公式アプリ実行中' 'Application officielle en cours' 'Offizielle App läuft' 'Official app running')
                        return
                    }
                    if ($bootProcess -and $bootProcess.HasExited) { throw 'The Android Emulator stopped. See .runtime\android-launch.log.' }
                    if ($isFreshBoot -and $hiddenHandle -eq [IntPtr]::Zero) {
                        Start-Sleep -Milliseconds 100
                    } else {
                        Start-Sleep -Milliseconds 500
                    }
                } while ([DateTime]::UtcNow -lt $deadline)
                throw 'Android did not finish booting within three minutes.'
            } finally {
                if ($hiddenHandle -ne [IntPtr]::Zero) {
                    Center-EmulatorWindow $hiddenHandle
                    Set-EmulatorWindowVisible $hiddenHandle $true
                }
            }
        } finally {
            if ($ownsLauncherMutex) { $launcherMutex.ReleaseMutex() }
            $launcherMutex.Dispose()
        }
    }
    'StopFocal' {
        Stop-FirstRunGuide
        Stop-ProjectAudio
        Stop-ProjectBridge
        if (-not @(Get-ProjectEmulator).Count) {
            if (Test-Path -LiteralPath $adb) { & $adb -P 5038 kill-server 2>$null | Out-Null }
            return
        }

        $serial = Get-BathysSerial
        $gracefulRequested = $false
        if ($serial) {
            $consolePort = [int]($serial -replace '^emulator-', '')
            $projectProcesses = @(Get-ProjectEmulator)
            $consoleOwners = Get-NetTCPConnection -LocalPort $consolePort -State Listen -ErrorAction SilentlyContinue |
                Select-Object -ExpandProperty OwningProcess -Unique
            if ($consoleOwners | Where-Object { $_ -in $projectProcesses.ProcessId }) {
                & $adb -P 5038 -s $serial emu kill 2>$null | Out-Null
                if ($LASTEXITCODE -eq 0) {
                    $gracefulRequested = $true
                }
            }
        }

        if ($gracefulRequested) {
            $deadline = [DateTime]::UtcNow.AddSeconds(15)
            while ([DateTime]::UtcNow -lt $deadline) {
                if (-not @(Get-ProjectEmulator).Count) {
                    & $adb -P 5038 kill-server 2>$null | Out-Null
                    return
                }
                Start-Sleep -Milliseconds 400
            }
        }

        foreach ($proc in @(Get-ProjectEmulator)) {
            Stop-Process -Id $proc.ProcessId -Force -ErrorAction SilentlyContinue
        }
        $forceDeadline = [DateTime]::UtcNow.AddSeconds(5)
        while ([DateTime]::UtcNow -lt $forceDeadline) {
            if (-not @(Get-ProjectEmulator).Count) {
                if (Test-Path -LiteralPath $adb) { & $adb -P 5038 kill-server 2>$null | Out-Null }
                return
            }
            Start-Sleep -Milliseconds 250
        }
        throw 'BathysControl has not exited after the shutdown request.'
    }
    'RestartBridge' {
        Remove-Item -LiteralPath (Join-Path $runtime 'bridge\bridge-error.txt') -Force -ErrorAction SilentlyContinue
        Stop-ProjectBridge
        Start-ProjectBridge
        if (@(Get-ProjectBridge).Count -eq 0) {
            throw (StageMsg '블루투스 중계기를 다시 시작하지 못했습니다. (.runtime\bridge\bridge.err.log 확인)' 'Bluetooth中継器を再起動できませんでした。(.runtime\bridge\bridge.err.log を確認)' 'Impossible de redémarrer le relais Bluetooth. (Voir .runtime\bridge\bridge.err.log)' 'Bluetooth-Relay konnte nicht neu gestartet werden. (Siehe .runtime\bridge\bridge.err.log)' 'Failed to restart Bluetooth relay. (See .runtime\bridge\bridge.err.log)')
        }
        $serial = Get-BathysSerial
        if ($serial) {
            Ensure-BathysGuestPairedAndConnected $serial
        }
    }
    'StartAppTest' {
        Repair-AvdLocation
        if (-not (Test-Path -LiteralPath $emulator)) { throw 'Run InstallAndroid first.' }
        $arguments = @('-avd', $avdName, '-no-snapshot-load', '-no-snapshot-save')
        if ($Headless) { $arguments += @('-no-window', '-gpu', 'software', '-no-audio') }
        & $emulator @arguments
        if ($LASTEXITCODE) { throw 'Android Emulator exited with an error.' }
    }
    'ShowFirstRunGuide' {
        Add-Type -AssemblyName System.Windows.Forms
        Add-Type -AssemblyName System.Drawing
        [System.Windows.Forms.Application]::EnableVisualStyles()

        $bg = [System.Drawing.Color]::FromArgb(24, 26, 31)
        $cardBg = [System.Drawing.Color]::FromArgb(35, 38, 46)
        $fg = [System.Drawing.Color]::FromArgb(243, 244, 246)
        $muted = [System.Drawing.Color]::FromArgb(209, 213, 219)
        $accent = [System.Drawing.Color]::FromArgb(147, 197, 253)

        $formTitle = StageMsg 'Focal & Naim 첫 실행 가이드' 'Focal & Naim 初回ガイド' 'Focal & Naim - Guide initial' 'Focal & Naim - Startguide' 'Focal & Naim First-Run Guide'
        $headerText = StageMsg '처음 한 번만 따라 해 주세요' '初回のみ以下の手順で設定してください' 'Première configuration unique' 'Einmalige Ersteinrichtung' 'One-time first-run setup'
        $stepsText = StageMsg `
            "1. 열린 Google Play 스토어에 로그인한 뒤`r`n   'Focal & Naim' 공식 앱을 검색해 설치하세요.`r`n`r`n2. 설치 후 앱을 한 번 열어 약관 동의 및`r`n   블루투스(근처 기기) 권한을 허용하고,`r`n   [Skip] / [Use Existing Products](기존 제품 사용)를`r`n   눌러 메인 화면까지 들어가세요.`r`n`r`n3. 완료되면 에뮬레이터 창을 닫고(X), 바탕화면의`r`n   [Focal & Naim] 바로가기를 다시 실행하세요.`r`n   (설치 완료 후 다음 실행부터는 이 창이 뜨지 않습니다.)" `
            "1. 開いた Google Play ストアにログインし、`r`n   「Focal & Naim」公式アプリを検索してインストールしてください。`r`n`r`n2. インストール後にアプリを一度開き、利用規約と`r`n   Bluetooth(付近のデバイス)権限を許可して、`r`n   [Skip] / [Use Existing Products] を押して`r`n   メイン画面まで進んでください。`r`n`r`n3. 完了したらエミュレーターを閉じ(X)、デスクトップの`r`n   [Focal & Naim] ショートカットを再起動してください。`r`n   (次回起動以降は表示されません。)" `
            "1. Connectez-vous au Google Play Store, puis`r`n   recherchez et installez l'application officielle 'Focal & Naim'.`r`n`r`n2. Ouvrez l'app une fois, acceptez les conditions et`r`n   l'autorisation Bluetooth (appareils à proximité), puis`r`n   touchez [Skip] / [Use Existing Products]`r`n   jusqu'à l'écran principal.`r`n`r`n3. Fermez ensuite l'émulateur (X) et relancez le raccourci`r`n   [Focal & Naim] du Bureau.`r`n   (Ne s'affichera plus après l'installation.)" `
            "1. Melden Sie sich im Google Play Store an und`r`n   installieren Sie die offizielle App 'Focal & Naim'.`r`n`r`n2. Öffnen Sie die App einmal, akzeptieren Sie die Bedingungen`r`n   und Bluetooth-Berechtigung (Geräte in der Nähe) und wählen Sie`r`n   [Skip] / [Use Existing Products] bis zum Hauptbildschirm.`r`n`r`n3. Schließen Sie den Emulator (X) und starten Sie`r`n   [Focal & Naim] vom Desktop erneut.`r`n   (Erscheint ab dem nächsten Start nicht mehr.)" `
            "1. Sign in to the Google Play Store, then search for`r`n   and install the official 'Focal & Naim' app.`r`n`r`n2. Open the app once, accept the terms and Nearby Devices`r`n   (Bluetooth) permission, and tap [Skip] /`r`n   [Use Existing Products] to reach the main screen.`r`n`r`n3. Close the emulator window (X) and relaunch the`r`n   [Focal & Naim] Desktop shortcut.`r`n   (This guide won't appear again once installed.)"
        $closeLabel = StageMsg '닫기' '閉じる' 'Fermer' 'Schließen' 'Close'

        $form = New-Object System.Windows.Forms.Form
        $form.Text = $formTitle
        $form.ClientSize = New-Object System.Drawing.Size(390, 320)
        $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
        $form.MaximizeBox = $false
        $form.MinimizeBox = $true
        $form.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
        $form.BackColor = $bg
        $form.ForeColor = $fg
        $icoPath = Join-Path $runtime 'focal-naim.ico'
        if (Test-Path -LiteralPath $icoPath) {
            try { $form.Icon = New-Object System.Drawing.Icon($icoPath) } catch {}
        }

        $lblHead = New-Object System.Windows.Forms.Label
        $lblHead.Text = $headerText
        $lblHead.Font = New-Object System.Drawing.Font('Segoe UI', 11, [System.Drawing.FontStyle]::Bold)
        $lblHead.ForeColor = $accent
        $lblHead.Location = New-Object System.Drawing.Point(18, 16)
        $lblHead.Size = New-Object System.Drawing.Size(354, 26)
        $form.Controls.Add($lblHead)

        $card = New-Object System.Windows.Forms.Panel
        $card.BackColor = $cardBg
        $card.Location = New-Object System.Drawing.Point(16, 50)
        $card.Size = New-Object System.Drawing.Size(358, 210)
        $form.Controls.Add($card)

        $lblBody = New-Object System.Windows.Forms.Label
        $lblBody.Text = $stepsText
        $lblBody.Font = New-Object System.Drawing.Font('Segoe UI', 9.2)
        $lblBody.ForeColor = $muted
        $lblBody.Location = New-Object System.Drawing.Point(14, 12)
        $lblBody.Size = New-Object System.Drawing.Size(330, 186)
        $card.Controls.Add($lblBody)

        $btnClose = New-Object System.Windows.Forms.Button
        $btnClose.Text = $closeLabel
        $btnClose.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $btnClose.BackColor = [System.Drawing.Color]::FromArgb(55, 65, 81)
        $btnClose.ForeColor = $fg
        $btnClose.Location = New-Object System.Drawing.Point(284, 274)
        $btnClose.Size = New-Object System.Drawing.Size(90, 30)
        $btnClose.Add_Click({ $form.Close() })
        $form.Controls.Add($btnClose)

        # Position cleanly beside the emulator window if visible
        $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
        $posX = [Math]::Max($wa.Left + 16, $wa.Right - $form.Width - 28)
        $posY = $wa.Top + 60
        try {
            $emuWin = Get-Process | Where-Object { $_.MainWindowTitle -like "*Android Emulator - ${avdName}:*" -and $_.MainWindowHandle -ne [IntPtr]::Zero } | Select-Object -First 1
            if ($emuWin) {
                if (-not ('BathysWin32.WindowHelper' -as [type])) {
                    Add-Type -Namespace BathysWin32 -Name WindowHelper -MemberDefinition @'
[System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool GetWindowRect(System.IntPtr hWnd, out RECT lpRect);
'@
                }
                $r = New-Object BathysWin32.WindowHelper+RECT
                if ([BathysWin32.WindowHelper]::GetWindowRect($emuWin.MainWindowHandle, [ref]$r)) {
                    $candidateX = $r.Right + 16
                    if ($candidateX + $form.Width -le $wa.Right) {
                        $posX = $candidateX
                        $posY = [Math]::Max($wa.Top + 16, $r.Top)
                    } elseif ($r.Left - $form.Width - 16 -ge $wa.Left) {
                        $posX = $r.Left - $form.Width - 16
                        $posY = [Math]::Max($wa.Top + 16, $r.Top)
                    }
                }
            }
        } catch {}
        $form.Location = New-Object System.Drawing.Point($posX, $posY)

        # Auto-close guide once the project emulator exits after having started
        $sawEmulator = (@(Get-ProjectEmulator).Count -gt 0)
        $timer = New-Object System.Windows.Forms.Timer
        $timer.Interval = 2000
        $timer.Add_Tick({
            $running = (@(Get-ProjectEmulator).Count -gt 0)
            if ($running) { $script:guideSawEmu = $true }
            elseif ($script:guideSawEmu) {
                $timer.Stop()
                $form.Close()
            }
        })
        $script:guideSawEmu = $sawEmulator
        $timer.Start()

        $form.Add_Shown({
            try {
                if (-not ('BathysWin32.GuideWinHelper' -as [type])) {
                    Add-Type -Namespace BathysWin32 -Name GuideWinHelper -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool ShowWindow(System.IntPtr hWnd, int nCmdShow);
'@
                }
                [void][BathysWin32.GuideWinHelper]::ShowWindow($form.Handle, 5)
            } catch {}
            $form.Activate()
        })
        [void]$form.ShowDialog()
        $timer.Dispose()
        $form.Dispose()
    }
}
