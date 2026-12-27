import request from '@ohos.request'
import { http } from '@kit.NetworkKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { common } from '@kit.AbilityKit'
import { hilog } from '@kit.PerformanceAnalysisKit'
import mux from 'libdownplaymux.so'
import { Clip, mp4, hostOf } from './Model'
import { comments, headers } from './Sources'

const tag = 'DPLogin'
const domain = 0x0001

interface TrackPool {
  v: string[]
  a: string[]
  vi: number
  ai: number
  agentRetries: number
  direct: boolean
}
const pools: Map<string, TrackPool> = new Map<string, TrackPool>()

export class Job {
  id: string = ''
  title: string = ''
  site: string = ''
  quality: string = ''
  size: number = 0
  cid: number = 0
  path: string = ''
  cover: string = ''
  share?: string
  photoId?: string
  state: string = '等待中'
  bytes: number = 0
  split: boolean = false  // separate video and audio tracks that must be merged
  aid: string = ''         // download task of the audio track
  vpath: string = ''
  apath: string = ''
}

function write(path: string, content: string): void {
  const f = fs.openSync(path + '.tmp', fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY)
  try {
    fs.writeSync(f.fd, content)
  } finally {
    fs.closeSync(f)
  }
  fs.renameSync(path + '.tmp', path)
}

export function save(dir: string, jobs: Job[]): void {
  write(dir + '/queue.json', JSON.stringify(jobs))
}

export function restore(dir: string): Job[] {
  const path = dir + '/queue.json'
  if (!fs.accessSync(path)) return []
  const jobs = JSON.parse(fs.readTextSync(path)) as Job[]
  jobs.forEach((job: Job) => {
    if (job.state === '已完成') verify(job)
  })
  return jobs
}

function verify(job: Job): void {
  job.state = '文件异常'
  if (!fs.accessSync(job.path)) return
  const f = fs.openSync(job.path, fs.OpenMode.READ_ONLY)
  try {
    job.bytes = fs.statSync(f.fd).size
    const buffer = new ArrayBuffer(16)
    fs.readSync(f.fd, buffer)
    if (job.bytes > 16 && (!job.size || job.bytes === job.size) && mp4(new Uint8Array(buffer))) {
      job.size = job.bytes
      job.state = '已完成'
    }
  } finally {
    fs.closeSync(f)
  }
}

async function track(ctx: common.UIAbilityContext, url: string, path: string, title: string, site: string): Promise<request.agent.Task> {
  return request.agent.create(ctx, {
    action: request.agent.Action.DOWNLOAD, mode: request.agent.Mode.BACKGROUND,
    url: url, saveas: path, overwrite: false, headers: headers(site),
    retry: site !== '快手', title: title
  })
}

export async function enqueue(ctx: common.UIAbilityContext, clip: Clip, jobs: Job[]): Promise<Job> {
  const job = new Job()
  job.title = clip.title
  job.quality = clip.quality
  job.site = clip.site
  job.cid = clip.danmaku === false ? 0 : clip.cid
  job.size = clip.size
  job.cover = clip.cover
  job.share = clip.share
  job.photoId = clip.photoId
  job.path = ctx.filesDir + '/downplay-' + Date.now() + (clip.audioOnly ? '.m4a' : '.mp4')
  hilog.info(domain, tag, 'enqueue site=%{public}s vhost=%{public}s ahost=%{public}s',
    clip.site, hostOf(clip.url), clip.audio ? hostOf(clip.audio) : '')
  if (clip.site === 'B 站' || clip.site === 'X' || clip.site === '小红书') {
    pools.set(job.path, {
      v: clip.urls && clip.urls.length ? clip.urls.slice() : [clip.url],
      a: clip.audio ? (clip.audioUrls && clip.audioUrls.length ? clip.audioUrls.slice() : [clip.audio]) : [],
      vi: 0, ai: 0, agentRetries: 0, direct: false
    })
  }
  if (clip.audio) {
    job.split = true
    job.vpath = job.path + '.v.m4s'
    job.apath = job.path + '.a.m4s'
    const video = await track(ctx, clip.url, job.vpath, clip.title.slice(0, 48), clip.site)
    const audio = await track(ctx, clip.audio, job.apath, clip.title.slice(0, 48), clip.site)
    job.id = video.tid
    job.aid = audio.tid
    try {
      save(ctx.filesDir, [job, ...jobs])
      await video.start()
      await audio.start()
    } catch (e) {
      await request.agent.remove(job.id).catch(() => {})
      await request.agent.remove(job.aid).catch(() => {})
      save(ctx.filesDir, jobs)
      throw new Error('启动失败，请检查存储空间后重试')
    }
  } else {
    const task = await track(ctx, clip.url, job.path, clip.title.slice(0, 48), clip.site)
    job.id = task.tid
    try {
      save(ctx.filesDir, [job, ...jobs])
      await task.start()
    } catch (e) {
      await request.agent.remove(job.id).catch(() => {})
      save(ctx.filesDir, jobs)
      throw new Error('启动失败，请检查存储空间后重试')
    }
  }
  if (job.cid) cacheComments(job).catch(() => {}) // Playback retries missing sidecars.
  return job
}

