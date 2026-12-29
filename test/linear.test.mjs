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
  creator: { id: 'u1', active: true, guest: false }, team: { id: 'team-1' }, ...o,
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

const histPage = (nodes, next) => ({ data: { issue: { history: { nodes, pageInfo: { hasNextPage: !!next, endCursor: next ?? null } } } } })
const edit = (actor, by = actor ? [actor] : []) => ({ updatedDescription: true, actor, descriptionUpdatedBy: by })
const MEMBER = { id: 'u1', active: true, guest: false }
const memberPage = (ids, next) => ({ data: { team: { members: { nodes: ids.map(id => ({ id })), pageInfo: { hasNextPage: !!next, endCursor: next ?? null } } } } })
// Runs `trusted` with the given issue overrides and IssueHistory handler; returns the verdict and stub.
const verdict = async (o, history = () => histPage([]), members = () => memberPage(['u1'])) => {
  const s = await stub({ Issue: () => ({ data: { issue: issue(o) } }), IssueHistory: history, TeamMembers: members })
  try {
    const r = await cli(['trusted', 'ENG-123'], { env: { LINEAR_API_KEY: KEY, LINEAR_API_URL: s.url } })
    noLeak(r)
    assert.equal(r.code, 0, r.stderr)
    return { out: r.stdout.trim(), s }
  } finally { s.close() }
}

test('trusted: active non-guest creator only', async () => {
  const cases = [
    [MEMBER, 'trusted'],
    [{ active: true, guest: true }, 'untrusted'],
    [{ active: false, guest: false }, 'untrusted'],
    [null, 'untrusted'],
  ]
  for (const [creator, want] of cases) assert.equal((await verdict({ creator })).out, want)
})

test('trusted: integration or external-user creation is untrusted without a history query', async () => {
  for (const o of [{ botActor: { id: 'b1' } }, { externalUserCreator: { id: 'e1' } }, { integrationSourceType: 'slack' },
    { asksExternalUserRequester: { id: 'e2' } }, { sourceComment: { id: 'c1' } }]) {
    const { out, s } = await verdict(o)
    assert.equal(out, 'untrusted')
    assert.equal(s.requests.filter(q => q.body.operationName === 'IssueHistory').length, 0)
  }
})

test('trusted: description edits need an active non-guest actor', async () => {
  const cases = [
    [edit(MEMBER), 'trusted'],
    [edit({ active: true, guest: true }), 'untrusted'],
    [edit({ active: false, guest: false }), 'untrusted'],
    [edit(null), 'untrusted'],
    [edit(MEMBER, []), 'untrusted'],
    [edit(MEMBER, [MEMBER, { active: true, guest: true }]), 'untrusted'],
    [edit(MEMBER, [MEMBER, MEMBER]), 'trusted'],
    [{ updatedDescription: false, actor: { active: true, guest: true } }, 'trusted'],
    [{ updatedDescription: false, actor: null }, 'trusted'],
  ]
  for (const [entry, want] of cases) assert.equal((await verdict({}, () => histPage([entry]))).out, want)
})

test('trusted: title edits need an active non-guest actor', async () => {
  const title = actor => ({ updatedDescription: false, fromTitle: 'a', toTitle: 'b', actor })
  const cases = [
    [title(MEMBER), 'trusted'],
    [title({ active: true, guest: true }), 'untrusted'],
    [title({ active: false, guest: false }), 'untrusted'],
    [title(null), 'untrusted'],
  ]
  for (const [entry, want] of cases) assert.equal((await verdict({}, () => histPage([entry]))).out, want)
})

test('trusted: pages history to the end and sees a bad edit on page 2', async () => {
  const { out, s } = await verdict({}, v => v.after ? histPage([edit({ active: true, guest: true })]) : histPage([edit(MEMBER)], 'c1'))
  assert.equal(out, 'untrusted')
  const h = s.requests.filter(q => q.body.operationName === 'IssueHistory')
  assert.equal(h.length, 2)
  assert.equal(h[0].body.variables.id, 'ENG-123')
  assert.equal(h[1].body.variables.after, 'c1')
  assert.match(h[0].body.query, /includeArchived: true/)
})

