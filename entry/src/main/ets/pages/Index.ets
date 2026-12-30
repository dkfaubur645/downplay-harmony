import { pasteboard } from '@kit.BasicServicesKit'
import { webview } from '@kit.ArkWeb'
import { common } from '@kit.AbilityKit'
import { LengthMetrics } from '@kit.ArkUI'
import { hilog } from '@kit.PerformanceAnalysisKit'
import { Clip, VideoOption, AudioOption, applySelection, filterJobs, source, siteOf, sizeText, allowedMedia } from '../Model'
import { inspectPage, Metadata, PageInfo, weiboInfoScript, mobile, desk, resolveBili, resolveKuaishou, resolveCandidates, resolveFx } from '../Sources'
import { Job, discard, enqueue, refresh, restore, retryMerge, save, terminal, toggle } from '../Queue'
import { Player } from '../Player'
import { Account, EXPIRED, SCANNED, current, logout, nav, poll, start } from '../Login'
import { qr } from '../Qr'

@Entry
@Component
struct Index {
  private ctx = this.getUIContext().getHostContext() as common.UIAbilityContext
  private controller = new webview.WebviewController()
  private tick: number = -1
  private sequence: number = 0
  private checking: boolean = false
  private qrCanvas: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true))
  private matrix: boolean[][] = []
  private qrKey: string = ''
  private qrTimer: number = -1
  private qrSequence: number = 0
  private intercepted: string[] = []
  private retryNonce: number = 0
  @State jobs: Job[] = []
  @State playing?: Job = undefined
  @State page: string = '首页'
  @State drawer: boolean = false
  @State folded: boolean = false
  @State query: string = ''
  @State link: string = ''
  @State web: string = ''
  @State webSite: string = ''
  @State useCurrent: boolean = false
  @State preview?: Clip = undefined
  @State busy: boolean = false
  @State saving: boolean = false
  @State error: string = ''
  @State wide: boolean = false
  @State desktop: boolean = false
  @State ready: boolean = false
  @State panel: boolean = false
  @State account?: Account = undefined
  @State qrText: string = ''
  @State qrOn: boolean = false
  @State split: boolean = false
  @State videoIdx: number = 0
  @State audioIdx: number = 0
  @State audioOnly: boolean = false
  @State withDanmaku: boolean = true

  aboutToAppear(): void {
    try {
      this.jobs = restore(this.ctx.filesDir)
      this.ready = true
      this.account = current()
    } catch (e) {
      this.error = '队列读取失败，请重新打开应用'
    }
  }

  onPageShow(): void {
    this.update()
    this.tick = setInterval(() => this.update(), 800)
  }

  onPageHide(): void {
    clearInterval(this.tick)
    this.playing = undefined
  }

  onBackPress(): boolean {
    if (this.playing) this.playing = undefined
    else if (this.panel) this.closePanel()
    else if (this.drawer) this.showDrawer(false)
    else if (this.page !== '首页') this.go('首页')
    else if (this.preview && !this.saving) this.preview = undefined
    else if (this.busy) this.reset()
    else return this.saving
    return true
  }

  private showDrawer(open: boolean): void {
    this.getUIContext().getFocusController().clearFocus()
    this.getUIContext().animateTo({ duration: 230, curve: Curve.EaseOut }, () => {
      this.drawer = open
    })
  }

  private go(page: string): void {
    if (this.panel) this.closePanel()
    if (this.drawer) this.showDrawer(false)
    this.page = page
    this.query = ''
    if (this.ready) this.error = ''
  }

  private async paste(): Promise<void> {
    try {
      const data = await pasteboard.getSystemPasteboard().getData()
      this.link = data.getPrimaryText().slice(0, 4096)
      if (!this.link.trim()) this.error = '剪贴板中没有文字'
      else if (this.ready) await this.parse()
    } catch (e) {
      this.error = '请长按输入框粘贴链接'
    }
  }

  private greeting(): string {
    const hour = new Date().getHours()
    return hour < 5 || hour >= 23 ? '夜深了' : hour < 11 ? '早上好' :
      hour < 13 ? '中午好' : hour < 17 ? '下午好' : hour < 19 ? '傍晚好' : '晚上好'
  }

  private activeCount(): number {
    return this.jobs.filter((job: Job) => !terminal(job) && job.state !== '已暂停').length
  }

  private visibleJobs(): Job[] {
    return filterJobs(this.jobs, this.page, this.query)
  }

  private async update(): Promise<void> {
    if (this.checking || this.saving) return
    this.checking = true
    let changed = false
    let persist = false
    try {
      for (const job of this.jobs) {
        if (terminal(job)) continue
        const old = job.state
        const bytes = job.bytes
        await refresh(job, this.ctx, () => {
          this.jobs = this.jobs.slice()
          if (!this.saving) save(this.ctx.filesDir, this.jobs)
        })
        if (old !== job.state) persist = true
        if (bytes !== job.bytes) changed = true
      }
      if (changed || persist) this.jobs = this.jobs.slice()
      if (persist && !this.saving) save(this.ctx.filesDir, this.jobs)
    } catch (e) {
      this.error = '更新队列失败，请检查存储空间'
    } finally {
      this.checking = false
    }
  }

  private reset(): void {
    this.sequence++
    this.link = ''
    this.web = ''
    this.intercepted = []
    this.preview = undefined
    this.busy = false
    this.error = ''
  }

  private stopPolling(): void {
    if (this.qrTimer >= 0) {
      clearInterval(this.qrTimer)
      this.qrTimer = -1
    }
  }

  private drawQr(): void {
    const size = 264
    const n = this.matrix.length
    this.qrCanvas.clearRect(0, 0, size, size)
    this.qrCanvas.fillStyle = '#FFFFFF'
    this.qrCanvas.fillRect(0, 0, size, size)
    if (!n) return
    const cell = Math.floor(size / (n + 8))
    const offset = Math.floor((size - cell * (n + 8)) / 2) + cell * 4
    this.qrCanvas.fillStyle = '#000000'
    for (let y = 0; y < n; y++) {
      for (let x = 0; x < n; x++) {
        if (this.matrix[y][x]) this.qrCanvas.fillRect(offset + x * cell, offset + y * cell, cell, cell)
      }
    }
  }

  private async requestQr(): Promise<void> {
    const seq = ++this.qrSequence
    this.stopPolling()
    this.matrix = []
    this.qrKey = ''
    this.qrOn = false
    this.qrText = '正在生成二维码…'
    try {
      const ticket = await start()
      if (seq !== this.qrSequence) return
      this.matrix = qr(ticket.url)
      this.qrKey = ticket.key
      this.qrText = '请用已登录 B 站 App 的设备扫码'
      this.qrOn = true
      this.drawQr()
      this.qrTimer = setInterval(() => {
        this.checkQr(seq)
      }, 2500)
    } catch (e) {
      // The generate endpoint carries no credential, so its failure text is safe to log.
      hilog.error(0x0001, 'DPLogin', 'qr start failed: %{public}s', (e as Error).message)
      if (seq === this.qrSequence) this.qrText = '二维码生成失败，请点重新生成'
    }
  }

  private async checkQr(seq: number): Promise<void> {
    if (seq !== this.qrSequence || !this.qrKey) return
    try {
      const code = await poll(this.qrKey)
      if (seq !== this.qrSequence) return
      if (code === 0) {
        this.stopPolling()
        this.matrix = []
        this.qrKey = ''
        this.qrOn = false
        this.qrText = '已确认，正在核对登录状态…'
        const account = await nav()
        if (seq !== this.qrSequence) return
        this.account = account.isLogin ? account : undefined
        this.qrText = account.isLogin ? '登录成功' : '登录未生效，请重新生成二维码'
        this.awake(false)
      } else if (code === SCANNED) {
        this.qrText = '已扫码，请在手机上确认登录'
      } else if (code === EXPIRED) {
        this.stopPolling()
        this.matrix = []
        this.qrKey = ''
        this.qrOn = false
        this.qrText = '二维码已过期，请点重新生成'
      }
    } catch (e) {
      // A failed poll is retried on the next tick.
    }
  }

  // Keeps the screen on while a QR code is waiting to be scanned.
  private awake(on: boolean): void {
    try {
      this.ctx.windowStage.getMainWindowSync().setWindowKeepScreenOn(on)
    } catch (e) {
      // Best effort only.
    }
  }

  private openPanel(): void {
    this.panel = true
    this.account = current()
    if (!this.account) {
      this.awake(true)
      this.requestQr()
    }
  }

  private closePanel(): void {
    this.panel = false
    this.qrSequence++
    this.stopPolling()
    this.matrix = []
    this.qrKey = ''
    this.qrOn = false
    this.awake(false)
  }

  private selectedClip(): Clip {
    return applySelection(this.preview as Clip, this.videoIdx, this.audioIdx, this.audioOnly, this.withDanmaku)
  }

  private resetSelection(clip: Clip): void {
    const videos = clip.videos || []
    const idx = videos.findIndex((v: VideoOption) => v.url === clip.url)
    this.videoIdx = idx >= 0 ? idx : 0
    this.audioIdx = 0
    this.audioOnly = false
  }

  private async capture(value: string, site: string, seq: number): Promise<Clip> {
    this.webSite = site
    this.useCurrent = false
    this.intercepted = []
    this.web = value
    let rejected = ''
    const tried: Set<string> = new Set<string>()
    const interactive = site === '小红书'
    if (interactive) this.awake(true)
    let seenRetry = this.retryNonce
    let loggedWait = false
    for (let i = 0; interactive || i < (site === 'X' ? 12 : 30); i++) {
      await new Promise<void>((resolve) => setTimeout(resolve, 700))
      if (seq !== this.sequence) throw new Error('已取消')
      if (this.retryNonce !== seenRetry) {
        seenRetry = this.retryNonce
        rejected = ''
        loggedWait = false
      }
      let data: string = ''
      try {
        const page = this.controller.getUrl()
        if (site === '小红书' && (value.includes('xiaohongshu.com/') || value.includes('rednote.com/')) &&
          !page.includes(value.split('?')[0].split('/').pop() || '')) continue
        data = await this.controller.runJavaScript(inspectPage)
      } catch (e) {
        data = ''
      }
      const hasData = data.startsWith('[')
      if (interactive && this.useCurrent && !hasData && !loggedWait) {
        loggedWait = true
        hilog.info(0x0001, 'DPLogin', 'interactive wait site=%{public}s dataLen=%{public}d', site, data.length)
      }
      if (hasData && (data !== rejected || this.useCurrent)) {
        const candidates: Metadata[] = JSON.parse(data) as Metadata[]
        if (candidates.length && (!interactive || this.useCurrent || candidates[0]?.codec === 'H.265')) {
          if (seq !== this.sequence) throw new Error('已取消')
          try {
            return await resolveCandidates(site, candidates)
          } catch (e) {
            if (!interactive && site !== '微博') break
            if (this.useCurrent) throw new Error('当前画质无法下载，请在原站确认视频可播放')
            rejected = data
          }
        }
      }
      if (site === '微博' && i >= 2 && this.intercepted.length > 0) {
        const fresh = this.intercepted.filter((u: string) => !tried.has(u))
        if (fresh.length > 0) {
          let title = '微博视频'
          let w = 0
          let h = 0
          try {
            const raw = await this.controller.runJavaScript(weiboInfoScript)
            if (raw.startsWith('{')) {
              const info = JSON.parse(raw) as PageInfo
              if (info.title && info.title.trim()) title = info.title.trim()
              if (info.w > 0 && info.h > 0) { w = info.w; h = info.h }
            }
          } catch (e) {
            // Keep default title and zero dimensions.
          }
          if (title === '视频' && i < 5) continue
          if (seq !== this.sequence) throw new Error('已取消')
          const metas: Metadata[] = fresh.map((u: string): Metadata => ({ url: u, title: title, w: w, h: h }))
          try {
            return await resolveCandidates('微博', metas)
          } catch (e) {
            fresh.forEach((u: string) => tried.add(u))
          }
        }
      }
    }
    if (site === 'X' && seq === this.sequence) return resolveFx(value.split('/').pop() || '')
    throw new Error(site + ' 未提供可下载的视频，请确认能在原站播放并重新分享')
  }

  private async parse(expected: string = ''): Promise<void> {
    if (!this.ready || this.busy || this.saving) return
    const seq = ++this.sequence
    this.error = ''
    this.busy = true
    this.preview = undefined
    this.getUIContext().getFocusController().clearFocus()
    try {
      const value = source(this.link)
      const site = siteOf(value)
      const clip = site === 'B 站' ? await resolveBili(value, this.split) :
        site === '快手' ? await resolveKuaishou(value, expected) : await this.capture(value, site, seq)
      if (seq === this.sequence) {
        if (!clip.share) clip.share = value
        this.link = ''
        this.resetSelection(clip)
        this.preview = clip
      }
    } catch (e) {
      const msg = (e as Error).message
      if (seq === this.sequence) this.error = msg && /[\u4e00-\u9fff]/.test(msg) ? msg : '解析失败，请检查网络和链接后重试'
    } finally {
      if (seq === this.sequence) {
        this.web = ''
        this.busy = false
        if (!this.panel) this.awake(false)
      }
    }
  }

  private async confirm(): Promise<void> {
    if (!this.preview || this.saving || this.busy) return
    this.saving = true
    try {
      const job = await enqueue(this.ctx, this.selectedClip(), this.jobs)
      this.jobs = [job, ...this.jobs]
      this.reset()
      this.go('下载')
    } catch (e) {
      this.error = '下载启动失败，请检查空间或重新解析'
    } finally {
      this.saving = false
    }
  }

  private async remove(job: Job): Promise<void> {
    if (this.saving) return
    this.saving = true
    try {
      await discard(job)
      this.jobs = this.jobs.filter((item: Job) => item.id !== job.id)
      save(this.ctx.filesDir, this.jobs)
    } catch (e) {
      this.error = '删除失败，请稍后重试'
    } finally {
      this.saving = false
    }
  }

  private action(job: Job): void {
    if (job.state === '已完成') this.playing = job
    else if (job.state === '合并失败') {
      retryMerge(job, () => {
        this.jobs = this.jobs.slice()
        if (!this.saving) save(this.ctx.filesDir, this.jobs)
      }).then((started: boolean) => {
        if (!started) {
          this.go('首页')
          if (job.share && !this.busy) {
            this.link = job.share
            this.parse(job.photoId)
          }
        }
      }).catch(() => {
        this.error = '重试合并失败，请重新解析'
      })
    } else if (terminal(job) || job.state === '状态未知') {
      this.go('首页')
      if (job.share && !this.busy) {
        this.link = job.share
        this.parse(job.photoId)
      }
    } else {
      toggle(this.ctx, job).then(() => this.update()).catch(() => {
        this.error = '操作失败，请刷新状态后重试'
      })
    }
  }

  private completed(): Job[] {
    return filterJobs(this.jobs, '历史记录', '')
  }

  @Builder
  icon(res: Resource, size: number) {
    Image(res).width(size).height(size).fillColor($r('app.color.ink'))
  }

  @Builder
  iconButton(res: Resource, label: string, size: number, click: () => void) {
    Button({ type: ButtonType.Circle }) {
      this.icon(res, size)
    }.width(46).height(46).backgroundColor(Color.Transparent).accessibilityText(label).onClick(click)
  }

  @Builder
  navItem(res: Resource, title: string) {
    Row({ space: 16 }) {
      this.icon(res, 22)
      Text(title).fontSize(17).fontColor($r('app.color.ink')).layoutWeight(1)
      if (title === '下载' && this.activeCount()) {
        Text(String(this.activeCount())).fontSize(14).fontColor($r('app.color.muted'))
      }
    }.height(50).width('100%').borderRadius(12).padding({ left: 10, right: 10 })
    .backgroundColor(this.page === title ? $r('app.color.selected') : Color.Transparent)
    .onClick(() => this.go(title))
  }

  @Builder
  sidebar() {
    Column() {
      Row({ space: 10 }) {
        Image($r('app.media.spark')).width(26).height(26)
        Text('链接解析下载器').fontSize(26).fontFamily('serif').fontColor($r('app.color.ink'))
          .layoutWeight(1).maxLines(1).minFontSize(18).maxFontSize(26)
        this.iconButton($r('app.media.search'), '搜索', 24, () => this.go('搜索'))
      }.height(72).width('100%').padding({ left: 8 }).onClick(() => this.go('首页'))
      Scroll() {
        Column() {
          this.navItem($r('app.media.download'), '下载')
          this.navItem($r('app.media.clock'), '历史记录')
          this.navItem($r('app.media.settings'), '设置')
          this.navItem($r('app.media.help'), '新手帮助')
          Divider().color($r('app.color.border')).margin({ top: 12, bottom: 12 })
          Row({ space: 8 }) {
            Text('视频分区').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.muted'))
            Image(this.folded ? $r('app.media.chevron_right') : $r('app.media.chevron_down'))
              .width(19).height(19).fillColor($r('app.color.muted'))
          }.width('100%').height(48).padding({ left: 10 }).onClick(() => { this.folded = !this.folded })
          if (!this.folded) {
            this.navItem($r('app.media.brand_bilibili'), 'B 站')
            this.navItem($r('app.media.brand_douyin'), '抖音')
            this.navItem($r('app.media.spark'), '快手')
            this.navItem($r('app.media.spark'), '小红书')
            this.navItem($r('app.media.spark'), '微博')
            this.navItem($r('app.media.spark'), 'X')
          }
          Text('最近下载').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.muted'))
            .width('100%').padding({ left: 10, top: 24, bottom: 10 })
          ForEach(this.completed().slice(0, 10), (job: Job) => {
            Row({ space: 12 }) {
              Image(job.cover || $r('app.media.spark')).width(60).height(38).borderRadius(6)
                .objectFit(job.cover ? ImageFit.Cover : ImageFit.Contain)
              Text(job.title).fontSize(16).fontColor($r('app.color.ink')).maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            }.height(58).width('100%').padding({ left: 10 }).onClick(() => this.action(job))
          }, (job: Job) => job.id)
          if (!this.completed().length) {
            Text('下载好的视频会出现在这里').fontSize(14).fontColor($r('app.color.muted'))
              .width('100%').padding({ left: 10, top: 6 })
          }
        }.width('100%')
      }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Off)
      Row() {
        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.user')).width(24).height(24).fillColor(Color.White)
        }.width(44).height(44).backgroundColor($r('app.color.accent')).accessibilityText('账户设置')
        .onClick(() => this.go('设置'))
        Blank()
        Button() {
          Row({ space: 8 }) {
            Image($r('app.media.plus')).width(19).height(19).fillColor($r('app.color.bg'))
            Text('解析新链接').fontSize(16).fontColor($r('app.color.bg'))
          }
        }.height(42).backgroundColor($r('app.color.ink')).enabled(!this.saving).onClick(() => {
          this.reset()
          this.go('首页')
          setTimeout(() => this.getUIContext().getFocusController().requestFocus('share'), 250)
        })
      }.width('100%').padding({ top: 12, bottom: 12 })
    }.padding({ left: 14, right: 14 }).height('100%').width(this.desktop ? 320 : '100%')
    .backgroundColor($r('app.color.bg'))
  }

  @Builder
  composer() {
    Column({ space: 12 }) {
      TextArea({ text: this.link, placeholder: '粘贴视频分享链接或 BV 号…' })
        .id('share').width('100%').padding(0).backgroundColor(Color.Transparent).borderRadius(0)
        .fontColor($r('app.color.ink')).placeholderColor($r('app.color.muted')).fontSize(16).lineHeight(22)
        .enabled(!this.busy).maxLength(4096).maxLines(5).constraintSize({ maxHeight: 110 }).enterKeyType(EnterKeyType.Go)
        .onChange((s: string) => { this.link = s; if (this.ready) this.error = '' })
        .onSubmit(() => { if (this.ready && this.link.trim() && !this.busy) this.parse() })
      Row({ space: 8 }) {
        Button({ type: ButtonType.Circle }) {
          this.icon($r('app.media.plus'), 20)
        }.width(38).height(38).border({ width: 1, color: $r('app.color.border') })
        .backgroundColor(Color.Transparent).accessibilityText('更多选项').enabled(!this.busy)
        .bindMenu([{ value: 'B 站登录', action: () => this.openPanel() },
          { value: '下载选项', action: () => this.go('设置') }])
        Button() {
          Row({ space: 6 }) {
            Text(this.split ? 'B 站 4K' : 'B 站 1080P').fontColor($r('app.color.text2')).fontSize(14)
            this.icon($r('app.media.chevron_down'), 16)
          }
        }.height(38).backgroundColor($r('app.color.chip')).enabled(!this.busy)
        .bindMenu([{ value: 'B 站 · 最高 1080P', action: () => { this.split = false } },
          { value: 'B 站 · 最高 4K', action: () => { this.split = true } }])
        Blank()
        if (this.busy) {
          LoadingProgress().width(24).height(24).color($r('app.color.accent'))
          this.iconButton($r('app.media.x'), '取消解析', 20, () => this.reset())
        } else if (this.link.trim()) {
          Button({ type: ButtonType.Circle }) {
            Image($r('app.media.arrow_up')).width(21).height(21).fillColor(Color.White)
          }.width(40).height(40).backgroundColor($r('app.color.accent')).accessibilityText('解析链接')
          .enabled(this.ready).onClick(() => this.parse())
        } else {
          PasteButton({ icon: PasteIconStyle.LINES, buttonType: ButtonType.Circle })
            .width(40).height(40).iconSize(20).iconColor($r('app.color.bg')).backgroundColor($r('app.color.ink'))
            .onClick((_, result) => { if (result === PasteButtonOnClickResult.SUCCESS) this.paste() })
        }
      }.width('100%')
    }.width('100%').enabled(!this.saving).padding({ left: 16, top: 14, right: 10, bottom: 10 }).borderRadius(26)
    .backgroundColor($r('app.color.surface')).border({ width: 1, color: $r('app.color.border') })
    .shadow({ radius: 6, color: '#10000000', offsetY: 2 })
  }

  @Builder
  home() {
    Row() {
      if (!this.desktop) {
        this.iconButton($r('app.media.menu'), '打开侧栏', 26, () => this.showDrawer(true))
      }
      Blank()
      Stack({ alignContent: Alignment.TopEnd }) {
        this.iconButton($r('app.media.download'), '下载', 24, () => this.go('下载'))
        if (this.activeCount()) {
          Text(String(this.activeCount())).margin({ top: 6, right: 4 }).fontSize(10).fontColor(Color.White).textAlign(TextAlign.Center)
            .padding({ left: 4, right: 4 }).height(16).constraintSize({ minWidth: 16 })
            .borderRadius(8).backgroundColor($r('app.color.accent')).hitTestBehavior(HitTestMode.None)
        }
      }
    }.width('100%').height(56).padding({ left: 6, right: 6 })
    if (this.preview) {
      Scroll() {
        Column({ space: 12 }) {
          Row() {
            Column({ space: 2 }) {
              Text('解析结果').fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
              Text('1 / 1 个视频').fontSize(12).fontColor($r('app.color.muted'))
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            this.iconButton($r('app.media.trash'), '清空解析结果', 19, () => { this.preview = undefined })
            Button() {
              Row({ space: 6 }) {
                Image($r('app.media.download')).width(18).height(18).fillColor($r('app.color.bg'))
                Text(this.saving ? '正在添加' : '全部下载').fontSize(15).fontColor($r('app.color.bg'))
              }
            }.height(40).backgroundColor($r('app.color.ink')).onClick(() => this.confirm())
          }.width('100%').enabled(!this.saving)
          Column({ space: 10 }) {
            Row({ space: 12 }) {
              Stack() {
                Image($r('app.media.spark')).width(30).height(30)
                if (this.preview.cover) {
                  Image(this.preview.cover).width('100%').height('100%').objectFit(ImageFit.Cover)
                }
              }.width(124).height(70).borderRadius(10).clip(true).backgroundColor($r('app.color.control'))
              Column({ space: 5 }) {
                Text(this.preview.title).fontSize(15).lineHeight(20).fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.ink')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(this.selectedClip().site + '  ·  ' + this.selectedClip().quality + '  ·  ' + sizeText(this.selectedClip().size))
                  .fontSize(12).fontColor($r('app.color.text2'))
                if (this.selectedClip().codecs) {
                  Text((this.selectedClip().audioOnly ? '音频 · ' : this.selectedClip().audio ? '分轨 · ' : '') + (this.selectedClip().codecs || ''))
                    .fontSize(12).fontColor($r('app.color.muted'))
                }
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            }.width('100%')
            if ((this.preview.videos?.length || 0) > 1) {
              Column({ space: 6 }) {
                Text('清晰度').fontSize(12).fontColor($r('app.color.muted')).width('100%')
                Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
                  ForEach(this.preview.videos || [], (opt: VideoOption, i: number) => {
                    Button(opt.label).type(ButtonType.Normal).height(34).borderRadius(17).fontSize(12)
                      .padding({ left: 12, right: 12 })
                      .backgroundColor(!this.audioOnly && this.videoIdx === i ? $r('app.color.ink') : $r('app.color.control'))
                      .fontColor(!this.audioOnly && this.videoIdx === i ? $r('app.color.bg') : $r('app.color.ink'))
                      .onClick(() => { this.videoIdx = i; this.audioOnly = false })
                  }, (opt: VideoOption, i: number) => i + ':' + opt.label)
                }.width('100%')
              }.width('100%')
            }
            if ((this.preview.audios?.length || 0) > 0) {
              Column({ space: 6 }) {
                Text('音轨').fontSize(12).fontColor($r('app.color.muted')).width('100%')
                Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
                  ForEach(this.preview.audios || [], (opt: AudioOption, i: number) => {
                    Button(opt.label).type(ButtonType.Normal).height(34).borderRadius(17).fontSize(12)
                      .padding({ left: 12, right: 12 })
                      .backgroundColor(this.audioIdx === i ? $r('app.color.ink') : $r('app.color.control'))
                      .fontColor(this.audioIdx === i ? $r('app.color.bg') : $r('app.color.ink'))
                      .onClick(() => { this.audioIdx = i })
                  }, (opt: AudioOption, i: number) => i + ':' + opt.label)
                  Button(this.audioOnly ? '仅音频 ✓' : '仅音频').type(ButtonType.Normal).height(34).borderRadius(17).fontSize(12)
                    .padding({ left: 12, right: 12 })
                    .backgroundColor(this.audioOnly ? $r('app.color.accent') : $r('app.color.control'))
                    .fontColor(this.audioOnly ? Color.White : $r('app.color.ink'))
                    .onClick(() => { this.audioOnly = !this.audioOnly })
                }.width('100%')
              }.width('100%')
            }
            if (this.preview.cid > 0 && !this.audioOnly) {
              Row() {
                Button(this.withDanmaku ? '下载弹幕 ✓' : '不下载弹幕').type(ButtonType.Normal).height(34).borderRadius(17).fontSize(12)
                  .padding({ left: 12, right: 12 })
                  .backgroundColor(this.withDanmaku ? $r('app.color.accent') : $r('app.color.control'))
                  .fontColor(this.withDanmaku ? Color.White : $r('app.color.ink'))
                  .onClick(() => { this.withDanmaku = !this.withDanmaku })
              }.width('100%')
            }
          }.width('100%').padding(12).backgroundColor($r('app.color.surface')).borderRadius(16)
          .border({ width: 1, color: $r('app.color.border') })
        }.width('100%').padding({ left: 14, right: 14, top: 2, bottom: 12 })
      }.layoutWeight(1).width('100%').align(Alignment.Top)
    } else {
      Column({ space: 18 }) {
        Image($r('app.media.spark')).width(46).height(46)
        Text(this.greeting()).fontSize(30).lineHeight(40).fontFamily('serif').fontColor($r('app.color.ink'))
      }.padding({ bottom: 60, left: 28, right: 28 }).layoutWeight(1).width('100%').justifyContent(FlexAlign.Center).clip(true)
      .onClick(() => this.getUIContext().getFocusController().clearFocus())
    }
    Column() {
      if (this.error) {
        Text(this.error).fontSize(14).fontColor($r('app.color.error')).margin({ bottom: 12 })
      }
      this.composer()
    }.width('100%').constraintSize({ maxWidth: 760 }).padding({ left: 10, right: 10, top: 6, bottom: 8 })
  }

  @Builder
  content() {
    Row({ space: 6 }) {
      this.iconButton($r('app.media.arrow_left'), '返回首页', 22, () => this.go('首页'))
      if (this.page === '搜索') {
        TextInput({ text: this.query, placeholder: '搜索下载记录' }).defaultFocus(true)
          .layoutWeight(1).fontSize(17).fontColor($r('app.color.ink')).backgroundColor($r('app.color.control'))
          .onChange((q: string) => { this.query = q })
      } else {
        Text(this.page).fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
          .textAlign(TextAlign.Center).layoutWeight(1).margin({ right: 44 })
      }
    }.width('100%').height(56).padding({ left: 6, right: 14 })
    Scroll() {
      Column({ space: 12 }) {
        if (this.error) {
          Text(this.error).fontSize(14).fontColor($r('app.color.error'))
        }
        if (this.page === '设置') {
          Row({ space: 12 }) {
            this.icon($r('app.media.brand_bilibili'), 22)
            Text(this.account ? this.account.uname : 'B 站登录').fontSize(17).maxLines(1).layoutWeight(1)
              .fontColor($r('app.color.ink'))
            this.icon($r('app.media.chevron_right'), 19)
          }.width('100%').height(60).padding(12).backgroundColor($r('app.color.surface')).borderRadius(16)
          .id('login').onClick(() => this.openPanel())
          Row() {
            Text('B 站优先 4K').fontSize(17).layoutWeight(1).fontColor($r('app.color.ink'))
            Toggle({ type: ToggleType.Switch, isOn: this.split }).selectedColor($r('app.color.accent'))
              .onChange((on: boolean) => { this.split = on })
          }.width('100%').height(60).padding(12).backgroundColor($r('app.color.surface')).borderRadius(16)
          Row() {
            Text('默认下载 B 站弹幕').fontSize(17).layoutWeight(1).fontColor($r('app.color.ink'))
            Toggle({ type: ToggleType.Switch, isOn: this.withDanmaku }).selectedColor($r('app.color.accent'))
              .onChange((on: boolean) => { this.withDanmaku = on })
          }.width('100%').height(60).padding(12).backgroundColor($r('app.color.surface')).borderRadius(16)
        } else if (this.page === '新手帮助') {
          Text('支持 B 站、抖音、快手、小红书、微博和 X。小红书请保留完整分享链接（含 xsec_token），解析时可在内置网页扫码并点「登录后重试」解锁 H.265，或直接点「使用当前画质」。X 原站解析失败时会向 FxTwitter 查询公开帖号。\n\n点首页右下角的粘贴按钮直接解析，或输入链接后点向上箭头。核对解析结果后，点「全部下载」。\n\n点首页右上角查看进度。下载完成后，从侧栏的「最近下载」或视频分区打开视频。')
            .width('100%').fontSize(17).lineHeight(28).fontColor($r('app.color.text2')).padding(10)
        } else if (!this.visibleJobs().length) {
          Text(this.page === '搜索' ? '没有匹配的下载记录' : this.page === '下载' ? '还没有下载任务' : '暂无下载记录')
            .fontSize(16).fontColor($r('app.color.muted')).margin({ top: 80 })
        } else {
          GridRow({ columns: this.wide ? 2 : 1, gutter: 12 }) {
            ForEach(this.visibleJobs(), (job: Job) => {
              GridCol() {
                this.card(job)
              }
            }, (job: Job) => job.id + ':' + job.state + ':' + job.bytes)
          }
        }
      }.width('100%').padding(14)
    }.layoutWeight(1).width('100%').align(Alignment.Top)
  }

  @Builder
  loginPanel() {
    Column({ space: 12 }) {
      Text('B 站登录').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.ink')).width('100%')
      if (this.account) {
        Text('已登录：' + this.account.uname + (this.account.vipStatus ? ' · 大会员' : ' · 普通账号'))
          .width('100%').fontSize(14).lineHeight(20).fontColor($r('app.color.mint'))
      } else {
        if (this.qrOn) {
          Canvas(this.qrCanvas).width(264).height(264).backgroundColor(Color.White)
            .onReady(() => { this.drawQr() })
        }
        Text(this.qrText).width('100%').fontSize(12).lineHeight(17).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).fontColor($r('app.color.muted'))
      }
      Row({ space: 12 }) {
        if (this.account) {
          Button('退出登录').type(ButtonType.Normal).height(42).borderRadius(21).layoutWeight(1)
            .fontColor($r('app.color.ink')).backgroundColor($r('app.color.control'))
            .onClick(() => {
              logout()
              this.account = undefined
              this.qrText = ''
              this.awake(false)
            })
        } else {
          Button('重新生成').type(ButtonType.Normal).height(42).borderRadius(21).layoutWeight(1)
            .fontColor($r('app.color.ink')).backgroundColor($r('app.color.control'))
            .onClick(() => { this.requestQr() })
        }
        Button('关闭').type(ButtonType.Normal).height(42).borderRadius(21).layoutWeight(1)
          .fontColor($r('app.color.ink')).backgroundColor($r('app.color.control'))
          .onClick(() => { this.closePanel() })
      }.width('100%')
    }.padding(16).width('100%').borderRadius(16).clip(true).backgroundColor($r('app.color.surface'))
  }

  @Builder
  card(item: Job) {
    Column({ space: 12 }) {
      Row({ space: 12 }) {
        Stack() {
          Image($r('app.media.spark')).width(32).height(32)
          if (item.cover) {
            Image(item.cover).width('100%').height('100%').objectFit(ImageFit.Cover)
          }
        }.width(96).height(54).borderRadius(8).clip(true).backgroundColor($r('app.color.video'))
        Column({ space: 4 }) {
          Text(item.title).width('100%').fontSize(14).lineHeight(19).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(item.site + '  ·  ' + item.quality + '  ·  ' + sizeText(item.size))
            .width('100%').fontSize(12).lineHeight(17).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).fontColor($r('app.color.muted'))
        }.layoutWeight(1)
      }.width('100%')
      Progress({ value: item.state === '已完成' ? item.size || 1 : item.bytes, total: item.size || 1, type: ProgressType.Linear })
        .width('100%').color(item.state === '已完成' ? $r('app.color.mint') : $r('app.color.accent'))
        .backgroundColor($r('app.color.control')).style({ strokeWidth: 6 })
      Row({ space: 8 }) {
        Text(item.state + (item.size && !terminal(item) ? '  ' + Math.floor(100 * item.bytes / item.size) + '%' : ''))
          .fontSize(14).layoutWeight(1)
          .fontColor(item.state === '已完成' ? $r('app.color.mint') : terminal(item) ? $r('app.color.error') : $r('app.color.muted'))
        Button('删除').type(ButtonType.Normal).height(42).borderRadius(21).fontSize(14).enabled(!this.saving)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.muted'))
          .onClick(() => {
            this.getUIContext().showAlertDialog({ title: '删除下载和本地文件？', message: item.title,
              primaryButton: { value: '取消', action: () => {} },
              secondaryButton: { value: '删除', fontColor: $r('app.color.error'), action: () => this.remove(item) } })
          })
        Button(item.state === '已完成' ? '播放' : item.state === '已暂停' ? '继续' :
          item.state === '待启动' ? '启动' : item.state === '合并失败' ? '重试合并' :
          terminal(item) || item.state === '状态未知' ? '重新解析' : '暂停')
          .height(42).type(ButtonType.Normal).borderRadius(21).fontSize(16)
          .backgroundColor(item.state === '已完成' ? $r('app.color.ink') : $r('app.color.control'))
          .fontColor(item.state === '已完成' ? $r('app.color.bg') : $r('app.color.ink'))
          .onClick(() => this.action(item))
      }.width('100%')
    }.padding(12).borderRadius(16).clip(true).backgroundColor($r('app.color.surface')).width('100%')
    .border({ width: 1, color: $r('app.color.border') })
  }

  build() {
    Stack() {
      if (this.playing) {
        Player({ job: this.playing, close: () => { this.playing = undefined } })
      } else {
        if (this.web) {
          Column() {
            Row() {
              Text(this.webSite + ' · 解析中').fontColor($r('app.color.ink')).layoutWeight(1)
              Button('取消').height(48).onClick(() => this.reset())
            }.width('100%').padding(8)
            if (this.webSite === '小红书') {
              Row() {
                Button('登录后重试').height(48).onClick(() => {
                  this.retryNonce++
                  this.useCurrent = false
                  this.controller.loadUrl(this.web)
                })
                Button('使用当前画质').height(48).onClick(() => { this.useCurrent = true })
              }.width('100%').justifyContent(FlexAlign.SpaceEvenly)
            }
            Web({ src: this.web, controller: this.controller, incognitoMode: true })
              .javaScriptAccess(true).domStorageAccess(true).fileAccess(false)
              .onControllerAttached(() => {
                this.controller.setCustomUserAgent(this.webSite === '小红书' ? desk : mobile)
              })
              .onInterceptRequest((e) => {
                if (e && this.webSite === '微博') {
                  const u = e.request.getRequestUrl().replace(/^http:/i, 'https:')
                  if (allowedMedia('微博', u) && !this.intercepted.includes(u) && this.intercepted.length < 8) {
                    this.intercepted.push(u)
                  }
                }
                return null
              })
              .onLoadIntercept(e => !!e && !/^https:/i.test(e.data.getRequestUrl()))
              .width('100%').layoutWeight(1)
          }.width('100%').height('100%').backgroundColor($r('app.color.bg')).zIndex(2)
        }
        Row() {
          if (this.desktop) {
            this.sidebar()
            Divider().vertical(true).color($r('app.color.border'))
          }
          Column() {
            if (this.page === '首页') {
              this.home()
            } else {
              this.content()
            }
          }.height('100%').layoutWeight(1)
        }.width('100%').height('100%').backgroundColor($r('app.color.bg'))
        if (!this.desktop && this.drawer) {
          Column() {
            this.sidebar()
          }.transition(TransitionEffect.move(TransitionEdge.START))
        }
        if (this.panel) {
          Scroll() {
            Column() {
              this.loginPanel()
            }.width('100%').constraintSize({ maxWidth: 440 }).padding(12)
          }.height('100%').width('100%').backgroundColor('#66000000')
        }
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.bg'))
    .parallelGesture(PanGesture({ direction: PanDirection.Horizontal, distance: 30 })
      .onActionEnd((event: GestureEvent) => {
        if (this.playing || this.desktop || this.panel || this.page !== '首页') return
        if (this.drawer && event.offsetX < -50) this.showDrawer(false)
        else if (!this.drawer && event.offsetX > 50) this.showDrawer(true)
      }))
    .onAreaChange((_, area: Area) => {
      this.wide = Number(area.width) >= 600
      this.desktop = Number(area.width) >= 1024
      if (this.desktop) this.drawer = false
    })
  }
}
