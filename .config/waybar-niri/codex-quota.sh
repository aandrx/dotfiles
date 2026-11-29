#!/usr/bin/env bash
set -euo pipefail

# One bounded Codex app-server request per Waybar poll.
export CODEX_QUOTA_TIMEOUT=8
exec python3 - <<'PY'
import html, json, os, select, shutil, signal, subprocess, time

CACHE_TTL = 270
STALE_TTL = 3600
BACKOFF_TTL = 300
WARN_REMAINING = 20
CRIT_REMAINING = 10
CACHE_NAME = "waybar-codex-quota.data"
VIEW_NAME = "waybar-codex-quota.view"
LAST_NAME = "waybar-codex-quota.last"
RETRY_NAME = "waybar-codex-quota.retry"

def emit(value):
    print(json.dumps(value, separators=(",", ":"), ensure_ascii=True))

def state_dir():
    base = os.environ.get("XDG_CACHE_HOME") or os.path.join(os.environ.get("HOME", "/tmp"), ".cache")
    return base

def read_state(name):
    try:
        with open(os.path.join(state_dir(), name)) as f:
            return f.read().strip()
    except OSError:
        return ""

def write_state(name, value):
    try:
        path = os.path.join(state_dir(), name)
        tmp = path + ".tmp"
        with open(tmp, "w") as f:
            f.write(value)
        os.replace(tmp, path)
    except OSError:
        pass

def clear_state(name):
    try:
        os.unlink(os.path.join(state_dir(), name))
    except OSError:
        pass

def read_epoch(name):
    try:
        return float(read_state(name))
    except ValueError:
        return None

def footer():
    action = "collapse" if read_state(VIEW_NAME) == "expanded" else "expand"
    return f"<tt>LC {action} - RC refresh - MC console</tt>"

def retry_footer():
    return "<tt>LC retry - RC refresh - MC console</tt>"

def fail(message=None):
    detail = ""
    if message:
        message = " ".join(str(message).split())[:200]
        detail = f"\n<tt>{html.escape(message)}</tt>"
    write_state(LAST_NAME, "na")
    emit({
        "text": "N/A",
        "alt": "N/A",
        "class": "unavailable",
        "tooltip": f"<b>Codex quota</b> - unavailable{detail}\n{retry_footer()}",
    })

def load_cache(max_age=CACHE_TTL):
    try:
        with open(os.path.join(state_dir(), CACHE_NAME)) as f:
            data = json.load(f)
        if not isinstance(data, dict):
            return None
        at = data.get("at")
        if isinstance(at, bool) or not isinstance(at, (int, float)):
            return None
        if time.time() - at >= max_age:
            return None
        five = data.get("five")
        week = data.get("week")
        five_reset = data.get("five_reset")
        week_reset = data.get("week_reset")
        for value in (five, week):
            if isinstance(value, bool) or not isinstance(value, (int, float)) or not 0 <= value <= 100:
                return None
        for value in (five_reset, week_reset):
            if isinstance(value, bool) or not isinstance(value, (int, float)) or value <= 0:
                return None
        reset_count = data.get("reset_count")
        if reset_count is not None and (
            isinstance(reset_count, bool)
            or not isinstance(reset_count, int)
            or reset_count < 0
        ):
            return None
        reset_credits = data.get("reset_credits")
        if reset_credits is not None:
            if not isinstance(reset_credits, list):
                return None
            for credit in reset_credits:
                if not isinstance(credit, dict):
                    return None
                expires = credit.get("expires_at")
                if (
                    isinstance(expires, bool)
                    or not isinstance(expires, (int, float))
                    or expires <= 0
                ):
                    return None
        return data
    except (OSError, ValueError):
        return None

def save_cache(details, reset_count, reset_credits):
    try:
        data = {
            "five": details[0][1],
            "week": details[1][1],
            "five_reset": details[0][2],
            "week_reset": details[1][2],
            "reset_count": reset_count,
            "reset_credits": reset_credits,
            "at": time.time(),
        }
        path = os.path.join(state_dir(), CACHE_NAME)
        tmp = path + ".tmp"
        with open(tmp, "w") as f:
            json.dump(data, f)
        os.replace(tmp, path)
    except OSError:
        pass

def reset_passed(data):
    now = time.time()
    return data["five_reset"] <= now or data["week_reset"] <= now

