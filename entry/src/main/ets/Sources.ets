import { http } from '@kit.NetworkKit'
import { util } from '@kit.ArkTS'
import zlib from '@ohos.zlib'
import { Clip, ViewReply, PlayReply, biliClip, mp4, isDouyinMedia } from './Model'

const api = 'https://api.bilibili.com/x/'
const desk = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
export const mobile = 'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36'

export function headers(bili: boolean): Record<string, string> {
  return { 'User-Agent': bili ? desk : mobile, 'Referer': bili ? 'https://www.bilibili.com/' : 'https://www.douyin.com/' }
}

async function get(url: string, binary: boolean = false, probe: boolean = false): Promise<http.HttpResponse> {
  const client = http.createHttp()
  const h = headers(!probe)
  if (probe) h['Range'] = 'bytes=0-511'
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

export async function resolveBili(value: string): Promise<Clip> {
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
  const play = JSON.parse((await get(api + 'player/playurl?bvid=' + id[0] +
    '&cid=' + part.cid + '&qn=80&fnval=0&platform=pc')).result as string) as PlayReply
  if (play.code !== 0 || !play.data) throw new Error('未获得匿名播放权限，请换一个视频')
  return biliClip(view.data, part, play.data)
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

// Only inspect the share page. Force metadata for the same stream we will probe.
export const inspectPage = `(() => {
  if (!['www.douyin.com','www.iesdouyin.com'].includes(location.hostname)) return null
  const item = Object.values(window._ROUTER_DATA?.loaderData || {})
    .find(x => x?.videoInfoRes)?.videoInfoRes?.item_list?.[0]
  const v = document.querySelector('video')
  const u = item?.video?.play_addr?.url_list?.[0]?.replace(/^http:/,'https:')
  if (!v || !u || !/^https:\\/\\/[\\w.-]+\\.(douyin|amemv|snssdk|douyinvod)\\.com\\//i.test(u)) return null
  if (v.dataset.dp !== u) {
    v.dataset.dp = u
    v.autoplay = false
    v.muted = true
    v.pause()
    v.preload = 'metadata'
    v.src = u
    v.load()
    return null
  }
  if (v.readyState < 1 || !v.videoWidth || !v.videoHeight || v.currentSrc !== v.src || v.src !== new URL(u).href) return null
  v.pause()
  return {url:u, title:item.desc || document.title, w:v.videoWidth, h:v.videoHeight}
})()`

export interface Metadata { url: string; title: string; w: number; h: number }

export async function resolveDouyin(meta: Metadata): Promise<Clip> {
  if (!isDouyinMedia(meta.url) || !meta.title.trim() || !(meta.w > 0 && meta.h > 0))
    throw new Error('缺少视频标题或分辨率')
  const r = await get(meta.url, true, true)
  if (!mp4(new Uint8Array(r.result as ArrayBuffer))) throw new Error('返回的内容不是 MP4')
  const h = r.header as Record<string, string>
  const range = h['content-range'] || h['Content-Range'] || ''
  const size = range.match(/\/(\d+)$/)
  return { url: meta.url, site: '抖音', title: meta.title.trim().slice(0, 200),
    quality: meta.w + ' × ' + meta.h, size: size ? Number(size[1]) : 0, cid: 0, cover: '' }
}
