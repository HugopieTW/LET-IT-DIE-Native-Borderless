param([string]$Version = '0.1.0-beta.1')

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$projectRoot = $PSScriptRoot
$solution = Join-Path $projectRoot 'LET-IT-DIE-Native-Borderless.sln'
$sourceFile = Join-Path $projectRoot 'd3d9_proxy.cpp'
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'

if (-not (Test-Path -LiteralPath $vswhere -PathType Leaf)) {
    throw 'Visual Studio Build Tools were not found.'
}
if ([IO.File]::ReadAllText($sourceFile) -notmatch [Text.RegularExpressions.Regex]::Escape("constexpr char kModVersion[] = `"$Version`";")) {
    throw "The source version does not match requested release $Version."
}

$visualStudio = (& $vswhere -latest -products '*' -requires Microsoft.Component.MSBuild -property installationPath).Trim()
if (-not $visualStudio) { throw 'A Visual Studio installation with MSBuild was not found.' }
$msbuild = Join-Path $visualStudio 'MSBuild\Current\Bin\MSBuild.exe'
if (-not (Test-Path -LiteralPath $msbuild -PathType Leaf)) { throw 'MSBuild.exe was not found.' }

Write-Host "Building $Version (Release | x64)..." -ForegroundColor Cyan
& $msbuild $solution /m /t:Rebuild /p:Configuration=Release /p:Platform=x64 /verbosity:minimal
if ($LASTEXITCODE -ne 0) { throw "MSBuild failed with exit code $LASTEXITCODE." }

$dll = Join-Path $projectRoot 'build\Release\d3d9.dll'
if (-not (Test-Path -LiteralPath $dll -PathType Leaf)) { throw 'The expected d3d9.dll was not produced.' }

$bytes = [IO.File]::ReadAllBytes($dll)
if ($bytes.Length -lt 256 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) {
    throw 'The build output is not a valid PE file.'
}
$peOffset = [BitConverter]::ToInt32($bytes, 0x3C)
$machine = [BitConverter]::ToUInt16($bytes, $peOffset + 4)
if ($machine -ne 0x8664) { throw ('The build is not x64 (PE machine 0x{0:X4}).' -f $machine) }

$msvcRoot = Join-Path $visualStudio 'VC\Tools\MSVC'
$msvcVersion = Get-ChildItem -LiteralPath $msvcRoot -Directory | Sort-Object Name -Descending | Select-Object -First 1
$dumpbin = Join-Path $msvcVersion.FullName 'bin\Hostx64\x64\dumpbin.exe'
if (-not (Test-Path -LiteralPath $dumpbin -PathType Leaf)) { throw 'dumpbin.exe was not found.' }
$exports = (& $dumpbin /nologo /exports $dll) -join "`n"
foreach ($required in @('Direct3DCreate9', 'Direct3DCreate9Ex', 'D3DPERF_BeginEvent', 'D3DPERF_EndEvent', 'D3DPERF_SetOptions')) {
    if ($exports -notmatch ('\b' + [Text.RegularExpressions.Regex]::Escape($required) + '\b')) {
        throw "Required export $required is missing."
    }
}

$distRoot = Join-Path $projectRoot 'dist'
$packageName = "LET-IT-DIE-Native-Borderless-v$Version"
$staging = Join-Path $distRoot $packageName
$zipPath = Join-Path $distRoot "$packageName.zip"
$zipHashPath = "$zipPath.sha256"

if (-not (Test-Path -LiteralPath $distRoot -PathType Container)) {
    New-Item -ItemType Directory -Path $distRoot | Out-Null
}
foreach ($oldPath in @($staging, $zipPath, $zipHashPath)) {
    if (Test-Path -LiteralPath $oldPath) {
        $resolved = (Resolve-Path -LiteralPath $oldPath).Path
        if (-not $resolved.StartsWith((Resolve-Path -LiteralPath $distRoot).Path, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing to remove unexpected path: $resolved"
        }
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}

New-Item -ItemType Directory -Path $staging | Out-Null
$sourceStage = Join-Path $staging 'Source'
New-Item -ItemType Directory -Path $sourceStage | Out-Null

$releaseFiles = @(
    @{ Source = $dll; Name = 'd3d9.dll' },
    @{ Source = (Join-Path $projectRoot 'Install.cmd'); Name = 'Install.cmd' },
    @{ Source = (Join-Path $projectRoot 'Uninstall.cmd'); Name = 'Uninstall.cmd' },
    @{ Source = (Join-Path $projectRoot 'Install-LET-IT-DIE-Native-Borderless.ps1'); Name = 'Install-LET-IT-DIE-Native-Borderless.ps1' },
    @{ Source = (Join-Path $projectRoot 'Uninstall-LET-IT-DIE-Native-Borderless.ps1'); Name = 'Uninstall-LET-IT-DIE-Native-Borderless.ps1' },
    @{ Source = (Join-Path $projectRoot 'InstallerCommon.ps1'); Name = 'InstallerCommon.ps1' },
    @{ Source = (Join-Path $projectRoot 'README.md'); Name = 'README.md' },
    @{ Source = (Join-Path $projectRoot 'CHANGELOG.md'); Name = 'CHANGELOG.md' },
    @{ Source = (Join-Path $projectRoot 'LICENSE'); Name = 'LICENSE' },
    @{ Source = (Join-Path $projectRoot 'SECURITY.md'); Name = 'SECURITY.md' }
)
foreach ($file in $releaseFiles) {
    Copy-Item -LiteralPath $file.Source -Destination (Join-Path $staging $file.Name)
}

foreach ($name in @(
    'd3d9_proxy.cpp',
    'd3d9.def',
    'LET-IT-DIE-Native-Borderless.sln',
    'LET-IT-DIE-Native-Borderless.vcxproj',
    'Build-Release.ps1'
)) {
    Copy-Item -LiteralPath (Join-Path $projectRoot $name) -Destination (Join-Path $sourceStage $name)
}

$wrapperHash = (Get-FileHash -LiteralPath (Join-Path $staging 'd3d9.dll') -Algorithm SHA256).Hash
$manifest = [ordered]@{
    Name = 'LET IT DIE Native Borderless'
    Version = $Version
    Architecture = 'x64'
    WrapperSha256 = $wrapperHash
    TestedGameDisplayVersion = '5.0.3.0.0'
    TestedExecutableSha256 = @('41BB305F21691796523E38857BE02AECB9D87F4E47EF5D48AF8FF650AC8D0F04')
    BuiltAtUtc = [DateTime]::UtcNow.ToString('o')
}
$manifest | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $staging 'release-manifest.json') -Encoding UTF8

$checksumLines = foreach ($file in Get-ChildItem -LiteralPath $staging -File -Recurse | Sort-Object FullName) {
    $relative = $file.FullName.Substring($staging.Length + 1).Replace('\', '/')
    '{0}  {1}' -f (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash, $relative
}
$checksumLines | Set-Content -LiteralPath (Join-Path $staging 'SHA256SUMS.txt') -Encoding ASCII

Compress-Archive -Path (Join-Path $staging '*') -DestinationPath $zipPath -CompressionLevel Optimal
$zipHash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash
"$zipHash  $(Split-Path $zipPath -Leaf)" | Set-Content -LiteralPath $zipHashPath -Encoding ASCII

Write-Host
Write-Host 'Release package created:' -ForegroundColor Green
Write-Host $zipPath
Write-Host "SHA-256: $zipHash"
