import { diff } from './tree.mjs'
import { checkAction } from './plan-actions.mjs'

export function contextOptions(rt, raw) {
  if (!raw) return null
  const p = raw === true ? {tree:true,performance:true} : raw
  let tree
  if (p.tree) {
    if (['offset','snapshot','compare_to','format'].some(k=>Object.hasOwn(p.tree,k))) throw new Error('failure_context.tree takes filters only')
    tree = {limit:300,diff_limit:8,...(p.tree === true ? {} : p.tree)}
    checkAction(rt,{command:'get_scene_tree',params:tree},false,true)
  }
  return { tree, watch:p.watch, performance:p.performance ?? true }
}

// Keep the baseline in this test only, separate from user-named snapshots.
export async function baseline(options,cmd) {
  if (!options?.tree) return
  try {
    const result = await cmd('get_scene_tree',options.tree)
    if (result.truncated) return {error:'Baseline truncated. Narrow failure_context.tree or raise limit.'}
    return result
  } catch (err) { return { error:err.message } }
}

export async function collectContext(options,before,cmd) {
  const out = {}
  const safe = async (command,params={})=>{
    try { return await cmd(command,params) } catch (err) { return {error:err.message} }
  }
  if (options.tree) {
    const after=await safe('get_scene_tree',options.tree)
    if (!before?.rows || !after.rows || after.truncated) {
      out.tree={error:before?.error || after.error || 'Incomplete comparison. Narrow failure_context.tree or raise limit.'}
    } else out.tree={ columns:after.columns, ...diff(before,after,options.tree.diff_limit) }
  }
  if (options.performance) out.performance=await safe('get_performance')
  if (options.watch) {
    out.watch=[]
    for (const p of options.watch) {
      const r=await safe('get_property',p)
      if (r.error) out.watch.push({...p,error:r.error})
      else {
        const text=JSON.stringify(r.value)
        out.watch.push({...p,...(text?.length>2048?{preview:text.slice(0,2048),truncated:true}:{value:r.value})})
      }
    }
  }
  return out
}

export function shortenContext(raw) {
  if (!raw || JSON.stringify(raw).length <= 3200) return raw
  const {tree,performance,watch}=raw
  return {
    truncated:true,
    ...(tree && {tree:{counts:tree.counts,error:tree.error}}),
    ...(performance && {performance}),
    ...(watch && {watch:watch.slice(0,6).map(x=>JSON.stringify(x).length<=300 ? x : {property:x.property,preview:JSON.stringify(x).slice(0,120)})}),
  }
}
