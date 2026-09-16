# LET IT DIE Native Borderless

Native-resolution borderless fullscreen for the 64-bit Windows release of
**LET IT DIE Offline**.

The game normally renders its windowed mode below the monitor's native
resolution and stretches it, which makes text visibly soft. This mod lets the
game build its renderer at the native fullscreen resolution, then intercepts
the Direct3D 9 presentation switch and converts it to a borderless window.

No mod launcher is required. The local `d3d9.dll` proxy is loaded automatically
when the game starts through Steam.

> **Beta:** initially tested with the game window reporting version `5.0.3.0.0`
> and `BrgGame-Steam.exe` SHA-256
> `41BB305F21691796523E38857BE02AECB9D87F4E47EF5D48AF8FF650AC8D0F04`.

## Installation

1. Close LET IT DIE.
2. Extract the entire release ZIP.
3. Double-click `Install.cmd` and approve the Windows administrator prompt.
4. Launch the game normally through Steam.
5. Leave the in-game display option set to **Fullscreen**. The mod converts its
   presentation to borderless while preserving native-resolution rendering.

The installer locates standard and additional Steam libraries automatically.
If detection fails, it asks for the LET IT DIE folder or `BrgGame-Steam.exe`.

## Uninstallation

Close the game and double-click `Uninstall.cmd`. The uninstaller removes only a
recognized copy of this mod and restores the display setting saved during
installation. Timestamped backups are kept.

## Safety and privacy

- Does not modify `BrgGame-Steam.exe`, saves, or `masters.db`.
- Does not enumerate processes, inject into other applications, or use the
  network.
- Validates the packaged DLL with SHA-256 before installation.
- Backs up the graphics configuration and any recognized previous version.
- Refuses to overwrite an unfamiliar `d3d9.dll`.
- Stores state, logs, and backups under
  `%LOCALAPPDATA%\LET IT DIE Native Borderless`.

The DLL and scripts are unsigned community software, so Windows or antivirus
software may display a reputation warning. Source code and release checksums
are included so builds can be inspected and verified.

## Compatibility

Another mod that installs its own `d3d9.dll` in `Binaries\Win64` conflicts with
this release. This includes many ReShade and wrapper-based installations. The
installer detects that situation and stops without overwriting the other file.

Multi-monitor placement follows the monitor containing the LET IT DIE window.
The render size follows that monitor's native dimensions.

## Troubleshooting

The log is written to:

```text
%LOCALAPPDATA%\LET IT DIE Native Borderless\lid-native-borderless.log
```

If the game fails to launch, close it and run `Uninstall.cmd`. Include the log,
monitor resolution, Windows scaling percentage, GPU, and game executable hash
when reporting a problem.

## Building

Requirements:

- Visual Studio 2019 or newer with Desktop development with C++
- Windows 10 SDK
- PowerShell 5.1 or newer

Run:

```powershell
.\Build-Release.ps1
```

The script builds `Release | x64`, verifies the PE architecture and exports,
creates a complete release ZIP under `dist`, and writes SHA-256 checksums.

## Technical overview

The proxy forwards the Direct3D functions imported by LET IT DIE to the system
`d3d9.dll`. It wraps `IDirect3D9::CreateDevice` and intercepts
`IDirect3DDevice9::Reset`. When the game requests native exclusive fullscreen,
the proxy preserves the requested render dimensions but changes the Direct3D
presentation to windowed and applies a borderless monitor-sized window.

This is a separate approach from the external
[LetItDie-BorderlessFullscreen-Mod](https://github.com/xCENTx/LetItDie-BorderlessFullscreen-Mod),
which changes the existing window but cannot change the game's internal
windowed render resolution.

## License

MIT. See [LICENSE](LICENSE).

## Development disclosure

The initial implementation, installer, and documentation were created with
generative-AI assistance and manually tested against the game build identified
above. Reports from additional hardware and display configurations are welcome.

This project is not affiliated with Supertrick Games, GungHo Online
Entertainment, or Valve.
