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
- **Preview & transfer:** Full-window preview overlay with keyboard navigation (`←`/`→`, `Space`, `Esc`), single-file download, streaming per-file progress bar, and completion toast.
- **Settings menu (in browser):** Choose combined download folder or separate **JPG** and **RAW** folders with a `zenity` folder picker, plus a direct **Split JPG & RAW** vs **One folder** toggle (persisted in `~/.cache/om3-plugin/settings.json`).
- **Overwrite guard:** Already-downloaded photos show a **Saved** badge with their select toggle disabled and are skipped during downloads by default (never silently overwritten).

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
