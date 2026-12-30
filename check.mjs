// Run with Node 24. Exercise the same pure functions compiled into the HAP.
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { runInNewContext } from 'node:vm'
import { readFileSync, readdirSync } from 'node:fs'
import { stripTypeScriptTypes } from 'node:module'

const load = async (name) => {
  const code = readFileSync(new URL('./entry/src/main/ets/' + name, import.meta.url), 'utf8')
  return import('data:text/javascript,' + encodeURIComponent(stripTypeScriptTypes(code)))
}
const { filterJobs, applySelection, source, siteOf, allowedMedia, kuaishou, biliClip, dashClip, cues, mp4, isMediaHead, parseContentRangeStart, parseContentRangeTotal, isCompleteStream, needsRangeHost, shouldRetryWithRange, isDouyinMedia, cookiePairs, queryPairs, hostOf, biliCandidates } = await load('Model.ets')
const { qr } = await load('Qr.ets')

const bilibili = { title: 'Demo', site: 'B 站', state: '已完成' }
const douyin = { title: '短片', site: '抖音', state: '已完成' }
const queued = { title: '课程', site: 'B 站', state: '等待中' }
const jobs = [bilibili, douyin, queued]
assert.deepEqual(filterJobs(jobs, '下载', ''), jobs)
assert.deepEqual(filterJobs(jobs, '历史记录', ''), [bilibili, douyin])
assert.deepEqual(filterJobs(jobs, 'B 站', ''), [bilibili])
assert.deepEqual(filterJobs(jobs, '搜索', ' demo '), [bilibili])
assert.deepEqual(filterJobs(jobs, '搜索', 'B 站'), [bilibili, queued])

assert.equal(source('分享 https://b23.tv/abcd?x=1'), 'https://b23.tv/abcd')
assert.equal(source('BV1ayUSzKE1b'), 'BV1ayUSzKE1b')
assert.equal(source('复制 http://www.iesdouyin.com/share/video/7585423646034873642/'),
  'https://www.douyin.com/share/video/7585423646034873642/')
assert.equal(source('分享 https://v.douyin.com/foo-1/ 复制'), 'https://v.douyin.com/foo-1/')
assert.throws(() => source('https://www.douyin.com.example.org/video/7585423646034873642/'))
assert.throws(() => source('https://example.org/video/BV1ayUSzKE1b'))
assert(!isDouyinMedia('https://www.douyin.com/share/video/7585423646034873642/'))
assert(isDouyinMedia('https://v.douyinvod.com/video/play.mp4'))
assert(mp4(Buffer.from('0000ftypisom')))
assert(!mp4(Buffer.from('<html>error</html>')))

const share = 'https://v.kuaishou.com/8qK8zL'
const noteId = '65f0'.repeat(6)
const noteUrl = 'https://www.xiaohongshu.com/explore/' + noteId
const rnUrl = 'https://www.rednote.com/explore/' + noteId
assert.equal(siteOf(source(share)), '快手')
assert.equal(source(noteUrl + '?xsec_token=abc'), noteUrl + '?xsec_token=abc')
assert.throws(() => source(noteUrl))
assert.equal(siteOf(source(rnUrl + '?xsec_token=abc')), '小红书')
assert.throws(() => source(rnUrl))
assert(allowedMedia('小红书', 'https://sns-video-v1.xhscdn.com/a.mp4'))
assert(allowedMedia('小红书', 'https://sns-video-v1.rednotecdn.com/a.mp4'))
assert(!allowedMedia('小红书', 'https://evil.example/a.mp4'))
assert.equal(siteOf(source('https://weibo.com/tv/show/1034:5215778040119348')), '微博')
assert(allowedMedia('微博', 'https://f.video.weibocdn.com/o0/demo.mp4?Expires=1'))
assert(!allowedMedia('微博', 'https://evil.example/demo.mp4'))
const wbSource = readFileSync(new URL('./entry/src/main/ets/Sources.ets', import.meta.url), 'utf8')
const wbScript = runInNewContext('`' + wbSource.split('export const weiboInfoScript = `')[1].split('`')[0] + '`')
const wbInfo = (document) => JSON.parse(JSON.stringify(runInNewContext(wbScript, { document })))
assert.deepEqual(wbInfo({ title: '《我是八路军》 - 微博', querySelector: (s) => s === 'video' ? { videoWidth: 1280, videoHeight: 720 } : null }),
  { title: '《我是八路军》', w: 1280, h: 720 })
