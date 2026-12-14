#Requires -Version 5.1
param(
    [switch]$Update,
    [ValidateSet('Export','Import')][string]$Transfer
)

$ErrorActionPreference = 'Stop'
$Identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$Principal = [Security.Principal.WindowsPrincipal]::new($Identity)
if (-not $Principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $Arguments = '-NoLogo -NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $PSCommandPath
    if ($Update) { $Arguments += ' -Update' }
    if ($Transfer) { $Arguments += ' -Transfer ' + $Transfer }
    $Elevated = Start-Process (Join-Path $PSHOME 'powershell.exe') -Verb RunAs -ArgumentList $Arguments -Wait -PassThru
    exit $Elevated.ExitCode
}

$Name = 'LeanProSyntecFleet'
$InstallDir = Join-Path $env:ProgramFiles $Name
$Data = Join-Path $env:ProgramData $Name
$Bin = Join-Path $InstallDir 'LeanProSyntecFleet.exe'
$Config = Join-Path $Data 'settings\fleet.json'
$Service = Get-Service -Name $Name -ErrorAction SilentlyContinue

function New-PrivateDirectory([string]$Path, [bool]$Readable) {
    New-Item -ItemType Directory -Path $Path -Force | Out-Null
    $Acl = Get-Acl -LiteralPath $Path
    $Acl.SetAccessRuleProtection($true, $false)
    foreach ($Rule in @($Acl.Access)) { [void]$Acl.RemoveAccessRuleSpecific($Rule) }
    foreach ($Entry in @('S-1-5-18', 'S-1-5-19', 'S-1-5-32-544')) {
        $Sid = [Security.Principal.SecurityIdentifier]::new($Entry)
        $Acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($Sid, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow'))
    }
    if ($Readable) {
        $Users = [Security.Principal.SecurityIdentifier]::new('S-1-5-32-545')
        $Acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($Users, 'ReadAndExecute', 'ContainerInherit,ObjectInherit', 'None', 'Allow'))
    }
    Set-Acl -LiteralPath $Path -AclObject $Acl
}

function Install-VerifiedRuntime([string]$File, [string]$Arguments, [string]$Description) {
    if (-not (Test-Path -LiteralPath $File)) { throw "Добавьте установщик $Description в папку redist." }
    $Signature = Get-AuthenticodeSignature -LiteralPath $File
    if ($Signature.Status -ne 'Valid' -or $Signature.SignerCertificate.Subject -notmatch 'Microsoft') {
        throw "Windows не подтвердила подпись установщика $Description."
    }
    $Process = Start-Process -FilePath $File -ArgumentList $Arguments -Wait -PassThru
    if ($Process.ExitCode -in 1641,3010) { throw 'Перезагрузите Windows и снова запустите Install.cmd.' }
    if ($Process.ExitCode -ne 0) { throw "Установщик $Description завершился с кодом $($Process.ExitCode)." }
}

function Install-NetFramework {
    $Offline = Join-Path $PSScriptRoot 'redist\ndp48-x86-x64-allos-enu.exe'
    if (Test-Path -LiteralPath $Offline) {
        Install-VerifiedRuntime $Offline '/q /norestart' '.NET Framework 4.8'
        return
    }
    $Temporary = Join-Path ([System.IO.Path]::GetTempPath()) ("LeanPro-Net48-$([guid]::NewGuid().ToString('N')).exe")
    try {
        Invoke-WebRequest -UseBasicParsing -Uri 'https://go.microsoft.com/fwlink/?LinkId=2088631' -OutFile $Temporary
        Install-VerifiedRuntime $Temporary '/q /norestart' '.NET Framework 4.8'
    } finally {
        Remove-Item -LiteralPath $Temporary -Force -ErrorAction SilentlyContinue
    }
}

function Copy-ClientFiles($Files, [string]$Destination) {
    foreach ($File in $Files) {
        if ($File.Name -like 'redist/*') { continue }
        $Target = Join-Path $Destination $File.Name
        New-Item -ItemType Directory -Path (Split-Path $Target) -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $File.Name) -Destination $Target -Force
        Unblock-File -LiteralPath $Target
    }
}

function Stop-FleetService {
    $Current = Get-Service -Name $Name
    if ($Current.Status -ne 'Stopped') {
        Stop-Service -Name $Name
        $Current.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(35))
    }
}

