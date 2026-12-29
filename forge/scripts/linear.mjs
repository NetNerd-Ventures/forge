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
//   trusted <ID>   prints `trusted` or `untrusted`; exit 0 either way. Trusted only when the
//                  creator is present, active and not guest, the issue was not created by an
//                  integration or external user, and every description or title edit in its history
//                  was made by a present, active, non-guest actor (null actor = untrusted). Grouped
//                  entries must also list editors (descriptionUpdatedBy), all active non-guest.
//                  Creator and every editor must also be members of the issue's team (Team.members);
//                  app accounts (User.app) never count; an edit with a botActor is untrusted.
//                  Also untrusted: integration source, Asks requester, or created from a comment.
//                  Limits: deleted users may be absent from descriptionUpdatedBy, and the check is
//                  only as complete as the history Linear keeps.
//   available <ID> prints `available`, or why the issue must not be started: `closed`,
//                  `held by Foundry (foundry:in-progress)` or `blocked by <ID>, <ID>` (open issues
//                  with a Linear "blocks" link to it); exit 0 either way.
//
//   create --team <KEY> --title <t> --body-file <path>   -> {id,url}
//   ensure-labels --team <KEY> <name>...   create missing team labels (workspace labels count as present) -> {created:[name]}
//   label <ID> --add <name> [--remove <name>]   idempotent; no request when nothing changes -> {labels:[name]}
//   comment <ID> --body-file <path>   -> {ok:true}
//   close <ID>   move to the team's first completed state -> {state:<name>}
//   list --team <KEY> --label <name>   gh-style [{number,title,labels:[{name}],updatedAt,url,state,closedAt}]
// Body files are read verbatim as UTF-8; a symlink is refused.
//
// <ID> is a Linear identifier such as ENG-123 (validated before any request).
//
// Every request carries a named GraphQL operation (operationName) so the test
// stub can route on it.
import { parseArgs } from 'node:util'
import { lstat, readFile } from 'node:fs/promises'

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
  if (body.errors?.length) {
    const msg = body.errors.map(e => String(e.message)).join('; ').replace(/\s+/g, ' ')
    throw new Error(key ? msg.replaceAll(key, '[redacted]') : msg)
  }
  // every mutation selects `success`; false means the write did not happen
  for (const [field, v] of Object.entries(body.data ?? {})) if (v?.success === false) throw new Error(`${field} failed`)
  return body.data
}

function assertId(id) {
  if (!/^[A-Z][A-Z0-9]*-[0-9]+$/.test(id ?? '')) throw new UsageError(`invalid issue id: ${id}`)
}

async function fetchIssue(id) {
  assertId(id)
  const { issue } = await gql('Issue', `query Issue($id: String!) { issue(id: $id) {
    id identifier title description url completedAt canceledAt team { id }
    state { type } labels { nodes { id name } } creator { id active guest app } botActor { id } externalUserCreator { id }
    integrationSourceType asksExternalUserRequester { id } sourceComment { id } } }`, { id })
  if (!issue) throw new Error(`issue not found: ${id}`)
  return issue
}

// CLOSED = workflow state completed/canceled.
function stateOf(i) {
  const closed = ['completed', 'canceled'].includes(i.state.type)
  return { state: closed ? 'CLOSED' : 'OPEN', closedAt: closed ? (i.completedAt ?? i.canceledAt ?? null) : null }
}

// Collect every node of a paged connection; `pick(data)` returns the connection.
async function pages(op, query, vars, pick) {
  const nodes = []
  for (let after = null; ;) {
    const c = pick(await gql(op, query, { ...vars, after }))
    nodes.push(...c.nodes)
    if (!c.pageInfo.hasNextPage) return nodes
    after = c.pageInfo.endCursor
  }
}

const need = (v, flag) => { if (!v) throw new UsageError(`missing --${flag}`); return v }
const teamKey = k => {
  if (!/^[A-Z][A-Z0-9]*$/.test(need(k, 'team'))) throw new UsageError(`invalid team key: ${k}`)
  return k
}
const labelName = n => {
  if (!/^[a-z0-9:_-]+$/.test(n ?? '')) throw new UsageError(`invalid label name: ${n}`)
  return n
}

