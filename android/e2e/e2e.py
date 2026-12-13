#!/usr/bin/env python3
"""
Android 端到端测试:在模拟器上用真实的无障碍服务、真实的目标应用走完整流程。

前提:模拟器已启动(API 34),并且已 `./gradlew :app:assembleDebug :testtarget:assembleDebug`。
用法: python3 e2e/e2e.py [场景名 ...]   不带参数运行全部场景

时间用调试广播快进,所以整个流程只要几分钟;界面操作都是真实的触摸事件。
"""
import os
import re
import sys
import time

import lib
from lib import (
    APP, TARGET, Results, adb, advance, back, home, launch_target, reset, runtime, seed, sessions, scroll_to, shell, state,
    tap_checkable, tap_overlay, tap_text, top_activity, type_text, wait_gone, wait_overlay, wait_text, wait_top,
)

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
R = Results()
PIN = "1234"
# 角标只剩一个倒计时,形如 09:58 或 1:02:03
BADGE_RE = re.compile(r"^(?:(\d+):)?(\d+):(\d+)$")


def setup():
    print("安装应用并开启无障碍服务")
    adb("install", "-r", "-g", os.path.join(ROOT, "app/build/outputs/apk/debug/app-debug.apk"))
    adb("install", "-r", os.path.join(ROOT, "testtarget/build/outputs/apk/debug/testtarget-debug.apk"))
    # 脚本按中文界面找文字:应用跟随系统语言,这里把本应用固定为简体中文(Android 13 以上的按应用语言设置)
    shell(f"cmd locale set-app-locales {APP} --locales zh-CN", check=False)
    shell(f"settings put secure enabled_accessibility_services {lib.SERVICE}")
    shell("settings put secure accessibility_enabled 1")
    # 新模拟器第一次进入沉浸式全屏会盖住页面,先确认该系统教学提示。
    shell("settings put secure immersive_mode_confirmations confirmed")
    shell(f"pm grant {APP} android.permission.POST_NOTIFICATIONS", check=False)
    shell("input keyevent KEYCODE_WAKEUP")
    shell("wm dismiss-keyguard", check=False)
    # 等服务真正连上
    end = time.time() + 30
    while time.time() < end:
        if "FocusAccessibilityService" in shell("dumpsys accessibility | grep -A2 'Bound services'"):
            break
        time.sleep(1)
    time.sleep(1.5)


def fresh(**seed_kw):
    home()
    reset()
    seed(id="r1", **seed_kw)
    time.sleep(0.5)


def start_time(minutes):
    """在时间控制守门页选时长并开始"""
    tap_text(f"{minutes} 分钟", exact=True)
    tap_text(f"开始,投入 {minutes} 分钟", exact=True)


def open_gate():
    launch_target()
    return wait_text("要打开「测试目标」吗?")


# ---------------------------------------------------------------------------


def scenario_time():
    print("\n场景:时间控制 — 开始、应用内跳转、到期拦截、锁定期、重新设定")
    fresh(mode="time", lockout=30)
    R.check("打开受控应用弹出守门页", open_gate())
    lib.screenshot("01-gate-time")
    R.check("时间控制规则不显示模式切换", not lib.has_text("带着目标"))
    tap_text("开始,投入 15 分钟")
    R.check("开始后回到目标应用", wait_top("testtarget") and wait_text("TARGET-PAGE-A"))
    R.check("目标应用上方出现倒计时角标", bool(wait_overlay(lambda o: bool(BADGE_RE.match(o.get("badge") or "")))))
    lib.screenshot("02-badge-time")
    rt = runtime()
    R.check("会话已创建且为时间控制", bool(rt and rt["session"]["mode"] == "time" and rt["session"]["status"] == "active"))

    tap_text("打开第二页")
    time.sleep(1.5)
    R.check("应用内跳转不会重复弹出守门页", "SecondActivity" in top_activity() and not lib.has_text("要打开"))

    advance(minutes=15)
    R.check("到期后弹出拦截页", wait_top("BlockedActivity") and wait_text("歇一歇,让注意力恢复一下"))
    lib.screenshot("03-blocked")
    s = sessions()
    R.check("会话记为超时", bool(s) and s[-1]["status"] == "expired")
    R.check("进入锁定期", bool(runtime() and runtime().get("lockedUntil")))
    R.check("拦截页上角标和会话已清除", wait_overlay(lambda o: o.get("badge") is None) is not None)

    home()
    launch_target()
    R.check("锁定期内再次打开仍被拦截", wait_top("BlockedActivity"))
    advance(minutes=31)
    R.check("锁定结束后拦截页切换为可重新设定", wait_text("休息结束了"))
    tap_text("重新选择", exact=True)
    R.check("重新设定回到守门页", wait_text("要打开「测试目标」吗?"))