def effective_details(data):
    now = time.time()
    five = 100 if data["five_reset"] <= now else data["five"]
    week = 100 if data["week_reset"] <= now else data["week"]
    return [
        ("5h", five, data["five_reset"]),
        ("week", week, data["week_reset"]),
    ]

def fmt_countdown(resets):
    left = max(0, int(resets - time.time()))
    if left < 60:
        return "<1m"
    days, remainder = divmod(left, 86400)
    hours, minutes = divmod(remainder, 3600)[0], (remainder % 3600) // 60
    return f"{days}d {hours}h {minutes}m" if days else f"{hours}h {minutes}m"

def fmt_reset(resets):
    if resets <= time.time():
        return "resetting now"
    return f"resets in {fmt_countdown(resets)}"

def bar(percent):
    filled = int(round(max(0.0, min(100.0, percent)) / 10))
    if percent > 0 and filled == 0:
        filled = 1
    return "█" * filled + "░" * (10 - filled)

def quota_class(five, week):
    worst = min(five, week)
    if worst <= 0:
        return "max"
    if worst <= CRIT_REMAINING:
        return "crit"
    if worst <= WARN_REMAINING:
        return "warn"
    return "ok"

def render_quota(details, reset_count=None, reset_credits=None, stale=False, error=None):
    five, week = details[0][1], details[1][1]
    state = "stale data (refresh failed)" if stale else "remaining (rolling limits)"
    expanded = read_state(VIEW_NAME) == "expanded"
    if expanded:
        text = f"5h {five:g}%  W {week:g}%"
    elif week <= 0:
        text = f"W {week:g}%"
    else:
        text = f"5h {five:g}%"
    if stale:
        text = "~ " + text

    lines = [
        f"<b>Codex quota</b> - {state}",
        f"<tt>5h    {bar(five)}  {five:g}% left  {fmt_reset(details[0][2])}</tt>",
        f"<tt>week  {bar(week)}  {week:g}% left  {fmt_reset(details[1][2])}</tt>",
    ]
    if reset_count is not None:
        color = ' foreground="#a6e3a1"' if reset_count > 0 else ""
        lines.append(
            f"<tt><span{color}>Full resets  {reset_count} available</span></tt>"
        )
    for credit in reset_credits or []:
        if credit["expires_at"] <= time.time():
            continue
        countdown = f"expires in {fmt_countdown(credit['expires_at'])}"
        expiry_date = time.strftime("%m/%d/%y", time.localtime(credit["expires_at"]))
        lines.append(
            f"<tt> - {'Full reset':<10}  {countdown:<23}  {expiry_date}</tt>"
        )
    if stale:
        lines.append("<tt>Last good data shown - refresh failed</tt>")
    if error:
        message = " ".join(str(error).split())[:200]
        lines.append(f"<tt>{html.escape(message)}</tt>")
    lines.append(retry_footer() if stale else footer())

    write_state(LAST_NAME, "stale" if stale else "ok")
    emit({
        "text": text,
        "alt": f"5h {five:g}%  W {week:g}%",
        "class": "stale" if stale else quota_class(five, week),
        "tooltip": "\n".join(lines),
    })

proc = None
buffer = b""

def wait_ready(fd, writable, deadline):
    remaining = deadline - time.monotonic()
    if remaining <= 0:
        raise TimeoutError()
    readable, writeable, exceptional = select.select(
        [] if writable else [fd], [fd] if writable else [], [fd], remaining
    )
    if exceptional:
        raise ValueError()
    if not (writeable if writable else readable):
        raise TimeoutError()

def write_request(request, deadline):
    view = memoryview(request)
    while view:
        wait_ready(proc.stdin.fileno(), True, deadline)
        try:
            written = os.write(proc.stdin.fileno(), view)
        except BlockingIOError:
            continue
        if written <= 0:
            raise ValueError()
        view = view[written:]

def rpc(ident, method, params, deadline):
    request = json.dumps({"jsonrpc": "2.0", "id": ident, "method": method, "params": params}, separators=(",", ":")).encode() + b"\n"
    write_request(request, deadline)
    while True:
        if time.monotonic() >= deadline:
            raise TimeoutError()
        if b"\n" in buffer:
            line, remainder = buffer.split(b"\n", 1)
            globals()["buffer"] = remainder
            msg = json.loads(line)
            if isinstance(msg, dict) and msg.get("id") == ident:
                if "error" in msg or "result" not in msg:
                    raise ValueError()
                return msg["result"]
            continue
        wait_ready(proc.stdout.fileno(), False, deadline)
        try:
            chunk = os.read(proc.stdout.fileno(), 4096)
        except BlockingIOError:
            continue
        if not chunk:
            raise ValueError()
        globals()["buffer"] += chunk

