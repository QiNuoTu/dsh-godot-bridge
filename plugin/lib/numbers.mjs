export function numeric(v) {
  return Number.isFinite(v) || int64(v) !== null
}

export function order(a, b) {
  const left = int64(a) ?? a, right = int64(b) ?? b
  return left < right ? -1 : left > right ? 1 : 0
}

// JSON-RPC clients may already have rounded numeric literals on input.
// Never convert that rounded Number to a plausible-looking ID.
const decimal = /^-?(?:0|[1-9]\d{0,18})$/
export function int64(value) {
  if (Number.isSafeInteger(value)) return BigInt(value)
  if (typeof value !== 'string' || !decimal.test(value)) return null
  const i = BigInt(value)
  return BigInt.asIntN(64, i) === i ? i : null
}

export function checkNumbers(value, depth = 0) {
  if (depth > 96) throw new Error('Input nested too deeply')
  if (typeof value === 'number' && (!Number.isFinite(value) || (Number.isInteger(value) && !Number.isSafeInteger(value)))) {
    throw new Error('Unsafe numeric input. Use an exact decimal string for a 64-bit integer, or {"$int64":"…"} for typed command parameters.')
  }
  if (!value || typeof value !== 'object') return
  if (Object.hasOwn(value, '$int64') && Object.keys(value).length === 1 &&
      (typeof value.$int64 !== 'string' || int64(value.$int64) === null)) {
    throw new Error('$int64 requires a signed 64-bit decimal string')
  }
  for (const item of Object.values(value)) checkNumbers(item, depth + 1)
}

// For JSON stored on disk, V8 exposes the literal even if Number has rounded it.
// The runtime wire is protected earlier, by the engine's writer.
export function parseExact(data) {
  if (!/\d{16}/.test(data)) return JSON.parse(data)
  return JSON.parse(data, (_, v, context) => {
    if (typeof v !== 'number' || !Number.isInteger(v) || Number.isSafeInteger(v)) return v
    if (!context?.source) throw new Error('Cannot recover an unsafe JSON integer. Use Node with JSON.parse source support.')
    return /^-?\d+$/.test(context.source) ? context.source : v
  })
}
