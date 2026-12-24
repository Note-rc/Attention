#!/bin/bash
# 鸿蒙端的宿主机自检(没有 DevEco 也能跑):
#   1. 测试向量副本与 docs/spec/test-vectors 是否同步
#   2. core:把 .ets 复制成 .ts,tsc --strict 类型检查,并用 Hypium 兼容 shim 跑 src/test 下全部单测
#   3. entry:soft / guard 两个变体的非 UI 代码对 core 与 Kit 声明做 tsc --strict 类型检查
# 这些只能抓逻辑错误和类型不自洽,不能代替 DevEco 的 ArkTS 编译、hvigor 构建和真机验证。
# 依赖 extension/ 里已安装的 tsc 与 esbuild(在 extension/ 下执行 npm ci)。
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HARMONY="$(cd "$HERE/../.." && pwd)"
REPO="$(cd "$HARMONY/.." && pwd)"
BIN="$REPO/extension/node_modules/.bin"
ESBUILD="$BIN/esbuild"
if [ ! -x "$ESBUILD" ] && [ -x "$REPO/extension/node_modules/.pnpm/node_modules/.bin/esbuild" ]; then
  ESBUILD="$REPO/extension/node_modules/.pnpm/node_modules/.bin/esbuild"
fi
BUILD="$HARMONY/.host-check-build"

if [ ! -x "$BIN/tsc" ] || [ ! -x "$ESBUILD" ]; then
  echo "缺少 tsc / esbuild,请先在 extension/ 下执行 pnpm install / npm ci" >&2
  exit 2
fi

rm -rf "$BUILD" && mkdir -p "$BUILD"

echo "== 1/3 测试向量同步检查 =="
python3 "$HARMONY/scripts/sync-vectors.py" --check

# 复制 .ets 到 .ts:参数为 源目录 目标目录 [排除的相对路径前缀,逗号分隔] [排除的单个文件,逗号分隔]
copy_ets() {
  python3 - "$1" "$2" "${3:-}" "${4:-}" <<'PY'
import pathlib, shutil, sys
src, dst = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
skip_dirs = [s for s in sys.argv[3].split(",") if s]
skip_files = [s for s in sys.argv[4].split(",") if s]
for p in src.rglob("*.ets"):
    rel = p.relative_to(src)
    if rel.parts and rel.parts[0] in skip_dirs:
        continue
    if rel.as_posix() in skip_files:
        continue
    out = dst / rel.with_suffix(".ts")
    out.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(p, out)
PY
}

echo "== 2/3 core:类型检查 + Hypium 本地单测 =="
CORE="$BUILD/core-tests"
mkdir -p "$CORE"
copy_ets "$HARMONY/core" "$CORE/core"
cp "$HERE/hypium-shim.ts" "$CORE/hypium-shim.ts"
cat > "$CORE/run.ts" <<'TS'
import testsuite from './core/src/test/List.test'
import { runAll } from './hypium-shim'
testsuite()
process.exit(runAll() === 0 ? 0 : 1)
TS
cat > "$CORE/tsconfig.json" <<JSON
{ "compilerOptions": { "strict": true, "noEmit": true, "target": "ES2021", "module": "ESNext", "moduleResolution": "Bundler",
  "lib": ["ES2021"], "skipLibCheck": true, "noImplicitReturns": true, "noUnusedLocals": true,
  "types": ["node"], "typeRoots": ["$REPO/extension/node_modules/@types"],
  "baseUrl": ".", "paths": { "@ohos/hypium": ["./hypium-shim.ts"] } },
  "include": ["run.ts", "core/**/*.ts"] }
JSON
(cd "$CORE" && "$BIN/tsc" -p tsconfig.json) || { echo "core tsc 失败" >&2; exit 1; }
echo "core tsc strict OK"
"$ESBUILD" "$CORE/run.ts" --bundle --platform=node --format=cjs \
  --alias:@ohos/hypium="$CORE/hypium-shim.ts" --outfile="$CORE/out.cjs" --log-level=warning
