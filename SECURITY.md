# Security

## What the mod does

The mod is a local 64-bit Direct3D 9 proxy loaded only by LET IT DIE. It loads
Windows' system `d3d9.dll`, forwards the game-imported performance functions,
and adjusts Direct3D device creation/reset presentation parameters for native
borderless output.

It does not use networking, inspect unrelated processes, modify the game
executable, or read game saves.

## Verifying a release

Every release includes `SHA256SUMS.txt`. From PowerShell, compare a file with:

```powershell
Get-FileHash .\d3d9.dll -Algorithm SHA256
```

The installer independently compares `d3d9.dll` against the hash in
`release-manifest.json` before copying it.

## Reporting a vulnerability

When a public repository is created, use its private security-reporting
channel. Do not include save files, credentials, or unrelated system logs in a
public issue.
