/**
 * godot-bridge — 进程内 TCP 桥（长连接）
 * =======================================
 * 旧实现每条命令 spawn 一个 `node -e` 子进程：连上、发一行、打印、退出。
 * 那 0.6–0.9s 的"固定延迟"里绝大部分是 Node 冷启动与进程创建，TCP 往返
 * 本身只有微秒级。这里改成在插件进程内维持一条 socket，按 `id` 匹配响应。
 *
 * 与游戏内 autoload 的约定（见 mcp_interaction_server.gd）：
 *   - 请求是一行 JSON `{command, params, id}`，响应是一行 JSON，回显 `id`；
 *   - 一条连接上服务端**串行**处理（`_busy`），并发请求会被回 busy 错误，
 *     因此本客户端用队列把同一端口的请求串起来；
 *   - 服务端只保留最后一个连接（新连接会踢掉旧的），所以不要为同一端口
 *     同时开两条连接——本模块每个端口只保留一条。
 *
 * 失败语义（决定上层是否降级到 spawn）：
 *   - 连接建立失败 / 未发出的请求被中断 → resolve(null)，上层可安全重发；
 *   - 请求已发出后超时或断线       → resolve({error})，**不可**重发，
 *     否则一条有副作用的命令会被执行两次。
 */

import net from 'node:net'

const CONNECT_TIMEOUT_MS = 2000
const MAX_PORTS = 4

/** 一条到某个端口的连接：单在途请求 + 队列。 */
class Connection {
  constructor(port, socket, onClosed) {
    this.port = port
    this.socket = socket
    this.onClosed = onClosed
    this.buffer = ''
    this.queue = []
    this.current = null
    this.closed = false
    this.seq = 0

    socket.setEncoding('utf8')
    try { socket.setNoDelay(true) } catch (e) {}
    socket.on('data', (chunk) => this.onData(chunk))
    socket.on('error', () => this.fail())
    socket.on('close', () => this.fail())
  }

  onData(chunk) {
    this.buffer += chunk
    for (;;) {
      const index = this.buffer.indexOf('\n')
      if (index < 0) break
      const line = this.buffer.slice(0, index).trim()
      this.buffer = this.buffer.slice(index + 1)
      if (line.length === 0) continue
      let payload
      try {
        payload = JSON.parse(line)
      } catch (e) {
        continue
      }
      this.settle(payload)
    }
  }

  /**
   * 结算在途请求。id 不匹配的响应直接丢弃：那是已超时请求的迟到响应，
   * 若当成当前请求的结果，会把两条命令的结果串位。
   */
  settle(payload) {
    const current = this.current
    if (!current) return
    if (payload && payload.id !== undefined && current.id !== null && payload.id !== current.id) return
    this.current = null
    if (current.timer) clearTimeout(current.timer)
    if (current.cleanup) current.cleanup()
    current.resolve(payload)
    this.pump()
  }

  pump() {
    if (this.closed || this.current !== null || this.queue.length === 0) return
    const job = this.queue.shift()
    const id = ++this.seq
    job.id = id
    this.current = job
    job.timer = setTimeout(() => {
      if (this.current !== job) return
      this.current = null
      if (job.cleanup) job.cleanup()
      job.resolve({ error: 'bridge timeout' })
      this.pump()
    }, job.timeoutMs)
    try {
      this.socket.write(JSON.stringify({ command: job.command, params: job.params, id: id }) + '\n')
    } catch (e) {
      this.current = null
      clearTimeout(job.timer)
      if (job.cleanup) job.cleanup()
      job.resolve({ error: 'bridge write failed: ' + String((e && e.message) || e) })
      this.pump()
    }
  }

  request(command, params, timeoutMs, signal) {
    return new Promise((resolve) => {
      if (this.closed) {
        resolve(null)
        return
      }
      const job = { command: command, params: params, timeoutMs: timeoutMs, id: null, timer: null, resolve: resolve }
      if (signal) {
        if (signal.aborted) {
          resolve(null)
          return
        }
        const onAbort = () => {
          const index = this.queue.indexOf(job)
          if (index >= 0) {
            this.queue.splice(index, 1)
            resolve(null)
            return
          }
          if (this.current === job) {
            // 已发出无法撤回服务端的执行，只能停止等待；迟到响应按 id 丢弃。
            this.current = null
            if (job.timer) clearTimeout(job.timer)
            resolve(null)
            this.pump()
          }
        }
        signal.addEventListener('abort', onAbort, { once: true })
        job.cleanup = () => signal.removeEventListener('abort', onAbort)
      }
      this.queue.push(job)
      this.pump()
    })
  }

