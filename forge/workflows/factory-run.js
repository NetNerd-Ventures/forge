export const meta = {
  name: 'factory-run',
  description: 'Run GitHub or Linear issues through intake, design, build, five reviews, fix loop, PR, approver and merge',
  phases: [
    { title: 'Intake' }, { title: 'Design' }, { title: 'Build' }, { title: 'Review' },
    { title: 'PR' }, { title: 'Approve' }, { title: 'Close' },
  ],
}

// args: { repo, base, pipeline, openPr: push|gh, models, prompts: {<stage>: tpl}, items: [{issue, title, body, branch, worktree, force}],
//   issues?: {provider: 'github'|'linear', team, cli} } (issues absent = GitHub; Linear needs team key and an absolute linear.mjs path)
//   foundry?: {cli} (absent = the run is not reported to Foundry; absolute foundry.mjs path)
// Called directly (e.g. its auto-registered slash command) with raw text instead of the skill's prepared object.
if (!args || typeof args !== 'object' || !Array.isArray(args.items)) {
  return [{ issue: null, label: 'factory:blocked', pr_url: null, rounds: 0,
    reason: 'workflow needs the args the factory skill prepares; run /forge:factory <issues> instead' }]
}
const M = args.models
const P = args.prompts
const SKIP = 'not applicable (intake)'
const KINDS = ['code', 'ux', 'ui', 'security', 'scalability']
const STANDALONE = 'as a single standalone command, unquoted, with nothing chained or piped before or after it'

const str = { type: 'string' }
const bool = { type: 'boolean' }
const obj = (properties, required = Object.keys(properties)) => ({ type: 'object', properties, required })
const INTAKE = obj({ go: bool, risk: { type: 'string', enum: ['low', 'medium', 'high'] }, touches_ui: bool, summary: str, rationale: str })
const BUILD = obj({ ok: bool, summary: str, failing_command: str })
const FINDING = obj({ severity: { type: 'string', enum: ['blocking', 'advisory'] }, file: str, line: { type: 'integer' }, issue: str, fix: str })
const REVIEW = obj({ pass: bool, checked: str, findings: { type: 'array', items: FINDING } })
const APPROVER = obj({ decision: { type: 'string', enum: ['auto-merge', 'human'] }, reasoning: str })
const OPS = obj({ ok: bool, detail: str, url: str })

// Substitute {{vars}}; values are HTML-escaped so issue text cannot close an <issue_text> fence.
function fill(tpl, vars) {
  return tpl.replace(/\{\{(\w+)\}\}/g, (_, k) => {
    if (vars[k] === undefined || vars[k] === null) throw new Error(`missing var: ${k}`)
    return String(vars[k]).replace(/</g, '&lt;').replace(/>/g, '&gt;')
  })
}

function reviewPlan(models, intake) {
  return KINDS.map(kind => {
    const model = kind === 'code' ? models.review.code[intake.risk === 'high' ? 'high' : 'default'] : models.review[kind]
    const skip = !intake.touches_ui && (kind === 'ux' || kind === 'ui')
    return { kind, model, skip, reason: skip ? SKIP : '' }
  })
}

const block = issue => ({ severity: 'blocking', file: '', line: 0, issue, fix: '' })

// results: [{kind, result}] where result is a REVIEW object or null.
function roundVerdict(results) {
  const blocking = [], advisory = []
  for (const { kind, result } of results) {
    if (!result) { blocking.push(block(`${kind} review agent failed`)); continue }
    const b = result.findings.filter(f => f.severity === 'blocking')
    if (!result.pass && !b.length) b.push(block(`${kind} review failed without findings`))
    blocking.push(...b.map(f => ({ ...f, kind })))
    advisory.push(...result.findings.filter(f => f.severity === 'advisory').map(f => ({ ...f, kind })))
  }
  return { pass: blocking.length === 0, blocking, advisory }
}

function nextStep(pass, round, max) {
  if (pass) return 'pr'
  return round > max ? 'blocked' : 'fix'
}

function finalDecision(ci, approver) {
  return ci === 'pass' && approver && approver.decision === 'auto-merge' ? 'auto-merge' : 'human'
}

class Stop extends Error {}
class FoundryStop extends Stop {}

