// Run with Node 24. Exercise the same pure functions compiled into the HAP.
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { stripTypeScriptTypes } from 'node:module'

const code = readFileSync(new URL('./entry/src/main/ets/Model.ets', import.meta.url), 'utf8')
const { source, biliClip, cues, mp4, isDouyinMedia } =
  await import('data:text/javascript,' + encodeURIComponent(stripTypeScriptTypes(code)))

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
console.log('DownPlay checks passed')
