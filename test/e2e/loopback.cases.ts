import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { once } from 'node:events'
import { createServer } from 'node:http'
import type { Duplex } from 'node:stream'
import { setTimeout as sleep } from 'node:timers/promises'
import { createFakePluginHost } from '@get-bb/plugin-sdk/testing'
import plugin from '../../server.ts'
import { CONTRACT, ServerMessage, TOKEN_HEADER } from '../../src/contract/v1.ts'
import { FakeBb } from '../../src/demo/fake-bb.ts'
import { PLUGIN_ID } from '../../src/shared/brand.ts'
import { evidenceFile } from './criteria.ts'
import { TOKEN } from './harness.ts'

const criterion = evidenceFile(import.meta.filename)

function frame(opcode: number, body: Buffer): Buffer {
  assert.ok(body.length < 65536)
  const length = body.length < 126 ? [body.length] : [126, body.length >> 8, body.length & 255]
  return Buffer.concat([Buffer.from([128 | opcode, ...length]), body])
}

criterion('P0-26', 'real loopback WS upgrade, plugin token, snapshot, ping, model patch and 1012', async ({ note }) => {
  const fake = new FakeBb()
  const host = createFakePluginHost({ pluginId: PLUGIN_ID, settings: { enabled: false }, sdk: fake.sdk as never })
  await plugin(host.bb)
  fake.deliver = (event, payload) => host.harness.behavior.emitThreadEvent(event as never, payload as never)
  const service = host.harness.behavior.runService('model')
  const server = createServer()
  const peers = new Set<Duplex>()
  const issues: string[] = []
  let disposed = false
  let pumping: NodeJS.Timeout | undefined
  server.on('upgrade', async (request, peer) => {
    peers.add(peer)
    peer.on('close', () => peers.delete(peer))
    peer.on('error', (error) => issues.push(error.message))
    try {
      const key = request.headers['sec-websocket-key']
      assert.ok(key)
      const accept = createHash('sha1').update(key + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest('base64')
      const session = await host.harness.behavior.experimental_openWebSocket(request.url!, {
        headers: { [TOKEN_HEADER]: String(request.headers[TOKEN_HEADER] ?? '') },
      })
      peer.write(['HTTP/1.1 101 Switching Protocols', 'Upgrade: websocket', 'Connection: Upgrade',
        'Sec-WebSocket-Accept: ' + accept, '', ''].join('\r\n'))
      let pending = Buffer.alloc(0)
      let offset = 0
      peer.on('data', (chunk: Buffer) => {
        pending = Buffer.concat([pending, chunk])
        while (pending.length >= 6) {
          const length = pending[1]! & 127
          if (length >= 126 || !(pending[1]! & 128) || pending[0] !== 129) return peer.end()
          if (pending.length < 6 + length) return
          const body = pending.subarray(6, 6 + length)
          for (let i = 0; i < body.length; i++) body[i] = body[i]! ^ pending[2 + (i % 4)]!
          pending = pending.subarray(6 + length)
          void session.receive(body.toString()).catch((error: unknown) => issues.push(String(error)))
        }
      })
      const pump = setInterval(() => {
        while (offset < session.sent.length) peer.write(frame(1, Buffer.from(session.sent[offset++]!)))
        const close = session.closeCalls[0]
        if (close) {
          clearInterval(pump)
          const status = Buffer.alloc(2)
          status.writeUInt16BE(close.code ?? 1000)
          peer.end(frame(8, status))
        }
      }, 10)
      pumping = pump
      peer.once('close', () => clearInterval(pump))
    } catch (error) {
      issues.push(String(error))
      peer.destroy()
    }
  })
  try {
    server.listen(0, '127.0.0.1')
    await once(server, 'listening')
    const address = server.address()
    assert.ok(address && typeof address !== 'string')
    const url = 'ws://127.0.0.1:' + address.port + '/v1/stream'
    const connect = (token: string) => {
      const client = new WebSocket(url, { headers: { [TOKEN_HEADER]: token } } as unknown as string[])
      const frames: ServerMessage[] = []
      const closed = new Promise<number>((resolve) => client.addEventListener('close', (event) => resolve(event.code)))
      client.addEventListener('message', ({ data }) => {
        try { frames.push(ServerMessage.parse(JSON.parse(String(data)))) }
        catch (error) { issues.push(String(error)) }
      })
      client.addEventListener('error', () => issues.push('client transport error'))
      return { client, frames, closed }
    }
    const blocked = connect('wrong')
    const closeCode = async (closed: Promise<number>) =>
      Promise.race([closed, sleep(5_000, -1, { ref: false })])
    assert.equal(await closeCode(blocked.closed), 1008)
    assert.equal(blocked.frames.length, 0)
    const { client, frames, closed } = connect(TOKEN)
    async function waitFor(type: ServerMessage['type']) {
      const deadline = performance.now() + 10_000
      while (!issues.length && !frames.some((m) => m.type === type) && performance.now() < deadline) await sleep(20)
      assert.deepEqual(issues, [])
      assert.ok(frames.some((m) => m.type === type), 'missing ' + type)
    }
    await waitFor('snapshot')
    const hello = frames[0]
    assert.ok(hello?.type === 'hello' && hello.contract === CONTRACT)
    client.send(JSON.stringify({ type: 'ping', at: 101 }))
    await waitFor('pong')
    assert.ok(frames.some((m) => m.type === 'pong' && m.at === 101))
    await fake.spawn({ id: 'thr_network', status: 'active', title: 'Проба' })
    await waitFor('patch')
    assert.ok(frames.some((m) => m.type === 'patch' && m.rev > hello.rev))
    service.controller.abort()
    await service.done
    await host.harness.lifecycle.dispose()
    disposed = true
    assert.equal(await closeCode(closed), 1012)
    assert.deepEqual(issues, [])
    note(frames.map((m) => m.type).join(' → ') + ' → 1012')
  } finally {
    clearInterval(pumping)
    for (const peer of peers) peer.destroy()
    server.close()
    if (!disposed) {
      service.controller.abort()
      await host.harness.lifecycle.dispose()
    }
  }
}, { timeout: 35_000 })
