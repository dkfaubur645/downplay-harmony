import { media } from '@kit.MediaKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { Job, cacheComments } from './Queue'
import { Cue, cues, duration } from './Model'

@Component
export struct Player {
  job: Job = new Job()
  close: () => void = () => {}
  private surface: XComponentController = new XComponentController()
  private canvas: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true))
  private av?: media.AVPlayer
  private file?: fs.File
  private lines: Cue[] = []
  private frame: number = -1
  private last: number = 0
  private disposed: boolean = false
  private seeking: boolean = false
  @State elapsedMs: number = 0
  @State length: number = 0
  @State aspect: number = 16 / 9
  @State playing: boolean = false
  @State showCues: boolean = true
  @State status: string = '加载弹幕…'
  @State error: string = ''

  aboutToDisappear(): void {
    this.disposed = true
    clearInterval(this.frame)
    const f = this.file
    if (this.av) this.av.release().finally(() => { if (f) fs.closeSync(f) })
  }

  private async open(): Promise<void> {
    const av = await media.createAVPlayer()
    if (this.disposed) {
      await av.release()
      return
    }
    this.av = av
    av.on('error', () => { this.error = '无法播放，请检查文件或重新下载' })
    av.on('timeUpdate', (ms: number) => {
      if (!this.seeking) this.elapsedMs = ms
      this.last = Date.now()
    })
    av.on('stateChange', (state: string) => {
      if (this.disposed) return
      this.playing = state === 'playing'
      this.last = Date.now()
      clearInterval(this.frame)
      if (state === 'initialized') {
        av.surfaceId = this.surface.getXComponentSurfaceId()
        av.prepare().catch(() => { this.error = '视频解码失败' })
      } else if (state === 'prepared') {
        this.length = av.duration
        if (av.width && av.height) this.aspect = av.width / av.height
        this.toggle()
      } else if (this.playing && this.job.cid) {
        this.frame = setInterval(() => this.draw(), 33)
      } else if (state === 'completed') {
        this.elapsedMs = this.length
      }
    })
    this.file = fs.openSync(this.job.path, fs.OpenMode.READ_ONLY)
    av.fdSrc = { fd: this.file.fd }
    if (this.job.cid) {
      try {
        this.lines = cues(await cacheComments(this.job))
        this.status = this.lines.length ? '' : '暂无弹幕'
      } catch (e) {
        this.status = '弹幕加载失败'
      }
    }
  }

  private toggle(): void {
    if (!this.av) return
    const op = this.playing ? this.av.pause() : this.av.play()
    op.catch(() => { this.error = '播放中断，请返回重试' })
  }

  private draw(): void {
    const ctx = this.canvas
    const w = ctx.width
    const h = ctx.height
    ctx.clearRect(0, 0, w, h)
    if (!this.showCues || !w || !h) return
    const time = this.elapsedMs + (this.playing && !this.seeking ? Math.min(Date.now() - this.last, 400) : 0)
    ctx.font = 'bold 16vp sans-serif'
    ctx.fillStyle = 'white'
    ctx.strokeStyle = 'black'
    ctx.lineWidth = 3
    const rows = Math.max(1, Math.floor(h * 0.65 / 24))
    let first = 0
    let end = this.lines.length
    while (first < end) {
      const mid = (first + end) >> 1
      if (this.lines[mid].at < time - 6500) first = mid + 1
      else end = mid
    }
    const right: number[] = []
    for (let i = first; i < this.lines.length && this.lines[i].at <= time; i++) {
      const line = this.lines[i]
      const row = i % rows
      const x = w - (time - line.at) * (w + 240) / 6500
      if (right[row] > x) continue
      const y = 22 + row * 24
      ctx.strokeText(line.text, x, y, 240)
      ctx.fillText(line.text, x, y, 240)
      right[row] = x + Math.min(240, ctx.measureText(line.text).width) + 12
    }
  }

  build() {
    Column({ space: 16 }) {
      Row({ space: 12 }) {
        Button('返回').type(ButtonType.Normal).borderRadius(12).height(48)
          .backgroundColor($r('app.color.control')).fontColor($r('app.color.ink')).onClick(this.close)
        Text(this.job.title).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink'))
          .layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.width('100%')
      Stack() {
        XComponent({ id: 'film', type: XComponentType.SURFACE, controller: this.surface })
          .width('100%').aspectRatio(this.aspect).constraintSize({ maxHeight: '100%' })
          .onLoad(() => { this.open().catch(() => { this.error = '无法打开本地视频' }) })
        Canvas(this.canvas).width('100%').height('100%').hitTestBehavior(HitTestMode.None)
        if (this.error) {
          Text(this.error).fontColor($r('app.color.overlay'))
        } else if (!this.length) {
          LoadingProgress().color($r('app.color.accent')).width(32).height(32)
        }
      }.width('100%').layoutWeight(1).backgroundColor($r('app.color.video')).borderRadius(16).clip(true)
      Row({ space: 8 }) {
        Text(duration(this.elapsedMs)).fontColor($r('app.color.ink')).fontSize(14).fontFamily('monospace')
        Slider({ value: this.elapsedMs, min: 0, max: Math.max(1, this.length), step: 1 })
          .layoutWeight(1).height(48).selectedColor($r('app.color.active')).enabled(this.length > 0)
          .accessibilityText('播放进度').onChange((v: number, mode: SliderChangeMode) => {
            this.elapsedMs = Math.floor(v)
            this.seeking = mode === SliderChangeMode.Begin || mode === SliderChangeMode.Moving
            if (!this.seeking) this.av?.seek(this.elapsedMs, media.SeekMode.SEEK_CLOSEST)
            this.draw()
          })
        Text(duration(this.length)).fontColor($r('app.color.muted')).fontSize(14).fontFamily('monospace')
      }
      Row({ space: 12 }) {
        Button(this.playing ? '暂停' : (this.length && this.elapsedMs >= this.length ? '重播' : '播放'))
          .type(ButtonType.Normal).borderRadius(12).height(48).layoutWeight(1)
          .fontColor($r('app.color.onAccent')).backgroundColor($r('app.color.accent'))
          .enabled(this.length > 0 && !this.error).onClick(() => this.toggle())
        if (this.job.cid) {
          Button(this.status || (this.showCues ? '关闭弹幕' : '开启弹幕'))
            .type(ButtonType.Normal).borderRadius(12).height(48).layoutWeight(1)
            .backgroundColor($r('app.color.control')).fontColor($r('app.color.ink'))
            .enabled(!this.status).onClick(() => { this.showCues = !this.showCues; this.draw() })
        }
      }
    }.width('100%').height('100%').padding(16).backgroundColor($r('app.color.bg'))
  }
}