export async function cacheComments(job: Job): Promise<string> {
  const path = job.path + '.xml'
  if (fs.accessSync(path)) return fs.readTextSync(path)
  const xml = await comments(job.cid)
  if (fs.accessSync(job.path)) write(path, xml)
  return xml
}

export function terminal(job: Job): boolean {
  return ['已完成', '下载失败', '文件异常', '合并失败'].includes(job.state)
}

function failed(state: request.agent.State): boolean {
  return state === request.agent.State.STOPPED || state === request.agent.State.FAILED ||
    state === request.agent.State.REMOVED
}

// Stream-copies both track files into one MP4 at the job path. The track files stay on disk
// until the task is deleted, so a failed merge can be retried without downloading again.
async function merge(job: Job): Promise<void> {
  job.state = '合并中'
  try {
    const result = await mux.remux(job.vpath, job.apath, job.path)
    if (!result.ok) throw new Error(result.error || '合并失败')
    const f = fs.openSync(job.path, fs.OpenMode.READ_ONLY)
    let bytes = 0
    let head = new Uint8Array(0)
    try {
      bytes = fs.statSync(f.fd).size
      const buffer = new ArrayBuffer(16)
      fs.readSync(f.fd, buffer)
      head = new Uint8Array(buffer)
    } finally {
      fs.closeSync(f)
    }
    if (!(bytes > 16) || !mp4(head)) throw new Error('合并结果不是有效的 MP4')
    job.bytes = bytes
    job.size = bytes
    job.state = '已完成'
    hilog.info(domain, tag, 'merged video=%{public}s frames=%{public}d audio=%{public}s frames=%{public}d bytes=%{public}d',
      result.videoMime, result.videoFrames, result.audioMime, result.audioFrames, bytes)
  } catch (e) {
    job.state = '合并失败'
    hilog.error(domain, tag, 'merge failed: %{public}s', (e as Error).message)
  }
}

async function downloadStream(url: string, dest: string, site: string,
  onProgress: (got: number, total: number) => void): Promise<number> {
  const client = http.createHttp()
  let written = 0
  let total = 0
  if (fs.accessSync(dest)) fs.unlinkSync(dest)
  const f = fs.openSync(dest, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY)
  try {
    client.on('headersReceive', (hdr: Object) => {
      const fields = hdr as Record<string, Object>
      const raw = fields['content-length'] || fields['Content-Length']
      const n = raw !== undefined ? Number(raw) : 0
      if (n > 0) total = n
    })
    client.on('dataReceive', (chunk: ArrayBuffer) => {
      if (chunk.byteLength > 0) {
        fs.writeSync(f.fd, chunk)
        written += chunk.byteLength
        onProgress(written, total)
      }
    })
    const code = await client.requestInStream(url, {
      header: headers(site), usingCache: false, connectTimeout: 10000, readTimeout: 60000
    })
    hilog.info(domain, tag, 'direct host=%{public}s code=%{public}d bytes=%{public}d', hostOf(url), code, written)
    if ((code !== 200 && code !== 206) || written <= 16) throw new Error('HTTP ' + code)
    return written
  } finally {
    fs.closeSync(f)
    client.destroy()
  }
}