async function teamId(key) {
  const { teams } = await gql('Team', 'query Team($key: String!) { teams(filter: {key: {eq: $key}}, first: 1) { nodes { id } } }', { key })
  if (!teams.nodes[0]) throw new Error(`team not found: ${key}`)
  return teams.nodes[0].id
}

// Labels visible to the team: team-level plus workspace-level (team is null).
const teamLabels = id => pages('TeamLabels', `query TeamLabels($teamId: ID!, $after: String) {
  issueLabels(filter: {or: [{team: {id: {eq: $teamId}}}, {team: {null: true}}]}, first: 100, after: $after) {
    nodes { id name } pageInfo { hasNextPage endCursor } } }`, { teamId: id }, d => d.issueLabels)

async function bodyFile(path) {
  if ((await lstat(need(path, 'body-file'))).isSymbolicLink()) throw new Error('body file is a symlink')
  return readFile(path, 'utf8')
}

// Dispatch table: every command is (opts, ...positionals).
const commands = {
  async whoami() {
    await gql('Viewer', 'query Viewer { viewer { id } }')
    return { ok: true }
  },
  async view(_, id) {
    const i = await fetchIssue(id)
    return {
      id: i.identifier, title: i.title, body: i.description ?? '', url: i.url, ...stateOf(i),
      labels: i.labels.nodes.map(l => l.name),
      creator: i.creator ? { active: i.creator.active, guest: i.creator.guest } : null,
    }
  },
  async trusted(_, id) {
    const i = await fetchIssue(id)
    if (!i.creator || i.botActor || i.externalUserCreator || i.integrationSourceType
      || i.asksExternalUserRequester || i.sourceComment) return 'untrusted'
    // members of the issue's team stand in for GitHub's write-access check
    const team = new Set((await pages('TeamMembers', `query TeamMembers($teamId: String!, $after: String) {
      team(id: $teamId) { members(first: 100, after: $after) { nodes { id } pageInfo { hasNextPage endCursor } } } }`,
    { teamId: i.team.id }, d => d.team.members)).map(u => u.id))
    const ok = u => u && u.active && !u.guest && !u.app && team.has(u.id)
    if (!ok(i.creator)) return 'untrusted'
    const history = await pages('IssueHistory', `query IssueHistory($id: String!, $after: String) {
      issue(id: $id) { history(first: 100, after: $after, includeArchived: true) {
        nodes { updatedDescription fromTitle toTitle actor { id active guest app } botActor { id } descriptionUpdatedBy { id active guest app } } pageInfo { hasNextPage endCursor } } } }`,
    { id }, d => d.issue.history)
    const titled = h => h.fromTitle != null || h.toTitle != null
    return history.every(h => (!h.updatedDescription && !titled(h)) || (ok(h.actor) && !h.botActor
      && (!h.updatedDescription || (h.descriptionUpdatedBy?.length > 0 && h.descriptionUpdatedBy.every(ok))))) ? 'trusted' : 'untrusted'
  },
  async available(_, id) {
    assertId(id)
    let issue
    const links = await pages('Blockers', `query Blockers($id: String!, $after: String) { issue(id: $id) {
      state { type } labels(first: 100) { nodes { name } }
      inverseRelations(first: 100, after: $after) {
        nodes { type issue { identifier state { type } } } pageInfo { hasNextPage endCursor } } } }`, { id }, d => {
      if (!d.issue) throw new Error(`issue not found: ${id}`)
      issue = d.issue
      return issue.inverseRelations
    })
    if (stateOf(issue).state === 'CLOSED') return 'closed'
    if (issue.labels.nodes.some(l => l.name === 'foundry:in-progress')) return 'held by Foundry (foundry:in-progress)'
    const open = links.filter(l => l.type === 'blocks' && stateOf(l.issue).state === 'OPEN').map(l => l.issue.identifier)
    return open.length ? `blocked by ${open.join(', ')}` : 'available'
  },
  async create(o) {
    const key = teamKey(o.team), title = need(o.title, 'title')
    const description = await bodyFile(o['body-file'])
    const input = { teamId: await teamId(key), title, description }
    const { issueCreate } = await gql('IssueCreate', `mutation IssueCreate($input: IssueCreateInput!) {
      issueCreate(input: $input) { success issue { identifier url } } }`, { input })
    return { id: issueCreate.issue.identifier, url: issueCreate.issue.url }
  },
  async 'ensure-labels'(o, ...names) {
    const key = teamKey(o.team)
    if (!names.length) throw new UsageError('missing label names')
    names.forEach(labelName)
    const id = await teamId(key)
    const have = new Set((await teamLabels(id)).map(l => l.name))
    const created = []
    for (const name of new Set(names)) {
      if (have.has(name)) continue
      await gql('LabelCreate', `mutation LabelCreate($input: IssueLabelCreateInput!) {
        issueLabelCreate(input: $input) { success } }`, { input: { name, teamId: id } })
      created.push(name)
    }
    return { created }
  },
  async label(o, id) {
    const add = labelName(need(o.add, 'add')), remove = o.remove && labelName(o.remove)
    if (add === remove) throw new UsageError('--add and --remove name the same label')
    const i = await fetchIssue(id)
    const mut = (op, field, labelId) => gql(op, `mutation ${op}($id: String!, $labelId: String!) {
      ${field}(id: $id, labelId: $labelId) { success } }`, { id: i.id, labelId })
    let labels = i.labels.nodes
    const out = remove && labels.find(l => l.name === remove)
    let inn = null
    if (!labels.some(l => l.name === add)) {
      inn = (await teamLabels(i.team.id)).find(l => l.name === add)
      if (!inn) throw new Error(`label not found: ${add}`)
    }
    // add first: a crash between the two never leaves the issue with neither label
    if (inn) { await mut('IssueAddLabel', 'issueAddLabel', inn.id); labels = [...labels, inn] }
    if (out) { await mut('IssueRemoveLabel', 'issueRemoveLabel', out.id); labels = labels.filter(l => l !== out) }
    return { labels: labels.map(l => l.name) }
  },
  async comment(o, id) {
    assertId(id)
    const body = await bodyFile(o['body-file'])
    const i = await fetchIssue(id)
    await gql('CommentCreate', `mutation CommentCreate($input: CommentCreateInput!) {
      commentCreate(input: $input) { success } }`, { input: { issueId: i.id, body } })
    return { ok: true }
  },
  async close(_, id) {
    const i = await fetchIssue(id)
    const { team } = await gql('TeamStates', `query TeamStates($teamId: String!) {
      team(id: $teamId) { states(first: 100) { nodes { id name type position } } } }`, { teamId: i.team.id })
    // ponytail: first 100 states only; teams have a handful, page if that ever changes
    const done = team.states.nodes.filter(s => s.type === 'completed').sort((a, b) => a.position - b.position)[0]
    if (!done) throw new Error('no completed state for team')
    await gql('IssueUpdate', `mutation IssueUpdate($id: String!, $input: IssueUpdateInput!) {
      issueUpdate(id: $id, input: $input) { success } }`, { id: i.id, input: { stateId: done.id } })
    return { state: done.name }
  },
  async list(o) {
    const filter = { team: { key: { eq: teamKey(o.team) } }, labels: { some: { name: { eq: labelName(need(o.label, 'label')) } } } }
    const nodes = await pages('Issues', `query Issues($filter: IssueFilter, $after: String) {
      issues(filter: $filter, first: 100, after: $after) {
        nodes { identifier title url updatedAt completedAt canceledAt state { type } labels { nodes { name } } }
        pageInfo { hasNextPage endCursor } } }`, { filter }, d => d.issues)
    return nodes.map(i => ({
      number: i.identifier, title: i.title, labels: i.labels.nodes.map(l => ({ name: l.name })),
      updatedAt: i.updatedAt, url: i.url, ...stateOf(i),
    }))
  },
}

async function main() {
  const { positionals, values } = parseArgs({ allowPositionals: true, strict: true, options: {
    team: { type: 'string' }, title: { type: 'string' }, 'body-file': { type: 'string' },
    add: { type: 'string' }, remove: { type: 'string' }, label: { type: 'string' } } })
  const [cmd, ...args] = positionals
  if (!Object.hasOwn(commands, cmd ?? '')) throw new UsageError(`unknown command${cmd ? `: ${cmd}` : ''}`)
  if (!process.env.LINEAR_API_KEY) {
    process.stderr.write('linear: LINEAR_API_KEY is not set\n')
    process.exit(2)
  }
  const out = await commands[cmd](values, ...args)
  console.log(typeof out === 'string' ? out : JSON.stringify(out))
}

main().catch(e => {
  process.stderr.write(`linear: ${e.message}\n`)
  process.exit(1)
})
