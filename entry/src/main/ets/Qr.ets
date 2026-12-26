// Minimal QR Code encoder: byte mode, error correction level M, versions 1-12.
// Pure functions with no imports, so check.mjs can load this exact source.

// Per version: [error-correction codewords per block, short blocks, short block data length, long blocks].
// A long block holds one more data codeword than a short block.
const BLOCKS: number[][] = [
  [10, 1, 16, 0], [16, 1, 28, 0], [26, 1, 44, 0], [18, 2, 32, 0], [24, 2, 43, 0], [16, 4, 27, 0],
  [18, 4, 31, 0], [22, 2, 38, 2], [22, 3, 36, 2], [26, 4, 43, 1], [30, 1, 50, 4], [22, 6, 36, 2]
]

// Alignment pattern centre coordinates per version.
const ALIGN: number[][] = [
  [], [6, 18], [6, 22], [6, 26], [6, 30], [6, 34], [6, 22, 38], [6, 24, 42], [6, 26, 46],
  [6, 28, 50], [6, 30, 54], [6, 32, 58]
]

function bit(value: number, index: number): boolean {
  return ((value >>> index) & 1) === 1
}

// Multiplication in GF(256) with primitive polynomial x^8 + x^4 + x^3 + x^2 + 1.
function multiply(x: number, y: number): number {
  let z = 0
  for (let i = 7; i >= 0; i--) {
    z = (z << 1) ^ ((z >>> 7) * 0x11D)
    z ^= ((y >>> i) & 1) * x
  }
  return z
}

function divisor(degree: number): number[] {
  const result: number[] = []
  for (let i = 0; i < degree - 1; i++) result.push(0)
  result.push(1)
  let root = 1
  for (let i = 0; i < degree; i++) {
    for (let j = 0; j < result.length; j++) {
      result[j] = multiply(result[j], root)
      if (j + 1 < result.length) result[j] ^= result[j + 1]
    }
    root = multiply(root, 2)
  }
  return result
}

function remainder(data: number[], generator: number[]): number[] {
  const result: number[] = []
  for (let i = 0; i < generator.length; i++) result.push(0)
  for (const b of data) {
    const factor = b ^ (result.shift() as number)
    result.push(0)
    for (let i = 0; i < generator.length; i++) result[i] ^= multiply(generator[i], factor)
  }
  return result
}

// Mode indicator, character count, payload, terminator and pad bytes.
function payload(text: string, version: number): number[] {
  const spec = BLOCKS[version - 1]
  const capacity = (spec[1] * spec[2] + spec[3] * (spec[2] + 1)) * 8
  const bits: number[] = []
  const push = (value: number, length: number): void => {
    for (let i = length - 1; i >= 0; i--) bits.push((value >>> i) & 1)
  }
  push(4, 4)
  push(text.length, version < 10 ? 8 : 16)
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i)
    if (code > 255) throw new Error('二维码内容只支持 ASCII 文本')
    push(code, 8)
  }
  if (bits.length > capacity) throw new Error('二维码内容过长')
  push(0, Math.min(4, capacity - bits.length))
  push(0, (8 - bits.length % 8) % 8)
  for (let pad = 0xEC; bits.length < capacity; pad ^= 0xEC ^ 0x11) push(pad, 8)
  const data: number[] = []
  for (let i = 0; i < bits.length; i += 8) {
    let value = 0
    for (let j = 0; j < 8; j++) value = (value << 1) | bits[i + j]
    data.push(value)
  }
  return data
}

// Split into blocks, append error correction, then interleave both.
function interleave(data: number[], version: number): number[] {
  const spec = BLOCKS[version - 1]
  const generator = divisor(spec[0])
  const total = spec[1] + spec[3]
  const blocks: number[][] = []
  const parity: number[][] = []
  let offset = 0
  for (let i = 0; i < total; i++) {
    const length = spec[2] + (i < spec[1] ? 0 : 1)
    const block = data.slice(offset, offset + length)
    offset += length
    blocks.push(block)
    parity.push(remainder(block, generator))
  }
  const out: number[] = []
  for (let i = 0; i <= spec[2]; i++) {
    for (let b = 0; b < total; b++) if (i < blocks[b].length) out.push(blocks[b][i])
  }
  for (let i = 0; i < spec[0]; i++) {
    for (let b = 0; b < total; b++) out.push(parity[b][i])
  }
  return out
}

