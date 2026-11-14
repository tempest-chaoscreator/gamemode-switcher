#!/usr/bin/env python3
"""Log focused game time while Game Mode is on.

Blocks on Hyprland's focus socket. The process is started niced, with idle
disk priority, and writes the log about once a minute. A dropped socket is
reconnected, so a Hyprland reload does not end the log. It never attaches to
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
FLAG_WAIT_S = 1.0
LOCK_WAIT_S = 2.0

LOCK_FH = None


def state_dir():
    override = os.environ.get("PLAYTIME_STATE_DIR")
    if override:
        return Path(override)
    base = os.environ.get("XDG_STATE_HOME") or str(Path.home() / ".local" / "state")
    return Path(base) / "omarchy" / "gamemode"


def take_lock(path, active_flag=None, wait_s=LOCK_WAIT_S):
    """Block until this process holds the lock, the active flag is gone, or wait_s elapses.

    A replacement watcher waits out the process that is still flushing, instead
    of exiting and leaving Game Mode with nobody recording.
    """
    global LOCK_FH
    path.parent.mkdir(parents=True, exist_ok=True)
    LOCK_FH = open(path, "a", encoding="utf-8")
    deadline = time.monotonic() + wait_s
    while True:
        try:
            fcntl.flock(LOCK_FH, fcntl.LOCK_EX | fcntl.LOCK_NB)
            return True
        except BlockingIOError:
            pass
        if active_flag is not None and not active_flag.exists():
            return False
        if time.monotonic() >= deadline:
            return False
        time.sleep(0.05)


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
    days = data.get("days")
    if not isinstance(days, dict):
        data["days"] = {}
    else:
        # A non-dict bucket used to throw on the next credit and kill the
        # watcher. Drop it. The next slice for that day starts clean.
        for key, bucket in list(days.items()):
            if not isinstance(bucket, dict):
                print(f"playtime: dropping unreadable day {key}", file=sys.stderr)
                days.pop(key, None)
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
        # Steam ids whose manifest was missing, so the stored name is still the title.
        self.unconfirmed = set()
        self.lookup_at = {}
        self.name_retry_s = 30.0
        # Address of the focused window. Title events for any other window
        # must not be logged as if this one renamed itself. activewindow is
        # emitted before activewindowv2, so the address stays blank until
        # that second event: a title line in between still names the
        # previous window.
        self.focus_address = ""
        self.focus_class = ""

    def note_focus(self, class_name, title, mono, wall):
        self.focus_class = class_name or ""
        self.focus_address = ""
        self.set_focus(class_name, title, mono, wall)

    def note_address(self, address):
        self.focus_address = norm_address(address)

    def note_title(self, address, title, mono, wall):
        if not self.focus_address or norm_address(address) != self.focus_address:
            return
        self.set_focus(self.focus_class, title, mono, wall)

    def set_focus(self, class_name, title, mono, wall):
        found = classify(class_name, title, self.native_classes, self.native_titles)
        if found is None:
            self._credit_until(mono, wall)
            self.focus = None
            return
        game_id, fallback = found
        # The same game often renames its window several times a second.
        # Closing the slice on each rename dropped every piece under a second,
        # so a chatty title could record nothing. Keep the slice open.
        if self.focus is not None and self.focus[0] == game_id:
            # A later title must not rename the game. The one exception is a
            # Steam id that arrived with no title at all: the chart would
            # otherwise keep showing "steam:570" after the window named itself.
            self._adopt_title(game_id, title)
            return
        name = self._name(game_id, title or fallback)
        self._remember(game_id, name)
        self._credit_until(mono, wall)
        self.focus = (game_id, name)

    def heartbeat(self, mono, wall):
        self._credit_until(mono, wall)
        self._retry_names()

    def _name(self, game_id, title):
        # A missed Steam manifest is retried. The title stays until it answers,
        # then the manifest name is kept and the lookup stops.
        if game_id in self.names and game_id not in self.unconfirmed:
            return self.names[game_id]
        now = time.monotonic()
        if game_id in self.unconfirmed and now - self.lookup_at.get(game_id, 0) < self.name_retry_s:
            return self.names.get(game_id) or (title or "").strip() or game_id
        self.lookup_at[game_id] = now
        looked = ""
        if game_id.startswith("steam:"):
            looked = self.lookup(game_id.split(":", 1)[1]) or ""
        if looked:
            self.unconfirmed.discard(game_id)
            self.names[game_id] = looked
            return looked
        if game_id not in self.names:
            fallback = (title or "").strip() or game_id
            self.names[game_id] = fallback
            if game_id.startswith("steam:"):
                self.unconfirmed.add(game_id)
        return self.names[game_id]

    def _retry_names(self):
        if not self.unconfirmed:
            return
        now = time.monotonic()
        for game_id in list(self.unconfirmed):
            if now - self.lookup_at.get(game_id, 0) < self.name_retry_s:
                continue
            self.lookup_at[game_id] = now
            appid = game_id.split(":", 1)[1] if game_id.startswith("steam:") else ""
            looked = self.lookup(appid) if appid else ""
            if not looked:
                continue
            self.unconfirmed.discard(game_id)
            self.names[game_id] = looked
            self._remember(game_id, looked)
            if self.focus is not None and self.focus[0] == game_id:
                self.focus = (game_id, looked)

    def _adopt_title(self, game_id, title):
        if game_id not in self.unconfirmed:
            return
        incoming = (title or "").strip()
        if not incoming:
            return
        current = self.names.get(game_id, "")
        if current and current != game_id:
            return
        self.names[game_id] = incoming
        self._remember(game_id, incoming)
        self.focus = (game_id, incoming)

    def _remember(self, game_id, name):
        current = self.log["games"].get(game_id)
        if not isinstance(current, dict) or not current.get("name"):
            self.log["games"][game_id] = {"name": name or game_id}
            self.dirty = True
            return
        # A manifest name replaces a title we stored before Steam answered.
        looked = self.names.get(game_id, "")
        if game_id.startswith("steam:") and looked and looked == name and current.get("name") != name:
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
        key = day.isoformat()
        bucket = self.log["days"].get(key)
        if not isinstance(bucket, dict):
            bucket = {}
            self.log["days"][key] = bucket
        previous = bucket.get(game_id, 0)
        if not isinstance(previous, (int, float)):
            previous = 0
        bucket[game_id] = int(previous or 0) + seconds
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


def take_lines(buffer, chunk):
    """Split a socket read on newlines without cutting a UTF-8 character."""
    if chunk:
        buffer += chunk
    lines = []
    while b"\n" in buffer:
        raw, buffer = buffer.split(b"\n", 1)
        lines.append(raw.decode("utf-8", "replace").strip())
    return buffer, lines


def norm_address(value):
    text = str(value or "").strip().lower()
    if text.startswith("0x"):
        text = text[2:]
    return text


def parse_activewindow(line):
    prefix = "activewindow>>"
    if not line.startswith(prefix):
        return None
    payload = line[len(prefix):]
    class_name, _sep, title = payload.partition(",")
    return class_name.strip(), title.strip()


def parse_activewindowv2(line):
    prefix = "activewindowv2>>"
    if not line.startswith(prefix):
        return None
    return line[len(prefix):].strip()


def parse_windowtitlev2(line):
    """Hyprland 0.56 sends windowtitlev2 as ADDRESS,TITLE. windowtitle is the address only."""
    prefix = "windowtitlev2>>"
    if not line.startswith(prefix):
        return None
    payload = line[len(prefix):]
    address, sep, title = payload.partition(",")
    if not sep:
        return None
    return address.strip(), title.strip()


def handle_line(watcher, line, mono, wall):
    parsed = parse_activewindow(line)
    if parsed is not None:
        watcher.note_focus(parsed[0], parsed[1], mono, wall)
        return
    address = parse_activewindowv2(line)
    if address is not None:
        watcher.note_address(address)
        return
    titled = parse_windowtitlev2(line)
    if titled is not None:
        watcher.note_title(titled[0], titled[1], mono, wall)


def initial_window():
    if os.environ.get("PLAYTIME_SKIP_INITIAL") == "1":
        return "", "", ""
    try:
        raw = subprocess.check_output(["hyprctl", "activewindow", "-j"], text=True, timeout=2)
        data = json.loads(raw)
    except (OSError, subprocess.SubprocessError, json.JSONDecodeError):
        return "", "", ""
    return (
        str(data.get("class") or ""),
        str(data.get("title") or ""),
        str(data.get("address") or ""),
    )


def socket_path():
    override = os.environ.get("PLAYTIME_SOCKET")
    if override:
        return override
    runtime = os.environ.get("XDG_RUNTIME_DIR", "")
    signature = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", "")
    if not runtime or not signature:
        return ""
    return os.path.join(runtime, "hypr", signature, ".socket2.sock")


def _drain_wake(wake_r):
    try:
        os.read(wake_r, 256)
    except OSError:
        pass


def _flush(watcher, log_path):
    now_m = time.monotonic()
    watcher.heartbeat(now_m, datetime.now())
    if watcher.dirty:
        save_log(log_path, watcher.log)
        watcher.dirty = False
        watcher.saved_at = now_m


def _wait_for_socket(active_flag, stopping, wake_r):
    told = False
    while not stopping["value"] and active_flag.exists():
        path = socket_path()
        if path and os.path.exists(path):
            return path
        if not told:
            print("playtime: focus socket is missing", file=sys.stderr)
            told = True
        readable, _w, _x = select.select([wake_r], [], [], FLAG_WAIT_S)
        if wake_r in readable:
            _drain_wake(wake_r)
    return ""


def _adopt_snapshot(watcher):
    # note_focus clears the address until activewindowv2. The snapshot
    # address has to be applied after it, or a later title is ignored.
    class_name, title, address = initial_window()
    now_m = time.monotonic()
    now_w = datetime.now()
    watcher.note_focus(class_name, title, now_m, now_w)
    watcher.note_address(address)
    return now_m


def _read_socket(sock, watcher, log_path, active_flag, wake_r, stopping):
    buffer = b""
    while not stopping["value"]:
        if not active_flag.exists():
            return "stop"
        # Wake about once a second so a removed active flag is noticed quickly.
        readable, _w, _x = select.select([sock, wake_r], [], [], FLAG_WAIT_S)
        now_m = time.monotonic()
        now_w = datetime.now()
        if wake_r in readable:
            _drain_wake(wake_r)
            if stopping["value"]:
                return "stop"
        if sock in readable:
            try:
                chunk = sock.recv(65536)
            except BlockingIOError:
                # select can wake early. That is not a dead socket.
                chunk = None
            except OSError:
                return "drop"
            if chunk is not None:
                if not chunk:
                    return "drop"
                buffer, lines = take_lines(buffer, chunk)
                for line in lines:
                    handle_line(watcher, line, now_m, now_w)
        # A busy socket must not starve the open slice. Credit once a full
        # second has gathered. Skip a shorter wake so a sub-second focus
        # change stays on the slice instead of being dropped.
        if watcher.slice_mono is None or (now_m - watcher.slice_mono) >= 1.0:
            watcher.heartbeat(now_m, now_w)
        if watcher.dirty and (now_m - watcher.saved_at) >= SAVE_EVERY_S:
            save_log(log_path, watcher.log)
            watcher.dirty = False
            watcher.saved_at = now_m
    return "stop"


def run(watcher, log_path, active_flag):
    wake_r, wake_w = os.pipe()
    os.set_blocking(wake_w, False)
    signal.set_wakeup_fd(wake_w)
    stopping = {"value": False}

    def request_stop(_signum, _frame):
        stopping["value"] = True

    signal.signal(signal.SIGTERM, request_stop)
    signal.signal(signal.SIGINT, request_stop)

    announced = False
    try:
        while not stopping["value"] and active_flag.exists():
            path = _wait_for_socket(active_flag, stopping, wake_r)
            if not path:
                break
            sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            connected = False
            status = "drop"
            try:
                try:
                    sock.connect(path)
                    connected = True
                except OSError as exc:
                    if not announced:
                        print(f"playtime: {exc}", file=sys.stderr)
                        announced = True
                if connected:
                    sock.setblocking(False)
                    # Adopting the focused window can dirty the log. Keep the
                    # existing save clock in that case so the new name is not
                    # held for a fresh minute.
                    stamp = _adopt_snapshot(watcher)
                    if not watcher.dirty:
                        watcher.saved_at = stamp
                    status = _read_socket(sock, watcher, log_path, active_flag, wake_r, stopping)
            finally:
                sock.close()
            if not connected:
                readable, _w, _x = select.select([wake_r], [], [], FLAG_WAIT_S)
                if wake_r in readable:
                    _drain_wake(wake_r)
                continue
            if status != "drop":
                break
            # Downtime is not play. A Hyprland reload drops the socket and
            # opens it again; keep this process and pick the log back up.
            # Wait before connecting again. A socket that accepts and then
            # closes at once would otherwise spin this loop.
            _flush(watcher, log_path)
            watcher.focus = None
            if not announced:
                print("playtime: focus socket closed, reconnecting", file=sys.stderr)
                announced = True
            readable, _w, _x = select.select([wake_r], [], [], FLAG_WAIT_S)
            if wake_r in readable:
                _drain_wake(wake_r)
        _flush(watcher, log_path)
        return 0
    finally:
        signal.set_wakeup_fd(-1)
        os.close(wake_r)
        os.close(wake_w)


def _exit_on_signal(_signum, _frame):
    raise SystemExit(0)


def main():
    directory = state_dir()
    active = directory / "active"
    if not take_lock(directory / "playtime.lock", active):
        return 0
    if not active.exists():
        return 0
    pid_path = directory / "playtime.pid"
    try:
        # Install this before the pid file exists, so a signal during startup
        # still reaches the cleanup below. run() replaces it with a flush.
        signal.signal(signal.SIGTERM, _exit_on_signal)
        signal.signal(signal.SIGINT, _exit_on_signal)
        pid_path.write_text(f"{os.getpid()}\n", encoding="utf-8")
        rules = os.environ.get("PLAYTIME_WINDOWS") or str(Path.home() / ".config/hypr/windows.lua")
        classes, titles = load_rules(rules)
        libraries = steam_libraries()
        watcher = Watcher(classes, titles, lambda appid: steam_name(appid, libraries))
        watcher.log = load_log(directory / "playtime.json")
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
    import tempfile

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

    calls = {"n": 0}

    def late_name(appid):
        calls["n"] += 1
        return "Dota 2" if calls["n"] >= 2 else ""

    late = Watcher(classes, titles, late_name)
    late.set_focus("steam_app_570", "Dota 2 - loading", 0, start)
    late.heartbeat(30, start + timedelta(seconds=30))
    stored = late.log["games"].get("steam:570", {}).get("name")
    ok = _expect(f"title before manifest {stored}", stored == "Dota 2 - loading") and ok
    # The real clock between these calls is milliseconds, so the 30s retry
    # would still be waiting. The test asks for the retry now.
    late.name_retry_s = 0
    late._retry_names()
    stored = late.log["games"].get("steam:570", {}).get("name")
    ok = _expect(f"manifest replaced title {stored}", stored == "Dota 2") and ok
    late.set_focus("steam_app_570", "Dota 2 - hero", 50, start + timedelta(seconds=50))
    stored = late.log["games"].get("steam:570", {}).get("name")
    ok = _expect(f"manifest name stuck {stored}", stored == "Dota 2") and ok
    ok = _expect(f"manifest lookups {calls['n']}", calls["n"] == 2) and ok

    spam_calls = {"n": 0}

    def spam_lookup(_appid):
        spam_calls["n"] += 1
        return ""

    spam = Watcher(classes, titles, spam_lookup)
    spam.set_focus("steam_app_570", "Dota 2", 0, start)
    spam.set_focus("steam_app_570", "Dota 2 - loading", 0.4, start + timedelta(milliseconds=400))
    spam.set_focus("steam_app_570", "Dota 2 - menu", 0.8, start + timedelta(milliseconds=800))
    spam.heartbeat(2, start + timedelta(seconds=2))
    spam_seconds = spam.log["days"].get("2026-11-11", {}).get("steam:570")
    ok = _expect(f"title spam kept the slice {spam.log['days']}", spam_seconds == 2) and ok
    ok = _expect(f"title spam lookups {spam_calls['n']}", spam_calls["n"] == 1) and ok

    blank_calls = {"n": 0}

    def blank_lookup(_appid):
        blank_calls["n"] += 1
        return ""

    blank = Watcher(classes, titles, blank_lookup)
    blank.set_focus("steam_app_570", "", 0, start)
    blank.set_focus("steam_app_570", "Dota 2", 0.4, start + timedelta(milliseconds=400))
    blank.heartbeat(2, start + timedelta(seconds=2))
    blank_name = blank.log["games"].get("steam:570", {}).get("name")
    blank_seconds = blank.log["days"].get("2026-11-11", {}).get("steam:570")
    ok = _expect(f"blank title adopted {blank_name}", blank_name == "Dota 2") and ok
    ok = _expect(f"blank title kept the slice {blank.log['days']}", blank_seconds == 2) and ok
    ok = _expect(f"blank title lookups {blank_calls['n']}", blank_calls["n"] == 1) and ok

    flick = Watcher(classes, titles, lambda _appid: "")
    flick.set_focus("dota2", "Dota 2", 0, start)
    flick.set_focus("foot", "term", 0.4, start + timedelta(milliseconds=400))
    flick.heartbeat(2, start + timedelta(seconds=2))
    ok = _expect(f"sub-second leave dropped {flick.log['days']}", flick.log["days"] == {}) and ok

    raw = "activewindow>>steam_app_570,Café\n".encode()
    split = raw.index(bytes([0xC3])) + 1
    buf, lines = take_lines(b"", raw[:split])
    ok = _expect(f"partial utf-8 emitted {lines}", lines == []) and ok
    _buf, lines = take_lines(buf, raw[split:])
    ok = _expect(f"utf-8 line {lines}", lines == ["activewindow>>steam_app_570,Café"]) and ok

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
    ok = _expect(
        "v2 is not v1",
        parse_activewindow("activewindowv2>>55eacb3698c0") is None,
    ) and ok
    ok = _expect(
        "address event",
        parse_activewindowv2("activewindowv2>>55eacb3698c0") == "55eacb3698c0",
    ) and ok
    titled = parse_windowtitlev2("windowtitlev2>>55eacb3698c0,Café, loading")
    ok = _expect(f"title event {titled}", titled == ("55eacb3698c0", "Café, loading")) and ok
    ok = _expect("bare title event", parse_windowtitlev2("windowtitle>>55eacb3698c0") is None) and ok

    titled_game = Watcher(["dota2"], ["^Stoneshard"], lambda _appid: "")
    # activewindow, then the previous window's title, then activewindowv2,
    # then the real title. The sandwiched title must not become the name.
    handle_line(titled_game, "activewindow>>,", 0, start)
    handle_line(titled_game, "windowtitlev2>>aaa,Wrong Game", 0.1, start + timedelta(milliseconds=100))
    handle_line(titled_game, "activewindowv2>>0xABC", 0.1, start + timedelta(milliseconds=100))
    handle_line(titled_game, "windowtitlev2>>abc,Stoneshard 0.9", 0.2, start + timedelta(milliseconds=200))
    handle_line(titled_game, "windowtitlev2>>fff,Other Game", 0.4, start + timedelta(milliseconds=400))
    titled_game.heartbeat(3, start + timedelta(seconds=3))
    titled_name = titled_game.log["games"].get("title:^Stoneshard", {}).get("name")
    titled_seconds = titled_game.log["days"].get("2026-11-11", {}).get("title:^Stoneshard")
    ok = _expect(f"focused title rename {titled_name}", titled_name == "Stoneshard 0.9") and ok
    ok = _expect(f"focused title seconds {titled_seconds}", titled_seconds == 3) and ok
    ok = _expect("stale title ignored", "Wrong Game" not in str(titled_game.log["games"])) and ok
    ok = _expect("background title ignored", "Other Game" not in str(titled_game.log["games"])) and ok
    with tempfile.TemporaryDirectory() as tmp:
        bad_path = Path(tmp) / "playtime.json"
        bad_path.write_text(
            '{"version":1,"games":{},"days":{"2026-11-11":5}}\n',
            encoding="utf-8",
        )
        loaded = load_log(bad_path)
        ok = _expect(f"load drops bad day {loaded['days']}", loaded["days"] == {}) and ok

    noon = datetime(2026, 11, 11, 12, 0, 0)
    broken = Watcher(classes, titles, lambda _appid: "")
    broken.log["days"]["2026-11-11"] = 5
    broken.set_focus("dota2", "Dota 2", 0, noon)
    broken.heartbeat(30, noon + timedelta(seconds=30))
    broken_day = broken.log["days"].get("2026-11-11", {}).get("class:dota2")
    ok = _expect(f"bad day bucket {broken.log['days']}", broken_day == 30) and ok

    ok = _expect("fast toggle", race_check()) and ok

    if ok:
        print("playtime self-check ok")
        return 0
    return 1


def _race_server(sock_path, stop):
    import threading

    server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    server.bind(sock_path)
    server.listen(16)
    server.settimeout(0.2)
    clients = []

    def accept_loop():
        while not stop["value"]:
            try:
                conn, _addr = server.accept()
            except socket.timeout:
                continue
            except OSError:
                break
            conn.setblocking(False)
            clients.append(conn)

    thread = threading.Thread(target=accept_loop, daemon=True)
    thread.start()
    return server, clients, thread


def _race_spawn(script, env):
    return subprocess.Popen(
        [sys.executable, str(script)],
        env=env,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )


def _race_finish(proc, timeout=4):
    if proc.poll() is not None:
        return proc.returncode
    proc.send_signal(signal.SIGTERM)
    try:
        return proc.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        proc.kill()
        proc.wait(timeout=2)
        return None


def race_check():
    import tempfile

    stop = {"value": False}
    server = None
    clients = []
    procs = []
    try:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)
            windows = path / "windows.lua"
            windows.write_text(
                'local native_game_classes = {"dota2"}\nlocal native_game_titles = {}\n',
                encoding="utf-8",
            )
            sock_path = path / "hypr.sock"
            server, clients, _thread = _race_server(str(sock_path), stop)
            env = os.environ.copy()
            env.update({
                "PLAYTIME_STATE_DIR": str(path),
                "PLAYTIME_SOCKET": str(sock_path),
                "PLAYTIME_SKIP_INITIAL": "1",
                "PLAYTIME_WINDOWS": str(windows),
            })
            script = Path(__file__).resolve()
            active = path / "active"
            pid_path = path / "playtime.pid"
            log_path = path / "playtime.json"

            # Overlapping start: the second waits, then takes over after SIGTERM.
            active.write_text("1", encoding="utf-8")
            first = _race_spawn(script, env)
            procs.append(first)
            deadline = time.monotonic() + 2
            while time.monotonic() < deadline and not pid_path.exists():
                time.sleep(0.02)
            if not pid_path.exists():
                print("race: first watcher never wrote a pid", file=sys.stderr)
                return False
            second = _race_spawn(script, env)
            procs.append(second)
            time.sleep(0.15)
            if second.poll() is not None:
                print("race: second watcher exited instead of waiting", file=sys.stderr)
                return False
            first.send_signal(signal.SIGTERM)
            if _race_finish(first) is None:
                print("race: first watcher ignored SIGTERM", file=sys.stderr)
                return False
            deadline = time.monotonic() + 3
            while time.monotonic() < deadline:
                text = pid_path.read_text(encoding="utf-8").strip() if pid_path.exists() else ""
                if text and text != str(first.pid) and second.poll() is None:
                    break
                time.sleep(0.05)
            else:
                print("race: second watcher did not take the lock", file=sys.stderr)
                return False

            # Removing the flag, with no signal, has to end the watcher.
            active.unlink()
            try:
                code = second.wait(timeout=3)
            except subprocess.TimeoutExpired:
                print("race: watcher kept running after the flag was removed", file=sys.stderr)
                return False
            if code not in (0, -signal.SIGTERM):
                print(f"race: flag removal exit {code}", file=sys.stderr)
                return False
            if pid_path.exists():
                print("race: pid file left behind", file=sys.stderr)
                return False

            # A burst of start/stop must not leave a process or a broken log.
            for _i in range(6):
                active.write_text("1", encoding="utf-8")
                proc = _race_spawn(script, env)
                procs.append(proc)
                time.sleep(0.04)
                active.unlink(missing_ok=True)
                if _race_finish(proc) is None:
                    print("race: burst watcher did not exit", file=sys.stderr)
                    return False
            if pid_path.exists():
                print("race: pid file left after the burst", file=sys.stderr)
                return False

            # One quiet session still records the focused game.
            active.write_text("1", encoding="utf-8")
            proc = _race_spawn(script, env)
            procs.append(proc)
            deadline = time.monotonic() + 2
            while time.monotonic() < deadline and not pid_path.exists():
                time.sleep(0.02)
            deadline = time.monotonic() + 2
            while time.monotonic() < deadline and not clients:
                time.sleep(0.02)
            if not clients:
                print("race: watcher never connected", file=sys.stderr)
                return False
            time.sleep(0.05)
            for conn in list(clients):
                try:
                    conn.sendall(b"activewindow>>steam_app_570,Dota 2\n")
                except OSError:
                    pass
            time.sleep(1.2)
            if _race_finish(proc) is None:
                print("race: session watcher did not exit", file=sys.stderr)
                return False
            try:
                log = json.loads(log_path.read_text(encoding="utf-8"))
            except (OSError, json.JSONDecodeError) as exc:
                print(f"race: log unreadable ({exc})", file=sys.stderr)
                return False
            day = log.get("days", {}).get(datetime.now().date().isoformat(), {})
            if int(day.get("steam:570", 0) or 0) < 1:
                print(f"race: session was not recorded {log.get('days')}", file=sys.stderr)
                return False

            # Closing the socket while the flag remains has to reconnect.
            active.write_text("1", encoding="utf-8")
            proc = _race_spawn(script, env)
            procs.append(proc)
            mark = len(clients)
            deadline = time.monotonic() + 3
            while time.monotonic() < deadline and len(clients) <= mark:
                time.sleep(0.02)
            if len(clients) <= mark:
                print("race: reconnect watcher never connected", file=sys.stderr)
                return False
            time.sleep(0.1)
            # Snapshot the length before close. A reconnect during the close
            # appends past this index, so it is not closed and not missed.
            closed_at = len(clients)
            for conn in clients[mark:closed_at]:
                try:
                    conn.close()
                except OSError:
                    pass
            deadline = time.monotonic() + 3
            while time.monotonic() < deadline and len(clients) <= closed_at:
                time.sleep(0.02)
            if len(clients) <= closed_at:
                print("race: watcher did not reconnect", file=sys.stderr)
                return False
            time.sleep(0.05)
            for conn in clients[closed_at:]:
                try:
                    conn.sendall(b"activewindow>>dota2,Dota 2\n")
                except OSError:
                    pass
            time.sleep(1.2)
            if _race_finish(proc) is None:
                print("race: reconnect watcher did not exit", file=sys.stderr)
                return False
            try:
                log = json.loads(log_path.read_text(encoding="utf-8"))
            except (OSError, json.JSONDecodeError) as exc:
                print(f"race: reconnect log unreadable ({exc})", file=sys.stderr)
                return False
            day = log.get("days", {}).get(datetime.now().date().isoformat(), {})
            if int(day.get("class:dota2", 0) or 0) < 1:
                print(f"race: reconnect was not recorded {log.get('days')}", file=sys.stderr)
                return False
            return True
    finally:
        stop["value"] = True
        for proc in procs:
            if proc.poll() is None:
                proc.kill()
                proc.wait(timeout=2)
        for conn in clients:
            try:
                conn.close()
            except OSError:
                pass
        if server is not None:
            server.close()


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "--self-check":
        raise SystemExit(self_check())
    raise SystemExit(main())
