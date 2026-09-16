Set-StrictMode -Version Latest

$script:ModName = 'LET IT DIE Native Borderless'
$script:ModDataRoot = Join-Path $env:LOCALAPPDATA $script:ModName
$script:StatePath = Join-Path $script:ModDataRoot 'install-state.json'
$script:KnownDevelopmentHashes = @(
    'FB0B51002496D2D905ED2D8A12ACC852FAE58EE30C711FD2F71E6C0739D3E577',
    '60400BD375A84ACF9E6C287326F856920DD3D1C3C0DD4E8BF62CD8D60952CFD1',
    '55EE88A6F98FDC92D983B42A622E454249E6C1ED824A446CBD375A4FFB1380D6'
)

function Test-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Start-ElevatedScript {
    param(
        [Parameter(Mandatory = $true)][string]$ScriptPath,
        [string]$GameDirectory
    )

    $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $ScriptPath))
    if ($GameDirectory) {
        $arguments += @('-GameDirectory', ('"{0}"' -f $GameDirectory))
    }
    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $arguments
}

function Test-GameRoot {
    param([string]$Path)
    if (-not $Path) { return $false }
    return Test-Path -LiteralPath (Join-Path $Path 'Binaries\Win64\BrgGame-Steam.exe') -PathType Leaf
}

function ConvertTo-GameRoot {
    param([string]$Path)
    if (-not $Path) { return $null }

    $candidate = [Environment]::ExpandEnvironmentVariables($Path.Trim().Trim('"'))
    if (Test-Path -LiteralPath $candidate -PathType Leaf) {
        $candidate = [IO.Path]::GetDirectoryName($candidate)
    }

    if (Test-GameRoot $candidate) {
        return (Resolve-Path -LiteralPath $candidate).Path
    }

    if ((Split-Path -Leaf $candidate) -ieq 'Win64' -and
        (Test-Path -LiteralPath (Join-Path $candidate 'BrgGame-Steam.exe') -PathType Leaf)) {
        $root = [IO.Directory]::GetParent([IO.Directory]::GetParent($candidate).FullName).FullName
        if (Test-GameRoot $root) {
            return (Resolve-Path -LiteralPath $root).Path
        }
    }
    return $null
}

function Add-UniquePath {
    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][Collections.Generic.List[string]]$List,
        [string]$Path
    )
    if (-not $Path) { return }
    $expanded = [Environment]::ExpandEnvironmentVariables($Path.Trim().Trim('"'))
    if ($expanded -and -not $List.Contains($expanded)) {
        $List.Add($expanded)
    }
}

function Get-SteamRoots {
    $roots = New-Object 'Collections.Generic.List[string]'

    foreach ($registryPath in @('HKCU:\Software\Valve\Steam', 'HKLM:\Software\WOW6432Node\Valve\Steam')) {
        try {
            $properties = Get-ItemProperty -LiteralPath $registryPath -ErrorAction Stop
            Add-UniquePath $roots $properties.SteamPath
            if ($properties.InstallPath) { Add-UniquePath $roots $properties.InstallPath }
        } catch { }
    }

    if (${env:ProgramFiles(x86)}) {
        Add-UniquePath $roots (Join-Path ${env:ProgramFiles(x86)} 'Steam')
    }

    $libraryRoots = New-Object 'Collections.Generic.List[string]'
    foreach ($steamRoot in @($roots)) {
        Add-UniquePath $libraryRoots $steamRoot
        $libraryFile = Join-Path $steamRoot 'steamapps\libraryfolders.vdf'
        if (-not (Test-Path -LiteralPath $libraryFile -PathType Leaf)) { continue }

        $text = [IO.File]::ReadAllText($libraryFile)
        foreach ($match in [Text.RegularExpressions.Regex]::Matches($text, '"path"\s+"(?<path>[^"]+)"')) {
            $path = $match.Groups['path'].Value -replace '\\\\', '\'
            Add-UniquePath $libraryRoots $path
        }
    }
    return @($libraryRoots)
}

function Resolve-GameRoot {
    param(
        [string]$RequestedPath,
        [switch]$AllowPrompt
    )

    $candidates = New-Object 'Collections.Generic.List[string]'
    if ($RequestedPath) { Add-UniquePath $candidates $RequestedPath }

    if (Test-Path -LiteralPath $script:StatePath -PathType Leaf) {
        try {
            $state = Get-Content -LiteralPath $script:StatePath -Raw | ConvertFrom-Json
            if ($state.GameRoot) { Add-UniquePath $candidates ([string]$state.GameRoot) }
        } catch { }
    }

    foreach ($steamRoot in Get-SteamRoots) {
        Add-UniquePath $candidates (Join-Path $steamRoot 'steamapps\common\LET IT DIE')
    }

    foreach ($candidate in @($candidates)) {
        $root = ConvertTo-GameRoot $candidate
        if ($root) { return $root }
    }

    if ($AllowPrompt) {
        Write-Host 'LET IT DIE was not found automatically.' -ForegroundColor Yellow
        $entered = Read-Host 'Paste the LET IT DIE folder or BrgGame-Steam.exe path'
        $root = ConvertTo-GameRoot $entered
        if ($root) { return $root }
    }

    throw 'Could not locate LET IT DIE. Supply its installation folder with -GameDirectory.'
}

function New-BackupDirectory {
    if (-not (Test-Path -LiteralPath $script:ModDataRoot -PathType Container)) {
        New-Item -ItemType Directory -Path $script:ModDataRoot | Out-Null
    }
    $backupRoot = Join-Path $script:ModDataRoot 'Backups'
    if (-not (Test-Path -LiteralPath $backupRoot -PathType Container)) {
        New-Item -ItemType Directory -Path $backupRoot | Out-Null
    }

    $baseName = Get-Date -Format 'yyyyMMdd-HHmmss'
    $candidate = Join-Path $backupRoot $baseName
    $suffix = 1
    while (Test-Path -LiteralPath $candidate) {
        $candidate = Join-Path $backupRoot ("{0}-{1}" -f $baseName, $suffix)
        ++$suffix
    }
    New-Item -ItemType Directory -Path $candidate | Out-Null
    return $candidate
}

function Get-FullscreenSetting {
    param([Parameter(Mandatory = $true)][string]$ConfigPath)
    $text = [IO.File]::ReadAllText($ConfigPath)
    $match = [Text.RegularExpressions.Regex]::Match($text, '(?m)^mbFullScreen=(True|False)\s*$')
    if (-not $match.Success) {
        throw "The mbFullScreen setting was not found in $ConfigPath"
    }
    return $match.Groups[1].Value
}

function Set-FullscreenSetting {
    param(
        [Parameter(Mandatory = $true)][string]$ConfigPath,
        [Parameter(Mandatory = $true)][ValidateSet('True', 'False')][string]$Value
    )
    $text = [IO.File]::ReadAllText($ConfigPath)
    if ($text -notmatch '(?m)^mbFullScreen=(True|False)\s*$') {
        throw "The mbFullScreen setting was not found in $ConfigPath"
    }
    $updated = [Text.RegularExpressions.Regex]::Replace(
        $text,
        '(?m)^mbFullScreen=(True|False)\s*$',
        "mbFullScreen=$Value"
    )
    $utf8WithoutBom = New-Object Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($ConfigPath, $updated, $utf8WithoutBom)
}

function Assert-CopyMatches {
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Destination
    )
    if ((Get-FileHash -LiteralPath $Source -Algorithm SHA256).Hash -ne
        (Get-FileHash -LiteralPath $Destination -Algorithm SHA256).Hash) {
        throw "Backup verification failed for $Destination"
    }
}
