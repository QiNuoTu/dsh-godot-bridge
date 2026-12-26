// 校验 Godot Movie Maker 写出的 AVI：读 RIFF/avih 与尾部 idx1，确认录像真的封装完成。
import { open } from 'node:fs/promises'

export async function inspectMovie(file, meta = {}) {
  const info = { ...meta, finalized: false }
  let fd
  try {
    fd = await open(file, 'r')
    const stat = await fd.stat()
    info.bytes = stat.size
    const bytes = Buffer.alloc(Math.min(4096, stat.size))
    if (bytes.length > 0) await fd.read(bytes, 0, bytes.length, 0)
    const header = bytes.indexOf('avih')
    if (header >= 0 && header < 4000 && bytes.length >= 64 && bytes.toString('ascii', 0, 4) === 'RIFF' && bytes.toString('ascii', 8, 12) === 'AVI ') {
      info.frames = bytes.readUInt32LE(header + 24)
      info.width = bytes.readUInt32LE(header + 40)
      info.height = bytes.readUInt32LE(header + 44)
      const micro = bytes.readUInt32LE(header + 8)
      if (micro > 0) info.actual_fps = Number((1e6 / micro).toFixed(2))
      const tailLen = Math.min(stat.size, 8 + (meta.max_frames || 0) * 48 + 4096)
      const tail = Buffer.alloc(tailLen)
      await fd.read(tail, 0, tail.length, Math.max(0, stat.size - tail.length))
      const index = tail.lastIndexOf('idx1')
      if (index >= 0 && index + 8 <= tail.length && index + 8 + tail.readUInt32LE(index + 4) === tail.length) {
        let frames = 0
        for (let p = index + 8; p + 16 <= tail.length; p += 16) {
          if (tail.toString('ascii', p, p + 2) === '00') frames++
        }
        info.finalized = info.frames > 0 && frames === info.frames
        info.idx_frames = frames
      }
    }
  } catch (e) {
    info.error = String((e && e.message) || e)
  } finally {
    try { await fd?.close() } catch (e) {}
  }
  return info
}