try:
    cached = load_cache(CACHE_TTL)
    if cached is not None and not reset_passed(cached):
        render_quota(
            effective_details(cached),
            cached.get("reset_count"),
            cached.get("reset_credits") or [],
        )
        raise SystemExit(0)

    stale = load_cache(STALE_TTL)
    retry_at = read_epoch(RETRY_NAME)
    if retry_at is not None and time.time() - retry_at < BACKOFF_TTL:
        if stale is not None:
            render_quota(
                effective_details(stale),
                stale.get("reset_count"),
                stale.get("reset_credits") or [],
                stale=True,
                error="Retrying after a failed request",
            )
        else:
            fail("Retrying after a failed request")
        raise SystemExit(0)

    timeout = max(0.01, float(os.environ.get("CODEX_QUOTA_TIMEOUT", "8")))
    deadline = time.monotonic() + timeout
    codex_bin = os.environ.get("CODEX_BIN") or shutil.which("codex") or os.path.expanduser("~/.local/bin/codex")
    proc = subprocess.Popen(
        [codex_bin, "app-server", "--stdio"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    os.set_blocking(proc.stdin.fileno(), False)
    os.set_blocking(proc.stdout.fileno(), False)
    rpc(1, "initialize", {"clientInfo": {"name": "waybar-codex-quota", "version": "1"}}, deadline)
    write_request(b'{"jsonrpc":"2.0","method":"initialized","params":{}}\n', deadline)
    result = rpc(2, "account/rateLimits/read", {}, deadline)
    if not isinstance(result, dict):
        raise ValueError()
    limits = result.get("rateLimitsByLimitId", {}).get("codex") if isinstance(result.get("rateLimitsByLimitId"), dict) else None
    if limits is None:
        limits = result.get("rateLimits")
    if not isinstance(limits, dict):
        raise ValueError()
    windows = [limits.get("primary"), limits.get("secondary")]
    expected = (300, 10080)
    labels = ("5h", "week")
    details = []
    for window, duration, label in zip(windows, expected, labels):
        if not isinstance(window, dict) or window.get("windowDurationMins") != duration:
            raise ValueError()
        used = window.get("usedPercent")
        resets = window.get("resetsAt")
        if isinstance(used, bool) or not isinstance(used, (int, float)) or not 0 <= used <= 100:
            raise ValueError()
        if isinstance(resets, bool) or not isinstance(resets, (int, float)) or resets <= 0:
            raise ValueError()
        details.append((label, 100 - used, resets))
    reset_count = None
    reset_credits = []
    reset_data = result.get("rateLimitResetCredits")
    if isinstance(reset_data, dict):
        value = reset_data.get("availableCount")
        if isinstance(value, int) and not isinstance(value, bool) and value >= 0:
            reset_count = value
        raw_credits = reset_data.get("credits")
        if isinstance(raw_credits, list):
            now = time.time()
            for credit in raw_credits:
                if not isinstance(credit, dict) or credit.get("status") != "available":
                    continue
                expires = credit.get("expiresAt")
                if isinstance(expires, bool) or not isinstance(expires, (int, float)) or expires <= now:
                    continue
                reset_credits.append({"expires_at": float(expires)})
            reset_credits.sort(key=lambda credit: credit["expires_at"])
    if reset_count is None and reset_credits:
        reset_count = len(reset_credits)
    clear_state(RETRY_NAME)
    save_cache(details, reset_count, reset_credits)
    render_quota(details, reset_count, reset_credits)
except Exception as exc:
    write_state(RETRY_NAME, str(time.time()))
    stale = load_cache(STALE_TTL)
    reason = str(exc) or type(exc).__name__
    message = f"Codex app-server failed: {reason}"
    if stale is not None:
        render_quota(
            effective_details(stale),
            stale.get("reset_count"),
            stale.get("reset_credits") or [],
            stale=True,
            error=message,
        )
    else:
        fail(message)
finally:
    if proc:
        try:
            os.killpg(proc.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        except Exception:
            pass
        try:
            proc.wait(timeout=0.2)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            except Exception:
                pass
        try:
            proc.wait(timeout=0.2)
        except Exception:
            pass
PY
