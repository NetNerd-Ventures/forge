export const meta = {
  name: 'factory',
  description: 'Run GitHub issues through intake, design, build, five reviews, fix loop, PR, approver and merge',
  phases: [
    { title: 'Intake' }, { title: 'Design' }, { title: 'Build' }, { title: 'Review' },
    { title: 'PR' }, { title: 'Approve' }, { title: 'Close' },
  ],
}

// args: { repo, base, pipeline, openPr: push|dispatch|gh, models, prompts: {<stage>: tpl}, items: [{issue, title, body, branch, worktree, force}] }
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

// results: [{kind, result}] where result is a REVIEW object or null.
function roundVerdict(results) {
  const blocking = [], advisory = []
  for (const { kind, result } of results) {
    if (!result) { blocking.push({ severity: 'blocking', file: '', line: 0, issue: `${kind} review agent failed`, fix: '' }); continue }
    const b = result.findings.filter(f => f.severity === 'blocking')
    if (!result.pass && !b.length) b.push({ severity: 'blocking', file: '', line: 0, issue: `${kind} review failed without findings`, fix: '' })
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

const BRANCH_RE = /^factory\/[0-9]+-[a-z0-9-]+$/
const WORKTREE_RE = /^[A-Za-z0-9/._-]+$/
const SHA_RE = /^[0-9a-f]{40}$/

async function runItem(it) {
  const out = (label, reason, extra = {}) => ({ issue: it.issue, label, pr_url: null, rounds: 0, reason, ...extra })
  // Branch and worktree are interpolated into ops commands, so they must be inert tokens.
  if (!Number.isInteger(it.issue) || !BRANCH_RE.test(it.branch) || !WORKTREE_RE.test(it.worktree) || it.worktree.includes('..')) {
    return out('factory:blocked', 'invalid branch/worktree')
  }
  const slug = it.branch.replace(/^factory\//, '')
  const v = { repo: args.repo, base: args.base, issue: it.issue, title: it.title, body: it.body,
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
  const BODY = 'FILE (FILE = a temp file holding the body-file text below, written verbatim with the Write tool)'
  // Labels are one at a time: add the new one, remove the previous one, post a stage comment.
  const labelAction = label => [
    `set the issue's factory status label to ${label}. Run gh issue edit ${it.issue} --add-label ${label} ${STANDALONE}`,
    current ? `then run gh issue edit ${it.issue} --remove-label ${current} ${STANDALONE}` : null,
    `then run gh issue comment ${it.issue} --body-file ${BODY} ${STANDALONE}`,
  ].filter(Boolean).join('; ')
  const setLabel = async (step, label, text, phase) => {
    await must(step, labelAction(label), phase, text)
    current = label
    log(`#${it.issue}: ${label}`)
  }

  try {
    await setLabel('intake', 'factory:intake', `factory: intake started (model ${M.intake})`, 'Intake')
    const intake = await agent(fill(P.intake, v), { label: `intake#${it.issue}`, phase: 'Intake', schema: INTAKE, model: M.intake })
    if (!intake) throw new Stop('intake agent failed')
    v.intake = JSON.stringify(intake)
    if (!intake.go && !it.force) {
      await setLabel('rejected', 'factory:rejected', `factory: intake no-go. ${intake.rationale}`, 'Intake')
      return out('factory:rejected', intake.rationale)
    }
    const forced = intake.go ? '' : ` Forced past intake no-go (--force): ${intake.rationale}`

    await setLabel('design', 'factory:design', `factory: design started (model ${M.design}), risk ${intake.risk}.${forced}`, 'Design')
    const design = await agent(fill(P.design, v), { label: `design#${it.issue}`, phase: 'Design', model: M.design })
    if (!design) throw new Stop('design agent failed')

    const plan = reviewPlan(M, intake)
    const rounds = []
    let round = 0, findings = [], verdict
    for (;;) {
      round++
      const fixing = round > 1
      await setLabel(`${fixing ? 'fix' : 'build'}.r${round}`, fixing ? 'factory:fix' : 'factory:build',
        `factory: ${fixing ? 'fix' : 'build'} round ${round} (model ${M.build})`, 'Build')
      const build = await agent(fill(P.build, { ...v, findings: JSON.stringify(findings) }),
        { label: `build#${it.issue}.r${round}`, phase: 'Build', schema: BUILD, model: M.build })
      if (!build || !build.ok) {
        verdict = { pass: false, advisory: [], blocking: [{ severity: 'blocking', file: '', line: 0, fix: '',
          issue: `build failed: ${build ? build.failing_command : 'build agent failed'}` }] }
      } else {
        await setLabel(`review.r${round}`, 'factory:review', `factory: review round ${round}`, 'Review')
        const results = await parallel(plan.map(p => () => p.skip
          ? Promise.resolve({ pass: true, checked: SKIP, findings: [] })
          : agent(fill(P[`review-${p.kind}`], v), { label: `review-${p.kind}#${it.issue}.r${round}`, phase: 'Review', schema: REVIEW, model: p.model })))
        const byKind = plan.map((p, i) => ({ kind: p.kind, result: results[i] }))
        rounds.push({ round, results: byKind })
        verdict = roundVerdict(byKind)
      }
      const step = nextStep(verdict.pass, round, M.maxFixRounds)
      log(`#${it.issue}: round ${round} ${verdict.pass ? 'passed' : `${verdict.blocking.length} blocking`} -> ${step}`)
      if (step === 'pr') break
      if (step === 'blocked') {
        await setLabel('blocked', 'factory:blocked', `factory: blocked after ${round} rounds. Outstanding blocking findings: ${JSON.stringify(verdict.blocking)}`, 'Build')
        return out('factory:blocked', `fix cap reached after ${round} rounds`, { rounds: round })
      }
      findings = verdict.blocking
    }

    // Pin the merge to the commit the final review round passed on (TOCTOU guard).
    const sha = (await must('sha', `run git -C ${it.worktree} rev-parse HEAD ${STANDALONE} and return the 40-character SHA it prints, alone, in detail`, 'PR')).detail.trim()
    if (!SHA_RE.test(sha)) throw new Stop('ops sha returned an invalid commit SHA')

    await setLabel('pr-label', 'factory:pr', `factory: opening PR after ${round} round(s)`, 'PR')
    await must('push', `run git push -u origin ${it.branch} ${STANDALONE}`, 'PR')
    const last = rounds[rounds.length - 1].results
    const summary = last.map(({ kind, result }) => `${kind}: pass (${result.checked})`).join('; ')
    const prText = `Closes #${it.issue}. Spec: ${v.spec_path}. Reviews (round ${round}): ${summary}. Advisory findings: ${JSON.stringify(verdict.advisory)}`
    const find = `then find the PR URL with gh pr list --head ${it.branch} --json url ${STANDALONE} (retry that same command until the PR appears), then run gh pr comment ${it.branch} --body-file ${BODY} ${STANDALONE}`
    const openAction = {
      gh: `run gh pr create --draft --base ${args.base} --head ${it.branch} --title ${slug} --body-file ${BODY} ${STANDALONE}`,
      dispatch: `run gh workflow run open-pr.yml --ref ${it.branch} ${STANDALONE}; ${find}`,
      push: `the branch is pushed and repo automation opens the PR; do not create one. ${find}`,
    }[args.openPr]
    if (!openAction) throw new Stop(`unknown openPr mode: ${args.openPr}`)
    const pr = await must('pr', `${openAction}. Return the PR URL in url`, 'PR', prText)
    const pr_url = pr.url || null
    const ci = (await must('ci', `first run gh pr view ${it.branch} --json headRefOid ${STANDALONE}; if headRefOid is not exactly ${sha}, stop and return ok=false with detail head mismatch. Otherwise wait for the PR's required checks on ${it.branch} to finish: run gh pr checks ${it.branch} --required --watch ${STANDALONE}. Failing checks are still ok=true; set detail to exactly pass, fail, or none (no required checks)`, 'PR')).detail.trim()

    await setLabel('approval', 'factory:approval', `factory: approval (model ${M.approver}), CI ${ci}`, 'Approve')
    const approver = await agent(fill(P.approver, { ...v, reviews: JSON.stringify(rounds), ci }),
      { label: `approver#${it.issue}`, phase: 'Approve', schema: APPROVER, model: M.approver })
    const decision = finalDecision(ci, approver)
    const reasoning = approver ? approver.reasoning : 'approver agent failed'
    log(`#${it.issue}: approver ${decision}`)
    const done = (label, reason) => out(label, reason, { pr_url, rounds: round })

    if (decision === 'human') {
      await setLabel('needs-human', 'factory:needs-human', `factory: needs a human (CI ${ci}). ${reasoning}`, 'Approve')
      return done('factory:needs-human', reasoning)
    }
    const run1 = cmd => `run exactly this ${STANDALONE}: ${cmd}`
    const ready = await ops('ready', run1(`gh pr ready ${it.branch}`), 'Close')
    const merge = ready && ready.ok ? await ops('merge', run1(`gh pr merge ${it.branch} --squash --delete-branch --match-head-commit ${sha}`), 'Close') : null
    if (!merge || !merge.ok) {
      const why = (merge || ready) ? (merge || ready).detail : 'ops agent failed'
      await setLabel('approved-merge', 'factory:approved-merge', `factory: approved for merge but the merge was refused (${why}). Approver: ${reasoning}`, 'Close')
      return done('factory:approved-merge', `merge refused: ${why}`)
    }
    // Merged: cleanup failures are reported, never relabelled blocked (the PR is already in).
    const cleanup = []
    for (const [step, action, text] of [
      ['merged', labelAction('factory:merged'), `factory: merged ${pr_url || it.branch}. Approver: ${reasoning}`],
      ['close', run1(`gh issue close ${it.issue}`)],
      ['worktree', run1(`git worktree remove ${it.worktree}`)],
    ]) {
      const r = await ops(step, action, 'Close', text)
      if (!r || !r.ok) cleanup.push(`${step}: ${r ? r.detail : 'agent failed'}`)
    }
    return done('factory:merged', cleanup.length ? `merged; cleanup failed: ${cleanup.join('; ')}` : 'merged')
  } catch (e) {
    // ponytail: one best-effort blocked label; a dead gh session leaves the stage label in place.
    const reason = e instanceof Stop ? e.message : `error: ${e.message}`
    try { await ops('blocked', labelAction('factory:blocked'), 'Close', `factory: blocked. ${reason}`) } catch (_) { /* reported in result */ }
    log(`#${it.issue}: blocked (${reason})`)
    return out('factory:blocked', reason)
  }
}

return await pipeline(args.items, (_, it) => runItem(it))
