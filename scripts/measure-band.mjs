#!/usr/bin/env node
// Measures the black silhouette in the menu-bar band of a PNG (SPEC §10.13 visual QA; P0-02, P0-03).
// Works on `Domovoy --render` output and on live `screencapture` crops (scripts/live-shots.sh). No dependencies:
// a minimal PNG decoder (8-bit RGB/RGBA, non-interlaced) on node:zlib. Owned by WP-7 (tests/QA).
//
// usage: scripts/measure-band.mjs <png> [--scale 2] [--y 6,10,14 (pt)] [--cx <pt>] [--gap 14] [--max <pt>] [--json]
//   --scale  pixels per point (render: 2; this Mac's screen: 2.237 at «larger text»)
//   --y      rows to measure, in points from the top (default: 4, 10, 16)
//   --cx     the notch centre in points (default: the centre of the widest black run on the first row)
//   --gap    bridge non-black gaps up to this many points (ear glyphs and digits inside the silhouette; default 14)
//   --max    fail (exit 1) when any measured width exceeds this many points (the ears width N.w + 2E)
// Prints the width of the near-black silhouette through cx on every row, in px and pt. Take live screenshots on a
// light or colourful wallpaper: a near-black menu bar cannot be told apart from the silhouette.
import { readFileSync } from 'node:fs'
import { inflateSync } from 'node:zlib'

function decodePng(buffer) {
  const sig = buffer.subarray(0, 8).toString('hex')
  if (sig !== '89504e470d0a1a0a') throw new Error('not a PNG')
  let offset = 8
  let width = 0
  let height = 0
  let colorType = 0
  let bitDepth = 0
  let interlace = 0
  const idat = []
  while (offset < buffer.length) {
    const length = buffer.readUInt32BE(offset)
    const type = buffer.subarray(offset + 4, offset + 8).toString('ascii')
    const data = buffer.subarray(offset + 8, offset + 8 + length)
    if (type === 'IHDR') {
      width = data.readUInt32BE(0)
      height = data.readUInt32BE(4)
      bitDepth = data[8]
      colorType = data[9]
      interlace = data[12]
    } else if (type === 'IDAT') {
      idat.push(data)
    } else if (type === 'IEND') {
      break
    }
    offset += 12 + length
  }
  if (bitDepth !== 8 || interlace !== 0 || (colorType !== 6 && colorType !== 2)) {
    throw new Error(`unsupported PNG (bit depth ${bitDepth}, colour type ${colorType}, interlace ${interlace}); re-save as 8-bit RGB(A)`)
  }
  const bpp = colorType === 6 ? 4 : 3
  const raw = inflateSync(Buffer.concat(idat))
  const stride = width * bpp
  const pixels = Buffer.alloc(height * stride)
  for (let y = 0; y < height; y += 1) {
    const filter = raw[y * (stride + 1)]
    const src = raw.subarray(y * (stride + 1) + 1, (y + 1) * (stride + 1))
    const row = pixels.subarray(y * stride, (y + 1) * stride)
    const prev = y > 0 ? pixels.subarray((y - 1) * stride, y * stride) : null
    for (let x = 0; x < stride; x += 1) {
      const a = x >= bpp ? row[x - bpp] : 0
      const b = prev ? prev[x] : 0
      const c = prev && x >= bpp ? prev[x - bpp] : 0
      let value = src[x]
      if (filter === 1) value += a
      else if (filter === 2) value += b
      else if (filter === 3) value += (a + b) >> 1
      else if (filter === 4) {
        const p = a + b - c
        const pa = Math.abs(p - a)
        const pb = Math.abs(p - b)
        const pc = Math.abs(p - c)
        value += pa <= pb && pa <= pc ? a : pb <= pc ? b : c
      }
      row[x] = value & 0xff
    }
  }
  return { width, height, bpp, pixels }
}

function isBlack(img, x, y, threshold) {
  const i = y * img.width * img.bpp + x * img.bpp
  const alpha = img.bpp === 4 ? img.pixels[i + 3] : 255
  return alpha > 200 && img.pixels[i] <= threshold && img.pixels[i + 1] <= threshold && img.pixels[i + 2] <= threshold
}

function runs(img, y, threshold) {
  const out = []
  let start = -1
  for (let x = 0; x < img.width; x += 1) {
    const black = isBlack(img, x, y, threshold)
    if (black && start < 0) start = x
    if (!black && start >= 0) {
      out.push([start, x - 1])
      start = -1
    }
  }
  if (start >= 0) out.push([start, img.width - 1])
  return out
}

function bridged(list, gapPx) {
  const out = []
  for (const run of list) {
    const last = out[out.length - 1]
    if (last && run[0] - last[1] - 1 <= gapPx) last[1] = run[1]
    else out.push([...run])
  }
  return out
}

export function measure(path, { scale = 2, rows = [4, 10, 16], cx = null, threshold = 14, gap = 14 } = {}) {
  const img = decodePng(readFileSync(path))
  const firstY = Math.min(img.height - 1, Math.round(rows[0] * scale))
  const widest = runs(img, firstY, threshold).sort((p, q) => q[1] - q[0] - (p[1] - p[0]))[0]
  const centre = cx === null ? (widest ? (widest[0] + widest[1]) / 2 : img.width / 2) : cx * scale
  const result = { file: path, scale, imagePx: [img.width, img.height], cxPt: +(centre / scale).toFixed(1), rows: [] }
  for (const pt of rows) {
    const y = Math.min(img.height - 1, Math.round(pt * scale))
    const run = bridged(runs(img, y, threshold), gap * scale).find(([a, b]) => a <= centre && centre <= b)
    const px = run ? run[1] - run[0] + 1 : 0
    result.rows.push({ yPt: pt, widthPx: px, widthPt: +(px / scale).toFixed(1), fromPt: run ? +(run[0] / scale).toFixed(1) : null })
  }
  return result
}

const isMain = process.argv[1] && import.meta.url === new URL(`file://${process.argv[1]}`).href
if (isMain) {
  const args = process.argv.slice(2)
  const opt = (name, fallback) => {
    const i = args.indexOf(name)
    return i >= 0 && i + 1 < args.length ? args[i + 1] : fallback
  }
  const file = args.find((a, i) => !a.startsWith('--') && (i === 0 || !args[i - 1].startsWith('--') || args[i - 1] === '--json'))
  if (!file) {
    console.error('usage: measure-band.mjs <png> [--scale 2] [--y 4,10,16] [--cx <pt>] [--max <pt>] [--json]')
    process.exit(2)
  }
  const result = measure(file, {
    scale: Number(opt('--scale', '2')),
    rows: opt('--y', '4,10,16').split(',').map(Number),
    cx: opt('--cx', null) === null ? null : Number(opt('--cx', '0')),
    gap: Number(opt('--gap', '14')),
  })
  const max = opt('--max', null)
  const over = max === null ? [] : result.rows.filter((r) => r.widthPt > Number(max) + 0.5)
  if (args.includes('--json')) console.log(JSON.stringify({ ...result, max: max === null ? null : Number(max), ok: over.length === 0 }))
  else {
    for (const r of result.rows) console.log(`y ${String(r.yPt).padStart(3)} pt: ${String(r.widthPt).padStart(6)} pt (${r.widthPx} px)`)
    if (max !== null) console.log(over.length === 0 ? `ok: ≤ ${max} pt` : `FAIL: wider than ${max} pt at y ${over.map((r) => r.yPt).join(', ')}`)
  }
  process.exit(over.length === 0 ? 0 : 1)
}