// ---- Task 3: write and list commands ----
import { mkdtempSync, writeFileSync, symlinkSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

const withStub = async (handlers, args, fn) => {
  const s = await stub(handlers)
  try {
    const r = await cli(args, { env: { LINEAR_API_KEY: KEY, LINEAR_API_URL: s.url } })
    noLeak(r)
    await fn(r, s)
  } finally { s.close() }
}
const tmpFile = (content, name = 'body.md') => {
  const p = join(mkdtempSync(join(tmpdir(), 'linear-')), name)
  writeFileSync(p, content)
  return p
}
const ops = s => s.requests.map(r => r.body.operationName)
const TEAM = { Team: () => ({ data: { teams: { nodes: [{ id: 'team-1' }] } } }) }
const labelPage = (nodes, next) => ({ data: { issueLabels: { nodes, pageInfo: { hasNextPage: !!next, endCursor: next ?? null } } } })
const L = (name, team = { id: 'team-1' }) => ({ id: `id-${name}`, name, team })

test('create sends title and body file', async () => {
  const body = 'line <1> & "two"\n'
  await withStub({
    ...TEAM,
    IssueCreate: () => ({ data: { issueCreate: { success: true, issue: { identifier: 'ENG-9', url: 'https://linear.app/x/issue/ENG-9' } } } }),
  }, ['create', '--team', 'ENG', '--title', 'T', '--body-file', tmpFile(body)], (r, s) => {
    assert.equal(r.code, 0, r.stderr)
    assert.deepEqual(JSON.parse(r.stdout), { id: 'ENG-9', url: 'https://linear.app/x/issue/ENG-9' })
    const input = s.requests.find(q => q.body.operationName === 'IssueCreate').body.variables.input
    assert.deepEqual(input, { teamId: 'team-1', title: 'T', description: body })
  })
})

test('create rejects bad team key and missing flags before any request', async () => {
  for (const args of [['create', '--team', 'eng', '--title', 'T', '--body-file', 'x'], ['create', '--team', 'ENG', '--body-file', 'x'], ['create', '--team', 'ENG', '--title', 'T']]) {
    await withStub(TEAM, args, (r, s) => {
      assert.equal(r.code, 1)
      assert.match(r.stderr, /^linear: (invalid team key|missing --)/)
      assert.equal(s.requests.length, 0)
    })
  }
})

test('unknown flag is a usage error', () => withStub({}, ['whoami', '--bogus'], (r, s) => {
  assert.equal(r.code, 1)
  assert.match(r.stderr, /^linear: /)
  assert.equal(s.requests.length, 0)
}))

test('ensure-labels pages and creates only missing', () => withStub({
  ...TEAM,
  TeamLabels: v => v.after ? labelPage([L('factory:intake')]) : labelPage([L('bug')], 'c1'),
  LabelCreate: () => ({ data: { issueLabelCreate: { success: true } } }),
}, ['ensure-labels', '--team', 'ENG', 'factory:intake', 'factory:design'], (r, s) => {
  assert.equal(r.code, 0, r.stderr)
  assert.deepEqual(JSON.parse(r.stdout), { created: ['factory:design'] })
  const creates = s.requests.filter(q => q.body.operationName === 'LabelCreate')
  assert.equal(creates.length, 1)
  assert.deepEqual(creates[0].body.variables.input, { name: 'factory:design', teamId: 'team-1' })
}))

test('ensure-labels treats a workspace label as present', () => withStub({
  ...TEAM,
  TeamLabels: () => labelPage([L('bug'), L('factory:intake', null)]),
}, ['ensure-labels', '--team', 'ENG', 'factory:intake'], (r, s) => {
  assert.equal(r.code, 0, r.stderr)
  assert.deepEqual(JSON.parse(r.stdout), { created: [] })
  assert.ok(!ops(s).includes('LabelCreate'))
}))

test('ensure-labels rejects invalid label names', () => withStub(TEAM, ['ensure-labels', '--team', 'ENG', 'Bad Name'], (r, s) => {
  assert.equal(r.code, 1)
  assert.equal(r.stderr, 'linear: invalid label name: Bad Name\n')
  assert.equal(s.requests.length, 0)
}))

const labelIssue = labels => ({ Issue: () => ({ data: { issue: issue({ id: 'iss-1', team: { id: 'team-1' }, labels: { nodes: labels.map(n => ({ id: `id-${n}`, name: n })) } }) } }) })

test('label add and remove', () => withStub({
  ...labelIssue(['factory:intake']),
  TeamLabels: () => labelPage([L('factory:design'), L('factory:intake')]),
  IssueAddLabel: () => ({ data: { issueAddLabel: { success: true } } }),
  IssueRemoveLabel: () => ({ data: { issueRemoveLabel: { success: true } } }),
}, ['label', 'ENG-123', '--add', 'factory:design', '--remove', 'factory:intake'], (r, s) => {
  assert.equal(r.code, 0, r.stderr)
  assert.deepEqual(JSON.parse(r.stdout), { labels: ['factory:design'] })
  const add = s.requests.filter(q => q.body.operationName === 'IssueAddLabel')
  const rem = s.requests.filter(q => q.body.operationName === 'IssueRemoveLabel')
  assert.equal(add.length, 1); assert.equal(rem.length, 1)
  assert.deepEqual(add[0].body.variables, { id: 'iss-1', labelId: 'id-factory:design' })
  assert.deepEqual(rem[0].body.variables, { id: 'iss-1', labelId: 'id-factory:intake' })
}))

test('label is idempotent: present add and absent remove send no mutation', () => withStub({
  ...labelIssue(['factory:intake']),
}, ['label', 'ENG-123', '--add', 'factory:intake', '--remove', 'factory:gone'], (r, s) => {
  assert.equal(r.code, 0, r.stderr)
  assert.deepEqual(JSON.parse(r.stdout), { labels: ['factory:intake'] })
  assert.deepEqual(ops(s), ['Issue'])
}))

test('label missing from the team is an error and sends no mutation', () => withStub({
  ...labelIssue([]),
  TeamLabels: () => labelPage([L('bug')]),
}, ['label', 'ENG-123', '--add', 'factory:design'], (r, s) => {
  assert.equal(r.code, 1)
  assert.equal(r.stderr, 'linear: label not found: factory:design\n')
  assert.ok(!ops(s).some(o => o.startsWith('IssueAdd') || o.startsWith('IssueRemove')))
}))

test('label resolves a workspace label found on page 2', () => withStub({
  ...labelIssue([]),
  TeamLabels: v => v.after ? labelPage([L('factory:design', null)]) : labelPage([L('bug')], 'c1'),
  IssueAddLabel: () => ({ data: { issueAddLabel: { success: true } } }),
}, ['label', 'ENG-123', '--add', 'factory:design'], (r, s) => {
  assert.equal(r.code, 0, r.stderr)
  assert.deepEqual(JSON.parse(r.stdout), { labels: ['factory:design'] })
}))

test('comment posts the body file verbatim', async () => {
  const body = '<b> & > text\n\n- x\n'
  await withStub({
    Issue: labelIssue([]).Issue,
    CommentCreate: () => ({ data: { commentCreate: { success: true } } }),
  }, ['comment', 'ENG-123', '--body-file', tmpFile(body)], (r, s) => {
    assert.equal(r.code, 0, r.stderr)
    assert.deepEqual(JSON.parse(r.stdout), { ok: true })
    const v = s.requests.find(q => q.body.operationName === 'CommentCreate').body.variables
    assert.deepEqual(v.input, { issueId: 'iss-1', body })
  })
})

test('body file symlink is refused before any request', async () => {
  const real = tmpFile('secret')
  const link = join(mkdtempSync(join(tmpdir(), 'linear-')), 'link.md')
  symlinkSync(real, link)
  for (const args of [['comment', 'ENG-123', '--body-file', link], ['create', '--team', 'ENG', '--title', 'T', '--body-file', link]]) {
    await withStub({ ...TEAM, ...labelIssue([]) }, args, (r, s) => {
      assert.equal(r.code, 1)
      assert.equal(r.stderr, 'linear: body file is a symlink\n')
      assert.equal(s.requests.length, 0)
    })
  }
})

test('close picks the lowest-position completed state', () => withStub({
  ...labelIssue([]),
  TeamStates: () => ({ data: { team: { states: { nodes: [
    { id: 's1', name: 'Doing', type: 'started', position: 1 },
    { id: 's3', name: 'Done', type: 'completed', position: 3 },
    { id: 's2', name: 'Shipped', type: 'completed', position: 2 },
    { id: 's4', name: 'Nope', type: 'canceled', position: 4 },
  ] } } } }),
  IssueUpdate: () => ({ data: { issueUpdate: { success: true } } }),
}, ['close', 'ENG-123'], (r, s) => {
  assert.equal(r.code, 0, r.stderr)
  assert.deepEqual(JSON.parse(r.stdout), { state: 'Shipped' })
  const v = s.requests.find(q => q.body.operationName === 'IssueUpdate').body.variables
  assert.deepEqual(v, { id: 'iss-1', input: { stateId: 's2' } })
}))

test('close errors when the team has no completed state', () => withStub({
  ...labelIssue([]),
  TeamStates: () => ({ data: { team: { states: { nodes: [{ id: 's1', name: 'Doing', type: 'started', position: 1 }] } } } }),
}, ['close', 'ENG-123'], (r, s) => {
  assert.equal(r.code, 1)
  assert.equal(r.stderr, 'linear: no completed state for team\n')
  assert.ok(!ops(s).includes('IssueUpdate'))
}))

test('list pages and maps state', () => {
  const n = (identifier, o = {}) => ({ identifier, title: `t-${identifier}`, url: `u/${identifier}`, updatedAt: '2026-01-01',
    completedAt: null, canceledAt: null, state: { type: 'started' }, labels: { nodes: [{ name: 'factory:build' }] }, ...o })
  const page = (nodes, next) => ({ data: { issues: { nodes, pageInfo: { hasNextPage: !!next, endCursor: next ?? null } } } })
  return withStub({
    ...TEAM,
    Issues: v => v.after ? page([n('ENG-3', { state: { type: 'canceled' }, canceledAt: 'C' })]) : page([n('ENG-1'), n('ENG-2', { state: { type: 'completed' }, completedAt: 'D' })], 'c1'),
  }, ['list', '--team', 'ENG', '--label', 'factory:build'], (r, s) => {
    assert.equal(r.code, 0, r.stderr)
    const out = JSON.parse(r.stdout)
    assert.equal(out.length, 3)
    assert.deepEqual(out[0], { number: 'ENG-1', title: 't-ENG-1', labels: [{ name: 'factory:build' }], updatedAt: '2026-01-01', url: 'u/ENG-1', state: 'OPEN', closedAt: null })
    assert.deepEqual([out[1].state, out[1].closedAt], ['CLOSED', 'D'])
    assert.deepEqual([out[2].state, out[2].closedAt], ['CLOSED', 'C'])
    assert.deepEqual(s.requests[0].body.variables.filter, { team: { key: { eq: 'ENG' } }, labels: { some: { name: { eq: 'factory:build' } } } })
  })
})

test('view of a missing issue says issue not found', () => withStub({ Issue: () => ({ data: { issue: null } }) }, ['view', 'ENG-404'], r => {
  assert.equal(r.code, 1)
  assert.equal(r.stderr, 'linear: issue not found: ENG-404\n')
}))

test('label usage errors send zero requests', async () => {
  for (const [args, msg] of [
    [['label', 'ENG-123'], 'linear: missing --add\n'],
    [['label', 'ENG-123', '--add', 'Bad Name'], 'linear: invalid label name: Bad Name\n'],
    [['label', 'ENG-123', '--add', 'ok', '--remove', 'Bad Name'], 'linear: invalid label name: Bad Name\n'],
    [['label', 'ENG-123', '--add', 'same', '--remove', 'same'], 'linear: --add and --remove name the same label\n'],
  ]) {
    await withStub(labelIssue([]), args, (r, s) => {
      assert.equal(r.code, 1)
      assert.equal(r.stderr, msg)
      assert.equal(s.requests.length, 0)
    })
  }
})

test('label applies the add before the remove', () => withStub({
  ...labelIssue(['factory:intake']),
  TeamLabels: () => labelPage([L('factory:design')]),
  IssueAddLabel: () => ({ data: { issueAddLabel: { success: true } } }),
  IssueRemoveLabel: () => ({ data: { issueRemoveLabel: { success: true } } }),
}, ['label', 'ENG-123', '--add', 'factory:design', '--remove', 'factory:intake'], (r, s) => {
  const ops = s.requests.map(q => q.body.operationName).filter(o => o.startsWith('IssueAdd') || o.startsWith('IssueRemove'))
  assert.deepEqual(ops, ['IssueAddLabel', 'IssueRemoveLabel'])
}))

// ---- second-opinion hardening ----
test('trusted: app accounts are never trusted creators or editors', async () => {
  const APP = { id: 'u1', active: true, guest: false, app: true }
  assert.equal((await verdict({ creator: APP })).out, 'untrusted')
  const { out, s } = await verdict({}, () => histPage([edit(MEMBER, [MEMBER, APP])]))
  assert.equal(out, 'untrusted')
  const q = s.requests.find(r => r.body.operationName === 'IssueHistory').body.query
  assert.match(q, /actor \{ id active guest app \}/)
  assert.match(q, /descriptionUpdatedBy \{ id active guest app \}/)
  assert.equal((await verdict({}, () => histPage([edit(APP)]))).out, 'untrusted')
  assert.equal((await verdict({}, () => histPage([{ updatedDescription: false, fromTitle: 'a', toTitle: 'b', actor: APP }]))).out, 'untrusted')
})

test('trusted: bot-performed title or description edits are untrusted', async () => {
  const bot = { botActor: { id: 'b1' } }
  assert.equal((await verdict({}, () => histPage([{ ...edit(MEMBER), ...bot }]))).out, 'untrusted')
  assert.equal((await verdict({}, () => histPage([{ updatedDescription: false, fromTitle: 'a', toTitle: 'b', actor: MEMBER, ...bot }]))).out, 'untrusted')
  assert.equal((await verdict({}, () => histPage([{ updatedDescription: false, actor: MEMBER, ...bot }]))).out, 'trusted')
})

test('a mutation reporting success:false fails and stops the label swap', () => withStub({
  ...labelIssue(['factory:intake']),
  TeamLabels: () => labelPage([L('factory:design'), L('factory:intake')]),
  IssueAddLabel: () => ({ data: { issueAddLabel: { success: false } } }),
  IssueRemoveLabel: () => ({ data: { issueRemoveLabel: { success: true } } }),
}, ['label', 'ENG-123', '--add', 'factory:design', '--remove', 'factory:intake'], (r, s) => {
  assert.equal(r.code, 1)
  assert.equal(r.stderr, 'linear: issueAddLabel failed\n')
  assert.equal(s.requests.filter(q => q.body.operationName === 'IssueRemoveLabel').length, 0)
}))

test('GraphQL error text is single-line and never echoes the key', async () => {
  const s = await stub({ Viewer: () => ({ errors: [{ message: `bad\nkey ${KEY}` }, { message: 'two' }] }) })
  try {
    const r = await cli(['whoami'], { env: { LINEAR_API_KEY: KEY, LINEAR_API_URL: s.url } })
    assert.equal(r.code, 1)
    assert.equal(r.stderr, 'linear: bad key [redacted]; two\n')
    noLeak(r)
  } finally { s.close() }
})

test('trusted: creator and every editor must be members of the issue team', async () => {
  const OUT = { id: 'u9', active: true, guest: false }
  assert.equal((await verdict({ creator: OUT })).out, 'untrusted')
  assert.equal((await verdict({}, () => histPage([edit(MEMBER, [MEMBER, OUT])]))).out, 'untrusted')
  assert.equal((await verdict({}, () => histPage([edit(OUT)]))).out, 'untrusted')
  assert.equal((await verdict({}, () => histPage([{ updatedDescription: false, fromTitle: 'a', toTitle: 'b', actor: OUT }]))).out, 'untrusted')
  const { out, s } = await verdict({ creator: OUT }, undefined, v => v.after ? memberPage(['u9']) : memberPage(['u1'], 'm1'))
  assert.equal(out, 'trusted')
  const m = s.requests.filter(q => q.body.operationName === 'TeamMembers')
  assert.equal(m.length, 2)
  assert.equal(m[0].body.variables.teamId, 'team-1')
  assert.equal(m[1].body.variables.after, 'm1')
})

async function available({ labels = [], blockers = [], state = 'backlog', twoPages = false } = {}) {
  const s = await stub({ Blockers: ({ after }) => ({ data: { issue: {
    state: { type: state }, labels: { nodes: labels.map(name => ({ name })) },
    inverseRelations: twoPages && !after
      ? { nodes: [], pageInfo: { hasNextPage: true, endCursor: 'c1' } }
      : {
          nodes: blockers.map(([type, identifier, st]) => ({ type, issue: { identifier, state: { type: st } } })),
          pageInfo: { hasNextPage: false, endCursor: null },
        },
  } } }) })
  try {
    const r = await cli(['available', 'ENG-123'], { env: { LINEAR_API_KEY: KEY, LINEAR_API_URL: s.url } })
    noLeak(r)
    assert.equal(r.code, 0, r.stderr)
    return r.stdout.trim()
  } finally { s.close() }
}

test('available: free when nothing holds or blocks the issue', async () => {
  assert.equal(await available({ labels: ['foundry', 'bug'] }), 'available')
})

test('available: the in-progress label of Foundry holds the issue', async () => {
  assert.equal(await available({ labels: ['foundry', 'foundry:in-progress'] }), 'held by Foundry (foundry:in-progress)')
})

test('available: names every open blocker on any page, ignoring finished ones and other links', async () => {
  const blockers = [
    ['blocks', 'ENG-1', 'completed'], ['blocks', 'ENG-2', 'canceled'], ['related', 'ENG-3', 'started'],
    ['blocks', 'ENG-4', 'started'], ['blocks', 'ENG-5', 'backlog'],
  ]
  assert.equal(await available({ blockers }), 'blocked by ENG-4, ENG-5')
  assert.equal(await available({ blockers, twoPages: true }), 'blocked by ENG-4, ENG-5')
  assert.equal(await available({ blockers: blockers.slice(0, 3) }), 'available')
})

test('available: a closed issue is not available', async () => {
  assert.equal(await available({ state: 'completed' }), 'closed')
})

test('available: an unknown issue fails instead of passing', async () => {
  const s = await stub({ Blockers: () => ({ data: { issue: null } }) })
  try {
    const r = await cli(['available', 'ENG-123'], { env: { LINEAR_API_KEY: KEY, LINEAR_API_URL: s.url } })
    assert.equal(r.code, 1)
    assert.equal(r.stderr, 'linear: issue not found: ENG-123\n')
  } finally { s.close() }
})
