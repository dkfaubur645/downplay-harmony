import { http } from '@kit.NetworkKit'
import { util } from '@kit.ArkTS'
import { hilog } from '@kit.PerformanceAnalysisKit'
import zlib from '@ohos.zlib'
import { Clip, VideoOption, AudioOption, ViewReply, PlayReply, biliClip, dashClip, mp4, allowedMedia, kuaishou, hostOf } from './Model'
import { cookie, signedIn } from './Login'

const api = 'https://api.bilibili.com/x/'
const tag = 'DPLogin'
const domain = 0x0001
export const desk = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
export const mobile = 'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36'

export function headers(site: string): Record<string, string> {
  const refs: Record<string, string> = {
    'B 站': 'https://www.bilibili.com/', '抖音': 'https://www.douyin.com/',
    '小红书': 'https://www.xiaohongshu.com/', '微博': 'https://h5.video.weibo.com/',
    'X': 'https://x.com/'
  }
  const h: Record<string, string> = {
    'User-Agent': site === 'B 站' || site === '小红书' ? desk : mobile
  }
  if (refs[site]) h['Referer'] = refs[site]
  return h
}

async function get(url: string, binary: boolean = false, probe: boolean = false, site: string = 'B 站'): Promise<http.HttpResponse> {
  const client = http.createHttp()
  const h = headers(site)
  if (probe) h['Range'] = 'bytes=0-511'
  // Account cookies go to the B 站 API only, never to a CDN or a share page.
  if (url.startsWith(api)) {
    const cookies = cookie()
    if (cookies) h['Cookie'] = cookies
  }
  try {
    const r = await client.request(url, { header: h, usingCache: false, connectTimeout: 8000, readTimeout: 12000,
      expectDataType: binary ? http.HttpDataType.ARRAY_BUFFER : http.HttpDataType.STRING,
      maxLimit: probe ? 65536 : 5 * 1024 * 1024 })
    if (r.responseCode !== (probe ? 206 : 200)) throw new Error('请求失败（' + r.responseCode + '），请稍后重试')
    return r
  } finally {
    client.destroy()
  }
}

async function pickBiliUrls(urls: string[], kind: string): Promise<string[]> {
  if (!urls.length) return urls
  hilog.info(domain, tag, 'bili %{public}s hosts=%{public}s', kind, urls.map(hostOf).join(','))
  const h = headers('B 站')
  h['Range'] = 'bytes=0-511'
  for (const u of urls.slice(0, 6)) {
    const client = http.createHttp()
    try {
      const r = await client.request(u, {
        header: h, usingCache: false, connectTimeout: 6000, readTimeout: 8000,
        expectDataType: http.HttpDataType.ARRAY_BUFFER, maxLimit: 65536
      })
      const buf = new Uint8Array(r.result as ArrayBuffer)
      hilog.info(domain, tag, 'bili probe %{public}s host=%{public}s code=%{public}d len=%{public}d',
        kind, hostOf(u), r.responseCode, buf.byteLength)
      if ((r.responseCode === 206 || r.responseCode === 200) && buf.byteLength > 0 &&
        (buf.byteLength < 12 || mp4(buf))) {
        return [u, ...urls.filter((x: string) => x !== u)]
      }
    } catch (e) {
      hilog.info(domain, tag, 'bili probe %{public}s host=%{public}s code=-1', kind, hostOf(u))
    } finally {
      client.destroy()
    }
  }
  return urls
}