def scenario_emergency():
    print("\n场景:紧急解锁(摩擦解锁:等待并二次确认,每天一次)")
    fresh(mode="time", lockout=30, strictness="friction")
    open_gate()
    start_time(5)
    wait_top("testtarget")
    advance(minutes=5)
    R.check("到期被拦截", wait_top("BlockedActivity"))
    R.check("锁定期内提供紧急解锁", wait_text("确实有急事,再用 5 分钟"))
    tap_text("确实有急事,再用 5 分钟")
    R.check("需要等待后才能确认", wait_text("确认再用("))
    advance(seconds=11)
    R.check("等待结束后可以确认", wait_text("确认再用 5 分钟") and not lib.has_text("确认再用("))
    tap_text("确认再用 5 分钟", exact=True)
    R.check("解锁后回到目标应用", wait_top("testtarget"))
    rt = runtime()
    R.check("产生 5 分钟的紧急会话", bool(rt and rt["session"].get("emergency") and rt["emergencyUsed"] == 1))
    time.sleep(3)  # 等上一个拦截页完全关闭(转场结束后才会清掉“正在显示”标记),否则快进会撞上它
    advance(minutes=5)
    R.check("紧急会话到期后重新拦截", wait_top("BlockedActivity"))
    R.check("当天次数用完后不再显示解锁入口", not lib.has_text("确实有急事,再用 5 分钟"))

    print("  — 不可绕过")
    fresh(mode="time", lockout=30, strictness="none")
    open_gate()
    start_time(5)
    wait_top("testtarget")
    advance(minutes=5)
    wait_top("BlockedActivity")
    R.check("不可绕过的规则没有解锁入口", wait_text("休息期内不能提前使用") and not lib.has_text("确实有急事,再用 5 分钟"))
    back()
    R.check("返回键回到桌面而不是目标应用", "testtarget" not in top_activity())


def scenario_goal():
    print("\n场景:计划目标 — 询问、还没、建议离开、完成")
    fresh(mode="goal", maxNotDone=2, grace=600)
    R.check("目标模式显示目标输入框", open_gate() and wait_text("这次来,是为了做什么?"))
    R.check("目标模式不显示时间选项", not lib.has_text("打算投入多久?"))
    lib.screenshot("04-gate-goal")
    tap_text("开始", exact=True)  # 目标为空,按钮是禁用的,点了不应该有任何反应
    time.sleep(1)
    R.check("目标太短时不能开始", "GateActivity" in top_activity() and runtime() is None)
    tap_text("这次来,是为了做什么?")
    type_text("write weekly report")
    tap_text("5 分钟", exact=True)
    tap_text("开始", exact=True)
    R.check("开始后回到目标应用", wait_top("testtarget"))
    o = wait_overlay(lambda o: bool(o.get("badge")))
    R.check("角标只显示下次询问的倒计时,不带目标文字", bool(o) and bool(BADGE_RE.match(o["badge"] or "")), str(o))
    lib.screenshot("05-badge-goal")
    s = runtime()["session"]
    R.check("会话保存了目标和询问间隔", s["goalText"] == "write weekly report" and s["checkInIntervalMin"] == 5)

    advance(minutes=5)
    o = wait_overlay(lambda o: o.get("card") == "目标完成了吗?")
    R.check("到点弹出询问卡片", bool(o), str(o))
    lib.screenshot("06-prompt")
    R.check("询问卡片上有三个按钮", bool(o) and [b["text"] for b in o["buttons"]] == ["完成了", "还没", "先放下"])

    tap_overlay("还没")
    R.check("回答还没后卡片消失", wait_overlay(lambda o: o.get("card") is None) is not None)
    R.check("记录了一次未完成", len(runtime()["session"]["checkIns"]) == 1)

    advance(minutes=5)
    wait_overlay(lambda o: o.get("card") == "目标完成了吗?")
    tap_overlay("还没")
    o = wait_overlay(lambda o: o.get("card") == "要不要先离开?")
    R.check("连续两次还没后建议离开", bool(o), str(o))
    lib.screenshot("07-suggest-leave")
    R.check("会话间隔升级为一半", runtime()["session"]["checkInIntervalMin"] == 2)
    tap_overlay("继续")
    R.check("选择继续后卡片消失且会话保留", wait_overlay(lambda o: o.get("card") is None) is not None and runtime()["session"]["status"] == "active")

    advance(minutes=2)
    wait_overlay(lambda o: o.get("card") == "目标完成了吗?")
    tap_overlay("完成了")
    R.check("回答完成后会话结束", wait_gone("目标完成了吗?") and sessions()[-1]["status"] == "ended")
    R.check("结束后重新显示守门页并提示已结束", wait_text("上一个目标结束了"))
    lib.screenshot("08-gate-after-done")

    print("  — 建议离开后结束并离开")
    home()
    launch_target()
    wait_text("这次来,是为了做什么?")
    tap_text("这次来,是为了做什么?")
    type_text("study english words")
    tap_text("5 分钟", exact=True)
    tap_text("开始", exact=True)
    wait_top("testtarget")
    advance(minutes=5)
    wait_overlay(lambda o: o.get("card") == "目标完成了吗?")
    tap_overlay("还没")
    advance(minutes=5)
    wait_overlay(lambda o: o.get("card") == "目标完成了吗?")
    tap_overlay("还没")
    wait_overlay(lambda o: o.get("card") == "要不要先离开?")
    tap_overlay("结束并离开")
    time.sleep(1.5)
    R.check("结束并离开后回到桌面", "testtarget" not in top_activity() and "GateActivity" not in top_activity(), top_activity())
    R.check("放弃后会话同样记为自己结束", sessions()[-1]["status"] == "ended")


