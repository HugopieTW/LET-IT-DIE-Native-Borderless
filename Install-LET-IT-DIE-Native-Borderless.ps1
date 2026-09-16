param([string]$GameDirectory)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'InstallerCommon.ps1')

if (-not (Test-Administrator)) {
    Start-ElevatedScript -ScriptPath $PSCommandPath -GameDirectory $GameDirectory
    exit 0
}

$backupDirectory = $null
$configBackup = $null
$dllBackup = $null
$stateBackup = $null
$targetDll = $null
$configPath = $null
$previousDllExisted = $false
$changesStarted = $false

try {
    Write-Host "$script:ModName installer" -ForegroundColor Cyan
    Write-Host

    if (Get-Process -Name 'BrgGame-Steam' -ErrorAction SilentlyContinue) {
        throw 'LET IT DIE is running. Close the game, then run the installer again.'
    }

    $manifestPath = Join-Path $PSScriptRoot 'release-manifest.json'
    $sourceDll = Join-Path $PSScriptRoot 'd3d9.dll'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf) -or
        -not (Test-Path -LiteralPath $sourceDll -PathType Leaf)) {
        throw 'The release package is incomplete. Extract the entire ZIP before installing.'
    }

    $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
    $expectedHash = [string]$manifest.WrapperSha256
    $sourceHash = (Get-FileHash -LiteralPath $sourceDll -Algorithm SHA256).Hash
    if ($sourceHash -ne $expectedHash) {
        throw 'The packaged wrapper failed SHA-256 verification. Download a fresh release.'
    }

    $gameRoot = Resolve-GameRoot -RequestedPath $GameDirectory -AllowPrompt
    $gameExe = Join-Path $gameRoot 'Binaries\Win64\BrgGame-Steam.exe'
    $gameVersion = (Get-Item -LiteralPath $gameExe).VersionInfo.FileVersion
    $gameExeHash = (Get-FileHash -LiteralPath $gameExe -Algorithm SHA256).Hash
    if ($manifest.TestedExecutableSha256 -notcontains $gameExeHash) {
        Write-Host 'Warning: this LET IT DIE executable build has not been tested with this release.' -ForegroundColor Yellow
        $answer = Read-Host 'Continue anyway? Type YES to proceed'
        if ($answer -cne 'YES') { throw 'Installation cancelled.' }
    }

    $configPath = Join-Path $gameRoot 'BrgGame\Config\BrgGraphicsConfig.ini'
    if (-not (Test-Path -LiteralPath $configPath -PathType Leaf)) {
        throw "Graphics configuration not found: $configPath"
    }

    $targetDll = Join-Path $gameRoot 'Binaries\Win64\d3d9.dll'
    $previousDllExisted = Test-Path -LiteralPath $targetDll -PathType Leaf
    $previousDllWasThisMod = $false
    $previousState = $null
    if (Test-Path -LiteralPath $script:StatePath -PathType Leaf) {
        try { $previousState = Get-Content -LiteralPath $script:StatePath -Raw | ConvertFrom-Json } catch { }
    }

    if ($previousDllExisted) {
        $existingHash = (Get-FileHash -LiteralPath $targetDll -Algorithm SHA256).Hash
        $knownInstalledHash = if ($previousState -and $previousState.InstalledDllHash) {
            [string]$previousState.InstalledDllHash
        } else { '' }

        if ($existingHash -eq $expectedHash -or
            $existingHash -eq $knownInstalledHash -or
            $script:KnownDevelopmentHashes -contains $existingHash) {
            $previousDllWasThisMod = $true
        } else {
            throw "Another d3d9.dll is already installed at $targetDll. It may belong to ReShade or another mod, so nothing was overwritten."
        }
    }

    $originalFullscreen = if ($previousState -and $previousState.OriginalFullscreen) {
        [string]$previousState.OriginalFullscreen
    } else {
        Get-FullscreenSetting $configPath
    }

    $backupDirectory = New-BackupDirectory
    $configBackup = Join-Path $backupDirectory 'BrgGraphicsConfig.ini'
    Copy-Item -LiteralPath $configPath -Destination $configBackup
    Assert-CopyMatches -Source $configPath -Destination $configBackup

    if ($previousDllExisted) {
        $dllBackup = Join-Path $backupDirectory 'd3d9.dll'
        Copy-Item -LiteralPath $targetDll -Destination $dllBackup
        Assert-CopyMatches -Source $targetDll -Destination $dllBackup
    }
    if (Test-Path -LiteralPath $script:StatePath -PathType Leaf) {
        $stateBackup = Join-Path $backupDirectory 'install-state.json'
        Copy-Item -LiteralPath $script:StatePath -Destination $stateBackup
    }

    $changesStarted = $true
    Copy-Item -LiteralPath $sourceDll -Destination $targetDll -Force
    if ((Get-FileHash -LiteralPath $targetDll -Algorithm SHA256).Hash -ne $expectedHash) {
        throw 'The installed wrapper failed verification.'
    }

    Set-FullscreenSetting -ConfigPath $configPath -Value 'True'
    if ((Get-FullscreenSetting $configPath) -ne 'True') {
        throw 'The fullscreen-render setting failed verification.'
    }

    if (-not (Test-Path -LiteralPath $script:ModDataRoot -PathType Container)) {
        New-Item -ItemType Directory -Path $script:ModDataRoot | Out-Null
    }
    $state = [ordered]@{
        SchemaVersion = 1
        ModVersion = [string]$manifest.Version
        InstalledAt = (Get-Date).ToString('o')
        GameRoot = $gameRoot
        GameVersion = $gameVersion
        GameExecutableSha256 = $gameExeHash
        ConfigPath = $configPath
        TargetDll = $targetDll
        InstalledDllHash = $expectedHash
        OriginalFullscreen = $originalFullscreen
        PreviousDllExisted = $previousDllExisted
        PreviousDllWasThisMod = $previousDllWasThisMod
        PreviousDllBackup = $dllBackup
        InstallBackupDirectory = $backupDirectory
    }
    $state | ConvertTo-Json | Set-Content -LiteralPath $script:StatePath -Encoding UTF8

    Write-Host
    Write-Host "Success: $script:ModName $($manifest.Version) is installed." -ForegroundColor Green
    Write-Host "Game:    $gameRoot"
    Write-Host "Backup:  $backupDirectory"
    Write-Host
    Write-Host 'Launch normally through Steam and leave the in-game display option set to Fullscreen.' -ForegroundColor Cyan
    Write-Host 'No separate launcher or borderless utility is needed.'
}
catch {
    if ($changesStarted) {
        try {
            if ($configBackup -and (Test-Path -LiteralPath $configBackup)) {
                Copy-Item -LiteralPath $configBackup -Destination $configPath -Force
            }
            if ($previousDllExisted -and $dllBackup -and (Test-Path -LiteralPath $dllBackup)) {
                Copy-Item -LiteralPath $dllBackup -Destination $targetDll -Force
            } elseif ($targetDll -and (Test-Path -LiteralPath $targetDll)) {
                Remove-Item -LiteralPath $targetDll -Force
            }
            if ($stateBackup -and (Test-Path -LiteralPath $stateBackup)) {
                Copy-Item -LiteralPath $stateBackup -Destination $script:StatePath -Force
            }
        } catch {
            Write-Host 'Automatic rollback encountered an error; the timestamped backup was kept.' -ForegroundColor Red
        }
    }
    Write-Host
    Write-Host "Installation failed: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
finally {
    Write-Host
    Read-Host 'Press Enter to close'
}
