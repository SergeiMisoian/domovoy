import { execFile } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { createServer } from 'node:http'
import { pathToFileURL } from 'node:url'
import { promisify } from 'node:util'

// Project domovoy.v1 on the Mac. No text, IDs, timestamps, credentials or actions cross the boundary.
export function project(s, previous = new Set()) {
  const now = Date.parse(s?.now)
  if (s?.type !== 'snapshot' || !Number.isFinite(now) || typeof s.state?.presenting !== 'boolean'
      || !Array.isArray(s.families) || !Array.isArray(s.requests)) throw Error('snapshot')
  const results = new Set()
  if (s.state.presenting) return { frame: {states: [], quiet: true, hidden: true}, results }
  const slots = new Map()
  for (const f of s.families) {
    if (!f.id) continue
    if (f.lane === 'needs' && f.state === 'failed') slots.set(f.id, 'fail')
    else if (f.lane === 'working') slots.set(f.id, 'work')
    else if (f.lane === 'needs' && f.state === 'needs' && f.requestIds?.length) slots.set(f.id, 'request')
    else if (f.lane === 'done' && f.state === 'done' && f.unread) {
      const key = JSON.stringify([f.id,f.since])
      const age = now - Date.parse(f.since)
      if (previous.has(key) || (age >= 0 && age < 1800000)) {
        slots.set(f.id, 'done')
        results.add(key)
      }
    }
  }
  const seen = new Set()
  for (const r of s.requests) {
    if (!r.familyId || !r.id || seen.has(r.id)) continue
    seen.add(r.id)
    slots.set(r.familyId, 'request')
  }
  const signals = s.state.settings.signals
  const quiet = Boolean(s.ears.quiet || Date.parse(s.state.quietUntil) > now || signals === 'off'
    || signals === 'questions' && !s.requests.some(r => ['question','plan'].includes(r.kind)))
  return { frame: {states: [...slots.keys()].sort().map(k => slots.get(k)), quiet}, results }
}

export async function snapshot(run = promisify(execFile)) {
  const {stdout} = await run('bb',['domovoy','snapshot','--json','--limit','60'],{timeout:5500,maxBuffer:8388608})
  return JSON.parse(stdout)
}

export function server(read = snapshot, cacheMs = 2500) {
  let last, pending, at = 0
  async function current() {
    if (!pending && Date.now() - at >= cacheMs) {
      pending = read().then(s => {
        last = project(s,last?.results)
        at = Date.now()
      }).finally(()=>{ pending = null })
    }
    await pending
    return last.frame
  }

  const assets = new Map([
    ['/', ['index.html','text/html; charset=utf-8']],
    ['/app.js',['app.js','text/javascript; charset=utf-8']],
    ['/style.css',['style.css','text/css; charset=utf-8']],
    ['/hero.png',['hero.png','image/png']],
    ['/jump.png',['jump.png','image/png']],
    ['/icon.png',['icon.png','image/png']],
    ['/manifest.webmanifest',['manifest.webmanifest','application/manifest+json']]
  ])
  return createServer(async (req,res) => {
    res.setHeader('Cache-Control','no-store')
    res.setHeader('X-Content-Type-Options','nosniff')
    res.setHeader('Referrer-Policy','no-referrer')
    res.setHeader('Cross-Origin-Resource-Policy','same-origin')
    res.setHeader('Content-Security-Policy',"default-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'; object-src 'none'")
    function send(code,body='',type='text/plain') {
      res.writeHead(code,{'Content-Type':type})
      res.end(body)
    }
    if (req.method !== 'GET' && req.method !== 'HEAD') return send(405)
    const path = req.url.split('?')[0]
    if (path === '/state') {
      const site = req.headers['sec-fetch-site']
      if (site && site !== 'same-origin' && site !== 'none') return send(403)
      try { return send(200,JSON.stringify(await current()),'application/json') }
      catch { return send(503,'{}','application/json') }
    }
    const asset = assets.get(path)
    if (!asset) return send(404)
    try { send(200,readFileSync(new URL('web/'+asset[0],import.meta.url)),asset[1]) }
    catch { send(503) }
  })
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const app = server()
  app.listen(Number(process.env.PORT ?? 0),'127.0.0.1',()=>console.log('Domovoy port', app.address().port))
}