def open_other_app():
    """切到别的应用(系统设置):受保护但不是桌面,对目标来说只算后台"""
    shell("am start -a android.settings.SETTINGS")
    time.sleep(1.5)


def scenario_presence():
    print("\n场景:离开与返回 — 临时窗口不算离开,回桌面、切到别的应用后保留会话并续计")
    fresh(mode="time", lockout=30, grace=60)
    open_gate()
    tap_text("开始,投入 15 分钟")
    wait_top("testtarget")
    shell("cmd statusbar expand-notifications")
    time.sleep(1.5)
    R.check("下拉通知栏不算离开", runtime()["session"].get("leftAt") is None)
    shell("cmd statusbar collapse")
    time.sleep(1)

    home()
    R.check("回桌面记录为离开并开始收起计时", runtime()["session"].get("leftAt") is not None and runtime()["session"].get("closedAt") is not None)
    R.check("离开后角标消失", wait_overlay(lambda o: o.get("badge") is None) is not None)
    launch_target()
    R.check("收起期内返回不会重新守门", wait_top("testtarget") and not lib.has_text("要打开"))
    R.check("返回后清除离开和收起标记并恢复角标", runtime()["session"].get("leftAt") is None and runtime()["session"].get("closedAt") is None and bool(wait_overlay(lambda o: bool(o.get("badge")))))

    home()
    session_id = runtime()["session"]["id"]
    advance(seconds=61)
    time.sleep(1)
    R.check("回桌面超过规则里的 60 秒宽限但不满 3 分钟,仍保留同一会话", runtime()["session"]["id"] == session_id and not sessions())
    R.check("没有进入锁定期", not (runtime() or {}).get("lockedUntil"))
    launch_target()
    R.check("再次打开续计且不重新守门", wait_top("testtarget") and not lib.has_text("要打开"))
    R.check("返回后会话标识和剩余时间保留", runtime()["session"]["id"] == session_id and bool(wait_overlay(lambda o: bool(o.get("badge")))))

    # 切到别的应用算后台:只暂停,不设结束时刻,待多久都保留
    open_other_app()
    R.check("切到别的应用记为离开,但不算收起", runtime()["session"].get("leftAt") is not None and runtime()["session"].get("closedAt") is None)
    advance(minutes=30)
    time.sleep(1)
    R.check("在别的应用里待 30 分钟仍保留同一会话", runtime()["session"]["id"] == session_id and not sessions())
    launch_target()
    R.check("从别的应用回来续计且不重新守门", wait_top("testtarget") and not lib.has_text("要打开") and runtime()["session"]["id"] == session_id)


def scenario_closed():
    print("\n场景:收起满 3 分钟结束会话 — 回桌面、息屏;后台期间息屏从息屏时刻算起")
    fresh(mode="time", lockout=30, grace=1800)
    open_gate()
    tap_text("开始,投入 15 分钟")
    wait_top("testtarget")
    advance(minutes=2)
    home()
    advance(minutes=2)
    time.sleep(1)
    R.check("回桌面不满 3 分钟仍保留会话", runtime() is not None and runtime()["session"]["status"] == "active")
    advance(minutes=1)
    time.sleep(2)
    R.check("回桌面满 3 分钟会话结束", runtime() is None and sessions()[-1]["status"] == "ended")
    R.check("没有进入锁定期,也没有超时记录", not (runtime() or {}).get("lockedUntil") and not [x for x in sessions() if x["status"] == "expired"])
    R.check("结束的使用时长不含离开的 3 分钟", sessions()[-1]["endedAt"] - sessions()[-1]["startedAt"] < 3 * 60_000)
    open_gate()
    R.check("再次打开重新守门", lib.has_text("要打开「测试目标」吗?"))

    # 息屏
    fresh(mode="time", lockout=30, grace=1800)
    open_gate()
    tap_text("开始,投入 15 分钟")
    wait_top("testtarget")
    shell("input keyevent KEYCODE_SLEEP")
    time.sleep(2)
    R.check("息屏记为收起", runtime()["session"].get("closedAt") is not None)
    advance(minutes=3)
    time.sleep(2)
    R.check("息屏满 3 分钟会话结束", runtime() is None and sessions()[-1]["status"] == "ended")
    shell("input keyevent KEYCODE_WAKEUP")
    shell("wm dismiss-keyguard", check=False)
    time.sleep(2)

    # 先在别的应用(后台)待很久,再息屏:从息屏那一刻起算 3 分钟
    fresh(mode="time", lockout=30, grace=1800)
    open_gate()
    tap_text("开始,投入 15 分钟")
    wait_top("testtarget")
    open_other_app()
    advance(minutes=20)
    time.sleep(1)
    r = runtime()
    R.check("后台待 20 分钟会话仍在,没有收起", r is not None and r["session"].get("closedAt") is None)
    shell("input keyevent KEYCODE_SLEEP")
    time.sleep(2)
    R.check("后台里息屏才开始收起计时", runtime()["session"].get("closedAt") is not None)
    advance(minutes=2)
    time.sleep(1)
    R.check("息屏不满 3 分钟仍保留", runtime() is not None)
    advance(minutes=1)
    time.sleep(2)
    R.check("息屏满 3 分钟会话结束", runtime() is None and sessions()[-1]["status"] == "ended")
    shell("input keyevent KEYCODE_WAKEUP")
    shell("wm dismiss-keyguard", check=False)
    time.sleep(2)