const BRANCH_RE = /^factory\/([0-9]+|[a-z][a-z0-9]*-[0-9]+)-[a-z0-9-]+$/
const LINEAR_ID_RE = /^[A-Z][A-Z0-9]*-[0-9]+$/
const TEAM_RE = /^[A-Z][A-Z0-9]*$/
const WORKTREE_RE = /^[A-Za-z0-9/._-]+$/
const SHA_RE = /^[0-9a-f]{40}$/
const REPO_RE = /^[A-Za-z0-9._-]+\/[A-Za-z0-9._-]+$/
const BASE_RE = /^[A-Za-z0-9._/-]+$/
const I = args.issues || { provider: 'github' }
const linear = I.provider === 'linear'
const cliOk = p => typeof p === 'string' && p.startsWith('/') && WORKTREE_RE.test(p) && !p.includes('..')
const issuesOk = I.provider === 'github' ||
  (linear && TEAM_RE.test(I.team) && cliOk(I.cli))
const idOk = id => linear ? typeof id === 'string' && LINEAR_ID_RE.test(id) : Number.isInteger(id) || (typeof id === 'string' && /^[0-9]+$/.test(id))
// Tracker commands per provider; each returns standalone command text. PRs, CI and merge stay on gh.
const TRACKER = {
  github: {
    ref: id => `#${id}`,
    label: (id, add, remove) => [`Run gh issue edit ${id} --add-label ${add} ${STANDALONE}`,
      remove ? `then run gh issue edit ${id} --remove-label ${remove} ${STANDALONE}` : null],
    comment: (id, file) => `gh issue comment ${id} --body-file ${file}`,
    close: id => `gh issue close ${id}`,
    closes: id => `Closes #${id}`,
  },
  linear: {
    ref: id => id,
    label: (id, add, remove) => [`Run node ${I.cli} label ${id} --add ${add}${remove ? ` --remove ${remove}` : ''} ${STANDALONE}`],
    comment: (id, file) => `node ${I.cli} comment ${id} --body-file ${file}`,
    close: id => `node ${I.cli} close ${id}`,
    closes: id => `Fixes ${id}`,
  },
}
const T = TRACKER[linear ? 'linear' : 'github']
const argsOk = typeof args.repo === 'string' && typeof args.base === 'string' &&
  REPO_RE.test(args.repo) && BASE_RE.test(args.base) && !args.base.includes('..')

// GitHub and Linear items are both reported (Foundry takes an issue number or a Linear key).
const F = args.foundry || null
// Item result -> how its Foundry run ends: [outcome, stage, note].
const FINISH = {
  'factory:merged': ['completed', 'approval', 'merged'],
  'factory:rejected': ['completed', 'intake', 'rejected-at-intake'],
  'factory:needs-human': ['completed', 'needs-human', 'waiting-on-a-person'],
  'factory:approved-merge': ['completed', 'needs-human', 'merge-refused'],
  'factory:blocked': ['failed', 'blocked', 'blocked'],
}

