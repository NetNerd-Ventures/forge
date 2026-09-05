# <Feature> Implementation Plan

> Execute with `/plan-execute`. One `### Task N` at a time; tick `- [x]` only after that
> task's **Gate** passes and its output is shown.

**Goal:** <one sentence describing what this builds>

**Architecture:** <2-3 sentences on the approach>

**Spec:** `docs/specs/YYYY-MM-DD-<slug>.md`

## Global Constraints

<Project-wide requirements every task inherits — version floors, naming rules,
platform constraints. Exact values, copied from the spec. Delete this section only if
there genuinely are none.>

## Non-goals

- <what this plan deliberately does not do>

---

### Task 1: <Component name>

**Files:**
- Create: `exact/path/to/file.ts`
- Modify: `exact/path/to/existing.ts`
- Test: `exact/path/to/file.test.ts`

**Interfaces:**
- Consumes: <what this uses from earlier tasks — exact signatures>
- Produces: <what later tasks rely on — exact names and types>

**Steps:**

- [ ] **Step 1: Write the failing test**

```ts
// the actual test, not a description of it
```

- [ ] **Step 2: Run it and verify it fails**

```bash
pnpm test path/to/file.test.ts
```
Expected: FAIL with <the specific error>.

- [ ] **Step 3: Write the minimal implementation**

```ts
// the actual code
```

- [ ] **Step 4: Run it and verify it passes**

```bash
pnpm test path/to/file.test.ts
```
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add -A && git commit -m "feat: <what>"
```

**Gate:**
```bash
pnpm verify
```

---

### Task 2: <Component name>

<same shape — Files, Interfaces, Steps, Gate>

**Gate:**
```bash
pnpm verify
```

---

## Post-merge verification

Human-only checks. These need a deployed build, a browser, or a production console, so
they never belong in a task gate.

1. <check against the staging deployment>
2. <check that needs a human eye>
3. <check that needs production access>