def badge_value_minutes(badge):
    """角标文字 mm:ss 或 h:mm:ss 里的整分钟数(含小时);不是倒计时格式返回 None"""
    m = BADGE_RE.match(badge or "")
    if not m:
        return None
    hours = int(m.group(1) or 0)
    return hours * 60 + int(m.group(2))


def goal_badge_minutes():
    """读取目标角标上的倒计时分钟数,例如角标是 02:58 就返回 2;没有角标返回 None"""
    o = wait_overlay(lambda o: bool(BADGE_RE.match(o.get("badge") or "")), timeout=6)
    return badge_value_minutes((o or {}).get("badge"))


def start_goal(text, minutes=5):
    open_gate()
    wait_text("这次来,是为了做什么?")
    tap_text("这次来,是为了做什么?")
    type_text(text)
    tap_text(f"{minutes} 分钟", exact=True)
    tap_text("开始", exact=True)
    wait_top("testtarget")


def notification_count():
    return int(shell("dumpsys notification --noredact | grep -c '目标完成了吗'", check=False).strip() or 0)


def scenario_goalpause():
    print("\n场景:计划目标 — 切走、锁屏期间询问计时暂停,回来按剩余时间询问")
    fresh(mode="goal", grace=1800)
    start_goal("clean the desk")
    advance(minutes=2)
    open_other_app()
    R.check("切走记为离开", runtime()["session"].get("leftAt") is not None)
    advance(minutes=10)
    time.sleep(1.5)
    R.check("离开期间不会发询问通知", notification_count() == 0)
    R.check("离开期间会话还在,没有被结束", runtime() is not None and runtime()["session"]["status"] == "active")
    launch_target()
    R.check("切回来直接继续,不重新守门", wait_top("testtarget") and not lib.has_text("要打开"))
    R.check("角标显示还剩约 3 分钟,不是已经过期", goal_badge_minutes() in (2, 3), str(goal_badge_minutes()))
    R.check("离开的 10 分钟记入离开累计", runtime()["session"].get("awayMs", 0) >= 10 * 60_000)
    advance(minutes=3)
    o = wait_overlay(lambda o: o.get("card") == "目标完成了吗?")
    R.check("用满剩余时间后才弹出询问", bool(o), str(o))
    tap_overlay("完成了")
    R.check("回答完成后会话结束", runtime() is None and sessions()[-1]["status"] == "ended")

    # 锁屏
    fresh(mode="goal", grace=1800)
    start_goal("clean the desk")
    advance(minutes=1)
    shell("input keyevent KEYCODE_SLEEP")
    time.sleep(2)
    R.check("息屏记为离开", runtime()["session"].get("leftAt") is not None)
    advance(minutes=2)
    time.sleep(1.5)
    R.check("息屏期间不会询问也不会发通知", notification_count() == 0 and runtime()["session"].get("awaitingAnswerSince") is None)
    shell("input keyevent KEYCODE_WAKEUP")
    time.sleep(2)
    R.check("亮屏回到目标,会话保留", runtime() is not None and runtime()["session"].get("leftAt") is None)
    R.check("息屏的时间没有被算进去", goal_badge_minutes() in (3, 4), str(goal_badge_minutes()))

    # 回桌面超过规则里的旧宽限秒数、但不满 3 分钟:目标和剩余时间继续保留
    fresh(mode="goal", grace=60)
    start_goal("clean the desk")
    advance(minutes=2)
    home()
    paused = runtime()["session"]
    advance(minutes=2)
    time.sleep(1)
    R.check("回桌面超过旧宽限期但不满 3 分钟仍保留目标", runtime()["session"]["id"] == paused["id"] and not sessions())
    launch_target()
    R.check("回来继续原目标且不用重新填写", wait_top("testtarget") and runtime()["session"]["goalText"] == "clean the desk")
    R.check("目标询问从剩余时间继续", goal_badge_minutes() in (2, 3), str(goal_badge_minutes()))


