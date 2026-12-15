# Forge implementation plans

Execute in order with `/plan-execute`. Each phase ends with something runnable.

| Phase | Plan | Delivers |
|---|---|---|
| 1 | `2026-09-05-forge-phase-1-skeleton-and-statusline.md` | Installable plugin, absorbed `project-brain`, working status line in every repo |
| 2 | `2026-09-05-forge-phase-2-init-and-provisioning.md` | `/forge-init` — a running Next.js + Supabase app with staging and production |
| 3 | `2026-09-05-forge-phase-3-hooks-and-vault.md` | Guard rails, prompt capture, session context, `/wrap`, `spec-interviewer` |
| 4 | `2026-09-05-forge-phase-4-guardians-and-promotion.md` | `supabase-guardian`, `deploy-verifier`, `/promote`, `/forge-adopt`, 1.0.0 |
| CI-1 | `completed/2026-09-18-forge-ci-phase-1-extraction.md` | `NetNerd-Ventures/forge-ci` v1.0.0: reusable pipeline workflows extracted from LolliForce (done 2026-09-19) |
| CI-2 | `completed/2026-09-19-forge-ci-phase-2-plugin.md` | forge plugin: `pipeline` config, caller generation, guard rules, adopt/init/promote changes (done 2026-09-20) |
| CI-3 | (not written) | retrofits: lolliforce, loom, council, tedx, AIPlatform, netnerd-revival |
| Factory | `2026-11-19-factory.md` | `/factory`: issue-to-merge workflow with parallel reviews, fix loop and approver (Tasks 0-5 done; live smoke run pending) |
| Factory-Linear | `2026-12-03-factory-linear-provider.md` | `/factory` Linear issue provider, forge 1.5.0 (Tasks 1-6 done; live Linear smoke pending) |
| Any-org | `2026-12-08-any-org-pipeline.md` | forge pipeline in any GitHub org (fsmgmt first), onboarding runbook, forge 1.6.0. Needs forge-ci public first |
| Vault split | `completed/2026-12-09-vault-plugin-split.md` | Obsidian vault layer moves to the `forge-vault` plugin; forge 2.0.0 works without a vault |
| Factory sandbox | `completed/2026-12-14-factory-sandbox.md` | `/factory` with the Bash sandbox on: harness-created item worktrees, Linear client through the sandbox proxy |

Spec: `docs/specs/2026-09-05-forge-design.md`
CI spec: `docs/specs/2026-09-18-forge-ci-pipeline-design.md`
Factory spec: `docs/specs/2026-11-19-factory-design.md`
Factory Linear spec: `docs/specs/2026-12-03-factory-linear-provider-design.md`

Finished plans move to `docs/plans/completed/`.
