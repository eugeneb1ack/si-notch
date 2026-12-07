#!/usr/bin/env python3
"""Read-only si-notch schedule catalog. Outputs display metadata, never job bodies."""
import datetime
import hashlib
import itertools
import json
import math
import os
from pathlib import Path
import re
import sqlite3
import stat
import sys

LIMIT = 200
PROFILE = re.compile(r"[A-Za-z0-9_-]{1,80}\Z")
SAFE_STATE = {"scheduled", "active", "enabled", "paused", "disabled", "completed", "failed", "running",
              "pending", "archived", "expired", "stopped", "error", "idle", "succeeded", "ok", "skipped"}


def label(v, limit=120):
    return " ".join("".join(c if c.isprintable() else " " for c in v).split())[:limit] if isinstance(v, str) else ""


def stamp(v):
    if isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v):
        seconds = v / 1000 if v > 10**11 else v
        return seconds if 0 < seconds < 10**11 else None
    if isinstance(v, str):
        try:
            dt = datetime.datetime.fromisoformat(v.replace("Z", "+00:00"))
            # Naive provider dates cannot safely be interpreted in the viewer's timezone.
            return stamp(dt.timestamp()) if dt.tzinfo is not None else None
        except (ValueError, OverflowError, OSError):
            pass
    return None


def trusted(path):
    if not path.is_absolute() or ".." in path.parts or any(p.is_symlink() for p in [*path.parents, path]):
        raise ValueError("unsafe location")
    return path


def owned_file(path, limit=None):
    trusted(path)
    try:
        s = path.stat()
    except FileNotFoundError:
        return False
    if s.st_uid != os.getuid() or not stat.S_ISREG(s.st_mode) or (limit is not None and s.st_size > limit):
        raise ValueError("unsafe source")
    return True


def read_small(path, limit):
    if not owned_file(path, limit):
        raise FileNotFoundError
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as f:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid():
            raise ValueError("unsafe source")
        b = f.read(limit+1)
    if len(b) > limit:
        raise ValueError("oversized source")
    return b


def job(identifier, name, schedule, state, upcoming, last, tz=None, result=None, target=None):
    if not isinstance(identifier, str) or not identifier or len(identifier) > 512:
        raise ValueError("invalid identity")
    short = lambda v: label(v, 30).lower() if label(v, 30).lower() in SAFE_STATE else ""
    return {"id": hashlib.sha256(identifier.encode()).hexdigest()[:32], "name": label(name),
            "schedule": label(schedule, 180), "state": short(state), "next": stamp(upcoming),
            "last": stamp(last), "timezone": label(tz, 64), "result": short(result),
            "target": target if isinstance(target,str) and re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]{0,95}",target) else None}


def group(provider, profile, rows=(), status="ok", more=False):
    return {"provider": provider, "profile": profile, "status": status, "more": more, "rows": list(rows)}


def hermes(root, profile):
    path = root / "cron/jobs.json"
    try:
        payload = json.loads(read_small(path, 8*1024*1024))
        raw = payload["jobs"]
        if not isinstance(raw, list):
            raise ValueError()
        rows = []
        for j in raw:
            # Hermes may derive an unnamed job's display name from the prompt.
            # Suppress that default instead of leaking the prompt through a title.
            name = label(j.get("name"))
            prompt = label(j.get("prompt"), 200)
            if name and prompt and prompt.casefold().startswith(name.rstrip(".…").strip().casefold()):
                name = ""
            schedule = j.get("schedule") or {}
            display = j.get("schedule_display") or (schedule.get("expr") or schedule.get("display") if isinstance(schedule, dict) else "")
            state = "paused" if j.get("enabled") is False else j.get("state")
            rows.append(job(j["id"], name, display, state, j.get("next_run_at"), j.get("last_run_at"),
                            j.get("timezone"), j.get("last_status")))
        return group("hermes", profile, sorted(rows, key=lambda r: (r["state"] in {"paused","completed","disabled","archived"}, r["next"] or math.inf, r["id"]))[:LIMIT], more=len(rows)>LIMIT)
    except FileNotFoundError:
        return group("hermes", profile, status="empty" if root.is_dir() else "missing")
    except (OSError, ValueError, TypeError, KeyError, AttributeError):
        return group("hermes", profile, status="unavailable")


