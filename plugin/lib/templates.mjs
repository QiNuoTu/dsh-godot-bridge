const name = /^[a-zA-Z][a-zA-Z0-9_]{0,47}$/
const token = /\{\{([a-zA-Z][a-zA-Z0-9_]{0,47})\}\}/g

function dictionary(value, kind) {
  if (!value || typeof value !== 'object' || Array.isArray(value)) throw new Error('Expected ' + kind + ' object')
  for (const key of Object.keys(value)) {
    if (!name.test(key) || ['i','constructor','prototype'].includes(key)) throw new Error('Invalid or reserved ' + kind + ' name: ' + key)
  }
  return value
}

function unexpected(step, allowed) {
  for (const k of Object.keys(step)) if (!allowed.includes(k)) throw new Error('Unexpected block option ' + k)
}

// Expand data only, with no expression interpreter. The caller validates all
// expanded actions and paths before touching the game or writing a plan.
export function expandSteps(plan) {
  const { steps, blocks = {}, parameters = {} } = plan
  if (!plan.blocks && !plan.parameters && !steps.some(s => 'use' in s || 'repeat' in s || 'steps' in s)) return steps
  dictionary(blocks,'block')
  dictionary(parameters,'parameter')
  const out = []
  let bytes = 0, work = 0, inserted = 0
  function apply(value, scope, field) {
    if (Array.isArray(value)) return value.map(x => apply(x,scope,field))
    if (value && typeof value === 'object') {
      return Object.fromEntries(Object.entries(value).map(([k,v])=>[k,apply(v,scope,k)]))
    }
    if (typeof value !== 'string' || !value.includes('{{')) return value
    const lookup = key => {
      if (!Object.hasOwn(scope,key)) throw new Error('Unknown parameter ' + key)
      const item = scope[key]
      inserted += Buffer.byteLength(JSON.stringify(item))
      if (inserted > 1048576) throw new Error('Expanded parameter budget exceeds 1 MiB')
      return item
    }
    const exact = /^\{\{([a-zA-Z][a-zA-Z0-9_]{0,47})\}\}$/.exec(value)
    if (exact) return structuredClone(lookup(exact[1]))
    if (field === 'code' || field === 'eval') throw new Error('Pass complete trusted code, never interpolate text into GDScript')
    return value.replace(token,(_,k)=>{
      const item=lookup(k)
      if (item && typeof item==='object') throw new Error('Use an exact placeholder to preserve structured data')
      return String(item)
    })
  }
  function expand(group, scope, chain, depth) {
    if (depth > 6) throw new Error('Nested test blocks exceed depth 6')
    if (!Array.isArray(group) || !group.length || group.length > 80) throw new Error('Expected 1–80 steps in a block')
    for (const step of group) {
      if (!step || typeof step !== 'object' || Array.isArray(step)) throw new Error('Invalid step in block')
      const count = Object.hasOwn(step,'repeat') ? apply(step.repeat,scope) : 1
      if (!Number.isInteger(count) || count < 1 || count > 20) throw new Error('repeat must be an integer from 1 to 20')
      for (let i=1; i<=count; i++) {
        if (++work > 800) throw new Error('Too many nested blocks')
        const env = 'repeat' in step ? {...scope,i} : scope
        if ('use' in step) {
          unexpected(step,['use','repeat','with'])
          if (typeof step.use !== 'string' || !Object.hasOwn(blocks,step.use)) throw new Error('Unknown block ' + step.use)
          if (chain.includes(step.use)) throw new Error('Recursive test block ' + step.use)
          const local=apply(dictionary(step.with ?? {},'parameter'),env)
          expand(blocks[step.use],{...env,...local},[...chain,step.use],depth+1)
        } else if ('steps' in step) {
          unexpected(step,['steps','repeat'])
          expand(step.steps,env,chain,depth+1)
        } else {
          const {repeat,...body}=step
          const item=apply(body,env)
          bytes += Buffer.byteLength(JSON.stringify(item))
          if (bytes > 1048576) throw new Error('Expanded steps exceed 1 MiB')
          out.push(item)
          if (out.length > 80) throw new Error('At most 80 expanded steps')
        }
      }
    }
  }
  expand(steps,parameters,[],0)
  return out
}