def badge_minutes():
    """读取角标上的剩余分钟数,例如角标是 09:58 就返回 9;没有角标返回 None"""
    o = wait_overlay(lambda o: bool(BADGE_RE.match(o.get("badge") or "")), timeout=6)
    return badge_value_minutes((o or {}).get("badge"))


def scenario_pause():
    print("\n场景:时间只算实际使用 — 切走、锁屏期间计时暂停,回来接着算")
    fresh(mode="time", lockout=30, grace=1800)
    open_gate()
    tap_text("开始,投入 15 分钟")
    wait_top("testtarget")
    advance(minutes=5)
    R.check("用了 5 分钟,角标还剩约 10 分钟", badge_minutes() in (9, 10), str(badge_minutes()))

    open_other_app()
    R.check("切到别的应用记为离开", runtime()["session"].get("leftAt") is not None)
    advance(minutes=20)
    time.sleep(1)
    R.check("离开 20 分钟,远超剩余时间,也不会到期", runtime() is not None and runtime()["session"]["status"] == "active")
    R.check("离开期间没有弹出拦截页", "BlockedActivity" not in top_activity(), top_activity())
    R.check("离开期间没有产生超时记录", not [x for x in sessions() if x["status"] == "expired"])
    launch_target()
    R.check("切回来直接继续,不重新守门", wait_top("testtarget") and not lib.has_text("要打开"))
    R.check("切回来后剩余时间没有被离开的时间吃掉", badge_minutes() in (9, 10), str(badge_minutes()))

    advance(minutes=10)
    R.check("用满剩余时间后才拦截", wait_top("BlockedActivity") and sessions()[-1]["status"] == "expired")

    # 锁屏(设备没有设置锁屏密码):亮屏就等于回来了
    fresh(mode="time", lockout=30, grace=1800)
    open_gate()
    tap_text("开始,投入 15 分钟")
    wait_top("testtarget")
    advance(minutes=3)
    shell("input keyevent KEYCODE_SLEEP")
    time.sleep(2)
    R.check("息屏记为离开", runtime()["session"].get("leftAt") is not None)
    advance(minutes=2)
    time.sleep(1)
    R.check("息屏期间不会到期", runtime() is not None and runtime()["session"]["status"] == "active")
    shell("input keyevent KEYCODE_WAKEUP")
    time.sleep(2)
    R.check("没有锁屏界面时亮屏回到目标,清除离开标记", runtime()["session"].get("leftAt") is None and not lib.has_text("要打开"))
    R.check("息屏的时间没有被算进去", badge_minutes() in (11, 12), str(badge_minutes()))

    # 设置了 PIN:亮屏后还停在锁屏界面,解锁才算回来
    shell(f"locksettings set-pin {PIN}")
    try:
        fresh(mode="time", lockout=30, grace=1800)
        open_gate()
        tap_text("开始,投入 15 分钟")
        wait_top("testtarget")
        advance(minutes=3)
        shell("input keyevent KEYCODE_SLEEP")
        time.sleep(2)
        R.check("锁屏记为离开", runtime()["session"].get("leftAt") is not None)
        advance(minutes=2)
        time.sleep(1)
        R.check("锁屏期间不会到期", runtime() is not None and runtime()["session"]["status"] == "active")
        shell("input keyevent KEYCODE_WAKEUP")
        time.sleep(2)
        R.check("亮屏但还停在锁屏界面时仍算离开", runtime()["session"].get("leftAt") is not None)
        unlock_pin()
        R.check("解锁回到目标应用,不重新守门", wait_top("testtarget") and not lib.has_text("要打开"), top_activity())
        R.check("解锁后清除离开标记", runtime()["session"].get("leftAt") is None)
        R.check("锁屏的时间没有被算进去", badge_minutes() in (11, 12), str(badge_minutes()))
        advance(minutes=12)
        R.check("用满后才拦截", wait_top("BlockedActivity"))

        # 锁屏超过规则里的旧宽限秒数、但不满 3 分钟:保留原会话,解锁续计
        fresh(mode="time", lockout=30, grace=60)
        open_gate()
        tap_text("开始,投入 15 分钟")
        wait_top("testtarget")
        session_id = runtime()["session"]["id"]
        shell("input keyevent KEYCODE_SLEEP")
        time.sleep(2)
        advance(minutes=2)
        time.sleep(1)
        R.check("锁屏超过旧宽限期但不满 3 分钟仍保留会话", runtime()["session"]["id"] == session_id and not sessions())
        shell("input keyevent KEYCODE_WAKEUP")
        time.sleep(1)
        unlock_pin()
        R.check("解锁后继续原会话而不是重新守门", wait_top("testtarget") and runtime()["session"]["id"] == session_id)
    finally:
        shell(f"locksettings clear --old {PIN}", check=False)
        shell("input keyevent KEYCODE_WAKEUP")
        shell("wm dismiss-keyguard", check=False)


