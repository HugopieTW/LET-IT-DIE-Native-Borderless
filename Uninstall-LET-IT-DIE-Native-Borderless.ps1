param([string]$GameDirectory)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'InstallerCommon.ps1')

if (-not (Test-Administrator)) {
    Start-ElevatedScript -ScriptPath $PSCommandPath -GameDirectory $GameDirectory
    exit 0
}

try {
    Write-Host "$script:ModName uninstaller" -ForegroundColor Cyan
    Write-Host

    if (Get-Process -Name 'BrgGame-Steam' -ErrorAction SilentlyContinue) {
        throw 'LET IT DIE is running. Close the game, then run the uninstaller again.'
    }

    $manifestPath = Join-Path $PSScriptRoot 'release-manifest.json'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        throw 'The release package is incomplete: release-manifest.json is missing.'
    }
    $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
    $releaseHash = [string]$manifest.WrapperSha256

    $state = $null
    if (Test-Path -LiteralPath $script:StatePath -PathType Leaf) {
        try { $state = Get-Content -LiteralPath $script:StatePath -Raw | ConvertFrom-Json } catch { }
    }

    $requested = if ($GameDirectory) { $GameDirectory } elseif ($state -and $state.GameRoot) { [string]$state.GameRoot } else { $null }
    $gameRoot = Resolve-GameRoot -RequestedPath $requested -AllowPrompt
    $targetDll = Join-Path $gameRoot 'Binaries\Win64\d3d9.dll'
    $configPath = Join-Path $gameRoot 'BrgGame\Config\BrgGraphicsConfig.ini'

    $backupDirectory = New-BackupDirectory
    if (Test-Path -LiteralPath $configPath -PathType Leaf) {
        $configBackup = Join-Path $backupDirectory 'BrgGraphicsConfig.ini'
        Copy-Item -LiteralPath $configPath -Destination $configBackup
        Assert-CopyMatches -Source $configPath -Destination $configBackup
    }

    if (Test-Path -LiteralPath $targetDll -PathType Leaf) {
        $installedHash = (Get-FileHash -LiteralPath $targetDll -Algorithm SHA256).Hash
        $stateHash = if ($state -and $state.InstalledDllHash) { [string]$state.InstalledDllHash } else { '' }
        if ($installedHash -ne $releaseHash -and
            $installedHash -ne $stateHash -and
            $script:KnownDevelopmentHashes -notcontains $installedHash) {
            throw 'The d3d9.dll in the game folder is not recognized as this mod. Nothing was removed.'
        }

        $dllBackup = Join-Path $backupDirectory 'd3d9.dll'
        Copy-Item -LiteralPath $targetDll -Destination $dllBackup
        Assert-CopyMatches -Source $targetDll -Destination $dllBackup
        Remove-Item -LiteralPath $targetDll -Force
    }

    if ($state -and $state.PreviousDllExisted -and -not $state.PreviousDllWasThisMod -and
        $state.PreviousDllBackup -and (Test-Path -LiteralPath ([string]$state.PreviousDllBackup) -PathType Leaf)) {
        Copy-Item -LiteralPath ([string]$state.PreviousDllBackup) -Destination $targetDll
    }

    if ($state -and $state.OriginalFullscreen -and (Test-Path -LiteralPath $configPath -PathType Leaf)) {
        Set-FullscreenSetting -ConfigPath $configPath -Value ([string]$state.OriginalFullscreen)
    }

    if (Test-Path -LiteralPath $script:StatePath -PathType Leaf) {
        Copy-Item -LiteralPath $script:StatePath -Destination (Join-Path $backupDirectory 'install-state.json')
        Remove-Item -LiteralPath $script:StatePath -Force
    }

    Write-Host
    Write-Host "Success: $script:ModName was removed." -ForegroundColor Green
    Write-Host "Backup: $backupDirectory"
    Write-Host 'Logs and backups were kept under Local AppData.'
}
catch {
    Write-Host
    Write-Host "Uninstall failed: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
finally {
    Write-Host
    Read-Host 'Press Enter to close'
}
