// 生成扩展图标:靛蓝渐变圆角方块 + 白色拱门(与页面里的 Logo、Android 启动图标同一形状)。只依赖 Node 内置模块。
// 用法: node scripts/gen-icons.mjs
import { mkdirSync, writeFileSync } from 'node:fs'
import { deflateSync } from 'node:zlib'

const SIZES = [16, 32, 48, 96, 128]
const FROM = [109, 101, 255] // #6d65ff
const TO = [67, 56, 202] // #4338ca
const WHITE = [255, 255, 255]
/** 拱门相对底板的缩放;比页面里的 Logo 略大,小尺寸下更清晰 */
const GLYPH_SCALE = 0.54

/** 把三次贝塞尔曲线展开成折线点(不含起点) */
function bezier(p0, p1, p2, p3, steps = 24) {
  const pts = []
  for (let i = 1; i <= steps; i++) {
    const t = i / steps
    const u = 1 - t
    pts.push([
      u * u * u * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t * t * t * p3[0],
      u * u * u * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t * t * t * p3[1],
    ])
  }
  return pts
}

// 拱门轮廓,坐标系与 Android 启动图标前景(108x108)相同
const OUTER = [[30, 78], [30, 50], ...bezier([30, 50], [30, 38], [38, 30], [54, 30]), ...bezier([54, 30], [70, 30], [78, 38], [78, 50]), [78, 78]]
const INNER = [[38, 78], [70, 78], [70, 51], ...bezier([70, 51], [70, 43], [64, 38], [54, 38]), ...bezier([54, 38], [44, 38], [38, 43], [38, 51])]

/** 射线法判断点是否在多边形内 */
function inPolygon(x, y, poly) {
  let inside = false
  for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    const [xi, yi] = poly[i]
    const [xj, yj] = poly[j]
    if (yi > y !== yj > y && x < ((xj - xi) * (y - yi)) / (yj - yi) + xi) inside = !inside
  }
  return inside
}

/** 点 (x, y) 是否落在圆角矩形内,坐标范围 0..1 */
function inRoundRect(x, y, x0, y0, x1, y1, r) {
  if (x < x0 || x > x1 || y < y0 || y > y1) return false
  const cx = x < x0 + r ? x0 + r : x > x1 - r ? x1 - r : x
  const cy = y < y0 + r ? y0 + r : y > y1 - r ? y1 - r : y
  return (x - cx) ** 2 + (y - cy) ** 2 <= r * r
}

/** 图形:渐变底板 + 拱门(门框镂空,右侧一个门把手) */
function sample(x, y) {
  if (!inRoundRect(x, y, 0, 0, 1, 1, 0.29)) return null
  // 换算到拱门所在的 108x108 坐标
  const a = 54 + (x * 48 - 24) / GLYPH_SCALE
  const b = 54 + (y * 48 - 24) / GLYPH_SCALE
  const door = (inPolygon(a, b, OUTER) && !inPolygon(a, b, INNER)) || (a - 63) ** 2 + (b - 58) ** 2 <= 9
  if (door) return WHITE
  const t = (x + y) / 2
  return FROM.map((c, i) => c + (TO[i] - c) * t)
}

function crc32(buf) {
  let c
  const table = []
  for (let n = 0; n < 256; n++) {
    c = n
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1
    table[n] = c >>> 0
  }
  let crc = 0xffffffff
  for (const b of buf) crc = table[(crc ^ b) & 0xff] ^ (crc >>> 8)
  return (crc ^ 0xffffffff) >>> 0
}

function chunk(type, data) {
  const len = Buffer.alloc(4)
  len.writeUInt32BE(data.length)
  const body = Buffer.concat([Buffer.from(type), data])
  const crc = Buffer.alloc(4)
  crc.writeUInt32BE(crc32(body))
  return Buffer.concat([len, body, crc])
}

function png(size) {
  const SS = 4 // 超采样,边缘更平滑
  const raw = Buffer.alloc((size * 4 + 1) * size)
  for (let py = 0; py < size; py++) {
    raw[py * (size * 4 + 1)] = 0
    for (let px = 0; px < size; px++) {
      let r = 0, g = 0, b = 0, a = 0
      for (let sy = 0; sy < SS; sy++) {
        for (let sx = 0; sx < SS; sx++) {
          const c = sample((px + (sx + 0.5) / SS) / size, (py + (sy + 0.5) / SS) / size)
          if (c) { r += c[0]; g += c[1]; b += c[2]; a++ }
        }
      }
      const o = py * (size * 4 + 1) + 1 + px * 4
      const n = SS * SS
      raw[o] = a ? Math.round(r / a) : 0
      raw[o + 1] = a ? Math.round(g / a) : 0
      raw[o + 2] = a ? Math.round(b / a) : 0
      raw[o + 3] = Math.round((a / n) * 255)
    }
  }
  const ihdr = Buffer.alloc(13)
  ihdr.writeUInt32BE(size, 0)
  ihdr.writeUInt32BE(size, 4)
  ihdr[8] = 8
  ihdr[9] = 6 // RGBA
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    chunk('IHDR', ihdr),
    chunk('IDAT', deflateSync(raw)),
    chunk('IEND', Buffer.alloc(0)),
  ])
}

mkdirSync('public/icon', { recursive: true })
for (const s of SIZES) writeFileSync(`public/icon/${s}.png`, png(s))
console.log('已生成', SIZES.map((s) => `${s}.png`).join(', '))
