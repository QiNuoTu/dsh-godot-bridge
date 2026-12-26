// Paths never traverse prototypes or invoke methods. An array also allows a
// literal Dictionary key with a dot in its name.
export function fields(path = []) {
  const parts = Array.isArray(path) ? path : path.split('.')
  if (parts.length > 32 || parts.some(k => k === '')) throw new Error('Expected a nonempty path with at most 32 components')
  return parts
}

export function select(value, path) {
  for (const k of fields(path)) {
    if (value === null || typeof value !== 'object' || !Object.hasOwn(value, k) ||
        (Array.isArray(value) && !/^(0|[1-9]\d*)$/.test(k))) throw new Error('Missing field ' + JSON.stringify(k) + ' in path ' + JSON.stringify(path))
    value = value[k]
  }
  return value
}