def keyguard_showing():
    return "isKeyguardShowing=true" in shell("dumpsys window | grep isKeyguardShowing")


def unlock_pin():
    """亮屏后输入 PIN 解锁,锁屏界面动画期间输入会丢,所以每次都确认是否真的解开了"""
    for _ in range(4):
        if not keyguard_showing():
            return
        shell("wm dismiss-keyguard", check=False)
        time.sleep(1.5)
        shell(f"input text {PIN}")
        time.sleep(0.5)
        shell("input keyevent 66")
        time.sleep(2)
        if keyguard_showing():
            shell("input swipe 540 1900 540 700 250")  # 再试一次:手动上滑呼出输入框
            time.sleep(1.2)
    if keyguard_showing():
        raise RuntimeError("解锁失败")


def scenario_sessioncard():
    print("\n场景:进行中的会话入口 — 时间会话看剩余,目标会话可以标记完成或放弃")
    fresh(mode="time", lockout=30, grace=600)
    open_gate()
    tap_text("开始,投入 15 分钟")
    wait_top("testtarget")
    advance(minutes=4)
    open_app()
    R.check("配置页顶部显示进行中的会话", wait_text("进行中"))
    R.check("时间会话显示剩余时间", lib.has_text("剩余") and (lib.has_text("10:5") or lib.has_text("11:0")), str(lib.texts()))
    R.check("时间会话没有完成/放弃按钮", not lib.has_text("先放下"))
    lib.screenshot("12-session-time")
    R.check("切到本应用算离开,卡片显示已暂停", lib.has_text("已暂停"))

    fresh(mode="goal", grace=600)
    open_gate()
    wait_text("这次来,是为了做什么?")
    tap_text("这次来,是为了做什么?")
    type_text("write weekly report")
    tap_text("5 分钟", exact=True)
    tap_text("开始", exact=True)
    wait_top("testtarget")
    open_app()
    R.check("目标会话显示目标内容", wait_text("write weekly report"))
    R.check("目标会话有完成了和放弃", lib.has_text("完成了") and lib.has_text("先放下"))
    lib.screenshot("13-session-goal")
    tap_text("完成了", exact=True)
    time.sleep(1.5)
    R.check("点完成了结束会话", runtime() is None and sessions()[-1]["status"] == "ended")
    R.check("会话结束后卡片消失", wait_gone("write weekly report"))

    fresh(mode="goal", grace=600)
    open_gate()
    wait_text("这次来,是为了做什么?")
    tap_text("这次来,是为了做什么?")
    type_text("clean the desk")
    tap_text("5 分钟", exact=True)
    tap_text("开始", exact=True)
    wait_top("testtarget")
    open_app()
    wait_text("clean the desk")
    tap_text("先放下", exact=True)
    time.sleep(1.5)
    R.check("点放弃结束会话", runtime() is None and sessions()[-1]["status"] == "ended")
    R.check("放弃后没有进入锁定期", not (runtime() or {}).get("lockedUntil"))


def scenario_multiapp():
    print("\n场景:一条规则管多个应用 — 守门页显示实际打开的应用名")
    home()
    reset()
    seed(id="r1", mode="goal", label="测试目标", package2="com.google.android.deskclock", label2="时钟")
    time.sleep(0.5)
    open_gate()
    R.check("打开第一个应用显示它自己的名字", lib.has_text("要打开「测试目标」吗?"))
    lib.screenshot("14-gate-app1")
    back()
    home()
    shell("am start -n com.google.android.deskclock/com.android.deskclock.DeskClock")
    R.check("打开第二个应用显示它自己的名字,不是第一个", wait_text("要打开「时钟」吗?") and not lib.has_text("要打开「测试目标」吗?"))
    lib.screenshot("15-gate-app2")
    R.check("两个应用同属一条规则,规则名不变", lib.has_text("测试规则"))
    home()


def scenario_restart():
    print("\n场景:进程被杀后恢复")
    fresh(mode="time", lockout=30)
    open_gate()
    start_time(5)
    wait_top("testtarget")
    pid = shell(f"pidof {APP}").strip().split()[0]
    shell(f"run-as {APP} kill -9 {pid}")
    time.sleep(2)
    # 系统会自动重新绑定无障碍服务,进程随之重建并从文件恢复状态
    o = wait_overlay(lambda o: bool(o.get("badge")), timeout=30)
    R.check("进程重建后会话和角标恢复", bool(o), str(o))
    new_pid = shell(f"pidof {APP}").strip()
    R.check("确实是新进程", bool(new_pid) and new_pid.split()[0] != pid)
    advance(minutes=5)
    R.check("恢复后到期仍然被拦截", wait_top("BlockedActivity"))


def rules():
    return [r for r in state()["rules"] if not r.get("deleted")]