async function downloadAny(urls: string[], dest: string, site: string,
  onProgress: (got: number, total: number) => void): Promise<number> {
  let lastErr: Error = new Error('无可用地址')
  for (const u of urls.slice(0, 6)) {
    try {
      return await downloadStream(u, dest, site, onProgress)
    } catch (e) {
      lastErr = e as Error
      if (fs.accessSync(dest)) fs.unlinkSync(dest)
    }
  }
  throw lastErr
}

async function startDirect(job: Job, pool: TrackPool, onChange?: () => void): Promise<void> {
  pool.direct = true
  job.state = '下载中'
  job.bytes = 0
  if (onChange) onChange()
  try {
    if (job.id) await request.agent.remove(job.id).catch(() => {})
    if (job.aid) await request.agent.remove(job.aid).catch(() => {})
    if (job.split) {
      let vTotal = 0
      let aTotal = 0
      const vBytes = await downloadAny(pool.v, job.vpath, job.site, (got: number, total: number) => {
        if (total > 0) vTotal = total
        job.bytes = got
        if (vTotal > 0) job.size = Math.max(job.size, vTotal)
      })
      const aBytes = await downloadAny(pool.a, job.apath, job.site, (got: number, total: number) => {
        if (total > 0) aTotal = total
        job.bytes = vBytes + got
        if (vTotal + aTotal > 0) job.size = vTotal + aTotal
      })
      job.bytes = vBytes + aBytes
      job.size = vBytes + aBytes
      await merge(job)
    } else {
      const bytes = await downloadAny(pool.v, job.path, job.site, (got: number, total: number) => {
        job.bytes = got
        if (total > 0) job.size = total
      })
      job.size = bytes
      verify(job)
    }
  } catch (e) {
    job.state = '下载失败'
    hilog.error(domain, tag, 'direct failed: %{public}s', (e as Error).message)
  } finally {
    pool.direct = false
    if (terminal(job)) pools.delete(job.path)
    if (onChange) onChange()
  }
}

async function recover(ctx: common.UIAbilityContext | undefined, job: Job, onChange?: () => void): Promise<boolean> {
  const pool = pools.get(job.path)
  if (!pool || pool.direct) return false
  if (ctx && pool.agentRetries < 1 && (pool.v.length > 1 || pool.a.length > 1)) {
    pool.agentRetries++
    pool.vi = Math.min(pool.vi + 1, pool.v.length - 1)
    if (job.split && pool.a.length) pool.ai = Math.min(pool.ai + 1, pool.a.length - 1)
    const vUrl = pool.v[pool.vi]
    const aUrl = job.split ? pool.a[pool.ai] : ''
    try {
      if (job.id) await request.agent.remove(job.id).catch(() => {})
      if (job.aid) await request.agent.remove(job.aid).catch(() => {})
      for (const p of job.split ? [job.vpath, job.apath] : [job.path]) {
        if (p && fs.accessSync(p)) fs.unlinkSync(p)
      }
      if (job.split) {
        const video = await track(ctx, vUrl, job.vpath, job.title.slice(0, 48), job.site)
        const audio = await track(ctx, aUrl, job.apath, job.title.slice(0, 48), job.site)
        job.id = video.tid
        job.aid = audio.tid
        await video.start()
        await audio.start()
      } else {
        const task = await track(ctx, vUrl, job.path, job.title.slice(0, 48), job.site)
        job.id = task.tid
        await task.start()
      }
      job.bytes = 0
      job.state = '重试中'
      hilog.info(domain, tag, 'retry-agent vhost=%{public}s ahost=%{public}s', hostOf(vUrl), aUrl ? hostOf(aUrl) : '')
      if (onChange) onChange()
      return true
    } catch (e) {
      hilog.info(domain, tag, 'retry-agent failed: %{public}s', (e as Error).message)
    }
  }
  hilog.info(domain, tag, 'fallback-direct site=%{public}s', job.site)
  startDirect(job, pool, onChange)
  return true
}

