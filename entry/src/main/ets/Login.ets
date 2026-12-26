import { http } from '@kit.NetworkKit'
import { hilog } from '@kit.PerformanceAnalysisKit'
import { cookiePairs, queryPairs } from './Model'

// QR login against passport.bilibili.com. The session lives in memory only.
// Nothing personal and no credential is ever logged or written to disk:
// the log lines carry status codes and counters, nothing else.
const tag = 'DPLogin'
const domain = 0x0001
const passport = 'https://passport.bilibili.com/x/passport-login/web/qrcode/'
const agent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

export interface Ticket { url: string; key: string }
export interface Account { isLogin: boolean; uname: string; vipStatus: number; vipType: number; mid: number }

// Poll results of the QR login.
export const WAITING = 86101
export const SCANNED = 86090
export const EXPIRED = 86038

interface TicketData { url: string; qrcode_key: string }
interface TicketReply { code: number; data?: TicketData }
interface PollData { code: number; url: string }
interface PollReply { code: number; data?: PollData }
interface NavReply { code: number; data?: Account }

const jar: Map<string, string> = new Map<string, string>()
let account: Account | undefined = undefined

export function cookie(): string {
  const parts: string[] = []
  jar.forEach((value: string, name: string) => {
    parts.push(name + '=' + value)
  })
  return parts.join('; ')
}

export function current(): Account | undefined {
  return account
}

export function signedIn(): boolean {
  return !!account && account.isLogin
}

export function logout(): void {
  jar.clear()
  account = undefined
  hilog.info(domain, tag, 'logout')
}

async function call(url: string, referer: string): Promise<http.HttpResponse> {
  const client = http.createHttp()
  const header: Record<string, string> = { 'User-Agent': agent, 'Referer': referer }
  const cookies = cookie()
  if (cookies) header['Cookie'] = cookies
  try {
    return await client.request(url, {
      header: header, usingCache: false, connectTimeout: 8000, readTimeout: 12000,
      expectDataType: http.HttpDataType.STRING
    })
  } finally {
    client.destroy()
  }
}

function keep(pair: string): void {
  const eq = pair.indexOf('=')
  jar.set(pair.slice(0, eq), pair.slice(eq + 1))
}

function absorb(header: Object, redirect: string): void {
  const fields = header as Record<string, Object>
  const raw = fields['set-cookie'] || fields['Set-Cookie']
  let text = ''
  if (Array.isArray(raw)) text = (raw as string[]).join('\n')
  else if (raw !== undefined) text = String(raw)
  for (const pair of cookiePairs(text)) keep(pair)
  // Some responses only hand the session back through the cross-domain redirect URL.
  if (!jar.has('SESSDATA') && redirect) {
    for (const pair of queryPairs(redirect)) keep(pair)
  }
}

export async function start(): Promise<Ticket> {
  const response = await call(passport + 'generate', 'https://passport.bilibili.com/login')
  absorb(response.header, '')
  const reply = JSON.parse(response.result as string) as TicketReply
  if (reply.code !== 0 || !reply.data || !reply.data.url || !reply.data.qrcode_key) throw new Error('二维码生成失败，请稍后重试')
  hilog.info(domain, tag, 'qr generated')
  return { url: reply.data.url, key: reply.data.qrcode_key }
}

export async function poll(key: string): Promise<number> {
  const response = await call(passport + 'poll?qrcode_key=' + encodeURIComponent(key), 'https://passport.bilibili.com/login')
  const reply = JSON.parse(response.result as string) as PollReply
  if (reply.code !== 0 || !reply.data) throw new Error('登录状态查询失败')
  // Every poll response may refresh the session cookies; only a confirmed login carries the redirect.
  absorb(response.header, reply.data.code === 0 ? reply.data.url : '')
  if (reply.data.code === 0) {
    hilog.info(domain, tag, 'qr confirmed, cookies=%{public}d', jar.size)
  }
  return reply.data.code
}

export async function nav(): Promise<Account> {
  const reply = JSON.parse((await call('https://api.bilibili.com/x/web-interface/nav', 'https://www.bilibili.com/')).result as string) as NavReply
  if (!reply.data) throw new Error('登录状态读取失败')
  const result: Account = {
    isLogin: reply.code === 0 && reply.data.isLogin,
    uname: reply.data.uname || '',
    vipStatus: reply.data.vipStatus || 0,
    vipType: reply.data.vipType || 0,
    mid: reply.data.mid || 0
  }
  account = result.isLogin ? result : undefined
  hilog.info(domain, tag, 'nav isLogin=%{public}s vipStatus=%{public}d vipType=%{public}d',
    String(result.isLogin), result.vipStatus, result.vipType)
  return result
}