class Grid {
  size: number
  dark: boolean[][]
  reserved: boolean[][]

  constructor(size: number) {
    this.size = size
    this.dark = []
    this.reserved = []
    for (let y = 0; y < size; y++) {
      const row: boolean[] = []
      const mark: boolean[] = []
      for (let x = 0; x < size; x++) {
        row.push(false)
        mark.push(false)
      }
      this.dark.push(row)
      this.reserved.push(mark)
    }
  }

  put(x: number, y: number, value: boolean): void {
    if (x < 0 || y < 0 || x >= this.size || y >= this.size) return
    this.dark[y][x] = value
    this.reserved[y][x] = true
  }
}

// Error correction level M has format bits 00, so the 5 data bits are just the mask.
function drawFormat(g: Grid, mask: number): void {
  let rem = mask
  for (let i = 0; i < 10; i++) rem = (rem << 1) ^ ((rem >>> 9) * 0x537)
  const bits = ((mask << 10) | rem) ^ 0x5412
  for (let i = 0; i <= 5; i++) g.put(8, i, bit(bits, i))
  g.put(8, 7, bit(bits, 6))
  g.put(8, 8, bit(bits, 7))
  g.put(7, 8, bit(bits, 8))
  for (let i = 9; i < 15; i++) g.put(14 - i, 8, bit(bits, i))
  for (let i = 0; i < 8; i++) g.put(g.size - 1 - i, 8, bit(bits, i))
  for (let i = 8; i < 15; i++) g.put(8, g.size - 15 + i, bit(bits, i))
  g.put(8, g.size - 8, true)
}

function drawVersion(g: Grid, version: number): void {
  if (version < 7) return
  let rem = version
  for (let i = 0; i < 12; i++) rem = (rem << 1) ^ ((rem >>> 11) * 0x1F25)
  const bits = (version << 12) | rem
  for (let i = 0; i < 18; i++) {
    const value = bit(bits, i)
    const a = g.size - 11 + i % 3
    const b = Math.floor(i / 3)
    g.put(a, b, value)
    g.put(b, a, value)
  }
}

function drawFunction(g: Grid, version: number): void {
  const n = g.size
  for (let i = 0; i < n; i++) {
    g.put(6, i, i % 2 === 0)
    g.put(i, 6, i % 2 === 0)
  }
  const finders: number[][] = [[3, 3], [n - 4, 3], [3, n - 4]]
  for (const finder of finders) {
    for (let dy = -4; dy <= 4; dy++) {
      for (let dx = -4; dx <= 4; dx++) {
        const distance = Math.max(Math.abs(dx), Math.abs(dy))
        g.put(finder[0] + dx, finder[1] + dy, distance !== 2 && distance !== 4)
      }
    }
  }
  const positions = ALIGN[version - 1]
  for (let i = 0; i < positions.length; i++) {
    for (let j = 0; j < positions.length; j++) {
      const corner = (i === 0 && j === 0) || (i === 0 && j === positions.length - 1) ||
        (i === positions.length - 1 && j === 0)
      if (corner) continue
      for (let dy = -2; dy <= 2; dy++) {
        for (let dx = -2; dx <= 2; dx++) {
          g.put(positions[i] + dx, positions[j] + dy, Math.max(Math.abs(dx), Math.abs(dy)) !== 1)
        }
      }
    }
  }
  drawFormat(g, 0)
  drawVersion(g, version)
}

// Zigzag placement in two-column strips, right to left, skipping the timing column.
function place(g: Grid, data: number[]): void {
  let index = 0
  for (let right = g.size - 1; right >= 1; right -= 2) {
    if (right === 6) right = 5
    for (let step = 0; step < g.size; step++) {
      for (let j = 0; j < 2; j++) {
        const x = right - j
        const upward = ((right + 1) & 2) === 0
        const y = upward ? g.size - 1 - step : step
        if (!g.reserved[y][x] && index < data.length * 8) {
          g.dark[y][x] = ((data[index >>> 3] >>> (7 - (index & 7))) & 1) === 1
          index++
        }
      }
    }
  }
}

