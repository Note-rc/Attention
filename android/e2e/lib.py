"""端到端测试的 adb 工具函数:点击、读取界面文字、读取应用状态、快进时间。"""
import json
import os
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

ANDROID_HOME = os.environ.get("ANDROID_HOME", os.path.expanduser("~/Library/Android/sdk"))
ADB = os.path.join(ANDROID_HOME, "platform-tools", "adb")
APP = "app.focusgate"
TARGET = "app.focusgate.testtarget"
RECEIVER = f"{APP}/{APP}.debug.DebugReceiver"
SERVICE = f"{APP}/{APP}.detect.FocusAccessibilityService"
SHOTS = os.path.join(os.path.dirname(__file__), "screenshots")


def adb(*args, check=True, text=True):
    r = subprocess.run([ADB, *args], capture_output=True, text=text, timeout=120)
    if check and r.returncode != 0:
        raise RuntimeError(f"adb {' '.join(args)} 失败: {r.stderr or r.stdout}")
    return r.stdout


def shell(cmd, check=True):
    return adb("shell", cmd, check=check)


def broadcast(action, **extras):
    parts = [f"am broadcast -n {RECEIVER} -a {APP}.debug.{action}"]
    for k, v in extras.items():
        parts.append(f"--ei {k} {v}" if isinstance(v, int) else f"--es {k} '{v}'")
    shell(" ".join(parts))
    time.sleep(0.8)


def advance(minutes=0, seconds=0):
    broadcast("ADVANCE", minutes=minutes, seconds=seconds)
    time.sleep(0.7)


def seed(package=TARGET, **kw):
    kw.setdefault("label", "测试目标")
    broadcast("SEED", package=package, **kw)


def reset():
    broadcast("RESET")


def state():
    """读取应用持久化的状态文件(调试版可以 run-as 读取)"""
    out = adb("exec-out", "run-as", APP, "cat", "files/state.json")
    return json.loads(out)


def sessions():
    return state()["sessions"]


def runtime(rule_id="r1"):
    return state()["runtime"].get(rule_id)


def overlay():
    """读取浮层内容:{badge, card, buttons:[{text,x,y}]},没有浮层服务时为 None"""
    adb("logcat", "-c")
    broadcast("OVERLAY")
    time.sleep(0.5)
    out = adb("logcat", "-d", "-s", "FocusGateDebug:I")
    lines = [l for l in out.splitlines() if " OVERLAY " in l]
    if not lines:
        return None
    payload = lines[-1].split(" OVERLAY ", 1)[1].strip()
    return None if payload == "null" else json.loads(payload)


def wait_overlay(pred, timeout=10):
    end = time.time() + timeout
    last = None
    while time.time() < end:
        last = overlay()
        if last is not None and pred(last):
            return last
        time.sleep(0.6)
    return None


def tap_overlay(text):
    o = overlay()
    for b in (o or {}).get("buttons", []):
        if b["text"] == text:
            shell(f"input tap {b['x']} {b['y']}")
            time.sleep(1.0)
            return
    raise RuntimeError(f"浮层上找不到按钮: {text},当前浮层: {o}")


def screenshot(name):
    os.makedirs(SHOTS, exist_ok=True)
    path = os.path.join(SHOTS, f"{name}.png")
    with open(path, "wb") as f:
        f.write(adb("exec-out", "screencap", "-p", text=False))
    return path


def _dump(windows=True):
    """用 uiautomator 导出界面层级;windows=True 时包含无障碍覆盖窗口(浮层)"""
    for attempt in range(5):
        flag = "--windows" if windows else ""
        r = subprocess.run(
            [ADB, "shell", f"uiautomator dump {flag} /sdcard/ui.xml >/dev/null 2>&1; cat /sdcard/ui.xml"],
            capture_output=True, text=True, timeout=60,
        )
        if "<hierarchy" in r.stdout:
            return r.stdout
        time.sleep(0.6)
    raise RuntimeError("uiautomator dump 失败")


def nodes(windows=True):
    xml = _dump(windows)
    # 多窗口导出时有多个 <hierarchy>,逐个解析
    out = []
    for m in re.finditer(r"<hierarchy.*?</hierarchy>", xml, re.S):
        root = ET.fromstring(m.group(0))
        for n in root.iter("node"):
            out.append(n.attrib)
    return out


