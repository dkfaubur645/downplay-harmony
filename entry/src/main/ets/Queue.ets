import request from '@ohos.request'
import { fileIo as fs } from '@kit.CoreFileKit'
import { common } from '@kit.AbilityKit'
import { Clip, mp4 } from './Model'
import { comments, headers } from './Sources'

export class Job {
  id: string = ''
  title: string = ''
  site: string = ''
  quality: string = ''
  size: number = 0
  cid: number = 0
  path: string = ''
  cover: string = ''
  state: string = '等待中'
  bytes: number = 0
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

export async function enqueue(ctx: common.UIAbilityContext, clip: Clip, jobs: Job[]): Promise<Job> {
  const job = new Job()
  job.title = clip.title
  job.quality = clip.quality
  job.site = clip.site
  job.cid = clip.cid
  job.size = clip.size
  job.cover = clip.cover
  job.path = ctx.filesDir + '/downplay-' + Date.now() + '.mp4'
  const task = await request.agent.create(ctx, {
    action: request.agent.Action.DOWNLOAD, mode: request.agent.Mode.BACKGROUND,
    url: clip.url, saveas: job.path, overwrite: false, headers: headers(clip.cid > 0),
    retry: true, title: clip.title.slice(0, 48)
  })
  job.id = task.tid
  try {
    save(ctx.filesDir, [job, ...jobs])
    await task.start()
  } catch (e) {
    await request.agent.remove(job.id).catch(() => {})
    save(ctx.filesDir, jobs)
    throw new Error('启动失败，请检查存储空间后重试')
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
  return ['已完成', '下载失败', '文件异常'].includes(job.state)
}

export async function refresh(job: Job): Promise<void> {
  if (terminal(job)) return
  try {
    const p = (await request.agent.show(job.id)).progress
    job.bytes = p.processed
    if (!job.size && p.sizes[0] > 0) job.size = p.sizes[0]
    switch (p.state) {
      case request.agent.State.COMPLETED: verify(job); break
      case request.agent.State.PAUSED: job.state = '已暂停'; break
      case request.agent.State.RUNNING: job.state = '下载中'; break
      case request.agent.State.RETRYING: job.state = '重试中'; break
      case request.agent.State.STOPPED:
      case request.agent.State.FAILED:
      case request.agent.State.REMOVED: job.state = '下载失败'; break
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
  const task = await request.agent.getTask(ctx, job.id)
  if (job.state === '已暂停') await task.resume()
  else if (job.state === '待启动') await task.start()
  else await task.pause()
}

export async function discard(job: Job): Promise<void> {
  try {
    await request.agent.remove(job.id)
  } catch (e) {
    if (!terminal(job) && job.state !== '状态未知') throw new Error('请稍后重试')
  }
  for (const path of [job.path, job.path + '.xml']) {
    if (fs.accessSync(path)) fs.unlinkSync(path)
  }
}
