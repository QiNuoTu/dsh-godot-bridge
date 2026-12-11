/**
 * godot-bridge — 单文件校验结果解析
 * =================================
 * `validate_script.gd` 只是把 Godot 的编译结果放到 stdout/stderr，真正把这个
 * 结果**读对**是这一层的事。抽成纯函数（吃字符串、吐对象，不碰 ctx / 进程）
 * 是因为这里踩过两个坑，两个都必须在没有 Godot 的情况下被测试锁住：
 *
 *   1. 只说 `SCRIPT ERROR:` —— 原来的实现只认这一种前缀，于是
 *      `ERROR: Error parsing '...project.godot'` 这类**整文件级**错误完全看不见，
 *      "工程文件损坏"被误报成一堆 `Identifier "Game" not declared`，把模型引到
 *      错误的文件上去改。现在先认工程文件错误，再把级联出来的未声明标识符
 *      标成 cascading，让调用方一眼看出根因不在脚本。
 *   2. 只在"有 SCRIPT ERROR 行"时才算失败 —— 于是 `Cannot open file` / 加载失败
 *      这类没有 SCRIPT ERROR 前缀的失败会被当成 valid:true（假通过）。现在只要
 *      有加载失败或工程文件损坏，就一定 valid:false。
 */

const ANSI = /[\u001b\u009b][[()#;?]*(?:[0-9]{1,4}(?:;[0-9]{0,4})*)?[0-9A-ORZcf-nqry=><]/g

/** 剥掉 ANSI 颜色（Godot 在终端里会给 ERROR 上色）。 */
function stripAnsi(text) {
  return String(text === undefined || text === null ? '' : text).replace(ANSI, '')
}

/** 把 stderr 里带的多余说明剪掉，只留 Godot 的诊断本体。 */
function cleanMessage(text) {
  return String(text || '')
    .replace(/\s*File might be corrupted\.?\s*$/i, '')
    .trim()
}

/** 目标脚本路径归一：`scripts/a.gd` 与 `res://scripts/a.gd` 等价。 */
function normalizeTarget(p) {
  const text = String(p || '').trim()
  if (text === '') return ''
  return text.replace(/^res:\/\//, '')
}

/** 同一行或紧邻两行里的 `(res://x.gd:12)`。 */
function locate(lines, index) {
  const LOC = /\(([^()\s]+):(\d+)\)\s*$/
  for (let j = index; j <= index + 2 && j < lines.length; j++) {
    const text = lines[j]
    if (j > index && /^\s*(?:SCRIPT\s+)?ERROR:/.test(text)) break
    const m = text.match(LOC)
    if (m) {
      const rawFile = m[1]
      return {
        file: /^res:\/\//.test(rawFile) ? rawFile : null,
        raw_file: rawFile,
        line: Number(m[2]),
      }
    }
  }
  return { file: null, raw_file: null, line: null }
}

/**
 * @param {{ stderr?: string, stdout?: string, exitCode?: number|null, script_path?: string }} input
 * @returns {object} 校验报告（字段全部为 lossless JSON 可表示的值）
 */
export function parseValidateReport(input) {
  const source = input || {}
  const stderr = stripAnsi(source.stderr)
  const lines = stderr.split(/\r?\n/)
  const scriptPath = normalizeTarget(source.script_path)

  // ── 1. 工程文件级失败（最高优先级：它会解释后面所有奇怪错误）──────────
  // 注意文件名是 `project.godot`，别写成 `project\.gd` —— 后者不是前者的前缀，
  // 写了就永远匹配不到，这一层等于没做（这个坑当场踩过一次）。
  let projectFileError = null
  for (const line of lines) {
    const m = line.match(/Error parsing '([^']*project\.godot)' at line (\d+):\s*(.*)$/)
    if (m) {
      projectFileError = { file: m[1], line: Number(m[2]), message: cleanMessage(m[3]) }
      break
    }
  }
  if (projectFileError === null) {
    for (const line of lines) {
      const m = line.match(/Couldn't load file '([^']*project\.godot)'/)
      if (m) {
        projectFileError = {
          file: m[1],
          line: null,
          message: 'project.godot could not be loaded; Godot ran with no project settings at all',
        }
        break
      }
    }
  }

  // ── 2. 逐行归类 SCRIPT ERROR / ERROR ────────────────────────────────────
  const errors = []
  const engineErrors = []
  let loadFailure = null
  const seen = new Set()

  function addError(entry) {
    const key = entry.message + '|' + String(entry.line) + '|' + String(entry.file)
    if (seen.has(key)) return
    seen.add(key)
    errors.push(entry)
  }

  for (let i = 0; i < lines.length; i++) {
    const line = lines[i]
    const scriptError = line.match(/^\s*SCRIPT ERROR:\s*(.*)$/)
    if (scriptError) {
      const raw = scriptError[1].trim()
      if (raw === '' || /^GDScript backtrace/i.test(raw)) continue
      const loc = locate(lines, i)
      addError({
        message: cleanMessage(raw.replace(/^(?:Parse|Compile) Error:\s*/i, '')) || raw,
        file: loc.file,
        line: loc.line,
        kind: /^Parse Error:/i.test(raw) ? 'parse' : (/^Compile Error:/i.test(raw) ? 'compile' : 'script'),
      })
      continue
    }

    const engineError = line.match(/^\s*ERROR:\s*(.*)$/)
    if (!engineError) continue
    const raw = engineError[1].trim()
    if (raw === '' || /^GDScript backtrace/i.test(raw) || /^at:/.test(raw)) continue
    // 工程文件失败已经单独收进 projectFileError，这里不再重复计一遍。
    if (/Error parsing '/.test(line) || /Couldn't load file '/.test(line)) continue

    const load = raw.match(/^Failed to load script "([^"]+)" with error "([^"]*)"/)
    if (load) {
      loadFailure = { file: load[1], message: load[2] }
      continue
    }

    // 目标文件打不开 / 加载不了：Godot 这几种输出都**没有** SCRIPT ERROR 前缀，
    // 旧实现因此把它们当成"没错误"，返回 valid:true——比报错更糟。这里只要
    // 报错文本点名了目标脚本、又是"打开/加载失败"的语义，就判为加载失败。
    const mentionsTarget = scriptPath !== '' && raw.indexOf(scriptPath) >= 0
    const looksLikeLoadFailure = /Attempt to open script|Failed loading resource|Error loading resource|Can(?:'|no)?t open file|Cannot open file/i.test(raw)
    if (loadFailure === null && mentionsTarget && looksLikeLoadFailure) {
      loadFailure = { file: 'res://' + scriptPath, message: cleanMessage(raw) }
      continue
    }

    const oneLine = cleanMessage(raw.split(/\s+at:/)[0])
    if (oneLine !== '') engineErrors.push(oneLine)
  }

  // ── 3. 级联识别：工程文件坏了 → 所有 autoload 全局名都会"未声明" ────────
  const undeclared = []
  for (const entry of errors) {
    const m = entry.message.match(/Identifier\s+"?([A-Za-z_][A-Za-z0-9_]*)"?\s+not declared/i)
    if (m && undeclared.indexOf(m[1]) < 0) undeclared.push(m[1])
  }
  const cascading = projectFileError !== null && undeclared.length > 0
  for (const entry of errors) {
    if (cascading && /not declared/i.test(entry.message)) entry.cascading = true
  }

  // ── 4. 结论与提示 ───────────────────────────────────────────────────────
  const valid = errors.length === 0 && projectFileError === null && loadFailure === null

  let hint = null
  if (projectFileError !== null) {
    hint = 'project.godot failed to parse'
      + (projectFileError.line !== null ? ' at line ' + projectFileError.line : '')
      + ' (' + projectFileError.message + '). Godot dropped the ENTIRE project file, so autoload'
      + ' singletons do not exist and every reference to them looks undeclared'
      + (undeclared.length > 0 ? ' (' + undeclared.join(', ') + ')' : '')
      + '. The ' + String(errors.length) + ' script error(s) above are cascades of this one project-file'
      + ' failure, not separate script bugs: fix project.godot first, then run this check again.'
      + ' godot_project_op create_project/set_setting refuse to write an empty value, so re-creating the'
      + ' file through the tool is the safe path.'
  } else if (!valid && errors.length === 0 && loadFailure !== null) {
    const reason = String(loadFailure.message || '').replace(/\.+$/, '')
    hint = 'Godot never got as far as analyzing ' + (scriptPath || 'the script') + ': it said "'
      + reason + '" for ' + loadFailure.file + '. Fix the path or the file first - nothing about the'
      + ' script itself has been checked yet.'
  } else if (valid && engineErrors.length > 0) {
    hint = 'The script itself compiles, but Godot printed ' + String(engineErrors.length)
      + ' engine-level error(s) while loading the project; they are in engine_errors - autoload or resource'
      + ' problems there can still break the game at runtime.'
  }

  const report = {
    valid: valid,
    script_path: scriptPath === '' ? null : scriptPath,
    error_count: errors.length,
    errors: errors,
    project_file_error: projectFileError,
    cascading: cascading,
    engine_errors: engineErrors.slice(0, 20),
  }
  if (undeclared.length > 0) report.undeclared_identifiers = undeclared
  // load_error 只在它是**唯一**信号时给出：级联场景里 "Failed to load script ... Parse error"
  // 只是同一件事的后果，再列一遍会让调用方以为有两个独立问题。
  if (loadFailure !== null && errors.length === 0) report.load_error = loadFailure.message
  if (hint !== null) report.hint = hint
  return report
}

/** 把 stderr 截到可读长度（级联失败时能有上百行，全塞进工具结果只是噪音）。 */
export function clipText(text, maxChars) {
  const limit = Number.isFinite(maxChars) && maxChars > 0 ? maxChars : 12000
  const value = String(text === undefined || text === null ? '' : text)
  if (value.length <= limit) return value
  const head = value.slice(0, limit)
  const dropped = value.length - limit
  return head + '\n… (truncated ' + String(dropped) + ' more chars)'
}
