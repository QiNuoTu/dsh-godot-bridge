/**
 * godot-bridge — 工具定义：运行时交互工具（2 个）
 * ===============================================
 * 描述文本按原样保留（模型看到的能力说明不能变），这里只做聚合。
 * 所有横切关注点（参数形状转换、lossless-JSON 清洗、运行时前置检查、
 * 异常兜底）由 lib/tool-wrapper.mjs 的 defineTool 统一承担。
 */

import { existsSync } from 'node:fs'
import { classifyProbe, evalTimeoutResult } from '../debug-guard.mjs'
import { COMMANDS, GODOT_PATH_GUIDANCE, HEADLESS_OPS, PORT } from '../lib/constants.mjs'
import {
  getSection,
  inputEventObject,
  keyToGodotKeycode,
  removeSectionKey,
  serializeGodotValue,
  setSectionKey,
} from '../lib/godot-format.mjs'
import { engineWriter, godot, setGodot } from '../lib/state.mjs'

/**
 * @param {Function} defineTool 由 makeDefineTool(rt) 生成
 * @param {object}   rt         createRuntime() 的能力集合
 * @returns {Array}  官方工具定义数组
 */
export function createInteractionTools(defineTool, rt) {
  return [
    defineTool({
      name: 'godot_command',
      description: 'Send one command to the running Godot game via its in-game interaction server (McpInteractionServer autoload; default port 9090, routed to the port of the instance most recently launched/adopted by godot_run_project when one is active). If no game is answering, this tool automatically starts the derivable Godot project (workspace project.godot or project_path) first — with the autoload auto-installed — and waits for the server, then sends the command; pass project_path when the project is not the session workspace. Returns the game response JSON verbatim. Core commands: get_scene_tree (scene graph), get_ui_elements (visible UI with positions), screenshot (PNG base64), eval (run GDScript, return value), get_property / set_property / call_method / get_node_info (inspect & mutate nodes), click / key_press / key_hold / key_release / mouse_move / scroll (input), play_animation / tween_property, get_performance, pause, change_scene, instantiate_scene, remove_node, connect_signal / emit_signal / await_signal, raycast, spawn_node, serialize_state, and more. Do NOT launch Godot via pwsh/bash (the file sandbox blocks its user:// log writes and crashes it, signal 11); use godot_run_project, which spawns Godot via the unconfined subprocess service.',
      required: ['command'],
      properties: {
        command: { type: 'string', enum: COMMANDS, description: 'Command to execute in the game' },
        params: { type: 'object', additionalProperties: true, description: 'Command parameters as documented for that command (node_path, property, code, x/y, etc.)' },
        timeout_ms: { type: 'number', description: 'Timeout in ms (default 15000; async commands like screenshot/eval/await_signal may need more)' },
        project_path: { type: 'string', description: 'Godot project path to start when no game is running (default: session workspace if it holds project.godot)' },
      },
      timeoutMs: 60000,
      runtime: true,
      async execute(args, exec) {
        const command = String(args.command)
        const timeoutMs = args.timeout_ms || 15000
        const params = args.params || {}

        // await_signal 是两段式的，且**由调用方决定何时取结果**：
        //   1) godot_command(await_signal, {node_path, signal_name, timeout})
        //        -> { pending: true, token }
        //   2) 施加动作（另一条命令，可以是并发的）
        //   3) godot_command(await_signal_poll, {token})
        //        -> { pending: false, received: true|false, timeout? }
        // 客户端**不**自动轮询：那样会把工具调用整个占住，并发触发的命令
        // 反而会被单连接服务器互相踢掉，最后拿到 expired。等待权交给调用方。
        const resp = await rt.runGameCommand(command, params, timeoutMs, exec.signal)
        if (resp && typeof resp.error === 'string' && /timeout|timed out/i.test(resp.error)) {
          const trapped = rt.debuggerTrapResult(command)
          if (trapped !== null) return trapped
          return evalTimeoutResult(command, timeoutMs)
        }
        if (command === 'eval' && resp && resp.diagnosis === 'debugger-trap') {
          resp.next = 'eval is disabled on an instance started with debug:true; use godot_run_headless --script, or restart without debug:true.'
        }
        if (command === 'await_signal' && resp && resp.pending === true) {
          resp.next = 'Listener registered. Trigger the action with another godot_command, then read the result with godot_command(await_signal_poll, {token: "' + resp.token + '"}). Poll before the timeout elapses.'
        }
        return resp
      },
    }),

    defineTool({
      name: 'godot_screenshot',
      description: 'Capture the current game viewport as a PNG. Returns { success, width, height, data } where data is the base64-encoded PNG. Save and decode it to view the game state. If no game is answering, automatically starts the derivable Godot project first (same behavior as godot_command).',
      properties: {
        project_path: { type: 'string', description: 'Godot project path to start when no game is running (default: session workspace if it holds project.godot)' },
      },
      timeoutMs: 60000,
      runtime: true,
      async execute(args, exec) {
        const resp = await rt.runGameCommand('screenshot', {}, 20000, exec.signal)
        if (resp && resp.success) return resp
        return { error: (resp && resp.error) || 'screenshot failed' }
      },
    }),
  ]
}