assert.deepEqual(wbInfo({ title: '视频 - 微博', querySelector: (s) => s === 'video' ? null : { textContent: '神头岭伏击战' } }),
  { title: '神头岭伏击战', w: 0, h: 0 })
assert.equal(source('https://twitter.com/name/status/123?s=1'), 'https://x.com/name/status/123')
assert.throws(() => source('https://youtu.be/WUvTyaaNkzM?si=x'))
assert.throws(() => source('https://www.youtube.com/watch?v=WUvTyaaNkzM'))
assert(!allowedMedia('X', 'https://video.twimg.com.example.org/a.mp4'))
const photo = { photoId: 'abc', manifest: { adaptationSet: [] } }
assert.deepEqual(kuaishou('window.INIT_STATE=' + JSON.stringify({ dynamic: { photo } }) + ';</script>'), photo)

// Run the same page script that ArkWeb evaluates.
const script = readFileSync(new URL('./entry/src/main/ets/Sources.ets', import.meta.url), 'utf8')
  .split('export const inspectPage = `')[1].split('`')[0]
const inspect = (url, window, document = {}) => {
  const raw = JSON.stringify(runInNewContext(script,
    { window, location: new URL(url), URL, document: { title: 'Demo', ...document } }))
  return raw && raw.startsWith('[') ? JSON.parse(raw) : []
}
const stream = { h264: [{ masterUrl: 'a', width: 720, height: 1280 }], h265: [{ masterUrl: 'b', width: 720, height: 1280 }] }
const note = { video: { media: { stream } } }
assert.equal(inspect(noteUrl, { __INITIAL_STATE__: { note: { noteDetailMap: { [noteId]: { note } } } } })[0].codec, 'H.265')
assert.equal(inspect(rnUrl, { __INITIAL_STATE__: { note: { noteDetailMap: { other: { note } } } } })[0].codec, 'H.265')
const play_addr = { url_list: ['https://aweme.snssdk.com/aweme/v1/playwm/?id=1&ratio=720p&line=0'] }
const videoInfoRes = { item_list: [{ video: { play_addr } }] }
const dy = inspect('https://www.douyin.com/', { _ROUTER_DATA: { loaderData: { demo: { videoInfoRes } } } },
  { createElement: () => ({ load() {}, get videoWidth() { return this.src.includes('default') ? 1440 : 960 }, videoHeight: 720 }) })
assert.equal(dy[0].url, play_addr.url_list[0].replace('720p', 'default'))
assert.equal(dy[1].url, play_addr.url_list[0].replace('720p', '1080p'))

const part = { cid: 1, part: '第二集' }
const info = { title: '测试', pages: [{}, part], pic: '' }
const segment = { size: 1234, url: 'https://bad.example/a', backup_url: ['http://cdn.bilivideo.com/a'] }
const play = { quality: 64, durl: [segment], accept_quality: [80, 64], accept_description: ['1080P', '720P'] }
const clip = biliClip(info, part, play)
assert.equal(clip.quality, '720P')
assert.equal(clip.title, '测试 · 第二集')
assert.equal(clip.url, 'https://cdn.bilivideo.com/a')
assert.throws(() => biliClip(info, part, { ...play, durl: [segment, segment] }))
assert.throws(() => biliClip(info, part, { ...play, quality: 0 }))
assert.deepEqual(cues('<d p="3,1">b</d><d p="1.25,1">a&amp;c</d>'),
  [{ at: 1250, text: 'a&c' }, { at: 3000, text: 'b' }])

// Separate video and audio tracks: highest quality at or below the request, AVC before HEVC, best AAC audio.
const track = (id, width, height, codecs, bandwidth) =>
  ({ id, width, height, codecs, bandwidth, baseUrl: 'https://cdn.bilivideo.com/v-' + id + '-' + codecs + '.m4s' })
