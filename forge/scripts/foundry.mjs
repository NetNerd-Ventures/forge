#!/usr/bin/env node
// foundry.mjs <command> [...]
//
// Reports /factory runs to Foundry (Node 22, no dependencies). The contract is Foundry's
// docs/claude-code-reporting.md; the design is docs/specs/2026-12-21-factory-foundry-reporting-design.md.
// Prints one line on stdout, in this file's own words: people type reasons into Foundry, and agents
// read this output. Errors go to stderr as `foundry: <msg>`, token redacted.
//
// Env:
//   FOUNDRY_REPORTING_TOKEN  required. Read from the environment only; never printed or stored.
//   FOUNDRY_URL              required. The only address the token is ever sent to. The repo's config names
//                            a url too, but only the developer decides where their token goes.
//   FORGE_FACTORY_RUNS_DIR   test-only: where run state lives (default: .factory-runs beside the worktree).
//   FORGE_FOUNDRY_RETRY_MS   test-only: replaces every retry and resend delay.
//
// Exit codes: 0 ok, 1 error, 2 FOUNDRY_REPORTING_TOKEN or FOUNDRY_URL not set. `hook` always exits 0.
//
// Commands:
//   whoami --url <url>   verify the token works -> {"ok":true}
//   start --url <url> --repo <o/r> --issue <N|TEAM-N> --worktree <abs> --branch <b> --base <base>
//                        -> `go <run_url>` or `refused <code>: <fixed text>` (exit 0 for both)
//   report --worktree <abs> --stage <stage> [--round <n>] [--note <token>] [--pr <url>]
//                        -> `continue`, `stop <code>`, `ended`, or `off` (no run for this worktree)
//   finish (as report) --outcome completed|failed|stopped   -> `finished <state>` or `off`
//   hook                 hook JSON on stdin: records the agent's token usage, sends a due heartbeat,
//                        and clears runs silent for 48 hours
//
// State, one writer per file: <name>.json (start, report, finish); <name>.beat, <name>.model and
// <name>.usage/<agent_id>.json (hook; report also touches .beat). <name> is the worktree's basename.
import { parseArgs, promisify } from 'node:util'
import { execFile } from 'node:child_process'
import { createHash, randomUUID } from 'node:crypto'
import { mkdir, open, readdir, readFile, rename, rm, stat, utimes, writeFile } from 'node:fs/promises'
import { homedir, hostname } from 'node:os'
import { basename, dirname, join } from 'node:path'
import { setTimeout as sleep } from 'node:timers/promises'

const API = '/api/v1/claude-code'
const MAX_BODY = 65536
const STAGES = {
  intake: 'Intake', design: 'Design', build: 'Build', review: 'Review', fix: 'Fix', pr: 'Pull request',
  approval: 'Approval', 'needs-human': 'Needs a human', blocked: 'Blocked',
}
const MODEL_RE = /^[A-Za-z0-9][A-Za-z0-9._:/@+-]{0,99}$/
const AGENT_RE = /^[A-Za-z0-9_-]+$/
const RUN_URL_RE = /^https?:\/\/[A-Za-z0-9.:-]+\/[A-Za-z0-9/_-]+$/
const OUTCOMES = ['completed', 'failed', 'stopped']
const STOP_CODES = ['stop_requested', 'platform_stopped', 'kill_switch', 'project_paused', 'project_archived',
  'repository_work_disabled', 'run_budget_exhausted', 'implausible_usage']
const REFUSALS = {
  unknown_repository: "The repository is not registered in the token's organization.",
  platform_stopped: 'The platform operator stopped all work.',
  kill_switch: "The organization's kill switch is on.",
  project_paused: 'The project is paused.',
  project_archived: 'The project is archived.',
  repository_work_disabled: 'Work is turned off for this repository.',
  budget_exhausted: "The project's or the organization's monthly budget is spent, or the per-run budget is zero.",
  too_many_live_runs: 'The developer already has 10 live runs; finish one first.',
}