node "$CORE/out.cjs"

echo "== 3/3 entry:soft / guard 变体类型检查 =="
for VARIANT in soft guard; do
  OUT="$BUILD/entry-$VARIANT"
  mkdir -p "$OUT"
  copy_ets "$HARMONY/core" "$OUT/core" "test"
  # pages 里是 ArkUI 声明式语法,tsc 无法检查;guard 变体用 src/guard 下的同路径文件覆盖 main 的占位实现
  if [ "$VARIANT" = "guard" ]; then
    copy_ets "$HARMONY/entry/src/main/ets" "$OUT/entry" "pages" "enforcer/GuardBindingFactory.ets"
    copy_ets "$HARMONY/entry/src/guard/ets" "$OUT/entry"
  else
    copy_ets "$HARMONY/entry/src/main/ets" "$OUT/entry" "pages"
  fi
  cp "$HERE/kit.d.ts" "$OUT/kit.d.ts"
  cat > "$OUT/tsconfig.json" <<'JSON'
{ "compilerOptions": { "strict": true, "noEmit": true, "target": "ES2021", "module": "ESNext", "moduleResolution": "Bundler",
  "lib": ["ES2021"], "skipLibCheck": false, "noImplicitReturns": true, "noUnusedLocals": true, "useUnknownInCatchVariables": false,
  "types": [], "baseUrl": ".", "paths": { "@focusgate/core": ["./core/Index.ts"], "entry/ets/*": ["./entry/*"] } },
  "include": ["kit.d.ts", "entry/**/*.ts", "core/Index.ts"] }
JSON
  (cd "$OUT" && "$BIN/tsc" -p tsconfig.json) || { echo "entry[$VARIANT] tsc 失败" >&2; exit 1; }
  echo "entry[$VARIANT] tsc strict OK"
done

# 使用真实 guard 绑定 + 可记录操作的 Kit mock,防止把 set([]) 当成解除限制。
"$ESBUILD" "$HERE/guard-binding.test.ts" --bundle --platform=node --format=cjs \
  --alias:@focusgate/core="$BUILD/entry-guard/core/Index.ts" \
  --alias:@kit.ScreenTimeGuardKit="$HERE/guard-kit-mock.ts" \
  --outfile="$BUILD/guard-binding.cjs" --log-level=warning
node "$BUILD/guard-binding.cjs"

# 诊断日志端到端:真实 AppController / AppLog / 守护扩展,系统 Kit 换成 kit-stubs(fileIo 映射到真实文件)。
# 分三个独立进程复现"主进程建会话 → 扩展进程回调 → 主进程重启结算",检查合并日志的内容、顺序与脱敏。
"$ESBUILD" "$HERE/app-log-e2e.test.ts" --bundle --platform=node --format=cjs \
  --tsconfig="$BUILD/entry-guard/tsconfig.json" \
  --alias:@kit.AbilityKit="$HERE/kit-stubs.ts" \
  --alias:@kit.ArkTS="$HERE/kit-stubs.ts" \
  --alias:@kit.BasicServicesKit="$HERE/kit-stubs.ts" \
  --alias:@kit.CoreFileKit="$HERE/kit-stubs.ts" \
  --alias:@kit.NotificationKit="$HERE/kit-stubs.ts" \
  --alias:@kit.PerformanceAnalysisKit="$HERE/kit-stubs.ts" \
  --alias:@kit.ScreenTimeGuardKit="$HERE/guard-kit-mock.ts" \
  --outfile="$BUILD/app-log-e2e.cjs" --log-level=warning
E2E_DIR="$BUILD/e2e-files"
rm -rf "$E2E_DIR" && mkdir -p "$E2E_DIR"
for PHASE in main1 ext main2; do
  node "$BUILD/app-log-e2e.cjs" "$PHASE" "$E2E_DIR"
done

echo "全部通过(仅宿主机自检,未经 DevEco 编译)"
