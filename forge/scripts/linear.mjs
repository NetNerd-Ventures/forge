#!/usr/bin/env node
// linear.mjs <command> [...]
//
// Minimal Linear GraphQL CLI for the /factory pipeline (Node 22, no dependencies).
// Prints JSON on stdout on success; errors go to stderr as `linear: <msg>`.
//
// Env:
//   LINEAR_API_KEY  required. Sent as the raw Authorization header (no "Bearer"
//                   prefix). Read from the environment only; never printed.
//   LINEAR_API_URL  optional endpoint override (default https://api.linear.app/graphql);
//                   used by tests to point at a stub server.
//
// Exit codes: 0 ok, 1 API or usage error, 2 LINEAR_API_KEY not set.
//
// Commands:
//   whoami         verify the key works (query Viewer); prints {"ok":true}, nothing about the user.
//   view <ID>      issue as {id,title,body,url,state:OPEN|CLOSED,closedAt,labels:[name],
//                  creator:{active,guest}|null}. CLOSED = workflow state completed/canceled.
//   trusted <ID>   prints `trusted` (creator active and not guest) or `untrusted`; exit 0 either way.
//
// <ID> is a Linear identifier such as ENG-123 (validated before any request).
//
// Every request carries a named GraphQL operation (operationName) so the test
// stub can route on it.
import { parseArgs } from 'node:util'

class UsageError extends Error {}

async function gql(operationName, query, variables = {}) {
  const key = process.env.LINEAR_API_KEY
  const url = process.env.LINEAR_API_URL || 'https://api.linear.app/graphql'
  const res = await fetch(url, {
    method: 'POST',
    headers: { 'content-type': 'application/json', authorization: key },
    body: JSON.stringify({ query, variables, operationName }),
    signal: AbortSignal.timeout(30000),
  })
  if (!res.ok) throw new Error(`HTTP ${res.status}`)
  const body = await res.json().catch(() => { throw new Error('invalid JSON response') })
  if (body.errors?.length) throw new Error(body.errors.map(e => e.message).join('; '))
  return body.data
}

function assertId(id) {
  if (!/^[A-Z][A-Z0-9]*-[0-9]+$/.test(id ?? '')) throw new UsageError(`invalid issue id: ${id}`)
}

async function fetchIssue(id) {
  assertId(id)
  const { issue } = await gql('Issue', `query Issue($id: String!) { issue(id: $id) {
    identifier title description url completedAt canceledAt
    state { type } labels { nodes { name } } creator { active guest } } }`, { id })
  return issue
}

// Dispatch table: later tasks add subcommands here.
const commands = {
  async whoami() {
    await gql('Viewer', 'query Viewer { viewer { id } }')
    return { ok: true }
  },
  async view(id) {
    const i = await fetchIssue(id)
    const closed = ['completed', 'canceled'].includes(i.state.type)
    return {
      id: i.identifier, title: i.title, body: i.description ?? '', url: i.url,
      state: closed ? 'CLOSED' : 'OPEN',
      closedAt: closed ? (i.completedAt ?? i.canceledAt ?? null) : null,
      labels: i.labels.nodes.map(l => l.name),
      creator: i.creator ? { active: i.creator.active, guest: i.creator.guest } : null,
    }
  },
  async trusted(id) {
    const c = (await fetchIssue(id)).creator
    return c && c.active && !c.guest ? 'trusted' : 'untrusted'
  },
}

async function main() {
  const { positionals } = parseArgs({ allowPositionals: true, strict: false })
  const [cmd, ...args] = positionals
  if (!Object.hasOwn(commands, cmd ?? '')) throw new UsageError(`unknown command${cmd ? `: ${cmd}` : ''}`)
  if (!process.env.LINEAR_API_KEY) {
    process.stderr.write('linear: LINEAR_API_KEY is not set\n')
    process.exit(2)
  }
  const out = await commands[cmd](...args)
  console.log(typeof out === 'string' ? out : JSON.stringify(out))
}

main().catch(e => {
  process.stderr.write(`linear: ${e.message}\n`)
  process.exit(1)
})
