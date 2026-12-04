// Offline tests for forge/scripts/linear.mjs against a stub GraphQL server.
// The CLI runs via async execFile: the stub lives in this process, so a sync spawn would deadlock.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import http from 'node:http'
import { execFile } from 'node:child_process'
import { promisify } from 'node:util'

const run = promisify(execFile)
const SCRIPT = 'forge/scripts/linear.mjs'
const KEY = 'lin_test_SECRET_DO_NOT_PRINT'

// handlers[operationName](variables) -> {data} | {errors} | {status}
async function stub(handlers) {
  const requests = []
  const server = http.createServer((req, res) => {
    let raw = ''
    req.on('data', c => { raw += c })
    req.on('end', () => {
      const body = JSON.parse(raw || '{}')
      requests.push({ headers: req.headers, body })
      const out = (handlers[body.operationName] || (() => ({ errors: [{ message: 'no handler' }] })))(body.variables)
      res.writeHead(out.status || 200, { 'content-type': 'application/json' })
      res.end(out.status ? '{}' : JSON.stringify(out))
    })
  })
  await new Promise(r => server.listen(0, '127.0.0.1', r))
  return { url: `http://127.0.0.1:${server.address().port}/graphql`, requests, close: () => server.close() }
}

async function cli(args, { env = {} } = {}) {
  const base = { PATH: process.env.PATH }
  try {
    const { stdout, stderr } = await run('node', [SCRIPT, ...args], { env: { ...base, ...env } })
    return { code: 0, stdout, stderr }
  } catch (e) {
    return { code: e.code, stdout: e.stdout, stderr: e.stderr }
  }
}

const noLeak = r => {
  assert.ok(!r.stdout.includes(KEY), 'key in stdout')
  assert.ok(!r.stderr.includes(KEY), 'key in stderr')
}

test('whoami succeeds against the stub', async () => {
  const s = await stub({ Viewer: () => ({ data: { viewer: { id: 'u1' } } }) })
  try {
    const r = await cli(['whoami'], { env: { LINEAR_API_KEY: KEY, LINEAR_API_URL: s.url } })
    assert.equal(r.code, 0)
    assert.deepEqual(JSON.parse(r.stdout), { ok: true })
    assert.equal(s.requests[0].headers.authorization, KEY)
    assert.equal(s.requests[0].body.operationName, 'Viewer')
    noLeak(r)
  } finally { s.close() }
})

test('missing key exits 2', async () => {
  const r = await cli(['whoami'])
  assert.equal(r.code, 2)
  assert.equal(r.stderr, 'linear: LINEAR_API_KEY is not set\n')
  noLeak(r)
})

test('HTTP 500 and 429 fail cleanly', async () => {
  for (const status of [500, 429]) {
    const s = await stub({ Viewer: () => ({ status }) })
    try {
      const r = await cli(['whoami'], { env: { LINEAR_API_KEY: KEY, LINEAR_API_URL: s.url } })
      assert.equal(r.code, 1)
      assert.match(r.stderr, /^linear: HTTP (500|429)/)
      noLeak(r)
    } finally { s.close() }
  }
})

test('GraphQL errors fail cleanly', async () => {
  const s = await stub({ Viewer: () => ({ errors: [{ message: 'boom' }] }) })
  try {
    const r = await cli(['whoami'], { env: { LINEAR_API_KEY: KEY, LINEAR_API_URL: s.url } })
    assert.equal(r.code, 1)
    assert.equal(r.stderr, 'linear: boom\n')
    noLeak(r)
  } finally { s.close() }
})

test('unknown command', async () => {
  const r = await cli(['frobnicate'], { env: { LINEAR_API_KEY: KEY } })
  assert.equal(r.code, 1)
  assert.match(r.stderr, /^linear: unknown command/)
  noLeak(r)
})