  /**
   * 连接失效。**已发出**的请求不能降级重发（可能已执行），只报连接丢失；
   * 队列里尚未发出的请求 resolve(null)，上层可安全地退回 spawn 重试。
   */
  fail() {
    if (this.closed) return
    this.closed = true
    try { this.socket.destroy() } catch (e) {}
    if (this.current !== null) {
      const current = this.current
      this.current = null
      if (current.timer) clearTimeout(current.timer)
      if (current.cleanup) current.cleanup()
      current.resolve({ error: 'bridge connection lost while waiting for the response' })
    }
    for (const job of this.queue.splice(0)) {
      if (job.cleanup) job.cleanup()
      job.resolve(null)
    }
    if (this.onClosed) this.onClosed(this.port, this)
  }

  close() {
    this.fail()
  }
}

/**
 * 创建一个进程内桥客户端。
 *
 * @param {object} [opts] { connect, connectTimeoutMs }
 *   connect 可注入以便测试；默认 net.connect 到 127.0.0.1:<port>。
 */
export function createBridge(opts) {
  const options = opts || {}
  const connectImpl = typeof options.connect === 'function'
    ? options.connect
    : function (port) { return net.connect({ host: '127.0.0.1', port: port }) }
  const connectTimeoutMs = Number.isFinite(options.connectTimeoutMs)
    ? options.connectTimeoutMs
    : CONNECT_TIMEOUT_MS

  const connections = new Map()
  /** 正在建立中的连接。并发首次调用若不共享它，会各开一条 socket，
   *  而服务端只保留最后一条——前面的请求会静默丢失。 */
  const opening = new Map()

  function open(port) {
    return new Promise((resolve, reject) => {
      let socket
      try {
        socket = connectImpl(port)
      } catch (e) {
        reject(e)
        return
      }
      let settled = false
      const timer = setTimeout(function () {
        if (settled) return
        settled = true
        try { socket.destroy() } catch (e) {}
        reject(new Error('bridge connect timeout'))
      }, connectTimeoutMs)
      socket.once('connect', function () {
        if (settled) return
        settled = true
        clearTimeout(timer)
        socket.removeAllListeners('error')
        const conn = new Connection(port, socket, function (closedPort, closedConn) {
          if (connections.get(closedPort) === closedConn) connections.delete(closedPort)
        })
        resolve(conn)
      })
      socket.once('error', function (err) {
        if (settled) return
        settled = true
        clearTimeout(timer)
        reject(err)
      })
    })
  }

  async function ensure(port) {
    const existing = connections.get(port)
    if (existing && !existing.closed) return existing
    connections.delete(port)
    const inFlight = opening.get(port)
    if (inFlight) return await inFlight

    const task = (async function () {
      let conn
      try {
        conn = await open(port)
      } catch (e) {
        return null
      }
      connections.set(port, conn)
      // 只保留少量端口连接（多项目并行时），超出关最旧的。
      if (connections.size > MAX_PORTS) {
        for (const key of connections.keys()) {
          if (key === port) continue
          try { connections.get(key).close() } catch (e) {}
          connections.delete(key)
          break
        }
      }
      return conn
    })()
    opening.set(port, task)
    try {
      return await task
    } finally {
      opening.delete(port)
    }
  }

  return {
    /**
     * 发一条命令。
     *
     * @param {number} port          交互服务器端口
     * @param {string} command       命令名
     * @param {object} params        参数
     * @param {number} timeoutMs     等待响应的上限
     * @param {AbortSignal} [signal] 取消信号
     * @returns {Promise<object|null>} 响应对象；null 表示连接层未成功送出，
     *   调用方可以安全地退回 spawn 路径重试。
     */
    async send(port, command, params, timeoutMs, signal) {
      const conn = await ensure(port)
      if (conn === null) return null
      const result = await conn.request(command, params, timeoutMs, signal)
      if (result === null) connections.delete(port)
      return result
    },

    /** 主动断开某个端口（例如实例被停止或换端口）。 */
    close(port) {
      const conn = connections.get(port)
      if (!conn) return
      connections.delete(port)
      try { conn.close() } catch (e) {}
    },

    /** 插件卸载时断开全部连接。 */
    closeAll() {
      for (const conn of connections.values()) {
        try { conn.close() } catch (e) {}
      }
      connections.clear()
    },

    /** 诊断：当前持有连接的端口。 */
    ports() {
      return Array.from(connections.keys())
    },
  }
}