def codex(home):
    db = home / "sqlite/codex.db"
    rows = {}
    more = False
    try:
        if owned_file(db):
            for suffix in ("-wal", "-shm"):
                owned_file(Path(str(db)+suffix))
            from contextlib import closing
            with closing(sqlite3.connect(db.as_uri()+"?mode=ro", uri=True, timeout=0.5)) as conn:
                conn.execute("PRAGMA query_only=ON")
                columns = {r[1] for r in conn.execute("PRAGMA table_info(automations)")}
                if columns and not {"id", "name", "rrule", "status"} <= columns:
                    raise ValueError("unsupported schema")
                if columns:
                    scope = [c for c in ("account_id","user_id") if c in columns]
                    if scope and len(conn.execute("SELECT DISTINCT "+",".join(scope)+" FROM automations LIMIT 2").fetchall()) > 1:
                        return group("codex", "", status="multipleAccounts")
                    fields = ["id","name","rrule","status"] + [c if c in columns else "NULL" for c in ("next_run_at","last_run_at","remote_host")]
                    where = " WHERE kind='cron'" if "kind" in columns else ""
                    for ident, name, rr, st, nxt, last, host in conn.execute("SELECT "+",".join(fields)+" FROM automations"+where+" ORDER BY id LIMIT ?", (LIMIT+1,)):
                        if len(rows)>=LIMIT:
                            more=True
                            break
                        rows[ident]=job(ident,name,rr,st,nxt,last,target=host)
        folder = trusted(home/"automations")
        if folder.is_dir():
            for directory in itertools.islice(sorted(folder.iterdir()), LIMIT+1):
                f = directory/"automation.toml"
                if not owned_file(f, 512*1024):
                    continue
                try:
                    import tomllib
                except ImportError:
                    return group("codex","",rows.values(),status="partialParser")
                data = tomllib.loads(read_small(f,512*1024).decode())
                ident = data.get("id") or directory.name
                if data.get("kind","cron") != "cron" or ident in rows:
                    continue
                if len(rows)>=LIMIT:
                    more=True
                    break
                rows[ident]=job(ident,data.get("name"),data.get("rrule"),data.get("status"),None,None,target=data.get("remote_host"))
        return group("codex", "", rows.values(), status="ok" if rows or db.exists() or folder.exists() else "missing", more=more)
    except (OSError, ValueError, sqlite3.Error, KeyError, TypeError):
        return group("codex","",rows.values(),status="unavailable")


def collect(request):
    root = trusted(Path(os.path.expanduser(request.get("hermesHome") or os.getenv("HERMES_HOME") or "~/.hermes")))
    codex_home = trusted(Path(os.path.expanduser(os.getenv("CODEX_HOME") or "~/.codex")))
    profiles = request.get("profiles")
    if profiles is None:  # Local discovery, never requested on remote connections.
        profiles = ["default"] if root.is_dir() else []
        directory = trusted(root/"profiles")
        if directory.is_dir():
            profiles += [p.name for p in sorted(directory.iterdir()) if PROFILE.fullmatch(p.name) and not p.is_symlink() and p.is_dir() and (p/"plugins/si-notch").is_dir()]
    if not isinstance(profiles,list) or len(profiles)>128 or any(not isinstance(p,str) or not PROFILE.fullmatch(p) for p in profiles):
        raise ValueError("invalid profile selection")
    groups = [codex(codex_home)]
    for p in dict.fromkeys(profiles):
        groups.append(hermes(root if p=="default" else root/"profiles"/p,p))
    # Keep the wire response under the app's 512 KiB budget even on large hosts.
    budget = 410000
    for g in groups:
        retained = []
        for r in g["rows"]:
            budget -= len(json.dumps(r,ensure_ascii=False).encode()) + 2
            if budget < 0:
                g["more"]=True
                break
            retained.append(r)
        g["rows"] = retained
    return {"version": 1, "groups": groups}


if __name__=="__main__":
    print(json.dumps(collect(json.load(sys.stdin)), ensure_ascii=False))