async function refreshSplit(job: Job, ctx?: common.UIAbilityContext, onChange?: () => void): Promise<void> {
  try {
    const video = (await request.agent.show(job.id)).progress
    const audio = (await request.agent.show(job.aid)).progress
    job.bytes = video.processed + audio.processed
    const size = (video.sizes.length ? video.sizes[0] : 0) + (audio.sizes.length ? audio.sizes[0] : 0)
    if (size > 0) job.size = size
    if (video.state === request.agent.State.COMPLETED && audio.state === request.agent.State.COMPLETED) {
      const onDisk = fs.statSync(job.vpath).size + fs.statSync(job.apath).size
      if (size > 0 && onDisk !== size) job.state = '下载失败'
      else await merge(job)
    } else if (failed(video.state) || failed(audio.state)) {
      if (await recover(ctx, job, onChange)) return
      job.state = '下载失败'
    } else if (video.state === request.agent.State.PAUSED || audio.state === request.agent.State.PAUSED) {
      job.state = '已暂停'
    } else if (video.state === request.agent.State.RUNNING || audio.state === request.agent.State.RUNNING) {
      job.state = '下载中'
    } else {
      job.state = '等待中'
    }
  } catch (e) {
    // Expired task records can still leave both complete track files on disk.
    if (fs.accessSync(job.vpath) && fs.accessSync(job.apath) &&
      fs.statSync(job.vpath).size > 0 && fs.statSync(job.apath).size > 0) await merge(job)
    else job.state = '状态未知'
  }
}

export async function refresh(job: Job, ctx?: common.UIAbilityContext, onChange?: () => void): Promise<void> {
  if (terminal(job) || pools.get(job.path)?.direct) return
  if (job.split) {
    await refreshSplit(job, ctx, onChange)
    return
  }
  try {
    const p = (await request.agent.show(job.id)).progress
    job.bytes = p.processed
    if (p.sizes.length && p.sizes[0] > 0) job.size = p.sizes[0]
    switch (p.state) {
      case request.agent.State.COMPLETED:
        verify(job)
        if (job.state !== '已完成' && job.bytes <= 16 && await recover(ctx, job, onChange)) return
        break
      case request.agent.State.PAUSED: job.state = '已暂停'; break
      case request.agent.State.RUNNING: job.state = '下载中'; break
      case request.agent.State.RETRYING: job.state = '重试中'; break
      case request.agent.State.STOPPED:
      case request.agent.State.FAILED:
      case request.agent.State.REMOVED:
        if (await recover(ctx, job, onChange)) return
        job.state = '下载失败'
        break
      case request.agent.State.INITIALIZED: job.state = '待启动'; break
      default: job.state = '等待中'
    }
  } catch (e) {
    // Expired task records can leave a complete file on disk.
    if (job.size > 0 && fs.accessSync(job.path) && fs.statSync(job.path).size === job.size) verify(job)
    else job.state = '状态未知'
  }
}

export async function toggle(ctx: common.UIAbilityContext, job: Job): Promise<void> {
  if (job.split) {
    const video = await request.agent.getTask(ctx, job.id)
    const audio = await request.agent.getTask(ctx, job.aid)
    if (job.state === '已暂停') {
      await video.resume().catch(() => {})
      await audio.resume().catch(() => {})
    } else {
      await video.pause().catch(() => {})
      await audio.pause().catch(() => {})
    }
    return
  }
  const task = await request.agent.getTask(ctx, job.id)
  if (job.state === '已暂停') await task.resume()
  else if (job.state === '待启动') await task.start()
  else await task.pause()
}

export async function discard(job: Job): Promise<void> {
  pools.delete(job.path)
  try {
    await request.agent.remove(job.id)
    if (job.aid) await request.agent.remove(job.aid)
  } catch (e) {
    if (!terminal(job) && job.state !== '状态未知') throw new Error('请稍后重试')
  }
  for (const path of [job.path, job.path + '.xml', job.vpath, job.apath]) {
    if (path && fs.accessSync(path)) fs.unlinkSync(path)
  }
}