async function runItem(it) {
  let round = 0, pr_url = null
  const out = (label, reason, extra = {}) => ({ issue: it.issue, label, pr_url, rounds: round, reason, ...extra })
  if (!argsOk) return out('factory:blocked', 'invalid repo/base')
  if (!issuesOk || !idOk(it.issue) || (linear && !it.issue.startsWith(I.team + '-'))) return out('factory:blocked', 'invalid issues provider or issue id')
  if (F && !cliOk(F.cli)) return out('factory:blocked', 'invalid foundry cli')
  // forge-ci open-pr.yml opens PRs only on push events, so a dispatch-only repo cannot get one.
  if (!['push', 'gh'].includes(args.openPr)) return out('factory:blocked', `unsupported openPr mode ${args.openPr}: needs an open-pr.yml with a push trigger`)
  // Branch and worktree are interpolated into ops commands, so they must be inert tokens.
  if (!BRANCH_RE.test(it.branch) || !WORKTREE_RE.test(it.worktree) || it.worktree.includes('..')) {
    return out('factory:blocked', 'invalid branch/worktree')
  }
  const slug = it.branch.replace(/^factory\//, '')
  const v = { repo: args.repo, base: args.base, issue: it.issue, ref: T.ref(it.issue), title: it.title, body: it.body ?? '',
    branch: it.branch, worktree: it.worktree, spec_path: `docs/specs/factory-${slug}.md` }
  let current = null

  // `action` is built only from script-controlled values; every free-text payload goes in
  // `comment`, which ops.md fences as untrusted and uses only as a --body-file.
  const ops = (step, action, phase, comment = '') =>
    agent(fill(P.ops, { ...v, action, comment }), { label: `ops:${step}#${it.issue}`, phase, schema: OPS, model: M.ops })
  const must = async (step, action, phase, comment) => {
    const r = await ops(step, action, phase, comment)
    if (!r || !r.ok) throw new Stop(`ops ${step} failed: ${r ? r.detail : 'agent failed'}`)
    return r
  }
  // Per item and step, so parallel items never share a body file; beside the (validated) worktree,
  // not in shared /tmp, so another user cannot pre-create or symlink the path.
  // Named after the worktree (<repo>-factory-<N>), so two repos' issue #12 never share a file.
  const file = step => `${it.worktree.replace(/\/[^/]*$/, '')}/.factory-bodies/${it.worktree.split('/').pop()}-${step}.md`
  // Labels are one at a time: add the new one, remove the previous one, post a stage comment.
  const labelAction = (step, label) => {
    const [first, ...rest] = T.label(it.issue, label, current && current !== label ? current : null)
    return [`set the issue's factory status label to ${label}. ${first}`, ...rest,
      `then run ${T.comment(it.issue, file(step))} ${STANDALONE}`].filter(Boolean).join('; ')
  }
  const setLabel = async (step, label, text, phase) => {
    await must(step, labelAction(step, label), phase, text)
    current = label
    log(`#${it.issue}: ${label}`)
  }

  // Foundry reporting. Never throws and never changes an item's result, except that a stop ends it.
  let reported = 'intake'
  // The PR URL comes from an agent, so only a pull request of this repo reaches a command.
  const prPrefix = `https://github.com/${args.repo}/pull/`
  const prFlag = () => typeof pr_url === 'string' && pr_url.startsWith(prPrefix) && /^[0-9]+$/.test(pr_url.slice(prPrefix.length)) ? ` --pr ${pr_url}` : ''
  const foundry = async (step, command, phase) => {
    if (!F) return ''
    try {
      const r = await ops(step, `run node ${F.cli} ${command}${prFlag()} ${STANDALONE} and return the line it prints, alone, in detail`, phase)
      return r && r.ok && typeof r.detail === 'string' ? r.detail.trim() : ''
    } catch (_) { return '' }
  }
  const report = async (stage, phase, r) => {
    reported = stage
    const line = await foundry(`report.${stage}${r ? `.r${r}` : ''}`, `report --worktree ${it.worktree} --stage ${stage}${r ? ` --round ${r}` : ''}`, phase)
    const stop = /^stop ([a-z_]+)$/.exec(line)
    if (stop) throw new FoundryStop(`stopped from Foundry (${stop[1]})`)
    if (line === 'ended') throw new FoundryStop('the run already ended in Foundry')
  }
  // Every result from here on ends the reported run, after the item's last label, comment and close.
  const done = async (label, reason, stopped = false) => {
    const [outcome, stage, note] = stopped ? ['stopped', reported, 'stopped-from-foundry'] : FINISH[label]
    await foundry('finish', `finish --worktree ${it.worktree} --outcome ${outcome} --stage ${stage} --note ${note}`, 'Close')
    return out(label, reason)
  }

  try {
    await setLabel('intake', 'factory:intake', `factory: intake started (model ${M.intake})`, 'Intake')
    await report('intake', 'Intake')
    const intake = await agent(fill(P.intake, v), { label: `intake#${it.issue}`, phase: 'Intake', schema: INTAKE, model: M.intake })
    if (!intake) throw new Stop('intake agent failed')
    v.intake = JSON.stringify(intake)
    if (!intake.go && !it.force) {
      await setLabel('rejected', 'factory:rejected', `factory: intake no-go. ${intake.rationale}`, 'Intake')
      return done('factory:rejected', intake.rationale)
    }
    const forced = intake.go ? '' : ` Forced past intake no-go (--force): ${intake.rationale}`

    await setLabel('design', 'factory:design', `factory: design started (model ${M.design}), risk ${intake.risk}.${forced}`, 'Design')
    await report('design', 'Design')
    const design = await agent(fill(P.design, v), { label: `design#${it.issue}`, phase: 'Design', model: M.design })
    if (!design) throw new Stop('design agent failed')

    const plan = reviewPlan(M, intake)
    const rounds = []
    let findings = [], verdict, lastFail = null, reviewedHead = null
    for (;;) {
      round++
      const fixing = round > 1
      await setLabel(`${fixing ? 'fix' : 'build'}.r${round}`, fixing ? 'factory:fix' : 'factory:build',
        `factory: ${fixing ? 'fix' : 'build'} round ${round} (model ${M.build})`, 'Build')
      await report(fixing ? 'fix' : 'build', 'Build', round)
      const build = await agent(fill(P.build, { ...v, findings: JSON.stringify(findings) }),
        { label: `build#${it.issue}.r${round}`, phase: 'Build', schema: BUILD, model: M.build })
      const fail = !build || !build.ok ? (build ? build.failing_command : 'build agent failed') : null
      // A deterministic failure (a hook denial, a broken toolchain) will not fix itself: stop on repeat.
      const repeat = fail !== null && fail === lastFail
      lastFail = fail
      if (fail !== null) {
        verdict = { pass: false, advisory: [], blocking: [block(`build failed: ${fail}`)] }
      } else {
        await setLabel(`review.r${round}`, 'factory:review', `factory: review round ${round}`, 'Review')
        await report('review', 'Review', round)
        // The commit the reviewers see; the merge pin must equal it (a reviewer must not commit).
        reviewedHead = (await must(`head.r${round}`, `run git -C ${it.worktree} rev-parse HEAD ${STANDALONE} and return the 40-character SHA it prints, alone, in detail`, 'Review')).detail.trim()
        const results = await parallel(plan.map(p => () => p.skip
          ? Promise.resolve({ pass: true, checked: SKIP, findings: [] })
          : agent(fill(P[`review-${p.kind}`], v), { label: `review-${p.kind}#${it.issue}.r${round}`, phase: 'Review', schema: REVIEW, model: p.model })))
        const byKind = plan.map((p, i) => ({ kind: p.kind, result: results[i] }))
        rounds.push({ round, results: byKind })
        verdict = roundVerdict(byKind)
      }
      const step = repeat ? 'blocked' : nextStep(verdict.pass, round, M.maxFixRounds)
      log(`#${it.issue}: round ${round} ${verdict.pass ? 'passed' : `${verdict.blocking.length} blocking`} -> ${step}`)
      if (step === 'pr') break
      if (step === 'blocked') {
        const why = repeat ? `same build failure twice (round ${round})` : `fix cap reached after ${round} rounds`
        await setLabel('blocked', 'factory:blocked', `factory: blocked: ${why}. Outstanding blocking findings: ${JSON.stringify(verdict.blocking)}`, 'Build')
        return done('factory:blocked', why)
      }
      findings = verdict.blocking
    }

    // Pin the merge to the commit the final review round passed on (TOCTOU guard).
    const sha = (await must('sha', `run git -C ${it.worktree} rev-parse HEAD ${STANDALONE} and return the 40-character SHA it prints, alone, in detail`, 'PR')).detail.trim()
    if (!SHA_RE.test(sha)) throw new Stop('ops sha returned an invalid commit SHA')
    if (sha !== reviewedHead) throw new Stop(`HEAD moved after review: reviewed ${reviewedHead}, now ${sha}`)

    await setLabel('pr-label', 'factory:pr', `factory: opening PR after ${round} round(s)`, 'PR')
    await report('pr', 'PR')
    await must('push', `run git push -u origin ${it.branch} ${STANDALONE}`, 'PR')
    const last = rounds[rounds.length - 1].results
    const summary = last.map(({ kind, result }) => `${kind}: pass (${result.checked})`).join('; ')
    const prText = `${T.closes(it.issue)}. Spec: ${v.spec_path}. Reviews (round ${round}): ${summary}. Advisory findings: ${JSON.stringify(verdict.advisory)}`
    const find = `then find the PR URL with gh pr list --head ${it.branch} --json url ${STANDALONE} (if it lists no PR, run that same command again about 30 seconds later, at most 10 attempts in all; if the PR still has not appeared, return ok=false with detail PR did not appear), then run gh pr comment ${it.branch} --body-file ${file('pr')} ${STANDALONE}`
    const openAction = {
      gh: `run gh pr create --draft --base ${args.base} --head ${it.branch} --title ${slug} --body-file ${file('pr')} ${STANDALONE}`,
      push: `the branch is pushed and repo automation opens the PR; do not create one. ${find}`,
    }[args.openPr]
    const pr = await must('pr', `${openAction}. Return the PR URL in url`, 'PR', prText)
    pr_url = pr.url || null
    const ci = (await must('ci', `first run gh pr view ${it.branch} --json headRefOid ${STANDALONE}; if headRefOid is not exactly ${sha}, stop and return ok=false with detail head mismatch. Otherwise wait for the PR's required checks on ${it.branch} to finish: run gh pr checks ${it.branch} --required --watch ${STANDALONE}, calling the Bash tool with timeout 600000. If that call times out, run the same command again, for at most 30 minutes of waiting in all. If it reports no checks yet, wait and run the same command again, for at most 10 minutes, then report none. Failing checks are still ok=true; set detail to exactly pass, fail, or none (no required checks)`, 'PR')).detail.trim()

    await setLabel('approval', 'factory:approval', `factory: approval (model ${M.approver}), CI ${ci}`, 'Approve')
    await report('approval', 'Approve')
    const approver = await agent(fill(P.approver, { ...v, reviews: JSON.stringify(rounds), ci }),
      { label: `approver#${it.issue}`, phase: 'Approve', schema: APPROVER, model: M.approver })
    const decision = finalDecision(ci, approver)
    const reasoning = approver ? approver.reasoning : 'approver agent failed'
    log(`#${it.issue}: approver ${decision}`)

    if (decision === 'human') {
      await setLabel('needs-human', 'factory:needs-human', `factory: needs a human (CI ${ci}). ${reasoning}`, 'Approve')
      return done('factory:needs-human', reasoning)
    }
    // Last look before the merge: a stop may have come in while the approver worked.
    await report('approval', 'Close')
    const run1 = cmd => `run exactly this ${STANDALONE}: ${cmd}`
    // Close-phase steps after ready never block: failures are collected into the reason.
    const cleanup = []
    const tryOps = async (step, action, text) => {
      const r = await ops(step, action, 'Close', text)
      if (!r || !r.ok) cleanup.push(`${step}: ${r ? r.detail : 'agent failed'}`)
      return r
    }
    const ready = await ops('ready', run1(`gh pr ready ${it.branch}`), 'Close')
    let merge = null, denied = null
    if (ready && ready.ok) {
      // --delete-branch also deletes the local branch, which fails while this worktree has it checked out.
      const wt = await tryOps('worktree', run1(`git worktree remove ${it.worktree}`))
      // A plain failure is recorded and the merge goes ahead; a denial is a boundary: stop.
      if (wt && !wt.ok && /denied/i.test(wt.detail)) denied = `worktree removal denied: ${wt.detail}`
      else merge = await ops('merge', run1(`gh pr merge ${it.branch} --merge --delete-branch --match-head-commit ${sha}`), 'Close')
    }
    // The PR state is the truth: the merge step can exit non-zero after the PR merged.
    const state = await ops('verify', run1(`gh pr view ${it.branch} --json state --jq .state`) + ', and return the state it prints, alone, in detail', 'Close')
    if (!state || !state.ok || state.detail.trim() !== 'MERGED') {
      const why = denied || (merge ? merge.detail : ready && ready.ok ? 'merge agent failed' : `ready failed: ${ready ? ready.detail : 'ops agent failed'}`)
      await setLabel('approved-merge', 'factory:approved-merge', `factory: approved for merge but the merge was refused (${why}). Approver: ${reasoning}`, 'Close')
      return done('factory:approved-merge', [`merge refused: ${why}`, ...cleanup].join('; '))
    }
    // Merged: cleanup failures are reported, never relabelled blocked (the PR is already in).
    await tryOps('merged', labelAction('merged', 'factory:merged'), `factory: merged ${pr_url || it.branch}. Approver: ${reasoning}`)
    await tryOps('close', run1(T.close(it.issue)))
    return done('factory:merged', cleanup.length ? `merged; cleanup failed: ${cleanup.join('; ')}` : 'merged')
  } catch (e) {
    // ponytail: one best-effort blocked label; a dead gh session leaves the stage label in place.
    const reason = e instanceof Stop ? e.message : `error: ${e.message}`
    try { await ops('blocked', labelAction('blocked', 'factory:blocked'), 'Close', `factory: blocked. ${reason}`) } catch (_) { /* reported in result */ }
    log(`#${it.issue}: blocked (${reason})`)
    return done('factory:blocked', reason, e instanceof FoundryStop)
  }
}

return await pipeline(args.items, (_, it) => runItem(it))
