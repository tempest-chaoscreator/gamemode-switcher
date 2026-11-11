#!/usr/bin/env python3
"""Log focused game time while Game Mode is on.

Blocks on Hyprland's focus socket. The process is started niced, with idle
disk priority, and writes the log about once a minute. It never attaches to
the game.
"""

import fcntl
import json
import os
import re
import select
import signal
import socket
import subprocess
import sys
import time
from datetime import datetime, timedelta
from pathlib import Path

SLICE_CAP_S = 120
SAVE_EVERY_S = 60

LOCK_FH = None


def state_dir():
    override = os.environ.get("PLAYTIME_STATE_DIR")
    if override:
        return Path(override)
    base = os.environ.get("XDG_STATE_HOME") or str(Path.home() / ".local" / "state")
    return Path(base) / "omarchy" / "gamemode"


def take_lock(path):
    global LOCK_FH
    path.parent.mkdir(parents=True, exist_ok=True)
    LOCK_FH = open(path, "a", encoding="utf-8")
    try:
        fcntl.flock(LOCK_FH, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        return False
    return True


def lua_string_list(text, name):
    match = re.search(rf"local\s+{re.escape(name)}\s*=\s*\{{(.*?)\}}", text, re.S)
    if not match:
        return []
    return re.findall(r'"((?:\\.|[^"\\])*)"', match.group(1))


def load_rules(path):
    try:
        text = Path(path).read_text(encoding="utf-8")
    except OSError:
        return [], []
    return lua_string_list(text, "native_game_classes"), lua_string_list(text, "native_game_titles")


def steam_libraries():
    roots = []
    seen = set()
    candidates = [
        Path.home() / ".local/share/Steam/steamapps/libraryfolders.vdf",
        Path.home() / ".steam/steam/steamapps/libraryfolders.vdf",
    ]
    extra = os.environ.get("PLAYTIME_LIBRARYFOLDERS")
    if extra:
        candidates.insert(0, Path(extra))
    for folders in candidates:
        try:
            text = folders.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        for raw in re.findall(r'"path"\s+"([^"]+)"', text):
            path = Path(os.path.expanduser(raw.replace("\\\\", "\\")))
            try:
                key = str(path.resolve())
            except OSError:
                key = str(path)
            if key in seen:
                continue
            seen.add(key)
            roots.append(path / "steamapps")
    if not roots:
        roots.append(Path.home() / ".local/share/Steam/steamapps")
    return roots


def steam_name(appid, libraries=None):
    appid = str(appid)
    for library in libraries if libraries is not None else steam_libraries():
        manifest = library / f"appmanifest_{appid}.acf"
        try:
            text = manifest.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        match = re.search(r'"name"\s+"([^"]*)"', text)
        if match and match.group(1).strip():
            return match.group(1).strip()
    return ""


def classify(class_name, title, native_classes, native_titles):
    class_name = class_name or ""
    title = title or ""
    steam = re.fullmatch(r"steam_app_([0-9]+)", class_name)
    if steam:
        return f"steam:{steam.group(1)}", title
    if class_name and class_name in native_classes:
        return f"class:{class_name}", title or class_name
    for pattern in native_titles:
        try:
            if pattern and re.search(pattern, title):
                return f"title:{pattern}", title
        except re.error:
            continue
    return None


def empty_log():
    return {"version": 1, "games": {}, "days": {}}


def load_log(path):
    if not path.exists():
        return empty_log()
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        print(f"playtime: not overwriting unreadable log ({exc})", file=sys.stderr)
        raise SystemExit(1) from exc
    if not isinstance(data, dict):
        print("playtime: not overwriting unreadable log", file=sys.stderr)
        raise SystemExit(1)
    data.setdefault("version", 1)
    if not isinstance(data.get("games"), dict):
        data["games"] = {}
    if not isinstance(data.get("days"), dict):
        data["days"] = {}
    return data


def save_log(path, log):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name("playtime.json.tmp")
    payload = json.dumps(log, indent=2, sort_keys=True) + "\n"
    with open(tmp, "w", encoding="utf-8") as handle:
        handle.write(payload)
        handle.flush()
        os.fsync(handle.fileno())
    os.replace(tmp, path)


class Watcher:
    def __init__(self, native_classes, native_titles, lookup):
        self.native_classes = set(native_classes)
        self.native_titles = list(native_titles)
        self.lookup = lookup
        self.log = empty_log()
        self.focus = None
        self.slice_mono = None
        self.slice_wall = None
        self.dirty = False
        self.saved_at = 0.0
        self.names = {}

    def set_focus(self, class_name, title, mono, wall):
        self._credit_until(mono, wall)
        found = classify(class_name, title, self.native_classes, self.native_titles)
        if found is None:
            self.focus = None
            return
        game_id, fallback = found
        name = self._name(game_id, title or fallback)
        self._remember(game_id, name)
        self.focus = (game_id, name)

    def heartbeat(self, mono, wall):
        self._credit_until(mono, wall)

    def _name(self, game_id, title):
        if game_id in self.names:
            return self.names[game_id]
        name = ""
        if game_id.startswith("steam:"):
            name = self.lookup(game_id.split(":", 1)[1]) or ""
        if not name:
            name = (title or "").strip() or game_id
        self.names[game_id] = name
        return name

    def _remember(self, game_id, name):
        current = self.log["games"].get(game_id)
        if not isinstance(current, dict) or not current.get("name"):
            self.log["games"][game_id] = {"name": name or game_id}
            self.dirty = True
            return
        # A manifest name replaces a title we stored before Steam answered.
        if game_id.startswith("steam:") and name and current.get("name") != name:
            looked = self.names.get(game_id, "")
            if looked and looked == name and current.get("name") != looked:
                current["name"] = name
                self.dirty = True

    def _credit_until(self, mono, wall):
        if self.slice_mono is None:
            self.slice_mono = mono
            self.slice_wall = wall
            return
        elapsed = mono - self.slice_mono
        start_wall = self.slice_wall
        self.slice_mono = mono
        self.slice_wall = wall
        if self.focus is None or elapsed < 1 or elapsed > SLICE_CAP_S:
            return
        game_id, name = self.focus
        self._spread(game_id, name, elapsed, start_wall, wall)

    def _spread(self, game_id, name, elapsed, start_wall, end_wall):
        pieces = _pieces(elapsed, start_wall, end_wall)
        for day, seconds in pieces:
            self._add(day, game_id, name, seconds)

    def _add(self, day, game_id, name, seconds):
        seconds = int(round(seconds))
        if seconds <= 0:
            return
        self._remember(game_id, name)
        bucket = self.log["days"].setdefault(day.isoformat(), {})
        bucket[game_id] = int(bucket.get(game_id, 0) or 0) + seconds
        self.dirty = True


def _pieces(elapsed, start_wall, end_wall):
    wall_elapsed = (end_wall - start_wall).total_seconds()
    if wall_elapsed <= 0 or abs(wall_elapsed - elapsed) > 5:
        return [(start_wall.date(), elapsed)]
    if start_wall.date() == end_wall.date():
        return [(start_wall.date(), elapsed)]
    midnight = datetime.combine(start_wall.date() + timedelta(days=1), datetime.min.time())
    first_wall = (midnight - start_wall).total_seconds()
    first = elapsed * max(0.0, min(wall_elapsed, first_wall)) / wall_elapsed
    first_rounded = int(round(first))
    second = int(round(elapsed)) - first_rounded
    out = []
    if first_rounded > 0:
        out.append((start_wall.date(), first_rounded))
    if second > 0:
        out.append((end_wall.date(), second))
    return out


def parse_activewindow(line):
    prefix = "activewindow>>"
    if not line.startswith(prefix):
        return None
    payload = line[len(prefix):]
    class_name, _sep, title = payload.partition(",")
    return class_name.strip(), title.strip()


def initial_window():
    if os.environ.get("PLAYTIME_SKIP_INITIAL") == "1":
        return "", ""
    try:
        raw = subprocess.check_output(["hyprctl", "activewindow", "-j"], text=True, timeout=2)
        data = json.loads(raw)
    except (OSError, subprocess.SubprocessError, json.JSONDecodeError):
        return "", ""
    return str(data.get("class") or ""), str(data.get("title") or "")


def socket_path():
    override = os.environ.get("PLAYTIME_SOCKET")
    if override:
        return override
    runtime = os.environ.get("XDG_RUNTIME_DIR", "")
    signature = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", "")
    if not runtime or not signature:
        return ""
    return os.path.join(runtime, "hypr", signature, ".socket2.sock")


def run(watcher, log_path, active_flag):
    path = socket_path()
    if not path or not os.path.exists(path):
        print("playtime: focus socket is missing", file=sys.stderr)
        return 0
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        sock.connect(path)
    except OSError as exc:
        print(f"playtime: {exc}", file=sys.stderr)
        return 0
    sock.setblocking(False)

    wake_r, wake_w = os.pipe()
    os.set_blocking(wake_w, False)
    signal.set_wakeup_fd(wake_w)
    stopping = {"value": False}

    def request_stop(_signum, _frame):
        stopping["value"] = True

    signal.signal(signal.SIGTERM, request_stop)
    signal.signal(signal.SIGINT, request_stop)

    class_name, title = initial_window()
    now_m = time.monotonic()
    now_w = datetime.now()
    watcher.set_focus(class_name, title, now_m, now_w)
    watcher.saved_at = now_m
    buffer = ""

    while not stopping["value"]:
        if not active_flag.exists():
            break
        readable, _w, _x = select.select([sock, wake_r], [], [], SAVE_EVERY_S)
        now_m = time.monotonic()
        now_w = datetime.now()
        if wake_r in readable:
            try:
                os.read(wake_r, 256)
            except OSError:
                pass
            if stopping["value"]:
                break
        if sock in readable:
            try:
                chunk = sock.recv(65536)
            except OSError:
                break
            if not chunk:
                break
            buffer += chunk.decode("utf-8", "replace")
            while "\n" in buffer:
                line, buffer = buffer.split("\n", 1)
                parsed = parse_activewindow(line.strip())
                if parsed is None:
                    continue
                watcher.set_focus(parsed[0], parsed[1], now_m, now_w)
        else:
            watcher.heartbeat(now_m, now_w)
        if watcher.dirty and (now_m - watcher.saved_at) >= SAVE_EVERY_S:
            save_log(log_path, watcher.log)
            watcher.dirty = False
            watcher.saved_at = now_m

    watcher.heartbeat(time.monotonic(), datetime.now())
    if watcher.dirty:
        save_log(log_path, watcher.log)
        watcher.dirty = False
    return 0


def main():
    directory = state_dir()
    if not take_lock(directory / "playtime.lock"):
        return 0
    active = directory / "active"
    if not active.exists():
        return 0
    pid_path = directory / "playtime.pid"
    pid_path.write_text(f"{os.getpid()}\n", encoding="utf-8")
    rules = os.environ.get("PLAYTIME_WINDOWS") or str(Path.home() / ".config/hypr/windows.lua")
    classes, titles = load_rules(rules)
    libraries = steam_libraries()
    watcher = Watcher(classes, titles, lambda appid: steam_name(appid, libraries))
    watcher.log = load_log(directory / "playtime.json")
    try:
        return run(watcher, directory / "playtime.json", active)
    finally:
        try:
            if pid_path.exists() and pid_path.read_text(encoding="utf-8").strip() == str(os.getpid()):
                pid_path.unlink()
        except OSError:
            pass


def _expect(label, cond):
    if cond:
        return True
    print(label, file=sys.stderr)
    return False


def self_check():
    ok = True
    classes = ["dota2", "FTL.amd64"]
    titles = ["^Stoneshard"]
    found = classify("steam_app_570", "Dota 2", classes, titles)
    ok = _expect(f"steam classify {found}", found == ("steam:570", "Dota 2")) and ok
    ok = _expect("steam client counted", classify("steam", "Steam", classes, titles) is None) and ok
    ok = _expect("terminal counted", classify("foot", "omarchy: ~", classes, titles) is None) and ok
    native = classify("dota2", "Dota 2", classes, titles)
    ok = _expect(f"native classify {native}", native == ("class:dota2", "Dota 2")) and ok
    titled = classify("", "Stoneshard 0.9", classes, titles)
    ok = _expect(f"title classify {titled}", titled == ("title:^Stoneshard", "Stoneshard 0.9")) and ok

    start = datetime(2026, 11, 11, 23, 59, 40)
    watcher = Watcher(classes, titles, lambda appid: "Dota 2" if appid == "570" else "")
    watcher.set_focus("steam_app_570", "Dota 2", 0, start)
    watcher.heartbeat(50, start + timedelta(seconds=50))
    days = watcher.log["days"]
    ok = _expect(f"midnight first {days}", days.get("2026-11-11", {}).get("steam:570") == 20) and ok
    ok = _expect(f"midnight second {days}", days.get("2026-11-12", {}).get("steam:570") == 30) and ok
    ok = _expect("steam name", watcher.log["games"]["steam:570"]["name"] == "Dota 2") and ok

    jumped = Watcher(classes, titles, lambda _appid: "")
    jumped.set_focus("dota2", "Dota 2", 0, start)
    jumped.heartbeat(60, start + timedelta(hours=2))
    jumped_day = jumped.log["days"].get("2026-11-11", {}).get("class:dota2")
    ok = _expect(f"suspend credit {jumped.log['days']}", jumped_day == 60) and ok
    ok = _expect("suspend spilled a day", "2026-11-12" not in jumped.log["days"]) and ok

    idle = Watcher(classes, titles, lambda _appid: "")
    idle.set_focus("foot", "term", 0, start)
    idle.heartbeat(60, start + timedelta(seconds=60))
    ok = _expect(f"non-game credited {idle.log['days']}", idle.log["days"] == {}) and ok

    huge = Watcher(classes, titles, lambda _appid: "")
    huge.set_focus("dota2", "Dota 2", 0, start)
    huge.heartbeat(500, start + timedelta(seconds=500))
    ok = _expect(f"long gap credited {huge.log['days']}", huge.log["days"] == {}) and ok

    same = Watcher(classes, titles, lambda _appid: "")
    same.set_focus("dota2", "Dota 2", 0, start)
    same.heartbeat(30, start + timedelta(seconds=30))
    same.set_focus("dota2", "Dota 2 - loading", 40, start + timedelta(seconds=40))
    ok = _expect("renamed native game", same.log["games"]["class:dota2"]["name"] == "Dota 2") and ok

    rules = Path.home() / ".config/hypr/windows.lua"
    if rules.exists():
        live_classes, live_titles = load_rules(rules)
        ok = _expect("windows.lua classes", "dota2" in live_classes) and ok
        ok = _expect("windows.lua titles", "^Stoneshard" in live_titles) and ok
    manifest = Path.home() / ".local/share/Steam/steamapps/appmanifest_570.acf"
    if manifest.exists():
        ok = _expect(f"manifest name {steam_name('570')!r}", steam_name("570") == "Dota 2") and ok

    line = parse_activewindow("activewindow>>steam_app_892970,Valheim")
    ok = _expect(f"event {line}", line == ("steam_app_892970", "Valheim")) and ok
    ok = _expect("other event", parse_activewindow("openwindow>>1") is None) and ok

    if ok:
        print("playtime self-check ok")
        return 0
    return 1


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "--self-check":
        raise SystemExit(self_check())
    raise SystemExit(main())
