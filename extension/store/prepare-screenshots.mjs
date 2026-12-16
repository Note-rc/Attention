#!/usr/bin/env node
/**
 * 把 e2e/screenshots 里的代表性画面补边为 Chrome 商店要求的 1280×800。
 * 依赖本机 macOS `sips`；先跑 pnpm e2e 生成源图。
 */
import { mkdirSync, copyFileSync, unlinkSync, existsSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { spawnSync } from 'node:child_process'

const root = join(dirname(fileURLToPath(import.meta.url)), '..')
const srcDir = join(root, 'e2e/screenshots')
const outDir = join(root, 'store/screenshots')
const padColor = 'F5F5FA' // 与 UI --bg 一致

const MAP = [
  ['14-gate-en.png', '01-gate.png'],
  ['3-overlay.png', '02-overlay.png'],
  ['7-overlay-checkin.png', '03-checkin.png'],
  ['1-editor.png', '04-rules.png'],
  ['9-stats.png', '05-stats.png'],
]

function sips(...args) {
  const r = spawnSync('sips', args, { encoding: 'utf8' })
  if (r.status !== 0) throw new Error(r.stderr || r.stdout || 'sips failed')
}

mkdirSync(outDir, { recursive: true })
const tmp = join(outDir, '_tmp.png')

for (const [from, to] of MAP) {
  const input = join(srcDir, from)
  if (!existsSync(input)) {
    console.error(`缺少源图 ${from}，请先运行 pnpm e2e`)
    process.exit(1)
  }
  sips('-z', '800', '1200', input, '--out', tmp)
  sips('-p', '800', '1280', '--padColor', padColor, tmp, '--out', join(outDir, to))
  console.log('wrote', to)
}

unlinkSync(tmp)
copyFileSync(join(root, 'public/icon/128.png'), join(root, 'store/icon-128.png'))
console.log('updated store/icon-128.png')
