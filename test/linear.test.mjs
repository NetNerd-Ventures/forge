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
      assert.match(r.stderr, new RegExp(`^linear: HTTP ${status}`))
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

test('non-JSON 200 body fails cleanly', async () => {
  const server = http.createServer((req, res) => { req.resume(); res.end('<html>nope') })
  await new Promise(r => server.listen(0, '127.0.0.1', r))
  try {
    const r = await cli(['whoami'], { env: { LINEAR_API_KEY: KEY, LINEAR_API_URL: `http://127.0.0.1:${server.address().port}/graphql` } })
    assert.equal(r.code, 1)
    assert.equal(r.stderr, 'linear: invalid JSON response\n')
    noLeak(r)
  } finally { server.close() }
})

const issue = (o = {}) => ({
  identifier: 'ENG-123', title: 'T', description: 'D', url: 'https://linear.app/x/issue/ENG-123',
  state: { type: 'started' }, completedAt: null, canceledAt: null,
  labels: { nodes: [{ name: 'factory:build' }, { name: 'bug' }] },
  creator: { active: true, guest: false }, ...o,
})
const withIssue = async (o, args, fn) => {
  const s = await stub({ Issue: () => ({ data: { issue: issue(o) } }) })
  try {
    const r = await cli(args, { env: { LINEAR_API_KEY: KEY, LINEAR_API_URL: s.url } })
    noLeak(r)
    await fn(r, s)
  } finally { s.close() }
}

test('view maps an issue', () => withIssue({}, ['view', 'ENG-123'], r => {
  assert.equal(r.code, 0)
  assert.deepEqual(JSON.parse(r.stdout), {
    id: 'ENG-123', title: 'T', body: 'D', url: 'https://linear.app/x/issue/ENG-123', state: 'OPEN', closedAt: null,
    labels: ['factory:build', 'bug'], creator: { active: true, guest: false },
  })
}))

test('view with null description returns empty body', () => withIssue({ description: null }, ['view', 'ENG-123'], r => {
  assert.equal(JSON.parse(r.stdout).body, '')
}))

test('view maps completed and canceled to CLOSED', async () => {
  await withIssue({ state: { type: 'completed' }, completedAt: 'X' }, ['view', 'ENG-123'], r => {
    const v = JSON.parse(r.stdout)
    assert.equal(v.state, 'CLOSED'); assert.equal(v.closedAt, 'X')
  })
  await withIssue({ state: { type: 'canceled' }, canceledAt: 'Y' }, ['view', 'ENG-123'], r => {
    const v = JSON.parse(r.stdout)
    assert.equal(v.state, 'CLOSED'); assert.equal(v.closedAt, 'Y')
  })
})

test('view rejects a malformed id before any request', async () => {
  for (const id of ['eng-123', '123', 'ENG-12a']) {
    await withIssue({}, ['view', id], (r, s) => {
      assert.equal(r.code, 1)
      assert.equal(r.stderr, `linear: invalid issue id: ${id}\n`)
      assert.equal(s.requests.length, 0)
    })
  }
})

test('trusted: active non-guest creator only', async () => {
  const cases = [
    [{ active: true, guest: false }, 'trusted'],
    [{ active: true, guest: true }, 'untrusted'],
    [{ active: false, guest: false }, 'untrusted'],
    [null, 'untrusted'],
  ]
  for (const [creator, want] of cases) {
    await withIssue({ creator }, ['trusted', 'ENG-123'], r => {
      assert.equal(r.code, 0)
      assert.equal(r.stdout.trim(), want)
    })
  }
})