def open_app():
    shell("am start -n app.focusgate/.ui.MainActivity")
    time.sleep(1.5)


def scenario_config():
    print("\n场景:配置界面 — 添加规则、选择应用、收紧和放宽都立即生效、停用")
    home()
    reset()
    time.sleep(0.5)
    open_app()
    R.check("没有规则时显示引导", wait_text("还没有要留意的应用"))
    R.check("无障碍已开启时不显示警告", not lib.has_text("无障碍服务还没开启"))
    lib.screenshot("10-config-empty")

    tap_text("添加第一条规则", exact=True)
    R.check("进入添加页", wait_text("容易走神的应用"))
    R.check("默认收起更多设置,只露出应用、方式和每次最长", lib.has_text("停一下的方式") and lib.has_text("每次最长") and not lib.has_text("规则名称"))
    tap_text("保存", exact=True)
    R.check("没选应用时不能保存", wait_text("至少选择一个应用") and not rules())

    tap_text("选择应用", exact=True)
    R.check("应用选择器列出应用", wait_text("测试目标"))
    tap_text("搜索应用名称")
    type_text("testtarget")
    time.sleep(0.8)
    R.check("可以按包名搜索", lib.has_text("app.focusgate.testtarget"))
    R.check("本应用不在可选列表里", not any(t == "app.focusgate" for t in lib.texts()))
    lib.screenshot("11-config-picker")
    tap_text("测试目标", exact=True)
    tap_text("完成(已选 1 个)", exact=True)
    R.check("回到编辑页并带上应用", wait_text("容易走神的应用") and lib.has_text("app.focusgate.testtarget"))
    tap_text("时间控制", exact=True)
    tap_text("保存", exact=True)
    time.sleep(1.2)
    rs = rules()
    R.check("保存后规则已写入", len(rs) == 1 and rs[0]["mode"] == "time" and rs[0]["targets"][0]["value"] == TARGET, str(rs))
    R.check("名称默认取第一个应用的名字", bool(rs) and rs[0]["name"] == "测试目标")
    R.check("列表里出现这条规则", wait_text("时间控制"))
    lib.screenshot("12-config-rules")

    print("  — 新规则立刻生效")
    launch_target()
    R.check("保存后打开应用就弹出守门页", wait_text("要打开「测试目标」吗?"))
    home()

    print("  — 收紧立即生效")
    open_app()
    tap_text("编辑", exact=True)
    wait_text("编辑规则")
    tap_text("15 分钟", exact=True)  # 收起状态下只有「每次最长」里有这个选项
    tap_text("保存", exact=True)
    time.sleep(1.2)
    r = rules()[0]
    R.check("把每次最长改成 15 分钟立即生效", r["durationOptionsMin"] == [5, 10, 15], str(r))

    print("  — 放宽同样立即生效")
    tap_text("编辑", exact=True)
    wait_text("编辑规则")
    tap_text("更多设置", exact=True)
    R.check("展开后能看到名称", wait_text("规则名称"))
    scroll_to("宽松")
    tap_text("宽松", exact=True)
    tap_text("保存", exact=True)
    time.sleep(1.2)
    r = rules()[0]
    R.check("放宽的改动立即生效", r["strictness"] == "relaxed" and "pendingChange" not in r, str(r))
    R.check("列表里没有冷静期或待生效提示", not lib.has_text("冷静期") and not lib.has_text("撤销这些改动"))
    lib.screenshot("13-config-loosened")

    print("  — 停用立即生效")
    tap_checkable()
    time.sleep(1.2)
    r = rules()[0]
    R.check("停用立即生效", r["enabled"] is False, str(r))
    R.check("列表显示已停用", wait_text("已停用"))
    lib.screenshot("14-config-disabled")
    launch_target()
    R.check("停用后不再守门", wait_top("testtarget") and not lib.has_text("要打开"))
    open_app()

    print("  — 统计和设置页")
    tap_text("统计", exact=True)
    R.check("统计页显示汇总", wait_text("打开次数") and lib.has_text("近 7 天"))
    lib.screenshot("15-config-stats")
    tap_text("设置", exact=True)
    R.check("设置页显示权限状态", wait_text("权限与保活") and lib.has_text("无障碍服务") and not lib.has_text("冷静期"))
    R.check("无障碍已开启", lib.has_text("已开启"))
    lib.screenshot("16-config-settings")
    tap_text("规则", exact=True)
    tap_text("删除", exact=True)
    R.check("删除前要确认", wait_text("删除后不再提醒"))
    tap_text("取消", exact=True)
    R.check("取消后规则还在", len(rules()) == 1)