export async function resolveBili(value: string, split: boolean = false): Promise<Clip> {
  if (value.startsWith('https://b23.tv/')) {
    const html = (await get(value)).result as string
    const canonical = html.match(/<link[^>]+rel=["']canonical["'][^>]*href=["']([^"']+)/i)
    if (!canonical) throw new Error('短链无法展开，请复制 B 站完整视频链接')
    value = canonical[1]
  }
  const id = value.match(/BV[a-zA-Z0-9]{10}/)
  if (!id) throw new Error('没有找到 BV 号')
  const p = value.match(/[?&]p=(\d+)/)
  const view = JSON.parse((await get(api + 'web-interface/view?bvid=' + id[0])).result as string) as ViewReply
  if (view.code !== 0 || !view.data) throw new Error('无法匿名读取，请确认视频公开可用')
  const part = view.data.pages[p ? Number(p[1]) - 1 : 0]
  if (!part) throw new Error('该分 P 不存在')
  const base = api + 'player/playurl?bvid=' + id[0] + '&cid=' + part.cid + '&platform=pc'
  const want = split ? 120 : 80
  const dashFirst = signedIn() || split
  for (const dash of [dashFirst, !dashFirst]) {
    try {
      const query = dash ? '&qn=120&fnval=4048&fnver=0&fourk=1' : '&qn=80&fnval=0'
      const reply = JSON.parse((await get(base + query)).result as string) as PlayReply
      if (reply.code !== 0 || !reply.data) continue
      const clip = dash ? dashClip(view.data, part, reply.data, want) : biliClip(view.data, part, reply.data)
      if (clip.urls && clip.urls.length) {
        const vUrls = await pickBiliUrls(clip.urls, 'v')
        clip.urls = vUrls
        clip.url = vUrls[0]
        if (clip.videos) {
          for (const opt of clip.videos) {
            if (opt.qn === clip.qn && (!clip.codecs || !opt.codecs || clip.codecs.startsWith(opt.codecs))) {
              opt.url = vUrls[0]
              opt.urls = vUrls
            }
          }
        }
      }
      if (clip.audioUrls && clip.audioUrls.length) {
        const aUrls = await pickBiliUrls(clip.audioUrls, 'a')
        clip.audioUrls = aUrls
        clip.audio = aUrls[0]
        if (clip.audios && clip.audios.length) {
          clip.audios[0].url = aUrls[0]
          clip.audios[0].urls = aUrls
        }
      }
      return clip
    } catch (e) {
      hilog.info(domain, tag, 'Bilibili unavailable dash=%{public}s', String(dash))
    }
  }
  throw new Error('未获得可用播放地址，请检查网络与 B 站登录状态')
}

export async function comments(cid: number): Promise<string> {
  let data = (await get(api + 'v1/dm/list.so?oid=' + cid, true)).result as ArrayBuffer
  if (new Uint8Array(data)[0] !== 60) {
    const zip = await zlib.createZip()
    const out = new ArrayBuffer(8 * 1024 * 1024)
    const stream: zlib.ZStream = { nextIn: data, availableIn: data.byteLength, nextOut: out, availableOut: out.byteLength }
    await zip.inflateInit2(stream, -15)
    try {
      const status = await zip.inflate(stream, zlib.CompressFlushMode.FINISH)
      if (status !== zlib.ReturnStatus.STREAM_END) throw new Error('弹幕解压失败')
      const result = await zip.getZStream()
      data = (result.nextOut || out).slice(0, result.totalOut)
    } finally {
      await zip.inflateEnd(stream)
    }
  }
  const xml = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(data))
  if (!xml.includes('<i>')) throw new Error('未取得弹幕')
  return xml
}

export interface Metadata {
  url: string
  title: string
  w: number
  h: number
  codec?: string
  audio?: string
  audios?: AudioOption[]
}

export interface PageInfo {
  title: string
  w: number
  h: number
}

export const weiboInfoScript = `(() => {
  const v = document.querySelector('video')
  const raw = (document.title || '').replace(/\\s*[-_|]\\s*微博\\s*$/, '').trim()
  const hd = (document.querySelector('h1,h2,.title,.video-title')?.textContent || '').trim()
  const t = (raw && raw !== '视频' ? raw : hd) || raw || '微博视频'
  return { title: t.slice(0, 120), w: v?.videoWidth || 0, h: v?.videoHeight || 0 }
})()`

async function probe(site: string, url: string): Promise<number> {
  if (!allowedMedia(site, url)) throw new Error('视频地址不属于原站（' + hostOf(url) + '）')
  const r = await get(url, true, true, site)
  if (!mp4(new Uint8Array(r.result as ArrayBuffer))) throw new Error('返回的内容不是 MP4')
  const h = r.header as Record<string, string>
  const range = h['content-range'] || h['Content-Range'] || ''
  const size = range.match(/^bytes 0-\d+\/(\d+)$/i)
  if (!size || Number(size[1]) < 16) throw new Error('未取得视频大小')
  return Number(size[1])
}

export async function resolveMedia(site: string, meta: Metadata): Promise<Clip> {
  const hasDims = meta.w > 0 && meta.h > 0
  if (!meta.title.trim() || (site !== '微博' && !hasDims)) throw new Error('缺少视频标题或分辨率')
  if (meta.audio) throw new Error('无效的音频轨')
  let size = await probe(site, meta.url)
  let audioOpts: AudioOption[] | undefined = undefined
  if (meta.audio) {
    const aSize = await probe(site, meta.audio)
    size += aSize
    audioOpts = []
    if (meta.audios && meta.audios.length) {
      for (const a of meta.audios.slice(0, 3)) {
        try {
          const s = a.url === meta.audio ? aSize : await probe(site, a.url)
          audioOpts.push({ label: a.label, url: a.url, size: s, codecs: a.codecs })
        } catch (e) {
          continue
        }
      }
    }
    if (!audioOpts.length) audioOpts.push({ label: 'AAC', url: meta.audio, size: aSize, codecs: 'mp4a' })
  }
  return { url: meta.url, site: site, title: meta.title.trim().slice(0, 200),
    quality: hasDims ? meta.w + ' × ' + meta.h + (meta.codec ? ' · ' + meta.codec : '') : (meta.codec || '原画 MP4'),
    size: size, cid: 0, cover: '', audio: meta.audio,
    width: hasDims ? meta.w : undefined, height: hasDims ? meta.h : undefined,
    audios: audioOpts }
}

export async function resolveCandidates(site: string, candidates: Metadata[]): Promise<Clip> {
  const seen: Set<string> = new Set<string>()
  const picked: Clip[] = []
  for (const meta of candidates.slice(0, 12)) {
    const key = meta.w > 0 && meta.h > 0
      ? meta.w + 'x' + meta.h + ':' + (meta.codec || '') + ':' + (meta.audio ? '1' : '0')
      : meta.url.split('?')[0]
    if (seen.has(key)) continue
    try {
      const clip = await resolveMedia(site, meta)
      seen.add(key)
      picked.push(clip)
      if (picked.length >= 4) break
    } catch (e) {
      hilog.info(domain, tag, 'candidate fail site=%{public}s msg=%{public}s', site, (e as Error).message)
      continue
    }
  }
  if (!picked.length) throw new Error(site + ' 未提供可下载的视频')
  const primary = picked[0]
  const primaryAudios = primary.audios || []
  const videoOpts: VideoOption[] = picked.map((c: Clip): VideoOption => {
    const needsAudio = !!c.audio && primaryAudios.length > 0
    return {
      label: c.quality, url: c.url,
      size: needsAudio ? Math.max(0, c.size - primaryAudios[0].size) : c.size,
      width: c.width, height: c.height, codecs: c.codecs, needsAudio: needsAudio
    }
  })
  primary.videos = videoOpts
  return primary
}

export async function resolveKuaishou(share: string, expected: string): Promise<Clip> {
  const photo = kuaishou((await get(share, false, false, '快手')).result as string)
  if (expected && expected !== photo.photoId) throw new Error('分享链接已指向其他作品，已停止重试')
  const reps = photo.manifest.adaptationSet.flatMap(set => set.representation)
  reps.sort((a, b) => b.width * b.height - a.width * a.height)
  const seen: Set<string> = new Set<string>()
  const picked: Clip[] = []
  for (const rep of reps) {
    const key = rep.width + 'x' + rep.height + ':' + (rep.videoCodec || '')
    if (seen.has(key)) continue
    for (const url of [rep.url, ...(rep.backupUrl || [])]) {
      try {
        const clip = await resolveMedia('快手', { url: url, title: photo.caption || '快手视频',
          w: rep.width, h: rep.height, codec: rep.videoCodec })
        clip.share = share
        clip.photoId = photo.photoId
        seen.add(key)
        picked.push(clip)
        break
      } catch (e) {
        continue
      }
    }
    if (picked.length >= 4) break
  }
  if (!picked.length) throw new Error('快手视频地址不可用，请重新解析')
  const primary = picked[0]
  primary.videos = picked.map((c: Clip): VideoOption => ({
    label: c.quality, url: c.url, size: c.size, width: c.width, height: c.height,
    share: share, photoId: photo.photoId
  }))
  return primary
}

interface Variant { url: string; content_type: string; bitrate: number }
interface TweetVideo { width: number; height: number; variants: Variant[] }
interface TweetMedia { videos?: TweetVideo[] }
interface Author { protected?: boolean }
interface Tweet { id: string; text: string; media?: TweetMedia; author?: Author; possibly_sensitive?: boolean }
interface FxReply { code: number; tweet?: Tweet }

export async function resolveFx(id: string): Promise<Clip> {
  if (!/^\d{1,22}$/.test(id)) throw new Error('缺少帖号')
  const res = await get('https://api.fxtwitter.com/i/status/' + id, false, false, 'FxTwitter')
  const headers = res.header as Record<string, string>
  if (!/^application\/json\b/i.test(headers['content-type'] || headers['Content-Type'] || '')) {
    throw new Error('未取得公开帖子，请在 X 原站查看')
  }
  const reply = JSON.parse(res.result as string) as FxReply
  const t = reply.tweet
  if (reply.code === 200 && t?.id === id && !t.possibly_sensitive && !t.author?.protected) {
    const v = t.media?.videos?.[0]
    if (v) {
      const variants = v.variants.filter((f: Variant) => f.content_type === 'video/mp4')
      variants.sort((a: Variant, b: Variant) => b.bitrate - a.bitrate)
      const seen: Set<string> = new Set<string>()
      const picked: Clip[] = []
      for (const f of variants) {
        const dims = f.url.match(/\/(\d+)x(\d+)\//)
        const w = dims ? Number(dims[1]) : v.width
        const h = dims ? Number(dims[2]) : v.height
        const key = w + 'x' + h
        if (seen.has(key)) continue
        try {
          const clip = await resolveMedia('X', { url: f.url, title: t.text || 'X ' + id, w: w, h: h })
          seen.add(key)
          picked.push(clip)
          if (picked.length >= 4) break
        } catch (e) {
          continue
        }
      }
      if (picked.length) {
        const primary = picked[0]
        primary.videos = picked.map((c: Clip): VideoOption => ({
          label: c.quality, url: c.url, size: c.size, width: c.width, height: c.height
        }))
        return primary
      }
    }
  }
  throw new Error('未找到公开 MP4，请在 X 原站查看')
}

// Runs only inside ArkWeb. Return metadata for the requested post, never browser credentials.
// ArkWeb JSON-serializes the return value itself, so return a plain array (or null), not JSON.stringify(...).
export const inspectPage = `(() => {
  const host = location.hostname
  const path = location.pathname
  const title = document.title.trim()
  const result = items => items.length ? items : null
  if (host.endsWith('.douyin.com') || host === 'www.iesdouyin.com') {
    const item = Object.values(window._ROUTER_DATA?.loaderData || {}).find(x => x?.videoInfoRes)?.videoInfoRes?.item_list?.[0]
    const original = item?.video?.play_addr?.url_list?.[0]?.replace(/^http:/, 'https:')
    if (!original?.startsWith('https://aweme.snssdk.com/aweme/v1/play')) return null
    if (!window.dpVideos) {
      window.dpVideos = [...new Set(['1080p', 'default', '720p'].map(q => new URL(original).searchParams.has('ratio') ? original.replace(/([?&]ratio=)[^&]*/, '$1' + q) : original + '&ratio=' + q))].map(url => {
        const v = document.createElement('video')
        v.preload = 'metadata'
        v.muted = true
        v.src = url
        v.load()
        return v
      })
      window.dpStart = Date.now()
    }
    const videos = window.dpVideos
    if (videos.some(v => !v.videoWidth && !v.error) && Date.now() - window.dpStart < 6500) return null
    return result(videos.filter(v => v.videoWidth).map(v => ({url:v.src,title:item.desc || title || '抖音视频',
      w:v.videoWidth,h:v.videoHeight})).sort((a,b) => b.w*b.h - a.w*a.h))
  }
  if (host.endsWith('.xiaohongshu.com') || host.endsWith('.rednote.com')) {
    const id = path.split('/').filter(Boolean).pop()
    const map = window.__INITIAL_STATE__?.note?.noteDetailMap || {}
    const note = map[id]?.note || Object.values(map).find(x => x?.note?.video)?.note
    const stream = note?.video?.media?.stream
    if (!stream) return null
    return result(['h265','hevc','h264'].flatMap(key => (stream[key] || []).flatMap(f =>
      [f.masterUrl,...(f.backupUrls || [])].filter(Boolean).map(url => ({
        url:url.replace(/^http:/,'https:'),w:f.width,h:f.height,codec:key === 'h264' ? 'H.264' : 'H.265',
        title:note.title || note.desc || title || '小红书视频'
      })))).sort((a,b) => b.w*b.h - a.w*a.h))
  }
  const x = host === 'x.com'
  if (!x && !['weibo.com','weibo.cn','m.weibo.cn','www.weibo.com','h5.video.weibo.com'].includes(host)) return null
  const article = x ? [...document.querySelectorAll('article')].find(a => [...a.querySelectorAll('a')].some(link => link.pathname === path)) : document
  const v = article?.querySelector('video')
  if (!x && v && !v.videoWidth && !v.dataset.dpLoad) {
    v.dataset.dpLoad = '1'
    v.muted = true
    v.preload = 'metadata'
    v.load()
    v.play?.().catch(() => {})
    return null
  }
  const src = v?.currentSrc || v?.src || ''
  return v?.videoWidth && src.startsWith('https:') ?
    result([{url:src,w:v.videoWidth,h:v.videoHeight,title:title || '视频'}]) : null
})()`
