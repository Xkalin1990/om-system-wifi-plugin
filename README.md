# OM-SYSTEM WIFI Plugin (`io.github.xkalin1990.om-system-wifi`)

An Omarchy shell bar plugin and floating photo browser for connecting directly to **OM System** (and compatible **Olympus**) cameras over Wi-Fi to browse, preview, select, and download JPEG and RAW (`.ORF`) photos—no mobile app or card reader required.

## Features
- **Bar widget + popup card:** Shows connection status, scans for camera Wi-Fi networks, connects/disconnects via `nmcli` (automatically restoring your previous Wi-Fi on disconnect), toggles **Split RAW/JPG** folders, and opens the full browser window.
- **Full photo browser window:** Live-themed minimal gallery with `All` / `JPEG` / `RAW` filtering, cached thumbnails, hover lift, and smooth fade-in cards.
- **Multi-select:**
  - Toggle **Select** mode to click anywhere on cards to pick photos.
  - **Ctrl+click** any card to toggle selection directly.
  - **Shift+click** to add a range of photos while keeping existing selections.
  - Click the corner check pill, or press `Space` while previewing.
- **Preview & transfer:** Full-window preview overlay with keyboard navigation (`←`/`→`, `Space`, `Esc`), single-file download, streaming per-file progress bar, pulsing transfer indicator, and completion toast.
- **In-browser Settings menu:** Switch between saving all photos to one folder or separate **JPG** and **RAW** folders, and choose custom paths with a native folder picker (`zenity`). Settings persist in `~/.cache/om-system-wifi/settings.json`.
- **Overwrite guard:** Photos that already exist in your destination folder show a **`✓ Saved`** badge with their select toggle disabled and are skipped during downloads by default (never silently overwritten).

## How It Works
When you enable **Connection to Smartphone** on the camera, it starts a local Wi-Fi access point and exposes an HTTP CGI server at **`http://192.168.0.10`**—the same protocol used by the official **OI.Share** app.

The plugin's Python helper (`scripts/om_system_wifi_cli.py`) sends HTTP requests with `User-Agent: OI.Share v2` to:
- **Inspect the camera:** `/get_caminfo.cgi`, `/get_commandlist.cgi`
- **Switch to playback mode (best-effort):** `/switch_cammode.cgi?mode=play`
- **List folders and photos:** `/get_imglist.cgi?DIR=/DCIM/...` (supports both CSV and XML responses)
- **Fetch thumbnails & previews:** `/get_thumbnail.cgi?DIR=...` and `/get_resizeimg.cgi?DIR=...&size=1024` (cached locally under `~/.cache/om-system-wifi/`)
- **Download full-resolution files:** direct `GET http://192.168.0.10/DCIM/...` with path validation, bounded response sizes, atomic `.part` writes, and streaming JSON progress events

### Wi-Fi vs. Bluetooth
All image browsing and file transfers happen strictly over **Wi-Fi**. OM System cameras use Bluetooth Low Energy (BLE) only for pairing metadata and low-power wake-up signals—not for transferring photos.

## Camera Compatibility
Built for the **OM System OM-3**, and compatible with most Wi-Fi-enabled **OM System and Olympus** cameras that use **OI.Share**.

### Auto-detected SSID prefixes
The built-in Wi-Fi scanner automatically detects networks matching:
- `OM-<digits>-...` (e.g. **OM-1**, **OM-1 II**, **OM-3**, **OM-5**)
- `OLYMPUS...` (many classic Olympus Wi-Fi bodies)

### Notes & limitations
- **Other Olympus prefixes:** Models broadcasting SSIDs like `E-M1...`, `E-M5...`, `E-M10...`, `PEN-...`, or `TG-7-...` won't appear automatically in the scan list yet without widening `SAFE_SSID_RE` in `scripts/om_system_wifi_cli.py`.
- **Firmware differences:** Older and newer firmware may format `get_imglist.cgi` slightly differently or handle `switch_cammode.cgi` differently. Use the **probe** command below to inspect raw responses if a model behaves unexpectedly.
- **Other brands:** Sony, Canon, Nikon, Fujifilm, and Panasonic cameras are **not** supported because they use different Wi-Fi protocols.
- **Internet during transfer:** Joining the camera's hotspot temporarily disconnects your computer from your normal Wi-Fi network (unless you have a second wireless adapter). Click **Disconnect** to switch back automatically.

## Requirements
- Omarchy shell (Quickshell)
- `python3` with `requests`
- `nmcli` (NetworkManager)
- `zenity` *(optional, for the Settings folder picker)*

## Install Locally
Place this directory at `~/.config/omarchy/plugins/io.github.xkalin1990.om-system-wifi/`, then run:

```bash
omarchy plugin validate ~/.config/omarchy/plugins/io.github.xkalin1990.om-system-wifi
omarchy bar put io.github.xkalin1990.om-system-wifi --section right
```

## Remove

```bash
omarchy bar remove io.github.xkalin1990.om-system-wifi
rm -rf ~/.config/omarchy/plugins/io.github.xkalin1990.om-system-wifi
rm -rf ~/.cache/om-system-wifi
omarchy-shell shell rescanPlugins
```

## Troubleshooting / Firmware Probe
If a camera connects over Wi-Fi but photos fail to list or preview, run this while connected to the camera's hotspot to inspect its raw HTTP responses:

```bash
python3 ~/.config/omarchy/plugins/io.github.xkalin1990.om-system-wifi/scripts/om_system_wifi_cli.py probe
```
