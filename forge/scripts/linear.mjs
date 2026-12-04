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
//   whoami   verify the key works (query Viewer); prints {"ok":true}, nothing about the user.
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
  })
  if (!res.ok) throw new Error(`HTTP ${res.status}`)
  const body = await res.json()
  if (body.errors?.length) throw new Error(body.errors.map(e => e.message).join('; '))
  return body.data
}

// Dispatch table: later tasks add subcommands here.
const commands = {
  async whoami() {
    await gql('Viewer', 'query Viewer { viewer { id } }')
    return { ok: true }
  },
}

async function main() {
  const { positionals } = parseArgs({ allowPositionals: true, strict: false })
  const [cmd] = positionals
  if (!Object.hasOwn(commands, cmd ?? '')) throw new UsageError(`unknown command${cmd ? `: ${cmd}` : ''}`)
  if (!process.env.LINEAR_API_KEY) {
    process.stderr.write('linear: LINEAR_API_KEY is not set\n')
    process.exit(2)
  }
  console.log(JSON.stringify(await commands[cmd]()))
}

main().catch(e => {
  process.stderr.write(`linear: ${e.message}\n`)
  process.exit(1)
})
