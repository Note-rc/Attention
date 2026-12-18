#!/usr/bin/env bash
# 真机冒烟辅助:安装、启动、截图、点按、输入、日志。配合 docs/platform/harmony.md 的"真机清单"逐项手验。
#
# 用法: scripts/device-smoke.sh <命令> [参数]
#   devices                      列出已连接设备
#   install <hap>                覆盖安装 HAP(保留数据)
#   launch                       唤醒屏幕,强制停止并重新启动应用
#   stop                         强制停止应用
#   shot <名称>                  截图保存到 $OUT_DIR/<名称>.png(默认 /tmp)
#   tap <x> <y>                  点按(设备像素坐标)
#   swipe <x1> <y1> <x2> <y2>    滑动
#   text <x> <y> <文字>          点击输入框并输入文字
#   back                         返回键
#   home                         回到桌面
#   logs [秒数]                  抓取应用 hilog(FocusGate 标签),默认 5 秒
#   applog [过滤正则]            拉取应用自己的诊断日志(主进程 + 守护扩展),按时间合并输出;
#                                同时保存到 $OUT_DIR/harmony-applog.txt。只有 debug 签名的包能读沙箱
#   applog-clear                 清空设备上的诊断日志
#   size                         打印屏幕分辨率
#
# 环境变量: DEVICE 指定设备序列号(多台设备时必填),HDC 指定 hdc 路径,OUT_DIR 指定截图目录。
# 截图用 uitest screenCap(snapshot_display 会返回过期画面,不要用)。
set -euo pipefail

BUNDLE="app.focusgate.harmony"
ABILITY="EntryAbility"
OUT_DIR="${OUT_DIR:-/tmp}"
# 应用沙箱里的日志目录(AppLog 写在 filesDir/logs;主进程 focusgate*.log,守护扩展 ext*.log)
APP_LOG_DIR="/data/app/el2/100/base/$BUNDLE/haps/entry/files/logs"

HDC_BIN="${HDC:-}"
if [ -z "$HDC_BIN" ]; then
  if command -v hdc >/dev/null 2>&1; then
    HDC_BIN="$(command -v hdc)"
  else
    HDC_BIN="/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc"
  fi
fi

hd() {
  if [ -n "${DEVICE:-}" ]; then
    "$HDC_BIN" -t "$DEVICE" "$@"
  else
    "$HDC_BIN" "$@"
  fi
}

cmd="${1:-}"
[ -n "$cmd" ] || { sed -n '2,26p' "$0"; exit 1; }
shift

case "$cmd" in
  devices)
    "$HDC_BIN" list targets
    ;;
  install)
    hap="${1:?用法: install <hap>}"
    hd install -r "$hap"
    ;;
  launch)
    hd shell "power-shell wakeup; aa force-stop $BUNDLE; aa start -a $ABILITY -b $BUNDLE"
    ;;
  stop)
    hd shell "aa force-stop $BUNDLE"
    ;;
  shot)
    name="${1:?用法: shot <名称>}"
    hd shell "uitest screenCap -p /data/local/tmp/$name.png" >/dev/null
    hd file recv "/data/local/tmp/$name.png" "$OUT_DIR/$name.png" >/dev/null
    echo "$OUT_DIR/$name.png"
    ;;
  tap)
    hd shell "uitest uiInput click $1 $2"
    ;;
  swipe)
    hd shell "uitest uiInput swipe $1 $2 $3 $4"
    ;;
  text)
    hd shell "uitest uiInput inputText $1 $2 '$3'"
    ;;
  back)
    hd shell "uitest uiInput keyEvent Back"
    ;;
  home)
    hd shell "uitest uiInput keyEvent Home"
    ;;
  logs)
    secs="${1:-5}"
    # -a:hilog 输出里夹带控制字符,grep 会误判成二进制而什么都不打印
    hd shell "hilog -x" | grep -aE "FocusGate|focusgate" | tail -n "$((secs * 20))"
    ;;
  applog)
    pattern="${1:-.}"
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    hd file recv "$APP_LOG_DIR" "$tmp" >/dev/null 2>&1 || { echo "拉取失败:应用尚未写过日志,或不是 debug 签名的包" >&2; exit 1; }
    # 目录名取决于 hdc 版本:可能是 $tmp/logs 也可能直接铺在 $tmp 下
    dir="$tmp"; [ -d "$tmp/logs" ] && dir="$tmp/logs"
    # 每组文件从旧到新(数字越大越旧)依次拼接,再按"日期 时间"稳定排序合并两个进程
    files=()
    for base in focusgate ext; do
      for f in "$dir/$base.2.log" "$dir/$base.1.log" "$dir/$base.log"; do
        if [ -f "$f" ]; then files+=("$f"); fi
      done
    done
    [ "${#files[@]}" -gt 0 ] || { echo "设备上还没有日志文件" >&2; exit 1; }
    cat "${files[@]}" | sort -s -k1,2 > "$OUT_DIR/harmony-applog.txt"
    grep -E "$pattern" "$OUT_DIR/harmony-applog.txt" || true
    echo "(完整日志: $OUT_DIR/harmony-applog.txt)" >&2
    ;;
  applog-clear)
    hd shell "rm -f $APP_LOG_DIR/*.log"
    ;;
  size)
    hd shell "hidumper -s RenderService -a screen" | grep -iE "physical|render size|activeMode" | head -5
    ;;
  *)
    echo "未知命令: $cmd" >&2
    exit 1
    ;;
esac
