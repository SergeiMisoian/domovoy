import { execFile } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { setTimeout as sleep } from 'node:timers/promises'
import { promisify } from 'node:util'

const [command, port = '38886'] = process.argv.slice(2)
if (!['--probe', '--reload'].includes(command) || !/^\d{1,5}$/.test(port)) throw Error('Expected --probe or --reload [port]')
const base = 'http://127.0.0.1:' + port + '/api/v1/plugins/domovoy/http/v1/'
const raw = readFileSync(0, 'utf8').trim()
let token
try { token = raw.startsWith('{') ? JSON.parse(raw).token : raw }
catch { throw Error('Invalid token input') }
if (typeof token !== 'string' || !token || /\s/.test(token)) throw Error('Pass the plugin token through stdin')
const headers = { 'x-bb-plugin-token': token }
const now = () => Math.round(performance.now())
async function health() {
  const response = await fetch(base + 'health', { headers, signal: AbortSignal.timeout(1500), redirect: 'error' })
  if (!response.ok) throw Error('HTTP ' + response.status)
  return (await response.json()).helper
}

function observe() {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(base.replace('http:', 'ws:') + 'stream', { headers })
    const timer = setTimeout(() => { reject(Error('WS snapshot timeout')); ws.close() }, 3000)
    const closed = new Promise((done) => ws.addEventListener('close', (event) => {
      clearTimeout(timer)
      reject(Error('WS closed before snapshot'))
      done({ code: event.code, at: now() })
    }))
    ws.addEventListener('error', () => reject(Error('WS connection failed')))
    let contract
    ws.addEventListener('message', ({ data }) => {
      let message
      try { message = JSON.parse(data) } catch { return }
      if (message.type === 'hello') contract = message.contract
      if (message.type === 'snapshot' && contract === 'domovoy.v1') {
        clearTimeout(timer)
        resolve({ contract, closed, close: () => ws.close(), at: now() })
      }
    })
  })
}

async function probe() {
  const unauth = await fetch(base + 'health', { signal: AbortSignal.timeout(3000), redirect: 'error' })
  await unauth.body?.cancel()
  const original = await health()
  const first = await observe()
  const report = { withoutHeader: unauth.status, contract: first.contract, pid: original.pid }
  if (unauth.status !== 401) process.exitCode = 1
  if (command === '--probe' || !original.pid) {
    first.close()
    if (!original.pid) process.exitCode = 1
    return report
  }
  const reload = promisify(execFile)('bb', ['plugin', 'reload', 'domovoy'], { timeout: 60000 })
    .then(() => true, () => false)
  const closed = await Promise.race([first.closed, sleep(60000, null, { ref: false })])
  if (!closed) { first.close(); throw Error('No WS close') }
  report.closeCode = closed.code
  const started = closed.at
  let next
  while (now() - started < 15000) {
    try { process.kill(original.pid, 0) }
    catch (error) { if (error.code === 'ESRCH') report.oldPidGoneMs ??= now() - started }
    try {
      const current = await health()
      if (!next) {
        next = await observe()
        report.newSnapshotMs = next.at - started
      }
      if (current.pid && current.pid !== original.pid && current.contract === first.contract) {
        report.helperMs ??= now() - started
        report.newPid = current.pid
      }
    } catch {}
    if (report.helperMs !== undefined && report.oldPidGoneMs !== undefined) break
    await sleep(100)
  }
  next?.close()
  report.reloadSucceeded = await reload
  if (!report.reloadSucceeded || report.closeCode !== 1012 || !(report.oldPidGoneMs <= 5000) ||
      !(report.newSnapshotMs <= 2000) || !(report.helperMs <= 8000)) process.exitCode = 1
  return report
}

try { console.log(JSON.stringify(await probe())) }
catch { console.error('Live bridge check failed. Check port, token, helper and server availability.'); process.exitCode = 1 }