def texts(windows=True):
    result = []
    for n in nodes(windows):
        for key in ("text", "content-desc"):
            if n.get(key):
                result.append(n[key])
    return result


def has_text(needle, windows=True):
    return any(needle in t for t in texts(windows))


def wait_text(needle, timeout=12, windows=True):
    end = time.time() + timeout
    while time.time() < end:
        try:
            if has_text(needle, windows):
                return True
        except RuntimeError:
            pass
        time.sleep(0.6)
    return False


def wait_gone(needle, timeout=12, windows=True):
    end = time.time() + timeout
    while time.time() < end:
        try:
            if not has_text(needle, windows):
                return True
        except RuntimeError:
            pass
        time.sleep(0.6)
    return False


def _center(bounds):
    m = re.match(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", bounds)
    x1, y1, x2, y2 = map(int, m.groups())
    return (x1 + x2) // 2, (y1 + y2) // 2


def tap_text(needle, exact=False, windows=True):
    for n in nodes(windows):
        for key in ("text", "content-desc"):
            v = n.get(key, "")
            if v and ((v == needle) if exact else (needle in v)):
                x, y = _center(n["bounds"])
                shell(f"input tap {x} {y}")
                time.sleep(0.8)
                return
    raise RuntimeError(f"界面上找不到可点击的文字: {needle}\n当前文字: {texts(windows)}")


def scroll_to(needle, max_swipes=8):
    """向上滑动直到界面上出现 needle(屏幕外的内容不在界面树里)"""
    for _ in range(max_swipes):
        if has_text(needle):
            return True
        shell("input swipe 540 1500 540 700 300")
        time.sleep(0.7)
    return has_text(needle)


def tap_class(suffix, index=0, windows=True):
    """点击第 index 个类名以 suffix 结尾的控件(开关等没有文字的控件)"""
    found = [n for n in nodes(windows) if n.get("class", "").endswith(suffix)]
    if len(found) <= index:
        raise RuntimeError(f"界面上找不到控件: {suffix}[{index}],当前类名: {[n.get('class') for n in nodes(windows)]}")
    x, y = _center(found[index]["bounds"])
    shell(f"input tap {x} {y}")
    time.sleep(0.8)


def tap_checkable(index=0, windows=True):
    """点击第 index 个可勾选的控件(Compose 的开关在界面树里只有 checkable 属性,没有专门的类名)"""
    found = [n for n in nodes(windows) if n.get("checkable") == "true"]
    if len(found) <= index:
        raise RuntimeError(f"界面上找不到可勾选的控件[{index}]")
    x, y = _center(found[index]["bounds"])
    shell(f"input tap {x} {y}")
    time.sleep(0.8)


def type_text(text):
    shell(f"input text '{text.replace(' ', '%s')}'")
    time.sleep(0.4)


def home():
    shell("input keyevent KEYCODE_HOME")
    time.sleep(1.2)


def back():
    shell("input keyevent KEYCODE_BACK")
    time.sleep(1.0)


def launch_target():
    shell(f"am start --activity-clear-top -n {TARGET}/.MainActivity")
    time.sleep(1.8)


def top_activity():
    out = shell("dumpsys activity activities | grep topResumedActivity")
    m = re.search(r"u0 (\S+)", out)
    return m.group(1) if m else ""


def wait_top(substr, timeout=10):
    end = time.time() + timeout
    while time.time() < end:
        if substr in top_activity():
            return True
        time.sleep(0.5)
    return False


class Results:
    def __init__(self):
        self.passed = 0
        self.failed = []

    def check(self, name, cond, detail=""):
        if cond:
            self.passed += 1
            print(f"  ✓ {name}")
        else:
            self.failed.append(name)
            print(f"  ✗ {name} {detail}")
            try:
                screenshot("FAIL-" + re.sub(r"\W+", "_", name)[:40])
            except Exception:
                pass
        return cond

    def summary(self):
        total = self.passed + len(self.failed)
        print(f"\n{self.passed}/{total} 通过")
        if self.failed:
            print("失败:", *self.failed, sep="\n  - ")
        return 0 if not self.failed else 1