function masked(mask: number, x: number, y: number): boolean {
  switch (mask) {
    case 0:
      return (x + y) % 2 === 0
    case 1:
      return y % 2 === 0
    case 2:
      return x % 3 === 0
    case 3:
      return (x + y) % 3 === 0
    case 4:
      return (Math.floor(x / 3) + Math.floor(y / 2)) % 2 === 0
    case 5:
      return x * y % 2 + x * y % 3 === 0
    case 6:
      return (x * y % 2 + x * y % 3) % 2 === 0
    default:
      return ((x + y) % 2 + x * y % 3) % 2 === 0
  }
}

function applyMask(g: Grid, mask: number): void {
  for (let y = 0; y < g.size; y++) {
    for (let x = 0; x < g.size; x++) {
      if (!g.reserved[y][x] && masked(mask, x, y)) g.dark[y][x] = !g.dark[y][x]
    }
  }
}

// Rule 3: finder-like 1:1:3:1:1 pattern with four light modules on either side.
function finderLike(line: boolean[]): number {
  const pattern: boolean[] = [true, false, true, true, true, false, true]
  let score = 0
  for (let i = 0; i + 11 <= line.length; i++) {
    let core = true
    for (let j = 0; j < 7; j++) {
      if (line[i + j] !== pattern[j]) core = false
    }
    if (!core) continue
    let before = true
    for (let j = 0; j < 4; j++) {
      if (line[i + 7 + j]) before = false
    }
    let after = true
    for (let j = 0; j < 4; j++) {
      if (line[i + j]) after = false
    }
    if (before || after) score += 40
  }
  return score
}

function runs(line: boolean[]): number {
  let score = 0
  let run = 1
  for (let i = 1; i < line.length; i++) {
    if (line[i] === line[i - 1]) {
      run++
      if (run === 5) score += 3
      else if (run > 5) score += 1
    } else {
      run = 1
    }
  }
  return score
}

function penalty(g: Grid): number {
  const n = g.size
  let score = 0
  let dark = 0
  for (let y = 0; y < n; y++) {
    score += runs(g.dark[y]) + finderLike(g.dark[y])
    const column: boolean[] = []
    for (let x = 0; x < n; x++) {
      column.push(g.dark[y][x])
      if (g.dark[y][x]) dark++
    }
    score += runs(column) + finderLike(column)
  }
  for (let y = 0; y < n - 1; y++) {
    for (let x = 0; x < n - 1; x++) {
      const c = g.dark[y][x]
      if (c === g.dark[y][x + 1] && c === g.dark[y + 1][x] && c === g.dark[y + 1][x + 1]) score += 3
    }
  }
  const total = n * n
  score += (Math.ceil(Math.abs(dark * 20 - total * 10) / total) - 1) * 10
  return score
}

// Returns the module matrix (true = dark) without the quiet zone.
export function qr(text: string): boolean[][] {
  let version = 0
  for (let v = 1; v <= BLOCKS.length; v++) {
    const spec = BLOCKS[v - 1]
    const capacity = (spec[1] * spec[2] + spec[3] * (spec[2] + 1)) * 8 - 4 - (v < 10 ? 8 : 16)
    if (text.length * 8 <= capacity) {
      version = v
      break
    }
  }
  if (version === 0) throw new Error('二维码内容过长')
  const grid = new Grid(17 + 4 * version)
  drawFunction(grid, version)
  place(grid, interleave(payload(text, version), version))
  let best: boolean[][] = []
  let bestScore = -1
  for (let mask = 0; mask < 8; mask++) {
    applyMask(grid, mask)
    drawFormat(grid, mask)
    const score = penalty(grid)
    if (bestScore < 0 || score < bestScore) {
      bestScore = score
      best = grid.dark.map((row: boolean[]) => row.slice())
    }
    applyMask(grid, mask)
  }
  return best
}