const dash = {
  duration: 100,
  video: [track(32, 852, 480, 'avc1.64001F', 500000), track(80, 1920, 1080, 'hev1.1.6.L120', 3000000),
    track(80, 1920, 1080, 'avc1.640032', 2000000), track(112, 1920, 1080, 'avc1.640032', 4000000)],
  audio: [track(30216, 0, 0, 'mp4a.40.2', 64000), track(30280, 0, 0, 'mp4a.40.2', 192000)]
}
const split = { quality: 80, dash, accept_quality: [112, 80, 64, 32, 16],
  accept_description: ['1080P+', '1080P', '720P', '480P', '360P'] }
const uhd = track(120, 3840, 2160, 'hev1', 8000000)
assert.equal(dashClip(info, part, { ...split, dash: { ...dash, video: [uhd] } }, 120).qn, 120)
// Prefer official CDN backupUrl over PCDN mcdn baseUrl.
const pcdnClip = dashClip(info, part, {
  ...split,
  dash: {
    ...dash,
    video: [{ ...uhd, baseUrl: 'https://xy123.mcdn.bilivideo.cn/v.m4s', backupUrl: ['https://upos-sz-mirrorcos.bilivideo.com/v.m4s'] }]
  }
}, 120)
assert.equal(pcdnClip.url, 'https://upos-sz-mirrorcos.bilivideo.com/v.m4s')
assert.equal(hostOf('https://upos-sz-mirrorcos.bilivideo.com:443/upgcxcode/a.m4s?x=1'), 'upos-sz-mirrorcos.bilivideo.com')
const cand = biliCandidates([
  'https://xy123.mcdn.bilivideo.cn/upgcxcode/1.m4s?sig=a',
  'https://evil.example/upgcxcode/1.m4s',
  'https://cn-hbwh-cm-01-01.bilivideo.com/upgcxcode/1.m4s?sig=a'
])
assert.equal(cand[0], 'https://cn-hbwh-cm-01-01.bilivideo.com/upgcxcode/1.m4s?sig=a')
assert(cand.includes('https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/1.m4s?sig=a'))
assert(cand.includes('https://upos-sz-mirrorhw.bilivideo.com/upgcxcode/1.m4s?sig=a'))
assert(cand.includes('https://upos-sz-mirrorali.bilivideo.com/upgcxcode/1.m4s?sig=a'))
assert(!cand.some((u) => u.includes('evil.example')))
assert(cand[cand.length - 1].includes('mcdn.bilivideo.cn'))
const idxSource = readFileSync(new URL('./entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8')
assert(idxSource.includes('interactive || i <'))
// Overseas *ov.bilivideo.com and upos-*.akamaized.net mirrors rank after domestic official mirrors and before PCDN.
const ovCand = biliCandidates([
  'https://upos-sz-mirrorcosov.bilivideo.com/upgcxcode/2.m4s?sig=b',
  'https://upos-hz-mirrorakam.akamaized.net/upgcxcode/3.m4s?sig=c',
  'https://evil.akamaized.net/upgcxcode/3.m4s?sig=c',
  'https://xy999.mcdn.bilivideo.cn/upgcxcode/2.m4s?sig=b'
])
assert.equal(ovCand[0], 'https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/2.m4s?sig=b')
assert(ovCand.indexOf('https://upos-sz-mirrorcosov.bilivideo.com/upgcxcode/2.m4s?sig=b') >
  ovCand.indexOf('https://upos-sz-mirrorali.bilivideo.com/upgcxcode/2.m4s?sig=b'))
assert(ovCand.indexOf('https://upos-hz-mirrorakam.akamaized.net/upgcxcode/3.m4s?sig=c') >
  ovCand.indexOf('https://upos-sz-mirrorali.bilivideo.com/upgcxcode/2.m4s?sig=b'))
assert(!ovCand.some((u) => u.includes('evil.akamaized.net')))
assert(ovCand[ovCand.length - 1].includes('mcdn.bilivideo.cn'))
assert(!idxSource.includes('YouTube'))
assert(idxSource.includes('登录后重试') && idxSource.includes('H.265'))
assert(idxSource.includes('重试合并') && idxSource.includes('retryMerge'))
assert(idxSource.includes('if (!clip.share) clip.share = value'))
const queueSource = readFileSync(new URL('./entry/src/main/ets/Queue.ets', import.meta.url), 'utf8')
assert(!queueSource.includes("if (clip.site === 'B 站' || clip.site === 'X' || clip.site === '小红书')"))
assert(queueSource.includes('pools.set(job.path,'))
assert(queueSource.includes('fallback-direct'))
assert(queueSource.includes('isCompleteStream') && queueSource.includes('isValidTrack'))
assert(queueSource.includes('fs.unlinkSync(p)') && queueSource.includes('export async function retryMerge'))
assert(!queueSource.includes('job.bytes <= 16 && await recover'))
assert(queueSource.includes('needsRangeHost') && queueSource.includes('shouldRetryWithRange'))
assert(queueSource.includes('direct range-fallback'))
assert(queueSource.includes('(code === 0 || code === 200 || code === 206)'))
assert(needsRangeHost('https://upos-sz-mirrorcosov.bilivideo.com/a.m4s'))
assert(needsRangeHost('https://UPOS-SZ-MIRRORCOS.BILIVIDEO.CN:443/a.m4s'))
assert(needsRangeHost('https://upos-hz-mirrorakam.akamaized.net/a.m4s'))
assert(!needsRangeHost('https://bilivideo.com.example.org/a.m4s'))
assert(!needsRangeHost('https://akamaized.net.example.org/a.m4s'))
assert(!needsRangeHost('https://v.douyinvod.com/a.mp4'))
assert(!needsRangeHost('https://video.twimg.com/a.mp4'))
assert(!needsRangeHost('https://example.org/a.mp4'))
assert(shouldRetryWithRange('B 站', 567, false, 0))
assert(shouldRetryWithRange('抖音', 567, false, 0))
assert(shouldRetryWithRange('B 站', 403, false, 0))
assert(!shouldRetryWithRange('抖音', 403, false, 0))
assert(!shouldRetryWithRange('X', 403, false, 0))
assert(!shouldRetryWithRange('B 站', 567, true, 0))
assert(!shouldRetryWithRange('B 站', 403, true, 0))
assert(!shouldRetryWithRange('B 站', 567, false, 1024))
assert(!shouldRetryWithRange('B 站', 404, false, 0))
assert(!shouldRetryWithRange('B 站', 500, false, 0))
const muxSource = readFileSync(new URL('./entry/src/main/cpp/napi_init.cpp', import.meta.url), 'utf8')
assert(muxSource.includes('unlink(outputPath.c_str())') && muxSource.includes('MAX_SAMPLE_BUFFER_BYTES'))
// Direct stream completeness & media header checks (reject truncated, empty, HTML error pages).
const ftypHead = Buffer.from('0000ftypisom00000000')
const stypHead = Buffer.from('0000stypmsdh00000000')
const htmlHead = Buffer.from('<html>403 Forbidden</html>')
assert(isMediaHead(ftypHead) && isMediaHead(stypHead) && !isMediaHead(htmlHead))
assert.equal(parseContentRangeStart('bytes 1024-2047/4096'), 1024)
assert.equal(parseContentRangeStart('bytes 0-511/*'), 0)
assert.equal(parseContentRangeStart('invalid'), -1)
assert.equal(parseContentRangeTotal('bytes 0-511/4096'), 4096)
assert.equal(parseContentRangeTotal('bytes 0-511/*'), 0)
assert(isCompleteStream(4096, 4096, ftypHead))
assert(isCompleteStream(4096, 4096, stypHead))
assert(isCompleteStream(1024, 0, ftypHead))
assert(!isCompleteStream(2048, 4096, ftypHead)) // truncated stream
assert(!isCompleteStream(0, 0, new Uint8Array(0))) // empty response
assert(!isCompleteStream(16, 16, ftypHead)) // too small
assert(!isCompleteStream(4096, 4096, htmlHead)) // error page
const merged = dashClip(info, part, split, 80)
assert.equal(merged.qn, 80)
assert.equal(merged.quality, '1080P · 1920×1080')
assert.equal(merged.codecs, 'avc1.640032 + mp4a.40.2')
assert.equal(merged.url, 'https://cdn.bilivideo.com/v-80-avc1.640032.m4s')
assert.equal(merged.audio, 'https://cdn.bilivideo.com/v-30280-mp4a.40.2.m4s')
assert.equal(merged.size, Math.round((2000000 + 192000) / 8 * 100))
assert.equal(dashClip(info, part, split, 112).qn, 112)
assert.equal(dashClip(info, part, { ...split, dash: { ...dash, video: [dash.video[0]] } }, 80).qn, 32)
// Exposed options: multiple videos & audios, plus applySelection for quality/audio-only/danmaku.
assert(merged.videos.length >= 3)
assert.deepEqual(merged.audios.map((a) => a.label), ['192k AAC', '64k AAC'])
const picked112 = applySelection(merged, 0, 1, false, false)
assert.equal(picked112.qn, 112)
assert.equal(picked112.danmaku, false)
assert.equal(picked112.audio, 'https://cdn.bilivideo.com/v-30216-mp4a.40.2.m4s')
const pickedAudioOnly = applySelection(merged, 0, 1, true, true)
assert.equal(pickedAudioOnly.audioOnly, true)
assert.equal(pickedAudioOnly.cid, 0)
assert.equal(pickedAudioOnly.audio, undefined)
assert.equal(pickedAudioOnly.url, 'https://cdn.bilivideo.com/v-30216-mp4a.40.2.m4s')
assert.equal(pickedAudioOnly.quality, '仅音频 · 64k AAC')
// Monochrome UI SVGs must use fill paths only (ArkUI fillColor does not tint stroke).
const mediaDir = new URL('./AppScope/resources/base/media/', import.meta.url)
for (const file of readdirSync(mediaDir)) {
  if (!file.endsWith('.svg') || file === 'icon.svg' || file === 'spark.svg') continue
  const svg = readFileSync(new URL(file, mediaDir), 'utf8')
  assert(!svg.includes('stroke='), file + ' must not use stroke=')
}
assert.throws(() => dashClip(info, part, { ...split, dash: { ...dash, video: [] } }, 80))
assert.throws(() => dashClip(info, part, { ...split, dash: { ...dash, audio: [] } }, 80))
assert.throws(() => dashClip(info, part, { ...split, dash: { ...dash, video: [{ ...track(80, 1920, 1080, 'avc1.640032', 1), baseUrl: 'https://evil.example/v.m4s' }] } }, 80))

// Set-Cookie lines joined by commas or newlines, and query strings of a redirect URL.
assert.deepEqual(cookiePairs('SESSDATA=abc%2Cdef; Path=/; Domain=.bilibili.com; Expires=Thu, 01 Jan 1970 00:00:00 GMT, bili_jct=xyz; Path=/'),
  ['SESSDATA=abc%2Cdef', 'bili_jct=xyz'])
assert.deepEqual(cookiePairs('a=1\nb=2'), ['a=1', 'b=2'])
assert.deepEqual(cookiePairs('SESSDATA=; Path=/'), [])
assert.deepEqual(queryPairs('https://passport.biligame.com/crossDomain?goto=https%3A%2F%2Fwww.bilibili.com%2F&SESSDATA=ab%2Ccd&bili_jct=ef'),
  ['goto=https://www.bilibili.com/', 'SESSDATA=ab,cd', 'bili_jct=ef'])
assert.deepEqual(queryPairs('https://example.org/'), [])

// QR encoder: finder patterns in three corners, version 8 for a login URL, and a golden digest.
// The digest freezes output that was decoded back to the source text by an independent decoder.
const login = 'https://account.bilibili.com/h5/account-h5/auth/scan-web?navhide=1&callback=close&qrcode_key=0629d0ff1187ffbab315e64115da93e3&from='
const hello = qr('HELLO WORLD')
assert.equal(hello.length, 21)
for (const [oy, ox] of [[0, 0], [0, 14], [14, 0]]) {
  for (let y = 0; y < 7; y++) {
    for (let x = 0; x < 7; x++) {
      assert.equal(hello[oy + y][ox + x], Math.max(Math.abs(x - 3), Math.abs(y - 3)) !== 2)
    }
  }
}
assert.equal(hello[6][8], true)
assert.equal(hello[6][9], false)
const matrix = qr(login)
assert.equal(matrix.length, 49)
assert.equal(createHash('sha256').update(matrix.map((row) => row.map((d) => (d ? 1 : 0)).join('')).join('\n')).digest('hex'),
  'ef4760fef35fa7fef9a5bbbead097190b7e77d88f33e13a083e19087f08c1391')
assert.throws(() => qr('x'.repeat(288)))
assert.throws(() => qr('中文'))
console.log('DownPlay checks passed')
