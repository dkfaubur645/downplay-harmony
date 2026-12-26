export interface Clip {
  title: string
  site: string
  quality: string
  size: number
  cid: number
  url: string
  cover: string
}

export interface Cue {
  at: number
  text: string
}

export function source(text: string): string {
  const link = text.match(/https?:\/\/[^\s，。！？、【】<>"]+/i)
  const value = link ? link[0].replace(/^https?:/i, 'https:') : text.trim()
  if (/^https:\/\/(?:v|www|m)\.douyin\.com\//i.test(value) ||
    /^https:\/\/www\.iesdouyin\.com\//i.test(value)) {
    const id = value.match(/\/video\/(\d{15,22})\b/)
    if (id) return 'https://www.douyin.com/share/video/' + id[1] + '/'
    const short = value.match(/^https:\/\/v\.douyin\.com\/[a-zA-Z0-9_-]+\/?/i)
    if (short) return short[0]
  }
  const b23 = value.match(/^https:\/\/b23\.tv\/([a-zA-Z0-9]+)/i)
  if (b23) return 'https://b23.tv/' + b23[1]
  if (/^BV[a-zA-Z0-9]{10}$/.test(value) ||
    /^https:\/\/(?:(?:www|m)\.)?bilibili\.com\/video\/BV[a-zA-Z0-9]{10}\b/i.test(value)) return value
  throw new Error('请粘贴 B 站视频链接、BV 号或抖音视频分享链接')
}

export function isDouyinMedia(url: string): boolean {
  return /^https:\/\/[a-z0-9.-]+\.(douyinvod|douyin|bytecdn|bytedance|amemv|ixigua|snssdk|zjcdn)\.com\//i.test(url) &&
    !url.includes('/share/video/') && /video\/|\.mp4|mime_type=video|\/play(?:wm)?\/|\/tos-cn-/i.test(url)
}

export function mp4(bytes: Uint8Array): boolean {
  return bytes.length >= 12 && bytes[4] === 102 && bytes[5] === 116 && bytes[6] === 121 && bytes[7] === 112
}

interface Part { cid: number; part: string }
interface Info { title: string; pic: string; pages: Part[] }
interface Segment { url: string; size: number; backup_url?: string[] }
interface Play { quality: number; durl: Segment[]; accept_quality: number[]; accept_description: string[] }
export interface ViewReply { code: number; data: Info }
export interface PlayReply { code: number; data: Play }

export function biliClip(info: Info, part: Part, data: Play): Clip {
  if (!data.durl || data.durl.length !== 1) throw new Error('暂只支持单段 MP4，请换一个视频')
  const segment = data.durl[0]
  const candidates = [segment.url, ...(segment.backup_url || [])].map((s: string) => s.replace(/^http:/, 'https:'))
  const url = candidates.find((s: string) =>
    /^https:\/\/[a-z0-9.-]+\.(bilivideo\.(com|cn)|bilibili\.com|acgvideo\.com)(?::443)?\//i.test(s)) ||
    candidates.find((s: string) => /^https:\/\/[a-z0-9.-]+\.edge\.mountaintoys\.cn:4483\//i.test(s))
  if (!url || !(segment.size > 0)) throw new Error('未获得有效的 B 站视频地址')
  const labels: Record<string, string> = { '16': '360P', '32': '480P', '64': '720P', '74': '720P60', '80': '1080P' }
  const quality = labels[String(data.quality)] || data.accept_description[data.accept_quality.indexOf(data.quality)]
  if (!quality || !info.title) throw new Error('未获取到标题或清晰度，请重新解析')
  return { site: 'B 站', title: info.title + (info.pages.length > 1 ? ' · ' + part.part : ''),
    quality: quality, size: segment.size, cid: part.cid, url: url, cover: info.pic.replace(/^http:/, 'https:') }
}

export function cues(xml: string): Cue[] {
  const result: Cue[] = []
  const pattern = /<d\s+p="([\d.]+),[^"]*"[^>]*>([^<]+)<\/d>/g
  let m = pattern.exec(xml)
  while (m && result.length < 10000) {
    const text = m[2].replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"')
      .replace(/&apos;/g, "'").replace(/&amp;/g, '&').trim().slice(0, 64)
    if (text && Number.isFinite(Number(m[1]))) result.push({ at: Number(m[1]) * 1000, text: text })
    m = pattern.exec(xml)
  }
  return result.sort((a: Cue, b: Cue) => a.at - b.at)
}

export function duration(ms: number): string {
  return Math.floor(ms / 60000) + ':' + String(Math.floor(ms / 1000) % 60).padStart(2, '0')
}

export function sizeText(bytes: number): string {
  return bytes > 0 ? (bytes / 1048576).toFixed(1) + ' MiB' : '大小未知'
}
