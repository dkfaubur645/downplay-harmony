import { webview } from '@kit.ArkWeb'
import { common } from '@kit.AbilityKit'
import { Clip, source, sizeText } from '../Model'
import { inspectPage, Metadata, mobile, resolveBili, resolveDouyin } from '../Sources'
import { Job, discard, enqueue, refresh, restore, save, terminal, toggle } from '../Queue'
import { Player } from '../Player'

@Entry
@Component
struct Index {
  private ctx = this.getUIContext().getHostContext() as common.UIAbilityContext
  private controller = new webview.WebviewController()
  private tick: number = -1
  private sequence: number = 0
  private checking: boolean = false
  @State jobs: Job[] = []
  @State playing?: Job = undefined
  @State library: boolean = false
  @State editing: boolean = true
  @State link: string = ''
  @State web: string = ''
  @State preview?: Clip = undefined
  @State busy: boolean = false
  @State saving: boolean = false
  @State error: string = ''
  @State wide: boolean = false
  @State desktop: boolean = false
  @State ready: boolean = false

  aboutToAppear(): void {
    try {
      this.jobs = restore(this.ctx.filesDir)
      this.ready = true
      this.editing = !this.jobs.length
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
    if (this.playing) {
      this.playing = undefined
      return true
    }
    if (this.library) {
      this.library = false
      return true
    }
    if (this.editing && !this.saving && (this.jobs.length || this.busy || this.preview)) {
      this.reset()
      return true
    }
    return false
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
        await refresh(job)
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
    this.preview = undefined
    this.busy = false
    this.error = ''
    this.editing = !this.jobs.length
  }

  private async capture(value: string, seq: number): Promise<Clip> {
    this.web = value
    for (let i = 0; i < 30; i++) {
      await new Promise<void>((resolve) => setTimeout(resolve, 700))
      if (seq !== this.sequence) throw new Error('已取消')
      let data: string = ''
      try {
        data = await this.controller.runJavaScript(inspectPage)
      } catch (e) {
        continue
      }
      if (data.startsWith('{')) return resolveDouyin(JSON.parse(data) as Metadata)
    }
    throw new Error('未读到视频尺寸，请检查抖音分享链接后重试')
  }

  private async parse(): Promise<void> {
    const seq = ++this.sequence
    this.error = ''
    this.busy = true
    this.getUIContext().getFocusController().clearFocus()
    try {
      const value = source(this.link)
      const clip = /^https:\/\/(?:www|v)\.douyin\.com\//i.test(value) ? await this.capture(value, seq) : await resolveBili(value)
      if (seq === this.sequence) this.preview = clip
    } catch (e) {
      const msg = (e as Error).message
      if (seq === this.sequence) this.error = msg && /[\u4e00-\u9fff]/.test(msg) ? msg : '解析失败，请检查网络和链接后重试'
    } finally {
      if (seq === this.sequence) {
        this.web = ''
        this.busy = false
      }
    }
  }

  private async confirm(): Promise<void> {
    if (!this.preview || this.saving) return
    this.saving = true
    try {
      const job = await enqueue(this.ctx, this.preview, this.jobs)
      this.jobs = [job, ...this.jobs]
      this.reset()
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
      if (!this.jobs.length) this.editing = true
    } catch (e) {
      this.error = '删除失败，请稍后重试'
    } finally {
      this.saving = false
    }
  }

  private action(job: Job): void {
    if (job.state === '已完成') this.playing = job
    else if (terminal(job) || job.state === '状态未知') {
      this.editing = true
    } else {
      toggle(this.ctx, job).then(() => this.update()).catch(() => {
        this.error = '操作失败，请刷新状态后重试'
      })
    }
  }

  private completed(): Job[] {
    return this.jobs.filter((j: Job) => j.state === '已完成')
  }

  @Builder
  brand() {
    Row({ space: 8 }) {
      Image($r('app.media.icon')).width(32).height(32)
      Text('DownPlay').fontSize(20).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))
    }.height(48)
  }

  @Builder
  editor() {
    Column({ space: 12 }) {
      if (this.preview) {
        Text(this.preview.title).width('100%').fontColor($r('app.color.ink')).fontSize(16)
          .lineHeight(24).fontWeight(FontWeight.Medium)
        Text(this.preview.site + '  ·  ' + this.preview.quality + '  ·  ' + sizeText(this.preview.size))
          .width('100%').fontSize(14).fontColor($r('app.color.active')).fontWeight(FontWeight.Medium)
      } else {
        Text('解析新链接').fontColor($r('app.color.ink')).fontSize(16).width('100%').fontWeight(FontWeight.Medium)
        TextInput({ text: this.link, placeholder: '粘贴 B 站或抖音链接、BV 号' })
          .id('share').width('100%').height(48).borderRadius(12).backgroundColor($r('app.color.control'))
          .fontColor($r('app.color.ink')).placeholderColor($r('app.color.muted')).fontSize(16)
          .enabled(!this.busy).maxLength(4096).enterKeyType(EnterKeyType.Go)
          .onChange((s: string) => { this.link = s; if (this.ready) this.error = '' })
          .onSubmit(() => { if (this.ready && this.link.trim() && !this.busy) this.parse() })
      }
      Row({ space: 12 }) {
        if (this.preview || this.busy || this.jobs.length) {
          Button(this.preview ? '返回修改' : '取消').type(ButtonType.Normal).height(48).borderRadius(12)
            .fontColor($r('app.color.ink')).backgroundColor($r('app.color.control')).enabled(!this.saving)
            .onClick(() => {
              if (this.preview) {
                this.preview = undefined
                this.error = ''
              } else this.reset()
            })
        }
        Button({ type: ButtonType.Normal }) {
          Row({ space: 8 }) {
            if (this.busy || this.saving) {
              LoadingProgress().color($r('app.color.onAccent')).width(20).height(20)
            }
            Text(this.busy ? '正在解析' : (this.preview ? '确认下载' : '解析链接'))
              .fontColor($r('app.color.onAccent')).fontSize(16).fontWeight(FontWeight.Medium)
          }
        }.layoutWeight(1).height(48).borderRadius(12).backgroundColor($r('app.color.accent'))
        .enabled(this.ready && !!this.link.trim() && !this.busy && !this.saving)
        .onClick(() => { if (this.preview) this.confirm(); else this.parse() })
      }.width('100%')
    }.padding(16).width('100%').borderRadius(16).clip(true).backgroundColor($r('app.color.surface'))
  }

  @Builder
  card(item: Job) {
    Column({ space: 12 }) {
      Row({ space: 12 }) {
        Stack() {
          Image($r('app.media.icon')).width(32).height(32)
          if (item.cover) {
            Image(item.cover).width('100%').height('100%').objectFit(ImageFit.Cover)
          }
        }.width(88).height(60).borderRadius(8).clip(true).backgroundColor($r('app.color.video'))
        Column({ space: 4 }) {
          Text(item.title).width('100%').fontSize(16).lineHeight(24).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(item.site + '  ·  ' + item.quality + '  ·  ' + sizeText(item.size))
            .width('100%').fontSize(14).lineHeight(20).fontColor($r('app.color.muted'))
        }.layoutWeight(1)
      }.width('100%')
      if (item.state !== '已完成') {
        Progress({ value: item.bytes, total: item.size || 1, type: ProgressType.Linear })
          .width('100%').color($r('app.color.mint')).backgroundColor($r('app.color.control')).style({ strokeWidth: 4 })
      }
      Row({ space: 8 }) {
        Text(item.state + (item.size && !terminal(item) ? '  ' + Math.floor(100 * item.bytes / item.size) + '%' : ''))
          .fontSize(14).layoutWeight(1)
          .fontColor(item.state === '已完成' ? $r('app.color.mint') : terminal(item) ? $r('app.color.error') : $r('app.color.muted'))
        Button('删除').type(ButtonType.Normal).height(48).borderRadius(12).fontSize(14).enabled(!this.saving)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.muted'))
          .onClick(() => {
            this.getUIContext().showAlertDialog({ title: '删除下载和本地文件？', message: item.title,
              primaryButton: { value: '取消', action: () => {} },
              secondaryButton: { value: '删除', fontColor: $r('app.color.error'), action: () => this.remove(item) } })
          })
        Button(item.state === '已完成' ? '播放' : item.state === '已暂停' ? '继续' :
          item.state === '待启动' ? '启动' : terminal(item) || item.state === '状态未知' ? '重新解析' : '暂停')
          .height(48).type(ButtonType.Normal).borderRadius(12).fontSize(16)
          .backgroundColor(item.state === '已完成' ? $r('app.color.ink') : $r('app.color.control'))
          .fontColor(item.state === '已完成' ? $r('app.color.bg') : $r('app.color.ink'))
          .onClick(() => this.action(item))
      }.width('100%')
    }.padding(16).borderRadius(16).clip(true).backgroundColor($r('app.color.surface')).width('100%')
  }

  @Builder
  navItem(isLibrary: boolean) {
    Button(isLibrary ? '播放' : '下载').height(48).type(ButtonType.Normal).borderRadius(12)
      .width(this.desktop ? 152 : '46%').fontSize(16).fontWeight(FontWeight.Medium)
      .backgroundColor(this.library === isLibrary ? $r('app.color.control') : Color.Transparent)
      .fontColor(this.library === isLibrary ? $r('app.color.active') : $r('app.color.muted'))
      .onClick(() => { this.library = isLibrary })
  }

  @Builder
  content() {
    Row({ space: 12 }) {
      Column({ space: 4 }) {
        Text(this.library ? '播放' : '下载').fontSize(28).lineHeight(36).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
        Text(this.library ? this.completed().length + ' 个本地视频' :
          this.jobs.length + ' 个任务  ·  ' + this.completed().length + ' 个已完成')
          .fontColor($r('app.color.muted')).fontSize(14).lineHeight(20)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      if (!this.editing && !this.library) {
        Button('＋ 解析新链接').height(48).type(ButtonType.Normal).borderRadius(12)
          .fontSize(16).backgroundColor($r('app.color.accent')).fontColor($r('app.color.onAccent'))
          .onClick(() => { this.editing = true; this.error = '' })
      }
    }.width('100%').margin({ bottom: 20 })
    if (this.editing && !this.library) {
      this.editor()
    }
    if (this.error) {
      Text('⚠ ' + this.error).width('100%').fontSize(14).fontColor($r('app.color.error')).margin({ top: 12 })
    }
    if (this.library && !this.completed().length) {
      Text('下载完成后，可在这里离线播放').width('100%').fontSize(16).fontColor($r('app.color.muted'))
    }
    GridRow({ columns: this.wide ? 2 : 1, gutter: 12 }) {
      ForEach(this.library ? this.completed() : this.jobs, (job: Job) => {
        GridCol() {
          this.card(job)
        }
      }, (job: Job) => job.id + ':' + job.state + ':' + job.bytes)
    }.margin({ top: this.editing && !this.library ? 16 : 0 })
  }

  build() {
    Stack() {
      if (this.playing) {
        Player({ job: this.playing, close: () => { this.playing = undefined } })
      } else {
        if (this.web) {
          Web({ src: this.web, controller: this.controller, incognitoMode: true })
            .javaScriptAccess(true).domStorageAccess(true).fileAccess(false)
            .onControllerAttached(() => { this.controller.setCustomUserAgent(mobile) })
            .onLoadIntercept(e => !!e && !/^https?:/i.test(e.data.getRequestUrl()))
            .width(320).height(480).hitTestBehavior(HitTestMode.None)
        }
        Row() {
          if (this.desktop) {
            Column({ space: 12 }) {
              this.brand()
              this.navItem(false)
              this.navItem(true)
            }.padding(16).height('100%').backgroundColor($r('app.color.surface'))
          }
          Column() {
            if (!this.desktop) {
              Row() {
                this.brand()
              }.width('100%').padding({ left: 16, top: 8 })
            }
            Scroll() {
              Column() {
                this.content()
              }.width('100%').padding(16)
            }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Auto)
            if (!this.desktop) {
              Row() {
                this.navItem(false)
                this.navItem(true)
              }.width('100%').justifyContent(FlexAlign.SpaceEvenly).padding({ top: 8, bottom: 8 })
              .backgroundColor($r('app.color.surface'))
            }
          }.layoutWeight(1).height('100%')
        }.width('100%').height('100%').backgroundColor($r('app.color.bg'))
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.bg'))
    .onAreaChange((_, area: Area) => {
      this.wide = Number(area.width) >= 600
      this.desktop = Number(area.width) >= 1024
    })
  }
}
