import { isDeepStrictEqual } from 'node:util'
import { int64, numeric, order } from './numbers.mjs'
import { fields, select } from './fields.mjs'
import { validateCondition } from './plan-actions.mjs'

const numericOps = ['gt','gte','lt','lte','between','approx']
const relativeOps = ['changed','delta','increased','decreased','eq','ne','approx']
const has = (x,k) => Object.hasOwn(x,k)

export function checkAssertion(a, variables) {
  if (a.path) fields(a.path)
  if (a.from_path) fields(a.from_path)
  const remote = a.node_path && !a.from
  if (a.eval && (a.from || a.node_path)) throw new Error('Choose eval, from or node_path')
  if (a.from && !variables.has(a.from)) throw new Error('Unknown saved value ' + a.from)
  if (remote) {
    if (['delta','increased','decreased'].includes(a.op) || a.from_path) throw new Error('Provide a prior step name in the from field')
    validateCondition(a)
    return
  }
  if (!a.eval && !a.from) throw new Error('An assertion requires node_path, eval or a from field')
  if (['exists','timeout_ms','stable_frames','pause_on_match','frame_type','freeze'].some(k=>has(a,k))) {
    throw new Error('Saved and eval assertions compare immediately. Use wait_for first.')
  }
  if (a.node_path) {
    if (!a.property || !relativeOps.includes(a.op ?? 'eq')) throw new Error('Relative assertion needs a property and supported comparison')
    if (a.op === 'delta' && !numeric(a.value)) throw new Error('delta requires a numeric value')
    if (a.op !== 'delta' && has(a,'value')) throw new Error('Relative assertions use from as baseline. Only delta takes an additional value.')
    if (a.op !== 'approx' && (a.tolerance != null || a.relative_tolerance != null)) throw new Error('Tolerances require op:approx')
    return
  }
  if (a.property || a.from_path) throw new Error('property and from_path require a relative node assertion')
  if (['delta','increased','decreased','changed'].includes(a.op)) throw new Error('Relative assertions need node_path, property and a from field')
  validateCondition({...a, node_path:'local', property:'local'})
}

// Keep identifiers out of floating point arithmetic, including delta checks
// where adjacent values would otherwise be indistinguishable.
export function matches(a, actual, expected = a.value) {
  const op=a.op ?? 'eq'
  if (expected && typeof expected==='object' && !a.node_path) expected=normalizeIntMarkers(expected)
  if (op === 'eq') return isDeepStrictEqual(actual, expected)
  if (op === 'changed' || op === 'ne') return !isDeepStrictEqual(actual, expected)
  if (op === 'contains') {
    if (Array.isArray(actual)) return actual.some(x=>isDeepStrictEqual(x,expected))
    if (typeof actual === 'string') return actual.includes(String(expected))
    return !!(actual && typeof actual === 'object' && Object.hasOwn(actual, String(expected)))
  }
  if (!numeric(actual)) return false
  if (op === 'between') return order(actual,a.min)>=0 && order(actual,a.max)<=0
  if (!numeric(expected)) return false
  if (op === 'delta') {
    const ints=[actual,expected,a.value].map(int64)
    if (ints.every(x=>x!==null)) return ints[0]-ints[1]===ints[2]
    return [actual,expected,a.value].every(Number.isFinite) && Math.abs(actual-expected-a.value)<=1e-7
  }
  if (op==='approx') {
    if (!Number.isFinite(actual) || !Number.isFinite(expected)) return false
    return Math.abs(actual-expected)<=Math.max(a.tolerance ?? 1e-6,Math.abs(expected)*(a.relative_tolerance ?? 0))
  }
  if (op==='increased') return order(actual,expected)>0
  if (op==='decreased') return order(actual,expected)<0
  if (!numericOps.includes(op)) return false
  const cmp=order(actual,expected)
  return {gt:cmp>0,gte:cmp>=0,lt:cmp<0,lte:cmp<=0}[op]
}

function normalizeIntMarkers(v) {
  if (!v || typeof v!=='object') return v
  if (Array.isArray(v)) return v.map(normalizeIntMarkers)
  if (Object.keys(v).length===1 && has(v,'$int64')) {
    const n=Number(v.$int64)
    return Number.isSafeInteger(n) ? n : v.$int64
  }
  return Object.fromEntries(Object.entries(v).map(([k,value])=>[k,normalizeIntMarkers(value)]))
}

export async function assertValue(a,variables,cmd,failed) {
  if (a.node_path && !a.from) return cmd('wait_for',{timeout_ms:a.op==='changed'?3000:1,...a})
  let value, expected = a.value
  if (a.node_path) {
    const result=await cmd('get_property',{node_path:a.node_path,property:a.property})
    if (failed(result)) return result
    value=result.value
    expected=select(variables.get(a.from),a.from_path)
  } else if (a.eval) {
    const result=await cmd('eval',{code:a.eval})
    if (failed(result)) return result
    value=result.result
  } else value=variables.get(a.from)
  const actual=select(value,a.path)
  if (matches(a,actual,expected)) return {success:true, value:actual}
  return {success:false,value:actual,...(a.node_path && {before:expected}),error:'Assertion failed ('+(a.op??'eq')+')'}
}
