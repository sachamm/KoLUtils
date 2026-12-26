# GitHub task ownership and worktrees

Repository: [sachamm/KoLUtils](https://github.com/sachamm/KoLUtils). Integration branch:
`main`. Read the [pinned coordination issue](https://github.com/sachamm/KoLUtils/issues/21)
for the current integration owner, dependencies and handoffs.

## Find and claim an issue before editing

1. Read [.github/BACKLOG_ISSUES.md](BACKLOG_ISSUES.md) and the machine-readable
   [issue mapping](backlog-issues.json). Search open and closed GitHub issues for
   the same remaining outcome. Reuse the matching issue; create one only when
   no existing issue covers the authorized scope. Preserve original backlog IDs
   and source links. A broad tracking issue is not closed by one smaller slice.
2. Read the issue, comments, linked PRs and current ownership. If another chat
   owns the work, leave its claim/status intact and arrange an explicit handoff
   or separately scoped subissue. Continue independent authorized work where
   possible. An assignee alone does not identify an agent when accounts are shared.
3. Claim the issue in its body or an ownership comment. Assign the authenticated
   GitHub account when available, and record a unique agent/chat or run name,
   remaining scope, worktree path, branch and integration target. Link an existing
   dedicated worktree for a resumed task rather than creating a competing claim.
4. Re-read the issue after claiming to check for a competing owner, then set
   `status:in-progress` before changing files. GitHub issue updates are not an
   atomic lock; two claims must be reconciled before either edits the same scope.

Use this claim record, filling in the real values:

```text
Owner: <agent and unique chat/run name>
Scope: <remaining outcome and acceptance criteria>
Worktree: <absolute or workspace-relative path>
Branch/base: <task branch> -> main
Status/next step: <current work, dependency or handoff>
```

Use an authenticated GitHub connector or `gh` for the actual claim and label
updates; a local note is not a GitHub claim. If access is unavailable, do not
start unclaimed edits or report an update that did not happen. Continue safe
inspection; for already claimed work, retain its ownership/worktree and record
pending tracker updates until access returns.

## Use one dedicated worktree and branch per task

On Sacha's Windows workspace, replace the example issue and slug with the
claimed task, then open the returned worktree in its owning chat:

```powershell
& C:\Users\sacha\Projects\tools\New-ProjectTask.cmd -Project KoLUtils -Issue 123 -Task short-description
```

The helper fetches the remote before branching. If it is unavailable on another
computer, create the equivalent worktree from a freshly fetched remote base:

```sh
git fetch origin
git worktree add --no-track -b codex/123-short-description ../KoLUtils-123 origin/main
```

Run commands and edits from that worktree. Inspect `git status` before editing
and committing. Concurrent tasks must not share a writable checkout, even when
they use different branch names. Preserve other tasks: never reset, clean,
stash, switch, force-push, or remove their checkout or branch. Do not edit the
integration checkout for task work. Existing authorized task worktrees can be
retained when their issue records the current owner and scope.

Keep dependencies, generated output and test state isolated. Use separate ports,
databases and Foundry User Data directories where relevant. Repository-specific
source, licensing, live-account and release rules still apply. A task claim does
not expand authorization for account actions, merges, publication or deployment.

## Keep issue status current

Use exactly one of the existing status labels. Apply the new label; the Issue
status workflow removes the others. Closed issues are the done state and have
no status label. Set changes in GitHub at meaningful transitions and before a
handoff or final response; do not leave a claimed task in backlog after editing.

| State | Required action |
| --- | --- |
| `status:backlog` | Captured work that has not been prepared or claimed. |
| `status:ready` | Scope, acceptance and prerequisites are clear; ready to claim. |
| `status:in-progress` | Claimed by the recorded agent/chat and being worked. |
| `status:blocked` | Record the actual blocker, dependency/decision and next action. |
| `status:review` | Link a reviewable PR/result, checks actually run and remaining limits. |
| Closed | The issue's full scope is integrated and required verification is complete. |

Update the issue when scope, dependencies, ownership or the next action changes.
On resumption, confirm ownership and restore `status:in-progress`. On handoff,
record progress, commit/PR, checks, limits and the next owner; the outgoing owner
stops editing before the incoming owner accepts. If no successor has accepted,
make that explicit rather than silently leaving an abandoned active claim.
Do not change another owner's status without the agreed handoff.

GitHub issues are the current execution-status tracker. Original TODO/backlog
files retain scope and historical evidence. Update their linked entry/index when
an issue is resolved, preserving original IDs, immutable references and completed
subwork. Do not create a second work/status list in code comments or another doc.

## Review, integrate and close deliberately

Link the issue in the task PR and include the concrete outcome, checks, limitations
and dependencies. Target `main`. Keep `status:review` while waiting for
review/integration. Meet `Repository CI` and the repository's required checks.
Only the current integration owner or an explicit user instruction authorizes
merging; issue ownership by itself does not. The repository's `Auto-merge PRs` workflow is also authorized to merge eligible `sachamm`-authored PRs once CI, trusted review, and conversation resolution gates pass. Coordinator ownership can transfer
through the pinned coordination issue; it is not a permanent agent assignment.

Keep CI and review load low. Do not merge or rebase `main` into an open PR branch
just because `main` moved: CI and review are bound to the PR's head commit, so a
PR does not need to be up to date to merge. The `Auto-merge PRs` workflow merges
every ready PR in one run, and integration CI on `main` checks the combined result
before the next batch. Update a branch yourself only to resolve a conflict or when
the change needs newer `main` code. Merge by hand only when the workflow cannot (for
example a PR that changes `.github/`), only once `Repository CI` has passed and the
`agent-review` status is success for the PR's current head commit, with no
unresolved review threads, and only while the latest integration CI on `main` is green.
When integration CI on `main` is red, the workflow merges nothing until it is fixed: merge
by hand only the PR that fixes or reverts the cause, once its own `Repository CI` and
`agent-review` are green for its current head.

Use `Closes #N` only when the PR fully resolves that issue and required evidence
is ready. If integration/manual verification or parent scope remains, use
`Refs #N` and leave it open. After integration and required verification, record
the merged commit/results and close the resolved issue. Keep broader tracking
issues open until all their remaining scope is satisfied. Retain any required
manual, source-conformance and live-acceptance gates explicitly.

## Notify sachamm/KoL after merges

The `Notify sachamm/KoL` job in `ci.yml` runs on `main` after `Repository CI` passes.
It sends a `kolutils-merged` dispatch to sachamm/KoL, which starts that repository's
non-gating `KoLUtils tip` workflow against KoLUtils `main`. It needs the
`KOL_DISPATCH_TOKEN` repository secret: a fine-grained token with Contents: read
and write on sachamm/KoL only. Only Sacha adds or rotates the secret. When the
secret is missing or the dispatch fails, the job notes it without failing CI; run
`gh workflow run kolutils-tip.yml -R sachamm/KoL` by hand instead.
