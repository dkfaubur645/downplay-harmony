import type { Job } from './Queue'

export function filterJobs(jobs: Job[], page: string, query: string): Job[] {
  if (page === '下载') return jobs
  if (page === '搜索') {
    const key = query.trim().toLowerCase()
    return jobs.filter((job: Job) => (job.title + ' ' + job.site).toLowerCase().includes(key))
  }
  return jobs.filter((job: Job) => job.state === '已完成' && (page === '历史记录' || job.site === page))
}

export interface VideoOption {
  label: string
  url: string
  urls?: string[]
  size: number
  qn?: number
  codecs?: string
  width?: number
  height?: number
  needsAudio?: boolean
  share?: string
  photoId?: string
}

export interface AudioOption {
  label: string
  url: string
  urls?: string[]
  size: number
  codecs?: string
}

export interface Clip {
  title: string
  site: string
  quality: string
  size: number
  cid: number
  url: string
  urls?: string[]
  cover: string
  share?: string
  photoId?: string
  qn?: number      // B 站 quality id the server actually granted
  audio?: string   // audio track address when video and audio are separate
  audioUrls?: string[]
  codecs?: string  // actual track codecs, e.g. avc1.640032 + mp4a.40.2
  width?: number
  height?: number
  videos?: VideoOption[]
  audios?: AudioOption[]
  danmaku?: boolean
  audioOnly?: boolean
}