function Set-DesktopShortcut {
    try {
        $Desktop = [Environment]::GetFolderPath([Environment+SpecialFolder]::CommonDesktopDirectory)
        if ([string]::IsNullOrWhiteSpace($Desktop)) { throw 'Windows не вернула папку рабочего стола.' }
        $Shell = New-Object -ComObject WScript.Shell
        $Shortcut = $Shell.CreateShortcut((Join-Path $Desktop 'LeanPro Syntec.lnk'))
        $Shortcut.TargetPath = $Bin
        $Shortcut.WorkingDirectory = $InstallDir
        $Shortcut.Description = 'LeanPro · Станки Syntec'
        $Shortcut.Save()
    } catch {
        Write-Warning "Ярлык LeanPro Syntec не создан. $($_.Exception.Message)"
    }
}

function Update-ClientFiles($Files) {
    if ((Read-Host 'Подтвердите, что все станки свободны [YES]') -ine 'YES') { exit 1 }
    $Id = [guid]::NewGuid().ToString('N')
    $Staged = "$InstallDir.stage-$Id"
    $Backup = "$InstallDir.backup-$Id"
    $WasRunning = $Service.Status -ne 'Stopped'
    $OldMoved = $false
    $NewMoved = $false
    try {
        Copy-Item -LiteralPath $InstallDir -Destination $Staged -Recurse
        Copy-ClientFiles $Files $Staged
        Stop-FleetService
        Move-Item -LiteralPath $InstallDir -Destination $Backup
        $OldMoved = $true
        Move-Item -LiteralPath $Staged -Destination $InstallDir
        $NewMoved = $true
        Start-Service -Name $Name
        (Get-Service -Name $Name).WaitForStatus('Running', [TimeSpan]::FromSeconds(20))
    } catch {
        $UpgradeFailure = $_
        try {
            if ($NewMoved) {
                Stop-FleetService
                Move-Item -LiteralPath $InstallDir -Destination $Staged
            }
            if ($OldMoved) { Move-Item -LiteralPath $Backup -Destination $InstallDir }
            if ($WasRunning) { Start-Service -Name $Name }
        } catch {
            throw "Не удалось восстановить клиент. Ошибка: $($UpgradeFailure.Exception.Message). Резервная папка: $Backup. Восстановление: $($_.Exception.Message)"
        }
        throw "Обновление не применилось. Предыдущая версия восстановлена. $($UpgradeFailure.Exception.Message)"
    } finally {
        Remove-Item -LiteralPath $Staged -Recurse -Force -ErrorAction SilentlyContinue
    }
    Remove-Item -LiteralPath $Backup -Recurse -Force -ErrorAction SilentlyContinue
}