const TOKEN = process.env.FOUNDRY_REPORTING_TOKEN
const TARGET = process.env.FOUNDRY_URL
const redact = s => TOKEN ? s.replaceAll(TOKEN, '[redacted]') : s
// Server text becomes one bounded printable line.
const line = s => redact(String(s ?? '')).replace(/[\s\u0000-\u001f\u007f-\u009f]+/g, ' ').trim().slice(0, 500)
const delay = ms => sleep(process.env.FORGE_FOUNDRY_RETRY_MS ? Number(process.env.FORGE_FOUNDRY_RETRY_MS) : ms)

// --- arguments ---

const LOCAL_RE = /^http:\/\/(127\.0\.0\.1|localhost)(:[0-9]{1,5})?$/
const CHECKS = {
  url: v => /^https:\/\/[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?(:[0-9]{1,5})?$/.test(v) || LOCAL_RE.test(v),
  repo: v => /^[A-Za-z0-9._-]+\/[A-Za-z0-9._-]+$/.test(v),
  // A GitHub issue number, or a Linear id (TEAM-N, upper-cased by start).
  issue: v => /^([A-Z][A-Z0-9]*-)?[1-9][0-9]*$/.test(v) && v.length <= 40 && Number(v.split('-').pop()) <= 2147483647,
  worktree: v => /^(\/[A-Za-z0-9._-]+)+$/.test(v) && !v.includes('..'),
  branch: v => /^factory\/[a-z0-9-]+$/.test(v),
  base: v => /^[A-Za-z0-9._][A-Za-z0-9._/-]*$/.test(v) && !v.includes('..'),
  stage: v => Object.hasOwn(STAGES, v),
  outcome: v => OUTCOMES.includes(v),
  round: v => /^[1-9][0-9]?$/.test(v),
  note: v => /^[a-z0-9-]{1,60}$/.test(v),
  pr: v => /^https:\/\/github\.com\/[A-Za-z0-9._-]+\/[A-Za-z0-9._-]+\/pull\/[1-9][0-9]{0,8}$/.test(v),
}
function check(o, required, optional = []) {
  for (const k of required) if (!o[k]) throw new Error(`missing --${k}`)
  for (const k of [...required, ...optional]) if (o[k] !== undefined && !CHECKS[k](o[k])) throw new Error(`invalid --${k}`)
}

// --- state ---

const runsDir = worktree => process.env.FORGE_FACTORY_RUNS_DIR ||
  (worktree ? join(dirname(worktree), '.factory-runs') : join(homedir(), 'worktrees', '.factory-runs'))
const pathOf = (worktree, ext) => join(runsDir(worktree), `${basename(worktree)}.${ext}`)

async function writeAtomic(path, text) {
  await mkdir(dirname(path), { recursive: true, mode: 0o700 })
  const tmp = `${path}.${randomUUID()}.tmp`
  await writeFile(tmp, text, { mode: 0o600 })
  await rename(tmp, path)
}
async function readState(path) {
  try {
    const s = JSON.parse(await readFile(path, 'utf8'))
    return s.v === 1 && CHECKS.url(s.url) && CHECKS.worktree(s.worktree) ? s : null
  } catch { return null }
}
const saveState = s => writeAtomic(pathOf(s.worktree, 'json'), JSON.stringify(s))
async function liveRun(worktree) {
  const s = await readState(pathOf(worktree, 'json'))
  return s?.run_id && s.worktree === worktree ? s : null
}
const removeFiles = prefix => Promise.all(['json', 'beat', 'model', 'usage']
  .map(ext => rm(`${prefix}.${ext}`, { recursive: true, force: true })))
const removeState = worktree => removeFiles(join(runsDir(worktree), basename(worktree)))
async function touchBeat(worktree) {
  const path = pathOf(worktree, 'beat'), now = new Date()
  await writeFile(path, '', { mode: 0o600 })
  await utimes(path, now, now)
}

// --- requests ---

function allow(url) {
  if (url !== TARGET) throw new Error(`this repo reports to ${url} but FOUNDRY_URL is ${TARGET}; the token is only sent to FOUNDRY_URL`)
}

// Resolves to {status, data} for a 2xx or a 409 that says the run ended; throws for the rest.
// `attempts` covers network errors, 5xx and a 409 because our first try is still being answered,
// always with the same key and body. The key ends in the body's hash: Foundry refuses a key it has
// seen with another body.
async function request(base, path, { key, body, attempts = 3, timeout = 10000 } = {}) {
  allow(base)
  if (!/^[\x21-\x7e]+$/.test(TOKEN)) throw new Error('FOUNDRY_REPORTING_TOKEN is not a valid token')
  if (body) key = `${key}-${createHash('sha256').update(body).digest('hex').slice(0, 16)}`
  for (let attempt = 1; ; attempt++) {
    let error
    try {
      const res = await fetch(`${base}${API}${path}`, {
        method: body ? 'POST' : 'GET',
        headers: { authorization: `Bearer ${TOKEN}`, ...(body ? { 'content-type': 'application/json', 'idempotency-key': key } : {}) },
        body, redirect: 'manual', signal: AbortSignal.timeout(timeout),
      })
      const text = await res.text()
      let data = null
      try { data = JSON.parse(text) } catch { /* reported below for a 2xx */ }
      if (res.ok) {
        if (!data || typeof data !== 'object') throw Object.assign(new Error('invalid JSON response'), { final: true })
        return { status: res.status, data }
      }
      const conflict = res.status === 409 ? String(data?.detail ?? '') : ''
      const busy = /still in progress/i.test(conflict)
      if (res.status === 409 && !busy && !/different request/i.test(conflict)) return { status: 409, data }
      error = Object.assign(new Error(line(`HTTP ${res.status}${data?.detail ? `: ${data.detail}` : ''}`)),
        { final: res.status < 500 && !busy, status: res.status })
    } catch (e) {
      // Never e.message: it can quote a header.
      error = e.final ? e : new Error(`cannot reach Foundry (${line(e.cause?.code ?? e.name)})`)
    }
    if (error.final || attempt >= attempts) throw error
    await delay(attempt === 1 ? 1000 : 3000)
  }
}

const count = v => Number.isSafeInteger(v) && v > 0 ? v : 0
const COUNTERS = ['input_tokens', 'output_tokens', 'cached_tokens']

// The run's cumulative usage: every agent's file, summed per model, largest models first.
async function sumUsage(worktree) {
  const dir = pathOf(worktree, 'usage'), sum = {}
  for (const f of await readdir(dir).catch(() => [])) {
    if (!f.endsWith('.json')) continue
    try {
      for (const [model, u] of Object.entries(JSON.parse(await readFile(join(dir, f), 'utf8')))) {
        const row = sum[model] ??= { model, input_tokens: 0, output_tokens: 0, cached_tokens: 0 }
        for (const k of COUNTERS) row[k] += count(u[k])
      }
    } catch { /* an unreadable file only lowers the count */ }
  }
  const total = u => COUNTERS.reduce((n, k) => n + u[k], 0)
  return Object.values(sum).filter(u => MODEL_RE.test(u.model)).sort((a, b) => total(b) - total(a)).slice(0, 8)
}

// Paths and line counts only; undefined when git fails (the worktree may already be gone).
async function changedFiles(s) {
  try {
    const { stdout } = await promisify(execFile)('git', ['-C', s.worktree, 'diff', '--numstat', '--no-renames', '-z', `origin/${s.base}...HEAD`],
      { timeout: 10000, maxBuffer: 64 * 1024 * 1024 })
    return stdout.split('\0').filter(Boolean).map(row => {
      const [added, removed, ...path] = row.split('\t')
      const lines = n => Math.min(count(Number(n)), 10000000) // binary files print "-"
      return { path: path.join('\t'), added: lines(added), removed: lines(removed) }
    }).filter(({ path }) => path && path.length <= 512 && !/[\u0000-\u001f\u007f-\u009f\u2028\u2029]/.test(path) &&
      !path.startsWith('/') && !/^[A-Za-z]:[\\/]/.test(path) && !path.split(/[\\/]/).includes('..')).slice(0, 300)
  } catch { return undefined }
}

// Exactly the contract's fields: Foundry refuses any other.
async function reportBody(s, files) {
  const model = (await readFile(pathOf(s.worktree, 'model'), 'utf8').catch(() => '')).trim()
  return {
    stage: s.stage, summary: s.summary,
    ...(MODEL_RE.test(model) ? { model } : {}),
    usage: await sumUsage(s.worktree),
    ...(files ? { changed_files: files } : {}),
    ...(s.pr ? { pull_request: { number: Number(s.pr.split('/').pop()), url: s.pr } } : {}),
  }
}

// Seconds since the start: rises without a counter shared between the CLI and the hooks.
const sequence = s => Math.min(Math.max(Math.floor((Date.now() - s.started_ms) / 1000), 0) + 1, 1000000)

// kind is report, beat or finish: it keeps a heartbeat and a stage report of the same second apart.
async function send(s, kind, body, seq, options) {
  let text = JSON.stringify({ sequence: seq, ...body })
  while (Buffer.byteLength(text) > MAX_BODY && body.changed_files?.length) {
    body = { ...body, changed_files: body.changed_files.slice(0, -10) }
    text = JSON.stringify({ sequence: seq, ...body })
  }
  await touchBeat(s.worktree)
  return request(s.url, `/runs/${s.run_id}/${kind === 'finish' ? 'finish' : 'reports'}`,
    { key: `${kind}-${s.run_id}-${seq}`, body: text, ...options })
}

// Shared by report and finish: composes the summary from the arguments only and stores it, so a
// heartbeat repeats it. Null when there is no run for the worktree.
async function advance(o) {
  const s = await liveRun(o.worktree)
  if (!s) return null
  allow(s.url)
  if (o.pr && !o.pr.startsWith(`https://github.com/${s.repo}/pull/`)) throw new Error('invalid --pr')
  s.stage = o.stage
  s.summary = `${STAGES[o.stage]}${o.round ? ` round ${o.round}` : ''}${o.note ? `: ${o.note.replaceAll('-', ' ')}` : ''}`
  if (o.pr) s.pr = o.pr
  await saveState(s)
  return s
}

// --- transcripts (Claude Code calls the entry format internal, so everything here is tolerant) ---

const parse = text => { try { return JSON.parse(text) } catch { return null } }

function transcriptUsage(text) {
  const byId = new Map()
  for (const row of text.split('\n')) {
    const m = row.includes('"usage"') ? parse(row)?.message : null
    if (!m?.usage || typeof m.id !== 'string' || typeof m.model !== 'string' || !MODEL_RE.test(m.model)) continue // drops <synthetic>
    // One response is written once per content block: keep the largest value of each counter.
    const seen = byId.get(m.id) ?? { model: m.model, input: 0, write: 0, output: 0, cached: 0 }
    byId.set(m.id, { model: seen.model,
      input: Math.max(seen.input, count(m.usage.input_tokens)), write: Math.max(seen.write, count(m.usage.cache_creation_input_tokens)),
      output: Math.max(seen.output, count(m.usage.output_tokens)), cached: Math.max(seen.cached, count(m.usage.cache_read_input_tokens)) })
  }
  const sum = {}
  for (const u of byId.values()) {
    const total = sum[u.model] ??= { input_tokens: 0, output_tokens: 0, cached_tokens: 0 }
    total.input_tokens += u.input + u.write // the contract counts cache writes as input
    total.output_tokens += u.output
    total.cached_tokens += u.cached
  }
  return sum
}

// The prompt the workflow gave the agent, from the first 256 KiB of its transcript.
async function firstPrompt(path) {
  const file = await open(path, 'r')
  let head
  try {
    const { buffer, bytesRead } = await file.read(Buffer.alloc(256 * 1024), 0, 256 * 1024, 0)
    head = buffer.toString('utf8', 0, bytesRead)
  } finally { await file.close() }
  const rows = head.split('\n')
  for (const row of rows) {
    const entry = parse(row)
    if (entry?.type !== 'user') continue
    const content = entry.message?.content
    return typeof content === 'string' ? content : JSON.stringify(content ?? '')
  }
  // A prompt longer than the head is cut off mid-line; search what there is of it.
  const cut = rows.at(-1), at = cut.indexOf('"content":')
  return at === -1 ? '' : cut.slice(at)
}

// Where `path` stands in `text` as a whole token (…-factory-1 is not …-factory-12), or -1.
function tokenIndex(text, path) {
  const part = /[A-Za-z0-9._-]/
  for (let i = text.indexOf(path); i !== -1; i = text.indexOf(path, i + 1)) {
    if (!part.test(text[i + path.length] ?? '') && !part.test(text[i - 1] ?? '')) return i
  }
  return -1
}

async function transcriptPath(input) {
  if (typeof input.agent_transcript_path === 'string') return input.agent_transcript_path.replace(/^~(?=\/)/, homedir())
  if (typeof input.transcript_path !== 'string' || !AGENT_RE.test(input.session_id ?? '')) return null
  const dir = join(dirname(input.transcript_path.replace(/^~(?=\/)/, homedir())), input.session_id, 'subagents')
  const name = `agent-${input.agent_id}.jsonl`
  // Workflow agents may be kept one level down, per workflow run.
  const nested = (await readdir(join(dir, 'workflows')).catch(() => [])).map(run => join(dir, 'workflows', run, name))
  for (const path of [join(dir, name), ...nested]) if (await stat(path).catch(() => null)) return path
  return null
}

// A session that died never finishes its run, and its files would start this hook on every tool call.
// 48 hours, because a workflow can wait up to 24 for a usage limit to reset.
async function clearDeadRuns() {
  const age = path => stat(path).then(s => Date.now() - s.mtimeMs, () => Infinity)
  for (const f of await readdir(runsDir())) {
    const prefix = join(runsDir(), f.slice(0, -5))
    if (f.endsWith('.json') && Math.min(await age(`${prefix}.json`), await age(`${prefix}.beat`)) > 48 * 3600 * 1000) await removeFiles(prefix)
  }
}

async function hook() {
  let raw = ''
  for await (const chunk of process.stdin.setEncoding('utf8')) raw += chunk
  await clearDeadRuns()
  const input = parse(raw)
  if (!AGENT_RE.test(input?.agent_id ?? '')) return // the main conversation, or not hook input
  const transcript = await transcriptPath(input)
  if (!transcript) return

  const prompt = await firstPrompt(transcript)
  let s = null, best = Infinity
  for (const f of await readdir(runsDir())) {
    const run = f.endsWith('.json') ? await readState(join(runsDir(), f)) : null
    const at = run?.run_id ? tokenIndex(prompt, run.worktree) : -1
    if (at !== -1 && at < best) { s = run; best = at }
  }
  if (!s) return

  const model = String(input.model ?? '').replace(/\[[^\]]*\]$/, '') // claude-opus-5-6[1m]
  if (MODEL_RE.test(model)) await writeAtomic(pathOf(s.worktree, 'model'), model)
  const beat = await stat(pathOf(s.worktree, 'beat')).catch(() => null)
  const due = !beat || Date.now() - beat.mtimeMs >= s.interval_s * 1000
  if (!due && input.hook_event_name !== 'SubagentStop') return
  await writeAtomic(join(pathOf(s.worktree, 'usage'), `${input.agent_id}.json`), JSON.stringify(transcriptUsage(await readFile(transcript, 'utf8'))))
  // The answer is not acted on: Foundry repeats a stop on every report, so the next stage report sees it.
  if (due && TOKEN && s.url === TARGET) await send(s, 'beat', await reportBody(s), sequence(s), { attempts: 1, timeout: 5000 })
}