def scenario_permission():
    print("\n场景:权限状态 — 无障碍被关闭时提示,重新开启后恢复")
    fresh(mode="time", lockout=30)
    shell("settings put secure enabled_accessibility_services ''")
    time.sleep(2)
    try:
        open_app()
        R.check("无障碍关闭时规则页顶部提示", wait_text("无障碍服务还没开启"))
        lib.screenshot("17-permission-banner")
        launch_target()
        time.sleep(1.5)
        R.check("无障碍关闭时不会弹出守门页", not lib.has_text("要打开「测试目标」吗?") and "GateActivity" not in top_activity())
        open_app()
        tap_text("设置", exact=True)
        R.check("设置页标出必需的权限没开", wait_text("必需") and lib.has_text("未开启"))
        lib.screenshot("18-permission-settings")
    finally:
        shell(f"settings put secure enabled_accessibility_services {lib.SERVICE}")
        shell("settings put secure accessibility_enabled 1")
    time.sleep(3)
    home()
    open_app()
    R.check("重新开启后提示消失", wait_gone("无障碍服务还没开启"))
    home()
    launch_target()
    R.check("重新开启后恢复守门", wait_text("要打开「测试目标」吗?"))


def scenario_fullscreen():
    print("\n场景:沉浸式横屏视频 — 持续播放时到期拦截、后台弹页失败兜底、目标询问")

    def play():
        adb("logcat", "-c")
        tap_text("播放全屏视频", exact=True)
        R.check("进入横屏全屏视频", wait_top("FullscreenActivity"), top_activity())
        end = time.time() + 5
        while time.time() < end:
            if "VIDEO_RENDERING" in adb("logcat", "-d", "-s", "FocusGateVideo:I"):
                break
            time.sleep(0.3)
        R.check("本地视频实际开始渲染", "VIDEO_RENDERING" in adb("logcat", "-d", "-s", "FocusGateVideo:I"))
        R.check("全屏播放仍算正在使用", runtime()["session"].get("leftAt") is None)

    fresh(mode="time", lockout=30)
    open_gate()
    start_time(5)
    play()
    advance(minutes=5)
    R.check("持续播放时到期自动拉起拦截页", wait_top("BlockedActivity"), top_activity())
    R.check("正常拦截时不残留兜底浮层", wait_overlay(lambda o: o.get("card") is None) is not None)

    fresh(mode="time", lockout=30)
    lib.broadcast("SUPPRESS_GUARD", enabled=1)
    try:
        launch_target()
        o = wait_overlay(lambda o: bool(o.get("card")))
        R.check("系统拒绝守门页时由浮层守门", bool(o) and "GateActivity" not in top_activity(), str(o))
        tap_overlay("查看选项")
        R.check("浮层能主动打开完整守门页", wait_top("GateActivity"))
        start_time(5)
        play()
        advance(minutes=5)
        o = wait_overlay(lambda o: o.get("card") == "这次约定的时间到了")
        R.check("全屏播放且系统拒绝弹页时显示拦截浮层", bool(o) and "FullscreenActivity" in top_activity(), str(o))
        lib.screenshot("fullscreen-fallback")
        tap_overlay("查看选项")
        R.check("兜底浮层能打开完整拦截页", wait_top("BlockedActivity"))
        R.check("拦截页显示后撤掉兜底浮层", wait_overlay(lambda o: o.get("card") is None) is not None)
        home()
        launch_target()
        R.check("锁定期再次进入仍有兜底拦截", bool(wait_overlay(lambda o: bool(o.get("card")))))
        tap_overlay("返回桌面")
        R.check("兜底浮层可返回桌面", wait_top("launcher"), top_activity())
        R.check("离开后浮层撤销", wait_overlay(lambda o: o.get("card") is None) is not None)
    finally:
        lib.broadcast("SUPPRESS_GUARD", enabled=0)

    fresh(mode="goal", interval=5)
    start_goal("watch a lesson", 5)
    play()
    advance(minutes=5)
    o = wait_overlay(lambda o: o.get("card") == "目标完成了吗?")
    R.check("持续全屏播放时目标询问覆盖视频", bool(o) and "FullscreenActivity" in top_activity(), str(o))
    lib.screenshot("fullscreen-prompt")
    tap_overlay("还没")
    R.check("横屏询问可回答并继续会话", len(runtime()["session"]["checkIns"]) == 1)


SCENARIOS = {
    "fullscreen": scenario_fullscreen,
    "config": scenario_config,
    "time": scenario_time,
    "emergency": scenario_emergency,
    "goal": scenario_goal,
    "presence": scenario_presence,
    "goalpause": scenario_goalpause,
    "pause": scenario_pause,
    "closed": scenario_closed,
    "sessioncard": scenario_sessioncard,
    "multiapp": scenario_multiapp,
    "restart": scenario_restart,
    "permission": scenario_permission,
}


def main():
    names = sys.argv[1:] or list(SCENARIOS)
    setup()
    for name in names:
        try:
            SCENARIOS[name]()
        except Exception as e:  # 场景里的意外异常也算失败,但继续跑后面的场景
            R.check(f"场景 {name} 没有异常", False, repr(e))
    home()
    return R.summary()


if __name__ == "__main__":
    sys.exit(main())
