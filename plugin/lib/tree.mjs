const snapshots = new WeakMap()

export function diff(before, current, limit) {
  const index = rows => new Map(rows.map(row => [row[0], row]))
  const old = index(before.rows)
  const added = [], removed = [], changed = []
  for (const row of current.rows) {
    const previous = old.get(row[0])
    if (!previous) added.push(row)
    else {
      old.delete(row[0])
      const changes = {}
      for (let i = 1; i < row.length; i++) {
        if (JSON.stringify(row[i]) !== JSON.stringify(previous[i])) {
          changes[current.columns[i]] = [previous[i], row[i]]
        }
      }
      if (Object.keys(changes).length) changed.push({ path: row[0], changes })
    }
  }
  removed.push(...old.keys())
  const total = added.length + removed.length + changed.length
  return {
    counts: { added: added.length, removed: removed.length, changed: changed.length },
    added: added.slice(0, limit), removed: removed.slice(0, limit), changed: changed.slice(0, limit),
    truncated: total > 0 && [added, removed, changed].some(group => group.length > limit),
  }
}

export function finishTree(rt, p, result) {
  if (!result?.success || !result.rows) return result
  const { snapshot, compare_to, format, diff_limit = 12 } = p
  if (snapshot || compare_to) {
    if (result.truncated || p.offset) throw new Error('Incomplete tree page. Narrow the subtree or raise limit before snapshot/diff.')
    if (!snapshots.has(rt)) snapshots.set(rt, new Map())
    const store = snapshots.get(rt)
    const key = JSON.stringify([rt.current?.project, result.root_path, result.max_depth, p.name, p.type, p.group, p.path, result.columns])
    const saved = { key, rows: result.rows }
    if (compare_to) {
      const previous = store.get(compare_to)
      if (!previous) throw new Error('Unknown scene snapshot: ' + compare_to)
      if (previous.key !== key) throw new Error('Use the same project, filters, root, depth and properties as the saved snapshot.')
      result.diff = diff(previous, result, diff_limit)
      delete result.rows
    }
    if (snapshot) {
      store.delete(snapshot)
      store.set(snapshot, saved)
      if (store.size > 8) store.delete(store.keys().next().value)
      result.snapshot = snapshot
      if (format === 'summary') delete result.rows
    }
  }
  if (format === 'objects' && result.rows) {
    result.nodes = result.rows.map(row => Object.fromEntries(result.columns.map((k, i) => [k, row[i]])))
    delete result.rows
  }
  if (format === 'summary') delete result.rows
  return result
}
