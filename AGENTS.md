# Agent instructions for KoLUtils

## Required GitHub task workflow

Before editing, claim the matching GitHub issue with a unique agent/chat owner,
use a separate task worktree and branch, and keep the issue status current.
Read and follow [the task workflow](.github/AGENT_WORKFLOW.md), including its
duplicate check, ownership record, status transitions and integration handoff.
GitHub issues track current execution status; original backlog files retain
scope, source references and completion evidence.

Read [README.md](README.md) and the existing test workflow before changes.
Preserve the public ASH contracts and use the logged-out fixtures in
`tests/run-tests.ps1` with the required KoLmafia JAR. Keep credentials and runtime
state outside Git; a coding issue does not authorize live account actions.
