# OM-3 Wi-Fi (`mario.om3`)

An Omarchy shell bar plugin and floating photo browser for connecting directly to an **OM System OM-3** camera over Wi-Fi (`http://192.168.0.10`) to browse, preview, select, and download JPEG and RAW (`.ORF`) photos.

## Features
- **Bar widget + popup card:** Displays connection status, scans for `OM-*` camera Wi-Fi networks, connects/disconnects via `nmcli` (restoring your previous Wi-Fi on disconnect), and opens the browser window.
- **Full photo browser window:** Live-themed minimal gallery with `All` / `JPEG` / `RAW` filtering, thumbnail caching, and animated fade-in cards.
- **Multi-select:**
  - Toggle **Select** mode to click anywhere on cards to pick photos.
  - **Ctrl+click** any card to toggle selection directly.
  - **Shift+click** to select a range of photos.
  - Click the corner check pill, or press `Space` while previewing.
- **Preview & transfer:** Full-window preview overlay with keyboard navigation (`←`/`→`, `Space`, `Esc`), single-file download, optional **Split RAW/JPG** toggle (saves to `JPG/` and `RAW/` subfolders, persisted across reloads), streaming per-file progress bar, and completion toast.

## Requirements
- Omarchy shell (Quickshell)
- `python3` with `requests`
- `nmcli` (NetworkManager)

## Install locally
Place this directory at `~/.config/omarchy/plugins/mario.om3/`, then run:

```bash
omarchy plugin validate ~/.config/omarchy/plugins/mario.om3
omarchy bar put mario.om3 --section right
```

## Firmware probe
If a camera firmware returns an unexpected format while connected to its Wi-Fi hotspot:

```bash
python3 ~/.config/omarchy/plugins/mario.om3/scripts/om3_cli.py probe
```
