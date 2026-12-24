#!/usr/bin/env python3
"""OM-SYSTEM WIFI helper for the io.github.xkalin1990.om-system-wifi Omarchy shell plugin."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import posixpath
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from datetime import datetime
from pathlib import Path
from typing import Any
from urllib.parse import quote

try:
    import requests
except ImportError:
    requests = None

CAMERA_HOST = "http://192.168.0.10"
HEADERS = {"User-Agent": "OI.Share v2"}
CACHE_DIR = Path.home() / ".cache" / "om-system-wifi"
THUMBS_DIR = CACHE_DIR / "thumbs"
PREVIEWS_DIR = CACHE_DIR / "previews"
PREV_WIFI_FILE = CACHE_DIR / "prev_wifi"
SETTINGS_FILE = CACHE_DIR / "settings.json"
DEFAULT_DEST = Path.home() / "Pictures" / "OM-System"

MAX_LIST_BYTES = 4 * 1024 * 1024       # 4 MB
MAX_THUMB_BYTES = 8 * 1024 * 1024      # 8 MB
MAX_PREVIEW_BYTES = 32 * 1024 * 1024   # 32 MB
MAX_FILE_BYTES = 256 * 1024 * 1024     # 256 MB
MAX_ITEMS = 5000

SAFE_SSID_RE = re.compile(r"^OM-\d+-[A-Za-z0-9_-]+$|^OLYMPUS", re.IGNORECASE)
SAFE_NAME_RE = re.compile(r"^[A-Za-z0-9._-]+$")


def load_settings() -> dict[str, Any]:
    defaults: dict[str, Any] = {
        "splitFolders": False,
        "destDir": str(DEFAULT_DEST),
        "jpgDir": str(DEFAULT_DEST / "JPG"),
        "rawDir": str(DEFAULT_DEST / "RAW"),
    }
    if not SETTINGS_FILE.exists():
        return defaults
    try:
        data = json.loads(SETTINGS_FILE.read_text(encoding="utf-8"))
        if isinstance(data, dict):
            defaults["splitFolders"] = bool(data.get("splitFolders", False))
            for key in ("destDir", "jpgDir", "rawDir"):
                val = data.get(key)
                if isinstance(val, str) and val.strip():
                    defaults[key] = str(Path(val.strip()).expanduser())
    except Exception:
        pass
    return defaults


def save_settings(
    split_folders: bool | None = None,
    dest_dir: str | None = None,
    jpg_dir: str | None = None,
    raw_dir: str | None = None,
) -> dict[str, Any]:
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    data = load_settings()
    if split_folders is not None:
        data["splitFolders"] = bool(split_folders)
    if dest_dir is not None and dest_dir.strip():
        data["destDir"] = str(Path(dest_dir.strip()).expanduser())
    if jpg_dir is not None and jpg_dir.strip():
        data["jpgDir"] = str(Path(jpg_dir.strip()).expanduser())
    if raw_dir is not None and raw_dir.strip():
        data["rawDir"] = str(Path(raw_dir.strip()).expanduser())
    SETTINGS_FILE.write_text(json.dumps(data), encoding="utf-8")
    return data


def emit(data: dict[str, Any], code: int = 0) -> None:
    print(json.dumps(data, ensure_ascii=False))
    sys.exit(code)


def run_nmcli(args: list[str], timeout: int = 20) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["nmcli", *args],
        capture_output=True,
        text=True,
        timeout=timeout,
        check=False,
    )


def get_active_wifi_ssid() -> str:
    res = run_nmcli(["-t", "-f", "ACTIVE,SSID", "device", "wifi", "list", "--rescan", "no"], timeout=8)
    if res.returncode != 0:
        return ""
    for line in res.stdout.splitlines():
        if line.startswith("yes:"):
            return line[4:].strip()
    return ""


def scan_camera_ssids(rescan: bool = False) -> list[dict[str, Any]]:
    args = ["-t", "-f", "SSID,SIGNAL,SECURITY,ACTIVE", "device", "wifi", "list"]
    if rescan:
        args.extend(["--rescan", "yes"])
    else:
        args.extend(["--rescan", "no"])
    res = run_nmcli(args, timeout=15)
    found: list[dict[str, Any]] = []
    seen: set[str] = set()
    if res.returncode != 0:
        return found
    for line in res.stdout.splitlines():
        # Fields may contain escaped colons; split from right for last 3 fields
        parts = re.split(r"(?<!\\):", line)
        if len(parts) < 4:
            continue
        ssid = parts[0].replace(r"\:", ":").strip()
        if not ssid or ssid in seen:
            continue
        if SAFE_SSID_RE.search(ssid) or "OM-3" in ssid.upper():
            seen.add(ssid)
            try:
                signal = int(parts[1])
            except ValueError:
                signal = 0
            found.append({
                "ssid": ssid,
                "signal": signal,
                "security": parts[2].strip(),
                "active": parts[3].strip() == "yes",
            })
    found.sort(key=lambda x: x["signal"], reverse=True)
    return found


def has_saved_profile(ssid: str) -> bool:
    res = run_nmcli(["-g", "NAME,TYPE", "connection", "show"], timeout=8)
    if res.returncode != 0:
        return False
    for line in res.stdout.splitlines():
        if ":" in line:
            name, ctype = line.rsplit(":", 1)
            if name.strip() == ssid and "wireless" in ctype:
                return True
    return False


def get_cam_info() -> dict[str, Any] | None:
    if requests is None:
        return None
    try:
        r = requests.get(f"{CAMERA_HOST}/get_caminfo.cgi", headers=HEADERS, timeout=(2.0, 3.0))
        if r.status_code != 200 or len(r.content) > 65536:
            return None
        info: dict[str, Any] = {"raw": r.text[:2000]}
        try:
            root = ET.fromstring(r.text)
            model = root.findtext("model")
            if model:
                info["model"] = model.strip()[:100]
        except ET.ParseError:
            pass
        return info
    except Exception:
        return None


def is_valid_remote_path(path: str) -> bool:
    if not path or not path.startswith("/DCIM/"):
        return False
    if "\x00" in path or "\\" in path:
        return False
    norm = posixpath.normpath(path)
    if not norm.startswith("/DCIM/") and norm != "/DCIM":
        return False
    return norm == path.rstrip("/") or path.endswith("/")


def safe_cache_path(directory: Path, remote_path: str, ext: str) -> Path:
    directory.mkdir(parents=True, exist_ok=True)
    digest = hashlib.sha256(remote_path.encode("utf-8")).hexdigest()[:24]
    return directory / f"{digest}{ext}"


def decode_oly_datetime(date_val: int, time_val: int) -> str:
    """Decode Olympus FAT-packed date/time integers from get_imglist.cgi."""
    try:
        year = ((date_val >> 9) & 0x7F) + 1980
        month = (date_val >> 5) & 0x0F
        day = date_val & 0x1F
        hour = (time_val >> 11) & 0x1F
        minute = (time_val >> 5) & 0x3F
        second = (time_val & 0x1F) * 2
        if 1980 <= year <= 2100 and 1 <= month <= 12 and 1 <= day <= 31:
            dt = datetime(year, month, day, min(hour, 23), min(minute, 59), min(second, 59))
            return dt.strftime("%Y-%m-%d %H:%M:%S")
    except Exception:
        pass
    return ""


def parse_imglist(text: str, current_dir: str) -> tuple[list[str], list[dict[str, Any]]]:
    """Parse Olympus get_imglist.cgi output (CSV lines or XML fallback)."""
    subdirs: list[str] = []
    files: list[dict[str, Any]] = []

    stripped = text.strip()
    if not stripped:
        return subdirs, files

    # Try CSV format: VER_100\n<root>,<dir>,<name>,<size>,<attr>,<date>,<time>
    if not stripped.startswith("<"):
        for line in stripped.splitlines():
            line = line.strip()
            if not line or line.startswith("VER_"):
                continue
            parts = [p.strip() for p in line.split(",")]
            if len(parts) < 5:
                continue
            parent = parts[0] if parts[0].startswith("/") else current_dir
            name = parts[1]
            if not name or not SAFE_NAME_RE.match(name):
                continue
            try:
                size = int(parts[2])
            except ValueError:
                size = 0
            try:
                attr = int(parts[3])
            except ValueError:
                attr = 0
            date_val = int(parts[4]) if len(parts) > 4 and parts[4].isdigit() else 0
            time_val = int(parts[5]) if len(parts) > 5 and parts[5].isdigit() else 0
            full_path = posixpath.normpath(posixpath.join(parent, name))
            if not is_valid_remote_path(full_path) and full_path != "/DCIM":
                continue
            is_dir = bool(attr & 0x10)
            if is_dir:
                subdirs.append(full_path)
            else:
                ext = posixpath.splitext(name)[1].lower()
                kind = "raw" if ext in {".orf", ".ori"} else "jpg" if ext in {".jpg", ".jpeg"} else "other"
                files.append({
                    "name": name,
                    "path": full_path,
                    "dir": parent,
                    "size": max(0, size),
                    "date": decode_oly_datetime(date_val, time_val),
                    "sortKey": f"{date_val:05d}{time_val:05d}{name}",
                    "kind": kind,
                })
        return subdirs, files

    # Basic XML fallback if firmware returns XML
    try:
        root = ET.fromstring(stripped)
        for el in root.iter():
            tag = el.tag.lower()
            if tag in ("dir", "folder"):
                dpath = el.attrib.get("path") or el.text or ""
                if dpath.startswith("/DCIM"):
                    subdirs.append(posixpath.normpath(dpath))
            elif tag in ("file", "img", "item"):
                name = el.attrib.get("name") or el.findtext("name") or ""
                if not name or not SAFE_NAME_RE.match(name):
                    continue
                dpath = el.attrib.get("dir") or current_dir
                full_path = posixpath.normpath(posixpath.join(dpath, name))
                if not is_valid_remote_path(full_path):
                    continue
                size_raw = el.attrib.get("size") or el.findtext("size") or "0"
                size = int(size_raw) if size_raw.isdigit() else 0
                ext = posixpath.splitext(name)[1].lower()
                kind = "raw" if ext in {".orf", ".ori"} else "jpg" if ext in {".jpg", ".jpeg"} else "other"
                files.append({
                    "name": name,
                    "path": full_path,
                    "dir": dpath,
                    "size": max(0, size),
                    "date": "",
                    "sortKey": name,
                    "kind": kind,
                })
    except ET.ParseError:
        pass
    return subdirs, files


def fetch_limited(url: str, max_bytes: int, timeout: tuple[float, float]) -> bytes:
    assert requests is not None
    with requests.get(url, headers=HEADERS, timeout=timeout, stream=True) as r:
        r.raise_for_status()
        chunks: list[bytes] = []
        total = 0
        for chunk in r.iter_content(chunk_size=65536):
            total += len(chunk)
            if total > max_bytes:
                raise ValueError(f"Response exceeded limit ({max_bytes} bytes)")
            chunks.append(chunk)
        return b"".join(chunks)


def cmd_status(args: argparse.Namespace) -> None:
    active_ssid = get_active_wifi_ssid()
    cameras = scan_camera_ssids(rescan=args.rescan)
    on_camera_wifi = bool(active_ssid and (SAFE_SSID_RE.search(active_ssid) or "OM-3" in active_ssid.upper()))
    cam_info = get_cam_info() if on_camera_wifi else None
    if not cam_info and not cameras:
        # Fallback: maybe connected via Ethernet or unusual SSID to 192.168.0.10
        pass
    prev_wifi = PREV_WIFI_FILE.read_text(encoding="utf-8").strip() if PREV_WIFI_FILE.exists() else ""
    saved_ssids = [c["ssid"] for c in cameras if has_saved_profile(c["ssid"])]
    settings = load_settings()
    emit({
        "ok": True,
        "activeSsid": active_ssid,
        "onCameraWifi": on_camera_wifi,
        "connected": cam_info is not None,
        "model": (cam_info or {}).get("model", "OM-System" if cam_info else ""),
        "cameras": cameras,
        "savedSsids": saved_ssids,
        "prevWifi": prev_wifi,
        "defaultDest": settings["destDir"],
        "destDir": settings["destDir"],
        "jpgDir": settings["jpgDir"],
        "rawDir": settings["rawDir"],
        "splitFolders": settings["splitFolders"],
    })


def cmd_connect(args: argparse.Namespace) -> None:
    ssid = args.ssid.strip()
    if not ssid:
        cameras = scan_camera_ssids(rescan=True)
        if not cameras:
            emit({"ok": False, "error": "No OM camera Wi-Fi network found in range."}, 1)
        ssid = cameras[0]["ssid"]

    active = get_active_wifi_ssid()
    if active and active != ssid and not SAFE_SSID_RE.search(active):
        CACHE_DIR.mkdir(parents=True, exist_ok=True)
        PREV_WIFI_FILE.write_text(active, encoding="utf-8")

    if args.password:
        res = run_nmcli(["device", "wifi", "connect", ssid, "password", args.password], timeout=30)
    elif has_saved_profile(ssid):
        res = run_nmcli(["connection", "up", ssid], timeout=30)
    else:
        res = run_nmcli(["device", "wifi", "connect", ssid], timeout=30)

    if res.returncode != 0:
        msg = (res.stderr or res.stdout or "Failed to connect").strip()
        need_password = "secret" in msg.lower() or "password" in msg.lower() or "no network" in msg.lower()
        emit({"ok": False, "error": msg[:240], "needPassword": need_password, "ssid": ssid}, 1)

    cam_info = get_cam_info()
    emit({
        "ok": True,
        "ssid": ssid,
        "connected": cam_info is not None,
        "model": (cam_info or {}).get("model", "OM-System"),
    })


def cmd_disconnect(_args: argparse.Namespace) -> None:
    prev = PREV_WIFI_FILE.read_text(encoding="utf-8").strip() if PREV_WIFI_FILE.exists() else ""
    if prev:
        res = run_nmcli(["connection", "up", prev], timeout=25)
        if res.returncode == 0:
            emit({"ok": True, "reconnectedTo": prev})
    active = get_active_wifi_ssid()
    if active:
        run_nmcli(["connection", "down", active], timeout=15)
    emit({"ok": True, "reconnectedTo": ""})


def cmd_probe(_args: argparse.Namespace) -> None:
    if requests is None:
        emit({"ok": False, "error": "Python requests library is not installed."}, 1)
    out: dict[str, Any] = {}
    for name, url in [
        ("caminfo", f"{CAMERA_HOST}/get_caminfo.cgi"),
        ("commandlist", f"{CAMERA_HOST}/get_commandlist.cgi"),
        ("dcim", f"{CAMERA_HOST}/get_imglist.cgi?DIR=/DCIM"),
    ]:
        try:
            data = fetch_limited(url, 262144, (2.5, 5.0)).decode("utf-8", errors="replace")
            out[name] = data[:4000]
        except Exception as exc:
            out[name] = f"ERROR: {exc}"
    emit({"ok": True, "probe": out})


def is_already_downloaded(
    name: str,
    dest: Path,
    jpg_dir: Path,
    raw_dir: Path,
    split_folders: bool,
) -> bool:
    ext = posixpath.splitext(name)[1].lower()
    target_dir = dest
    if split_folders:
        if ext in {".orf", ".ori"}:
            target_dir = raw_dir
        elif ext in {".jpg", ".jpeg"}:
            target_dir = jpg_dir
    return (target_dir / name).exists()


def cmd_existing(args: argparse.Namespace) -> None:
    settings = load_settings()
    dest = Path(args.dest or settings["destDir"]).expanduser().resolve()
    jpg_dir = Path(args.jpg_dir or settings["jpgDir"]).expanduser().resolve()
    raw_dir = Path(args.raw_dir or settings["rawDir"]).expanduser().resolve()
    split_folders = bool(args.split_folders)
    existing: list[str] = []
    for name in args.names:
        if SAFE_NAME_RE.match(name) and is_already_downloaded(name, dest, jpg_dir, raw_dir, split_folders):
            existing.append(name)
    emit({"ok": True, "existing": existing})


def cmd_list(_args: argparse.Namespace) -> None:
    if requests is None:
        emit({"ok": False, "error": "Python requests library is not installed."}, 1)

    # Best-effort switch to playback mode (some firmware requires play mode to list files)
    try:
        requests.get(f"{CAMERA_HOST}/switch_cammode.cgi?mode=play", headers=HEADERS, timeout=(2.0, 4.0))
    except Exception:
        pass

    queue = ["/DCIM"]
    visited: set[str] = set()
    items: list[dict[str, Any]] = []

    while queue and len(items) < MAX_ITEMS:
        current = queue.pop(0)
        if current in visited:
            continue
        visited.add(current)
        url = f"{CAMERA_HOST}/get_imglist.cgi?DIR={quote(current, safe='/')}"
        try:
            raw = fetch_limited(url, MAX_LIST_BYTES, (3.0, 10.0)).decode("utf-8", errors="replace")
        except Exception as exc:
            if current == "/DCIM":
                emit({"ok": False, "error": f"Could not list camera photos: {exc}"}, 1)
            continue
        subdirs, files = parse_imglist(raw, current)
        for sd in subdirs:
            if sd not in visited:
                queue.append(sd)
        for f in files:
            if f["kind"] in ("jpg", "raw"):
                items.append(f)

    items.sort(key=lambda x: x["sortKey"], reverse=True)
    settings = load_settings()
    dest = Path(settings["destDir"]).expanduser().resolve()
    jpg_dir = Path(settings["jpgDir"]).expanduser().resolve()
    raw_dir = Path(settings["rawDir"]).expanduser().resolve()
    split_folders = bool(settings["splitFolders"])
    for item in items:
        item.pop("sortKey", None)
        item["downloaded"] = is_already_downloaded(item["name"], dest, jpg_dir, raw_dir, split_folders)
    emit({"ok": True, "items": items[:MAX_ITEMS], "count": len(items)})


def cmd_thumb(args: argparse.Namespace) -> None:
    if requests is None:
        emit({"ok": False, "error": "Python requests library is not installed."}, 1)
    rpath = args.path
    if not is_valid_remote_path(rpath):
        emit({"ok": False, "error": "Invalid remote path."}, 1)
    cached = safe_cache_path(THUMBS_DIR, rpath, ".jpg")
    if cached.exists() and cached.stat().st_size > 0:
        emit({"ok": True, "path": str(cached), "cached": True})
    url = f"{CAMERA_HOST}/get_thumbnail.cgi?DIR={quote(rpath, safe='/')}"
    try:
        data = fetch_limited(url, MAX_THUMB_BYTES, (3.0, 10.0))
        cached.write_bytes(data)
        emit({"ok": True, "path": str(cached), "cached": False})
    except Exception as exc:
        emit({"ok": False, "error": str(exc)}, 1)


def cmd_preview(args: argparse.Namespace) -> None:
    if requests is None:
        emit({"ok": False, "error": "Python requests library is not installed."}, 1)
    rpath = args.path
    if not is_valid_remote_path(rpath):
        emit({"ok": False, "error": "Invalid remote path."}, 1)
    cached = safe_cache_path(PREVIEWS_DIR, rpath, ".jpg")
    if cached.exists() and cached.stat().st_size > 0:
        emit({"ok": True, "path": str(cached), "cached": True})

    candidates = [
        f"{CAMERA_HOST}/get_resizeimg.cgi?DIR={quote(rpath, safe='/')}&size=1024",
    ]
    if rpath.lower().endswith((".jpg", ".jpeg")):
        candidates.append(f"{CAMERA_HOST}{quote(rpath, safe='/')}")
    candidates.append(f"{CAMERA_HOST}/get_thumbnail.cgi?DIR={quote(rpath, safe='/')}")

    last_err = "Preview unavailable"
    for url in candidates:
        try:
            data = fetch_limited(url, MAX_PREVIEW_BYTES, (3.0, 15.0))
            if data and len(data) > 256:
                cached.write_bytes(data)
                emit({"ok": True, "path": str(cached), "cached": False})
        except Exception as exc:
            last_err = str(exc)
    emit({"ok": False, "error": last_err}, 1)


def cmd_download(args: argparse.Namespace) -> None:
    if requests is None:
        emit({"ok": False, "error": "Python requests library is not installed."}, 1)
    settings = load_settings()
    dest = Path(args.dest or settings["destDir"]).expanduser().resolve()
    jpg_dir = Path(args.jpg_dir or settings["jpgDir"]).expanduser().resolve()
    raw_dir = Path(args.raw_dir or settings["rawDir"]).expanduser().resolve()
    split_folders = bool(args.split_folders)
    overwrite = bool(args.overwrite)
    dest.mkdir(parents=True, exist_ok=True)
    downloaded: list[str] = []
    skipped: list[str] = []
    errors: list[dict[str, str]] = []
    total = len(args.paths)

    for idx, rpath in enumerate(args.paths, start=1):
        name = posixpath.basename(rpath)
        if not is_valid_remote_path(rpath):
            errors.append({"path": rpath, "error": "Invalid remote path"})
            continue
        if not SAFE_NAME_RE.match(name):
            errors.append({"path": rpath, "error": "Unsafe filename"})
            continue
        ext = posixpath.splitext(name)[1].lower()
        target_dir = dest
        if split_folders:
            if ext in {".orf", ".ori"}:
                target_dir = raw_dir
            elif ext in {".jpg", ".jpeg"}:
                target_dir = jpg_dir
            target_dir.mkdir(parents=True, exist_ok=True)
        target = (target_dir / name).resolve()
        if target.parent != target_dir:
            errors.append({"path": rpath, "error": "Destination escape blocked"})
            continue
        if target.exists() and not overwrite:
            skipped.append(name)
            if args.stream:
                print(json.dumps({
                    "event": "progress",
                    "done": idx,
                    "total": total,
                    "file": name,
                    "pct": round((idx / max(1, total)) * 100),
                }), flush=True)
            continue
        if args.stream:
            print(json.dumps({
                "event": "progress",
                "done": idx - 1,
                "total": total,
                "file": name,
                "pct": round(((idx - 1) / max(1, total)) * 100),
            }), flush=True)
        url = f"{CAMERA_HOST}{quote(rpath, safe='/')}"
        try:
            data = fetch_limited(url, MAX_FILE_BYTES, (3.0, 60.0))
            tmp = target.with_suffix(target.suffix + ".part")
            tmp.write_bytes(data)
            tmp.replace(target)
            downloaded.append(str(target))
            if args.stream:
                print(json.dumps({
                    "event": "progress",
                    "done": idx,
                    "total": total,
                    "file": name,
                    "pct": round((idx / max(1, total)) * 100),
                }), flush=True)
        except Exception as exc:
            errors.append({"path": rpath, "error": str(exc)})

    emit({
        "event": "done",
        "ok": len(errors) == 0 or len(downloaded) > 0 or len(skipped) > 0,
        "dest": str(dest),
        "splitFolders": split_folders,
        "downloaded": downloaded,
        "skipped": skipped,
        "errors": errors,
    })


def cmd_set_config(args: argparse.Namespace) -> None:
    sf: bool | None = None
    if args.split_folders is not None:
        sf = args.split_folders == "true"
    data = save_settings(
        split_folders=sf,
        dest_dir=args.dest_dir,
        jpg_dir=args.jpg_dir,
        raw_dir=args.raw_dir,
    )
    emit({"ok": True, **data})


def main() -> None:
    parser = argparse.ArgumentParser(description="OM-SYSTEM WIFI helper")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_status = sub.add_parser("status")
    p_status.add_argument("--rescan", action="store_true")
    p_status.set_defaults(func=cmd_status)

    p_connect = sub.add_parser("connect")
    p_connect.add_argument("--ssid", default="")
    p_connect.add_argument("--password", default="")
    p_connect.set_defaults(func=cmd_connect)

    p_disconnect = sub.add_parser("disconnect")
    p_disconnect.set_defaults(func=cmd_disconnect)

    p_probe = sub.add_parser("probe")
    p_probe.set_defaults(func=cmd_probe)

    p_list = sub.add_parser("list")
    p_list.set_defaults(func=cmd_list)

    p_thumb = sub.add_parser("thumb")
    p_thumb.add_argument("--path", required=True)
    p_thumb.set_defaults(func=cmd_thumb)

    p_preview = sub.add_parser("preview")
    p_preview.add_argument("--path", required=True)
    p_preview.set_defaults(func=cmd_preview)

    p_dl = sub.add_parser("download")
    p_dl.add_argument("--dest", default="")
    p_dl.add_argument("--jpg-dir", default="")
    p_dl.add_argument("--raw-dir", default="")
    p_dl.add_argument("--stream", action="store_true")
    p_dl.add_argument("--split-folders", action="store_true")
    p_dl.add_argument("--overwrite", action="store_true")
    p_dl.add_argument("--paths", nargs="+", required=True)
    p_dl.set_defaults(func=cmd_download)

    p_ex = sub.add_parser("existing")
    p_ex.add_argument("--dest", default="")
    p_ex.add_argument("--jpg-dir", default="")
    p_ex.add_argument("--raw-dir", default="")
    p_ex.add_argument("--split-folders", action="store_true")
    p_ex.add_argument("--names", nargs="+", required=True)
    p_ex.set_defaults(func=cmd_existing)

    p_cfg = sub.add_parser("set-config")
    p_cfg.add_argument("--split-folders", choices=["true", "false"], default=None)
    p_cfg.add_argument("--dest-dir", default=None)
    p_cfg.add_argument("--jpg-dir", default=None)
    p_cfg.add_argument("--raw-dir", default=None)
    p_cfg.set_defaults(func=cmd_set_config)

    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