$InstallerLock = [System.Threading.Mutex]::new($false, 'Global\LeanProSyntecFleetInstaller')
$LockHeld = $false
try {
    try { $LockHeld = $InstallerLock.WaitOne(0) }
    catch [System.Threading.AbandonedMutexException] { $LockHeld = $true }
    if (!$LockHeld) { throw 'Установка или обновление уже запущены.' }
    if ($Transfer -and $Update) { throw 'Запустите перенос отдельно от обновления.' }
    $Manifest = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'manifest.json') -Raw | ConvertFrom-Json
    foreach ($File in $Manifest.Files.PSObject.Properties) {
        $Source = Join-Path $PSScriptRoot $File.Name
        if (!(Test-Path -LiteralPath $Source) -or (Get-FileHash -LiteralPath $Source -Algorithm SHA256).Hash -ine $File.Value) {
            throw "Файл повреждён или отсутствует: $($File.Name)"
        }
    }
    # Use the verified checkout for exports even when the installed version predates transfer.
    $SetupMode = '--configure'
    if ($Transfer -eq 'Import') { $SetupMode = '--import' }
    if ($Transfer -eq 'Export' -or ($Transfer -eq 'Import' -and $Service)) {
        if ($Transfer -eq 'Export') {
            $SetupMode = '--export'
        } elseif (!(Test-Path -LiteralPath $Bin)) {
            throw 'Восстановите клиент через Install.cmd и повторите импорт.'
        } elseif (Get-Process -Name $Name -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 }) {
            throw 'Закройте окно LeanPro и снова запустите Import.cmd.'
        }
        $Tool = Join-Path $PSScriptRoot 'LeanProSyntecFleet.exe'
        $ToolDir = if ($Transfer -eq 'Import') { $InstallDir } else { $PSScriptRoot }
        $Setup = Start-Process -FilePath $Tool -WorkingDirectory $ToolDir -ArgumentList $SetupMode -Wait -PassThru
        if ($Transfer -eq 'Import' -and $Setup.ExitCode -eq 0) {
            Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f $Bin)
        }
        exit $Setup.ExitCode
    }
    if ($Transfer -and (Test-Path -LiteralPath $Config)) {
        throw 'На ПК есть настройки без службы. Восстановите установку перед переносом.'
    }
    if (Get-Process -Name $Name -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 }) {
        throw 'Закройте окно LeanPro и снова запустите команду.'
    }
    if ($Update) {
        if (!$Service -or !(Test-Path -LiteralPath $Config) -or !(Test-Path -LiteralPath $Bin)) {
            throw 'Для первой установки запустите Install.cmd.'
        }
        Update-ClientFiles $Manifest.Files.PSObject.Properties
        Set-DesktopShortcut
        Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f $Bin)
        Write-Host 'Клиент обновлён. Настройки стоек сохранены.'
        exit 0
    }
    $Net = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -ErrorAction SilentlyContinue
    if ($Net.Release -lt 528040) {
        Install-NetFramework
    }
    if (Test-Path (Join-Path $PSScriptRoot 'redist\vcredist2005_x86.exe')) {
        Install-VerifiedRuntime (Join-Path $PSScriptRoot 'redist\vcredist2005_x86.exe') '/Q' 'Visual C++ x86'
    }
    $EdgeId = '{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
    $Edge = @("HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\$EdgeId", "HKLM:\SOFTWARE\Microsoft\EdgeUpdate\Clients\$EdgeId",
        "HKCU:\Software\Microsoft\EdgeUpdate\Clients\$EdgeId") | ForEach-Object {
        Get-ItemProperty -LiteralPath $_ -Name 'pv' -ErrorAction SilentlyContinue
    } | Where-Object { $_.pv -and $_.pv -ne '0.0.0.0' } | Select-Object -First 1
    if (!$Edge) {
        Install-VerifiedRuntime (Join-Path $PSScriptRoot 'redist\MicrosoftEdgeWebView2Setup.exe') '/silent /install' 'WebView2'
    }

    if ($Service -and $Service.Status -ne 'Stopped') {
        if ((Read-Host 'Подтвердите свободные станки для обновления [YES]') -ine 'YES') { exit 1 }
        Stop-FleetService
    }
    New-PrivateDirectory $Data $true
    New-PrivateDirectory (Join-Path $Data 'settings') $false
    New-PrivateDirectory (Join-Path $Data 'status') $true
    Copy-ClientFiles $Manifest.Files.PSObject.Properties $InstallDir

    $ServiceCommand = '"{0}" --service' -f $Bin
    if (!$Service) {
        New-Service -Name $Name -BinaryPathName $ServiceCommand -DisplayName 'LeanPro Syntec Fleet' -StartupType Automatic | Out-Null
        & sc.exe config $Name 'obj=' 'NT AUTHORITY\LocalService' | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'Windows не настроила учётную запись службы.' }
    }
    & sc.exe failure $Name 'reset=' 86400 'actions=' 'restart/5000/restart/5000/restart/15000' | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Windows не настроила восстановление службы.' }
    $Run = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
    New-ItemProperty -Path $Run -Name $Name -Value ('"{0}"' -f $Bin) -PropertyType String -Force | Out-Null
    Set-DesktopShortcut
    if (Test-Path -LiteralPath $Config) { Start-Service -Name $Name }
    $Setup = Start-Process -FilePath $Bin -WorkingDirectory $InstallDir -ArgumentList $SetupMode -Wait -PassThru
    if ($Setup.ExitCode -eq 0) {
        Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f $Bin)
    } elseif ($Transfer) { exit $Setup.ExitCode }
} catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    [void](Read-Host 'Нажмите Enter')
    exit 1
} finally {
    if ($LockHeld) { $InstallerLock.ReleaseMutex() }
    $InstallerLock.Dispose()
}
