# Changelog

## 0.1.0-beta.1

- Added a 64-bit local Direct3D 9 proxy for LET IT DIE Offline.
- Preserved native fullscreen render dimensions while presenting through a
  borderless window.
- Added delayed window correction for the game's startup style changes.
- Added automatic Steam-library detection.
- Added verified backups, conflict detection, installation state, and a safe
  uninstaller.
- Added Local AppData logging, release manifests, source distribution, and
  SHA-256 checksums.

### Known limitations

- Other mods that require their own `d3d9.dll` are not chain-loaded.
- The first beta has only been tested with the executable hash documented in
  the README and release manifest.
- Release binaries are not code-signed.