// --- commands ---

const REPORT_ARGS = ['round', 'note', 'pr']
const commands = {
  async whoami(o) {
    check(o, ['url'])
    await request(o.url, '/floor')
    return '{"ok":true}'
  },
  async start(o) {
    if (o.issue) o.issue = o.issue.toUpperCase()
    check(o, ['url', 'repo', 'issue', 'worktree', 'branch', 'base'])
    allow(o.url)
    const want = { url: o.url, repo: o.repo, issue: /^[0-9]+$/.test(o.issue) ? Number(o.issue) : o.issue, worktree: o.worktree, branch: o.branch, base: o.base }
    let s = await readState(pathOf(o.worktree, 'json'))
    // A repeat of the same start reuses its key, or its answer; anything else is a new run.
    if (!s || Object.keys(want).some(k => s[k] !== want[k])) {
      await removeState(o.worktree)
      s = { v: 1, ...want, start_key: `start-${randomUUID()}`, run_id: null, run_url: null, started_ms: Date.now(),
        interval_s: 60, stage: 'intake', summary: 'Starting', pr: null }
      await saveState(s)
    }
    const went = () => `go ${RUN_URL_RE.test(s.run_url) ? s.run_url : `${s.url}/runs/claude-code/${s.run_id}`}`
    if (s.run_id) return went()
    const machine = line(hostname().split('.')[0]).slice(0, 64).trim() || 'unknown'
    let answer
    try {
      answer = await request(s.url, '/runs', { key: s.start_key, body: JSON.stringify(
        { repository: s.repo, [typeof s.issue === 'number' ? 'issue_number' : 'issue_key']: s.issue, machine, stage: s.stage, summary: s.summary }) })
    } catch (e) {
      // Foundry replays its first answer to a key, so a 4xx must not be tried again with this one.
      if (e.status < 500 && e.status !== 409) await removeState(o.worktree)
      throw e
    }
    const d = answer.data
    if (d?.decision === 'refused') {
      await removeState(o.worktree)
      return Object.hasOwn(REFUSALS, d.code ?? '') ? `refused ${d.code}: ${REFUSALS[d.code]}` : 'refused unknown: Foundry refused the start.'
    }
    if (d?.decision !== 'go' || !/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(d.run_id)) throw new Error('unexpected answer to start')
    Object.assign(s, { run_id: d.run_id, run_url: line(d.run_url), interval_s: count(d.report_interval_seconds) || 60 })
    await saveState(s)
    await touchBeat(s.worktree)
    return went()
  },
  async report(o) {
    check(o, ['worktree', 'stage'], REPORT_ARGS)
    const s = await advance(o)
    if (!s) return 'off'
    const body = await reportBody(s, await changedFiles(s))
    const seq = sequence(s)
    let r = await send(s, 'report', body, seq)
    // Not stored: a heartbeat went out less than 2 s ago. Once more, unless the answer is a stop.
    if (r.data?.applied === false && r.data.instruction === 'continue') {
      await delay(2100)
      r = await send(s, 'report', body, Math.min(Math.max(sequence(s), seq + 1), 1000000))
    }
    if (r.status === 409) return 'ended'
    if (r.data.instruction === 'stop') return `stop ${STOP_CODES.includes(r.data.stop?.code) ? r.data.stop.code : 'stop_requested'}`
    if (r.data.instruction !== 'continue') throw new Error('unexpected answer to report')
    return 'continue'
  },
  async finish(o) {
    check(o, ['worktree', 'outcome', 'stage'], REPORT_ARGS)
    const s = await advance(o)
    if (!s) return 'off'
    const body = { ...await reportBody(s, await changedFiles(s)), outcome: o.outcome }
    const r = await send(s, 'finish', body, sequence(s))
    await removeState(s.worktree)
    return `finished ${r.status === 409 ? 'ended' : OUTCOMES.includes(r.data.state) ? r.data.state : 'unknown'}`
  },
}

async function main() {
  if (process.argv[2] === 'hook') return hook().catch(() => {}) // never disturbs the session
  const { positionals, values } = parseArgs({ allowPositionals: true, strict: true,
    options: Object.fromEntries(Object.keys(CHECKS).map(k => [k, { type: 'string' }])) })
  const [cmd] = positionals
  if (!Object.hasOwn(commands, cmd ?? '')) throw new Error(`unknown command${cmd ? `: ${cmd}` : ''}`)
  for (const name of ['FOUNDRY_REPORTING_TOKEN', 'FOUNDRY_URL']) {
    if (process.env[name]) continue
    process.stderr.write(`foundry: ${name} is not set\n`)
    process.exit(2)
  }
  console.log(await commands[cmd](values))
}

main().catch(e => {
  process.stderr.write(`foundry: ${line(e.message)}\n`)
  process.exit(1)
})