export function applySelection(clip: Clip, videoIdx: number, audioIdx: number, audioOnly: boolean, danmaku: boolean): Clip {
  const audios = clip.audios || []
  if (audioOnly && audios.length > 0) {
    const a = audios[audioIdx] || audios[0]
    return {
      site: clip.site, title: clip.title, quality: '仅音频 · ' + a.label, size: a.size,
      cid: 0, url: a.url, urls: a.urls, cover: clip.cover, share: clip.share, photoId: clip.photoId,
      codecs: a.codecs, videos: clip.videos, audios: clip.audios, danmaku: false, audioOnly: true
    }
  }
  const videos = clip.videos || []
  const v = videos[videoIdx]
  if (v) {
    const useAudio = !!v.needsAudio && audios.length > 0
    const a = useAudio ? (audios[audioIdx] || audios[0]) : undefined
    return {
      site: clip.site, title: clip.title, quality: v.label,
      size: v.size + (a ? a.size : 0),
      cid: clip.cid, url: v.url, urls: v.urls || clip.urls, cover: clip.cover,
      share: v.share || clip.share, photoId: v.photoId || clip.photoId,
      qn: v.qn, audio: a ? a.url : undefined, audioUrls: a ? (a.urls || clip.audioUrls) : undefined,
      codecs: a && v.codecs && a.codecs ? v.codecs + ' + ' + a.codecs : (v.codecs || (a ? a.codecs : undefined)),
      width: v.width, height: v.height,
      videos: clip.videos, audios: clip.audios,
      danmaku: clip.cid > 0 && danmaku, audioOnly: false
    }
  }
  return {
    site: clip.site, title: clip.title, quality: clip.quality, size: clip.size,
    cid: clip.cid, url: clip.url, urls: clip.urls, cover: clip.cover, share: clip.share, photoId: clip.photoId,
    qn: clip.qn, audio: clip.audio, audioUrls: clip.audioUrls, codecs: clip.codecs, width: clip.width, height: clip.height,
    videos: clip.videos, audios: clip.audios,
    danmaku: clip.cid > 0 && danmaku, audioOnly: false
  }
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
  const ks = value.match(/^https:\/\/(?:v\.kuaishou(?:app)?\.com\/(?:s\/)?[\w-]+|www\.kuaishou\.com\/(?:short-video|f)\/[\w-]+|m\.gifshow\.com\/fw\/photo\/[\w-]+)/i)
  if (ks) return ks[0].replace('www.kuaishou.com/short-video/', 'm.gifshow.com/fw/photo/')
  if (/^https:\/\/(?:www\.)?xhslink\.(?:com|cn)\/[\w/-]+/i.test(value)) return value
  if (/^https:\/\/(?:www\.|m\.)?(?:xiaohongshu|rednote)\.com\/(?:explore|discovery\/item)\/[\da-f]{24}\b/i.test(value)) {
    if (!/[?&]xsec_token=[^&#\s]+/.test(value)) throw new Error('请重新分享小红书笔记，保留完整链接中的 xsec_token')
    return value
  }
  const wb = value.match(/^https:\/\/(?:(?:www\.)?weibo\.com\/tv\/show|h5\.video\.weibo\.com\/show)\/(\d+:\d+)/i)
  if (wb) return 'https://h5.video.weibo.com/show/' + wb[1]
  if (/^https:\/\/(?:(?:m\.|www\.)?weibo\.(?:com|cn))\/(?:\d+|detail|status)\/\w+/i.test(value)) return value
  const x = value.match(/^https:\/\/(?:(?:www|mobile)\.)?(?:x|twitter)\.com\/(\w+|i\/web)\/status\/(\d{1,22})\b/i)
  if (x) return 'https://x.com/' + x[1] + '/status/' + x[2]
  const b23 = value.match(/^https:\/\/b23\.tv\/([a-zA-Z0-9]+)/i)
  if (b23) return 'https://b23.tv/' + b23[1]
  if (/^BV[a-zA-Z0-9]{10}$/.test(value) ||
    /^https:\/\/(?:(?:www|m)\.)?bilibili\.com\/video\/BV[a-zA-Z0-9]{10}\b/i.test(value)) return value
  throw new Error('请粘贴支持的视频分享链接或 BV 号')
}

export function isDouyinMedia(url: string): boolean {
  return /^https:\/\/[a-z0-9.-]+\.(douyinvod|douyin|bytecdn|bytedance|amemv|ixigua|snssdk|zjcdn)\.com\//i.test(url) &&
    !url.includes('/share/video/') && /video\/|\.mp4|mime_type=video|\/play(?:wm)?\/|\/tos-cn-/i.test(url)
}

export function mp4(bytes: Uint8Array): boolean {
  return bytes.length >= 12 && bytes[4] === 102 && bytes[5] === 116 && bytes[6] === 121 && bytes[7] === 112
}

export function isMediaHead(bytes: Uint8Array): boolean {
  if (mp4(bytes)) return true
  return bytes.length >= 12 && bytes[4] === 115 && bytes[5] === 116 && bytes[6] === 121 && bytes[7] === 112
}

export function parseContentRangeStart(header: string): number {
  const m = header.match(/bytes\s+(\d+)-\d+\/(?:\d+|\*)/i)
  if (!m) return -1
  const n = Number(m[1])
  return Number.isFinite(n) && n >= 0 ? n : -1
}

export function parseContentRangeTotal(header: string): number {
  const m = header.match(/bytes\s+\d+-\d+\/(\d+)/i)
  if (!m) return 0
  const n = Number(m[1])
  return Number.isFinite(n) && n > 0 ? n : 0
}

export function isCompleteStream(written: number, expectedTotal: number, head: Uint8Array): boolean {
  return written > 16 && (expectedTotal <= 0 || written === expectedTotal) && isMediaHead(head)
}

export function needsRangeHost(url: string): boolean {
  const h = hostOf(url).toLowerCase()
  return h.endsWith('.bilivideo.com') || h.endsWith('.bilivideo.cn') || h.endsWith('.akamaized.net')
}

export function shouldRetryWithRange(site: string, statusCode: number, sentRange: boolean, resumeOffset: number): boolean {
  if (sentRange || resumeOffset > 0) return false
  return statusCode === 567 || (statusCode === 403 && site === 'B 站')
}

interface Part { cid: number; part: string }
interface Info { title: string; pic: string; pages: Part[] }
interface Segment { url: string; size: number; backup_url?: string[] }
export interface DashTrack {
  id: number
  width: number
  height: number
  codecs: string
  bandwidth: number
  baseUrl?: string
  base_url?: string
  backupUrl?: string[]
  backup_url?: string[]
}
export interface Dash { duration: number; video: DashTrack[]; audio?: DashTrack[] }
interface Play {
  quality: number
  durl?: Segment[]
  dash?: Dash
  timelength?: number
  accept_quality: number[]
  accept_description: string[]
}
export interface ViewReply { code: number; data: Info }
export interface PlayReply { code: number; data: Play }

const LABELS: Record<string, string> = {
  '6': '240P', '16': '360P', '32': '480P', '64': '720P', '74': '720P60', '80': '1080P',
  '112': '1080P+', '116': '1080P60', '120': '4K'
}

function label(data: Play, id: number): string {
  return LABELS[String(id)] || data.accept_description[data.accept_quality.indexOf(id)] || ''
}

const BILI_MIRRORS: string[] = [
  'upos-sz-mirrorcos.bilivideo.com',
  'upos-sz-mirrorhw.bilivideo.com',
  'upos-sz-mirrorali.bilivideo.com'
]

export function hostOf(url: string): string {
  return (url.split('/')[2] || '').split(':')[0]
}

export function biliCandidates(candidates: string[]): string[] {
  const isBili = (s: string): boolean =>
    /^https:\/\/(?:[a-z0-9.-]+\.(?:bilivideo\.(?:com|cn)|bilibili\.com|acgvideo\.com)|upos-[a-z0-9-]+\.akamaized\.net)(?::443)?\//i.test(s)
  const isMountain = (s: string): boolean =>
    /^https:\/\/[a-z0-9.-]+\.edge\.mountaintoys\.cn:4483\//i.test(s)
  const isPcdn = (s: string): boolean =>
    /^https:\/\/[a-z0-9.-]+\.(?:mcdn\.bilivideo\.(?:com|cn)|szbdyd\.com|edge\.mountaintoys\.cn)(?::\d+)?\//i.test(s)
  const isOverseas = (s: string): boolean =>
    /^https:\/\/(?:[a-z0-9.-]*ov\.bilivideo\.(?:com|cn)|upos-[a-z0-9-]+\.akamaized\.net)(?::\d+)?\//i.test(s)
  const allowed = candidates.filter((s: string) => isBili(s) || isMountain(s))
  const domestic = allowed.filter((s: string) => isBili(s) && !isPcdn(s) && !isOverseas(s))
  const overseas = allowed.filter((s: string) => isBili(s) && !isPcdn(s) && isOverseas(s))
  const pcdn = allowed.filter((s: string) => !(isBili(s) && !isPcdn(s)))
  const mirrors: string[] = []
  const upos = allowed.find((s: string) => /^https:\/\/[^/]+(\/upgcxcode\/.+)$/.test(s))
  if (upos) {
    const m = upos.match(/^https:\/\/[^/]+(\/upgcxcode\/.+)$/)
    if (m) {
      for (const h of BILI_MIRRORS) mirrors.push('https://' + h + m[1])
    }
  }
  const seen: Set<string> = new Set<string>()
  const out: string[] = []
  for (const s of [...domestic, ...mirrors, ...overseas, ...pcdn]) {
    if (!seen.has(s)) {
      seen.add(s)
      out.push(s)
    }
  }
  return out
}

function media(candidates: string[]): string {
  return biliCandidates(candidates)[0] || ''
}

function clipTitle(info: Info, part: Part): string {
  return info.title + (info.pages.length > 1 ? ' · ' + part.part : '')
}

export function biliClip(info: Info, part: Part, data: Play): Clip {
  if (!data.durl || data.durl.length !== 1) throw new Error('暂只支持单段 MP4，请换一个视频')
  const segment = data.durl[0]
  const urls = biliCandidates([segment.url, ...(segment.backup_url || [])].map((s: string) => s.replace(/^http:/, 'https:')))
  const url = urls[0] || ''
  if (!url || !(segment.size > 0)) throw new Error('未获得有效的 B 站视频地址')
  const quality = label(data, data.quality)
  if (!quality || !info.title) throw new Error('未获取到标题或清晰度，请重新解析')
  return { site: 'B 站', title: clipTitle(info, part), quality: quality, size: segment.size, cid: part.cid,
    url: url, urls: urls, cover: info.pic.replace(/^http:/, 'https:'), qn: data.quality }
}

// AVC first, then HEVC, then AV1; anything else sorts last.
function family(codecs: string): number {
  if (codecs.startsWith('avc1')) return 3
  if (codecs.startsWith('hev1') || codecs.startsWith('hvc1')) return 2
  if (codecs.startsWith('av01')) return 1
  return 0
}

function addresses(track: DashTrack): string[] {
  const list = [track.baseUrl || track.base_url || '', ...(track.backupUrl || track.backup_url || [])]
  return list.filter((s: string) => !!s).map((s: string) => s.replace(/^http:/, 'https:'))
}

function familyName(codecs: string): string {
  if (codecs.startsWith('avc1')) return 'AVC'
  if (codecs.startsWith('hev1') || codecs.startsWith('hvc1')) return 'HEVC'
  if (codecs.startsWith('av01')) return 'AV1'
  return ''
}

// Picks the best video track at or below the requested quality and the best AAC audio track,
// while also exposing every deduplicated real track returned by B 站.
export function dashClip(info: Info, part: Part, data: Play, want: number): Clip {
  const dash = data.dash
  if (!dash || !dash.video || !dash.video.length) throw new Error('未获得分轨视频地址')
  const allVideos = dash.video.filter((t: DashTrack) =>
    t.id > 0 && t.width > 0 && t.height > 0 && !!media(addresses(t)))
  const videos = allVideos.filter((t: DashTrack) => t.id <= want)
  if (!videos.length) throw new Error('未获得目标清晰度的视频分轨')
  const cmpVideo = (a: DashTrack, b: DashTrack): number =>
    b.id - a.id || family(b.codecs) - family(a.codecs) || b.bandwidth - a.bandwidth
  allVideos.sort(cmpVideo)
  videos.sort(cmpVideo)
  const video = videos[0]
  const audios = (dash.audio || []).filter((t: DashTrack) => t.codecs.startsWith('mp4a') && !!media(addresses(t)))
  if (!audios.length) throw new Error('未获得可用的音频分轨')
  audios.sort((a: DashTrack, b: DashTrack) => b.bandwidth - a.bandwidth)
  const audio = audios[0]
  const quality = label(data, video.id)
  if (!quality || !info.title) throw new Error('未获取到标题或清晰度，请重新解析')
  const seconds = dash.duration > 0 ? dash.duration : (data.timelength || 0) / 1000
  const seenVideo: Set<string> = new Set<string>()
  const videoOptions: VideoOption[] = []
  for (const t of allVideos) {
    const fam = family(t.codecs)
    const key = t.id + ':' + fam
    if (seenVideo.has(key)) continue
    seenVideo.add(key)
    const q = label(data, t.id)
    if (!q) continue
    const fn = familyName(t.codecs)
    const tUrls = biliCandidates(addresses(t))
    videoOptions.push({
      label: q + ' · ' + t.width + '×' + t.height + (fn && fam < 3 ? ' · ' + fn : ''),
      url: tUrls[0],
      urls: tUrls,
      size: Math.round(t.bandwidth / 8 * seconds),
      qn: t.id, codecs: t.codecs, width: t.width, height: t.height, needsAudio: true
    })
  }
  const seenAudio: Set<number> = new Set<number>()
  const audioOptions: AudioOption[] = []
  for (const t of audios) {
    const kbps = Math.round(t.bandwidth / 1000)
    if (seenAudio.has(kbps)) continue
    seenAudio.add(kbps)
    const aUrls = biliCandidates(addresses(t))
    audioOptions.push({
      label: kbps + 'k AAC',
      url: aUrls[0],
      urls: aUrls,
      size: Math.round(t.bandwidth / 8 * seconds),
      codecs: t.codecs
    })
  }
  const vUrls = biliCandidates(addresses(video))
  const aUrls = biliCandidates(addresses(audio))
  return { site: 'B 站', title: clipTitle(info, part), quality: quality + ' · ' + video.width + '×' + video.height,
    size: Math.round((video.bandwidth + audio.bandwidth) / 8 * seconds), cid: part.cid,
    url: vUrls[0], urls: vUrls, cover: info.pic.replace(/^http:/, 'https:'), qn: video.id,
    audio: aUrls[0], audioUrls: aUrls, codecs: video.codecs + ' + ' + audio.codecs, width: video.width, height: video.height,
    videos: videoOptions, audios: audioOptions, danmaku: true }
}

// Extracts name=value pairs from one or more Set-Cookie header lines joined by newlines or commas.
export function cookiePairs(raw: string): string[] {
  const pairs: string[] = []
  const pattern = /(?:^|[\n,])\s*([A-Za-z0-9_.-]+)=([^;,\n]*)/g
  let m = pattern.exec(raw)
  while (m) {
    if (m[1] && m[2]) pairs.push(m[1] + '=' + m[2])
    m = pattern.exec(raw)
  }
  return pairs
}

// Extracts name=value pairs from the query string of a URL.
export function queryPairs(url: string): string[] {
  const start = url.indexOf('?')
  if (start < 0) return []
  const pairs: string[] = []
  for (const item of url.slice(start + 1).split('&')) {
    const eq = item.indexOf('=')
    if (eq <= 0) continue
    try {
      const name = decodeURIComponent(item.slice(0, eq))
      const value = decodeURIComponent(item.slice(eq + 1))
      if (name && value) pairs.push(name + '=' + value)
    } catch (e) {
      continue
    }
  }
  return pairs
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

export function siteOf(value: string): string {
  const host = value.split('/')[2] || ''
  if (/kuaishou|gifshow/i.test(host)) return '快手'
  if (/xiaohongshu|xhslink|rednote/i.test(host)) return '小红书'
  if (/weibo/i.test(host)) return '微博'
  if (/douyin/i.test(host)) return '抖音'
  if (host === 'x.com') return 'X'
  return 'B 站'
}

export function allowedMedia(site: string, url: string): boolean {
  if (site === '抖音') return isDouyinMedia(url)
  if (site === 'X') return /^https:\/\/video\.twimg\.com\/[^?#]+\.mp4(\?|$)/i.test(url)
  if (site === '微博') return /^https:\/\/[\w.-]+\.weibocdn\.com\/[^?#]+\.mp4(\?|$)/i.test(url)
  if (site === '快手') return /^https:\/\/[\w.-]+\.(?:kwaicdn\.com|currylb\.cn|gifshow\.com|ksapisrv\.com|kwimgs\.com)\//i.test(url)
  if (site === '小红书') return /^https:\/\/[\w.-]+\.(?:xhscdn|rednotecdn)\.com\//i.test(url)
  return false
}

interface Representation {
  url: string
  backupUrl?: string[]
  width: number
  height: number
  videoCodec: string
}
interface Adaptation { representation: Representation[] }
interface Manifest { adaptationSet: Adaptation[] }
interface Photo { photoId: string; caption: string; manifest: Manifest }
interface ShareNode { photo?: Photo }

export function kuaishou(html: string): Photo {
  const data = html.match(/window\.INIT_STATE\s*=\s*(\{[\s\S]*?\})\s*;?\s*<\/script>/)
  if (data) {
    const state = JSON.parse(data[1]) as Record<string, ShareNode>
    for (const key of Object.keys(state)) {
      const photo = state[key]?.photo
      if (photo?.photoId && photo.manifest?.adaptationSet) return photo
    }
  }
  throw new Error('快手未返回视频，请重新分享公开作品')
}
