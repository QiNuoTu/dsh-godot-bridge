// 进程内长连接桥：把「每条命令 spawn 一个 node 进程」换成复用一条 socket。
//
// 这里用一个本地 TCP 服务器冒充游戏内的 McpInteractionServer，锁住四件
// 一旦出错就会静默污染数据的事：
//
//   1. 连接复用——多次命令只建立一次连接（否则等于没提速）；
//   2. 串行——服务端一次只处理一条（它用 _busy 拒绝并发），客户端必须排队；
//   3. id 匹配——超时请求的迟到响应不能串到下一请求上；
//   4. 失败语义——「没送出去」返回 null 可安全降级 spawn；「已送出后超时/
//      断线」必须返回错误，绝不能让上层重发一条有副作用的命令。
//
// 运行：node --test scripts/test/bridge.test.mjs

import { test } from 'node:test'
import assert from 'node:assert/strict'
import net from 'node:net'
import { createBridge } from '../../plugin/lib/bridge.mjs'

/** 启动一个假服务端；handler(req, socket) 决定怎么回。 */
function mockServer(handler) {
  const sockets = []
  const server = net.createServer((socket) => {
    sockets.push(socket)
    let buffer = ''
    socket.setEncoding('utf8')
    socket.on('error', () => {})
    socket.on('data', (chunk) => {
      buffer += chunk
      for (;;) {
        const index = buffer.indexOf('\n')
        if (index < 0) break
        const line = buffer.slice(0, index)
        buffer = buffer.slice(index + 1)
        if (line.trim().length === 0) continue
        handler(JSON.parse(line), socket)
      }
    })
  })
  return new Promise((resolve) => {
    server.listen(0, '127.0.0.1', () => {
      resolve({
        port: server.address().port,
        server,
        sockets,
        close() {
          for (const s of sockets) { try { s.destroy() } catch (e) {} }
          return new Promise((done) => server.close(done))
        },
      })
    })
  })
}

const echo = (extra) => (req, socket) => {
  socket.write(JSON.stringify(Object.assign({ id: req.id, ok: true }, extra(req))) + '\n')
}

test('复用一条连接：多次命令只建立一次', async () => {
  const mock = await mockServer(echo((req) => ({ value: req.command })))
  const bridge = createBridge()
  try {
    for (let i = 0; i < 5; i++) {
      const res = await bridge.send(mock.port, 'get_performance', {}, 2000)
      assert.equal(res.ok, true)
      assert.equal(res.value, 'get_performance')
    }
    assert.equal(mock.sockets.length, 1, '5 条命令应共用 1 条连接')
  } finally {
    bridge.closeAll()
    await mock.close()
  }
})

test('同一端口串行：服务端一次只收到一条', async () => {
  let inFlight = 0
  let maxInFlight = 0
  const mock = await mockServer((req, socket) => {
    inFlight += 1
    maxInFlight = Math.max(maxInFlight, inFlight)
    setTimeout(() => {
      inFlight -= 1
      socket.write(JSON.stringify({ id: req.id, ok: true }) + '\n')
    }, 20)
  })
  const bridge = createBridge()
  try {
    await Promise.all([
      bridge.send(mock.port, 'a', {}, 2000),
      bridge.send(mock.port, 'b', {}, 2000),
      bridge.send(mock.port, 'c', {}, 2000),
    ])
    assert.equal(maxInFlight, 1, '服务端用 _busy 拒绝并发，客户端必须排队')
  } finally {
    bridge.closeAll()
    await mock.close()
  }
})

test('id 匹配：超时请求的迟到响应不会串到下一请求', async () => {
  const mock = await mockServer((req, socket) => {
    if (req.command === 'slow') {
      // 故意慢于客户端的超时，制造一条「迟到响应」
      setTimeout(() => socket.write(JSON.stringify({ id: req.id, which: 'slow' }) + '\n'), 60)
      return
    }
    setTimeout(() => socket.write(JSON.stringify({ id: req.id, which: 'fast' }) + '\n'), 5)
  })
  const bridge = createBridge()
  try {
    const slow = await bridge.send(mock.port, 'slow', {}, 20)
    assert.match(String(slow.error), /timeout/, '慢命令应报超时，且不是 null（已送出，不可重发）')

    const fast = await bridge.send(mock.port, 'fast', {}, 2000)
    assert.equal(fast.which, 'fast', '迟到的 slow 响应不能冒充 fast 的结果')
  } finally {
    bridge.closeAll()
    await mock.close()
  }
})

test('连接失败返回 null（可安全降级 spawn）', async () => {
  const bridge = createBridge({ connectTimeoutMs: 300 })
  try {
    // 拿一个刚关闭的端口，连接必然被拒
    const mock = await mockServer(() => {})
    const port = mock.port
    await mock.close()
    const res = await bridge.send(port, 'get_performance', {}, 1000)
    assert.equal(res, null, '连接层没送出去 → null，上层可重试')
  } finally {
    bridge.closeAll()
  }
})

test('断线：已发出的请求报连接丢失，不触发重发', async () => {
  const mock = await mockServer((req, socket) => {
    socket.destroy() // 收到请求就掐断
  })
  const bridge = createBridge()
  try {
    const res = await bridge.send(mock.port, 'eval', { code: 'x' }, 2000)
    assert.ok(res, '已送出的请求不能返回 null')
    assert.match(String(res.error), /connection lost/)
  } finally {
    bridge.closeAll()
    await mock.close()
  }
})

test('取消信号：未发出的请求被移除并返回 null', async () => {
  const mock = await mockServer((req, socket) => {
    setTimeout(() => socket.write(JSON.stringify({ id: req.id, ok: true }) + '\n'), 40)
  })
  const bridge = createBridge()
  const controller = new AbortController()
  try {
    const first = bridge.send(mock.port, 'a', {}, 2000)
    const second = bridge.send(mock.port, 'b', {}, 2000, controller.signal)
    controller.abort()
    assert.equal(await second, null, '排队中的请求被取消 → null')
    assert.equal((await first).ok, true, '在途请求不受影响')
  } finally {
    bridge.closeAll()
    await mock.close()
  }
})

test('往返延迟在毫秒级（不是每条命令一个进程）', async () => {
  const mock = await mockServer(echo(() => ({})))
  const bridge = createBridge()
  try {
    await bridge.send(mock.port, 'warmup', {}, 2000)
    const started = Date.now()
    const rounds = 50
    for (let i = 0; i < rounds; i++) await bridge.send(mock.port, 'get_performance', {}, 2000)
    const perCall = (Date.now() - started) / rounds
    assert.ok(perCall < 20, '本地环回每条应在 20ms 内，实际 ' + perCall.toFixed(1) + 'ms')
  } finally {
    bridge.closeAll()
    await mock.close()
  }
})

test('服务端断开后自动重连', async () => {
  let conn = 0
  const mock = await mockServer((req, socket) => {
    socket.write(JSON.stringify({ id: req.id, conn: conn }) + '\n')
  })
  const bridge = createBridge()
  try {
    const first = await bridge.send(mock.port, 'a', {}, 2000)
    conn = 2
    // 模拟服务端重启：掐掉当前连接
    for (const s of mock.sockets) s.destroy()
    // 等 close 事件传播
    await new Promise((r) => setTimeout(r, 30))
    const second = await bridge.send(mock.port, 'b', {}, 2000)
    assert.notEqual(second, null, '应重新建立连接而不是永久失败')
    assert.equal(mock.sockets.length, 2, '应新建了连接')
    assert.equal(first.conn, 0)
  } finally {
    bridge.closeAll()
    await mock.close()
  }
})
