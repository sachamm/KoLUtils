// Generated consumer regression source maintained in sachamm/agent-ops.
const assert = require('node:assert/strict');
const { test } = require('node:test');
const vm = require('node:vm');
const { workflow, ciWorkflow, base, ciFile, HEAD, BASE, MERGED, binding, cleanComment, defaultRuns, evaluateDetailed } = require('./consumer-fixture.cjs');

test('unprotected bases or unenforced checks require manual merges', async () => {
  for (const options of [{ protected: false }, { enforcement: 'non_admins' }]) {
    const result = await evaluateDetailed(undefined, options);
    assert.equal(result.merged.length, 0);
    assert.equal(result.ciDispatches.length, 0);
  }
});

test('hosted Codex comments are ignored by default (requireCodexReview=false)', async () => {
  const comments = [cleanComment(), {
    user: { login: 'chatgpt-codex-connector[bot]' }, created_at: new Date().toISOString(),
    body: `<!-- codex-review-state:v1 ${JSON.stringify({ code_review: {
      commit_sha: 'old-head', status: 'completed', has_unresolved_findings: false,
    }, security_review: { status: null } })} -->`,
  }];
  const result = await evaluateDetailed(comments);
  assert.equal(result.hubDispatches.length, 0);
  assert.equal(result.merged.length, 1);
});

test('local review is bound to the head and target base ref, not the base SHA', async () => {
  for (const fields of [{ base_ref: 'another-base' }, { base_ref: null, base_sha: null }]) {
    const result = await evaluateDetailed([cleanComment(fields)]);
    assert.equal(result.merged.length, 0);
    // Primary review dispatch is owned by dispatch-review.yml; auto-merge waits without duplicate dispatch.
    assert.equal(result.hubDispatches.length, 0);
  }
  const moved = await evaluateDetailed([cleanComment({ base_sha: 'old-base' })]);
  assert.equal(moved.merged.length, 1);
  assert.equal(moved.hubDispatches.length, 0);
});

test('CI must record the same PR, head and target branch in its immutable run name', async () => {
  for (const title of [`PR #99 ${HEAD} -> ${base}@${BASE}`, `PR #1 old-head -> ${base}@${BASE}`,
    `PR #1 ${HEAD} -> another-base@${BASE}`, undefined]) {
    const runs = defaultRuns();
    runs[1].display_title = title;
    const result = await evaluateDetailed(undefined, { runs });
    assert.equal(result.merged.length, 0);
  }
});

test('head CI that ran against an older base still counts, with no branch update', async () => {
  const runs = defaultRuns();
  runs[1].display_title = binding(1, 'old-base');
  const result = await evaluateDetailed(undefined, { runs });
  assert.equal(result.merged.length, 1);
  assert.equal(result.hubDispatches.length, 0);
});

test('dynamic REST run names do not hide the configured CI workflow', async () => {
  const runs = defaultRuns();
  assert.equal(runs[1].name, binding(1));
  const result = await evaluateDetailed(undefined, { runs });
  assert.equal(result.merged.length, 1);
});

test('merges multiple ready PRs and dispatches integration CI once for the final tip', async () => {
  const result = await evaluateDetailed(undefined, { prNumbers: [1, 2], eventName: 'workflow_dispatch', payload: { inputs: {} } });
  assert.deepEqual(result.merged, [1, 2]);
  assert.equal(result.ciDispatches.length, 1);
  assert.equal(result.ciDispatches[0].workflow_id, ciFile);
  assert.equal(result.ciDispatches[0].ref, base);
});

test('missing integration CI recovers an interrupted dispatch and blocks merging', async () => {
  const result = await evaluateDetailed(undefined, { baseSha: MERGED });
  assert.equal(result.merged.length, 0);
  assert.equal(result.ciDispatches.length, 1);
});

test('failed or pending integration CI blocks all subsequent merges', async () => {
  for (const status of ['completed', 'in_progress']) {
    const runs = defaultRuns();
    Object.assign(runs[0], { status, conclusion: 'failure' });
    const result = await evaluateDetailed(undefined, { runs });
    assert.equal(result.merged.length, 0);
    assert.equal(result.ciDispatches.length, 0);
  }
});

test('successful integration completion resumes the PR queue', async () => {
  const result = await evaluateDetailed(undefined, { eventName: 'workflow_run',
    payload: { workflow_run: { head_sha: BASE, head_branch: base, event: 'workflow_dispatch' } } });
  assert.equal(result.merged.length, 1);
});

test('post-merge dispatch errors are surfaced', async () => {
  await assert.rejects(evaluateDetailed(undefined, { dispatchFails: true }), /fixture dispatch failed/);
});

test('all PR events share one repository concurrency group', () => {
  assert.match(workflow, /^ {4}concurrency:\n {6}group: auto-merge-\$\{\{ github.repository \}\}/m);
  assert.doesNotMatch(workflow, /^concurrency:/m);
  assert.match(workflow, /^ {2}actions: write\b/m);
});

test('coalesced events still evaluate a ready PR when the priority PR cannot merge', async () => {
  const result = await evaluateDetailed(undefined, { prNumbers: [1, 2], draftPrs: [2], payload: { issue: { number: 2 } } });
  assert.deepEqual(result.merged, [1]);
});

test('a merge GitHub refuses for one PR does not stop the rest of the queue', async () => {
  const message = 'Merging stacked PRs via this endpoint is not supported. Use the asynchronous merge endpoint instead.';
  const result = await evaluateDetailed(undefined, { prNumbers: [1, 2], mergeErrors: { 1: { status: 403, message } } });
  assert.deepEqual(result.merged, [2]);
  assert.equal(result.ciDispatches.length, 1);
  const notices = result.createdComments.filter(comment => comment.body.includes('agent-merge-refused-notice:v1'));
  assert.equal(notices.length, 1);
  assert.equal(notices[0].issue_number, 1);
  assert.match(notices[0].body, /Merging stacked PRs via this endpoint is not supported/);
  // A server error is not a refusal: the run fails rather than guess whether the merge landed.
  await assert.rejects(evaluateDetailed(undefined, { prNumbers: [1, 2], mergeErrors: { 1: { status: 500, message: 'Server error' } } }), /Server error/);
});

test('stale live PR base metadata does not hide authoritative current-base evidence', async () => {
  const result = await evaluateDetailed(undefined, { pr: { base: { ref: base, sha: 'old-base' } } });
  assert.equal(result.merged.length, 1);
});

test('consumer CI supports explicit integration dispatch', () => {
  assert.match(ciWorkflow, /^ {2}workflow_dispatch\s*:/m);
});

test('every CI checkout proves it tested the immutable head snapshot', () => {
  const snapshotSteps = [...ciWorkflow.matchAll(/ {6}- name: Verify PR CI snapshot\n[\s\S]*? {10}script: \|\n([\s\S]*?)(?=\n {6}-|\n {2}\S|$)/g)];
  assert.ok(snapshotSteps.length > 0);
  assert.equal(snapshotSteps.length, [...ciWorkflow.matchAll(/uses:\s*['"]?actions\/checkout@/g)].length);
  for (const step of snapshotSteps) {
    const source = step[1].split('\n').map(line => line.replace(/^ {12}/, '')).join('\n');
    const execute = ({ parents = ['aaaa', 'bbbb'], checkedOut = 'merge', message = 'fixture' } = {}) => vm.runInNewContext(source, {
      require: () => ({ execFileSync: (command, args) => args[0] === 'rev-parse' ? checkedOut :
        `tree cccc\n${parents.map(parent => `parent ${parent}`).join('\n')}\n\n${message}` }),
      context: { sha: 'merge', payload: { pull_request: { base: { sha: 'aaaa' }, head: { sha: 'bbbb' } } } },
    });
    execute();
    execute({ message: 'fixture\nparent deadbeef\n' });
    // A newer base than the event's is fine: CI is bound to the head.
    execute({ parents: ['dddd', 'bbbb'] });
    for (const fields of [{ parents: ['aaaa', 'eeee'] }, { parents: ['bbbb', 'aaaa'] },
      { parents: ['aaaa'] }, { checkedOut: 'another-commit' }]) assert.throws(() => execute(fields), /CI|snapshot/);
  }
});

test('missing reviews wait for dispatch-review.yml while errored reviews retry under a trusted lease', async () => {
  const missing = await evaluateDetailed([]);
  assert.equal(missing.hubDispatches.length, 0);
  assert.equal(missing.merged.length, 0);

  const errored = cleanComment({ status: 'error', has_unresolved_findings: true });
  const first = await evaluateDetailed([errored]);
  assert.equal(first.hubDispatches.length, 1);
  const request = { user: { login: 'github-actions[bot]' }, created_at: new Date().toISOString(),
    body: first.createdComments[0].body };
  const repeated = await evaluateDetailed([errored, request]);
  assert.equal(repeated.hubDispatches.length, 0);
  assert.equal(repeated.merged.length, 0);
  for (const change of [
    { user: { login: 'untrusted' } }, { created_at: new Date(Date.now() - 3600001).toISOString() },
    { body: request.body.replace(HEAD, 'old-head') },
  ]) {
    assert.equal((await evaluateDetailed([errored, { ...request, ...change }])).hubDispatches.length, 1);
  }
  // A request made before the base moved still covers the same head.
  assert.equal((await evaluateDetailed([errored, { ...request, body: request.body.replace(BASE, 'old-base') }])).hubDispatches.length, 0);
});

test('a failed review recovery dispatch does not block another ready PR', async () => {
  const errored = cleanComment({ status: 'error', has_unresolved_findings: true });
  const result = await evaluateDetailed(undefined, { prNumbers: [2, 1], payload: { issue: { number: 2 } },
    commentsByPr: { 2: [errored] }, reviewDispatchFails: true });
  assert.deepEqual(result.merged, [1]);
  assert.ok(result.logs.some(message => message.includes('503')));
});

test('branch update requests are leased and skip dirty PRs', async () => {
  const first = await evaluateDetailed([], { pr: { mergeable_state: 'behind' } });
  assert.equal(first.hubDispatches.length, 1);
  assert.equal(first.hubDispatches[0].event_type, 'update-pr-branch');
  const lease = { user: { login: 'github-actions[bot]' }, created_at: new Date().toISOString(),
    body: first.createdComments[0].body };
  const repeated = await evaluateDetailed([lease], { pr: { mergeable_state: 'behind' } });
  assert.equal(repeated.hubDispatches.length, 0);

  const dirty = await evaluateDetailed([], { pr: { mergeable_state: 'dirty' } });
  assert.equal(dirty.hubDispatches.length, 0);
  assert.equal(dirty.merged.length, 0);

  const dirtyNoCi = await evaluateDetailed([], { pr: { mergeable_state: 'dirty' }, runs: [defaultRuns()[0]] });
  assert.equal(dirtyNoCi.hubDispatches.length, 0);
  assert.equal(dirtyNoCi.merged.length, 0);
});

test('authority guard blocks GitHub Actions merge job when local coordinator owns merges', () => {
  assert.match(workflow, /vars\.AGENT_MERGE_AUTHORITY != 'coordinator'/);
  assert.ok(ciWorkflow.includes("format('PR #{0} {1} -> {2}@{3} merge:{4}', github.event.pull_request.number, github.event.pull_request.head.sha, github.event.pull_request.base.ref, github.event.pull_request.base.sha, github.sha)"));
  // Structurally inspect every step block in ciWorkflow so quoted uses, reordered with/uses,
  // and inline flow mappings (including ${{ ... }}) cannot hide a non-default checkout ref.
  const extractFlowRef = (line) => {
    const start = line.search(/\bwith\s*:\s*\{/);
    if (start < 0) return null;
    const open = line.indexOf('{', start);
    let depth = 0, quote = null, body = '';
    for (let k = open; k < line.length; k++) {
      const ch = line[k];
      if (quote) {
        if (ch === '\\' && quote === '"') { body += ch + (line[++k] || ''); continue; }
        if (ch === quote) quote = null;
      } else if (ch === '\'' || ch === '"') {
        quote = ch;
      } else if (ch === '{') {
        depth++;
      } else if (ch === '}') {
        depth--;
        if (depth === 0) { body = line.slice(open + 1, k); break; }
      }
    }
    const parts = [];
    let part = '';
    depth = 0; quote = null;
    for (let k = 0; k < body.length; k++) {
      const ch = body[k];
      if (quote) {
        if (ch === '\\' && quote === '"') { part += ch + (body[++k] || ''); continue; }
        if (ch === quote) quote = null;
      } else if (ch === '\'' || ch === '"') {
        quote = ch;
      } else if (ch === '{' || ch === '[') {
        depth++;
      } else if (ch === '}' || ch === ']') {
        depth--;
      } else if (ch === ',' && depth === 0) {
        parts.push(part); part = ''; continue;
      }
      part += ch;
    }
    if (part.trim()) parts.push(part);
    for (const entry of parts) {
      const rm = entry.match(/^\s*['"]?ref['"]?\s*:\s*(.+?)\s*$/);
      if (rm) return rm[1].replace(/\s+#.*$/, '').trim();
    }
    return null;
  };
  const ciLines = ciWorkflow.split(/\r?\n/);
  for (let i = 0; i < ciLines.length; i++) {
    const stepStart = ciLines[i].match(/^(\s*)-\s+/);
    if (!stepStart) continue;
    const stepIndent = stepStart[1].length;
    const block = [ciLines[i]];
    for (let j = i + 1; j < ciLines.length; j++) {
      if (!ciLines[j].trim()) continue;
      if (ciLines[j].match(/^(\s*)/)[1].length <= stepIndent) break;
      block.push(ciLines[j]);
    }
    if (!block.some(l => /(?:^|\s)uses\s*:\s*['"]?actions\/checkout@/.test(l))) continue;
    for (const line of block) {
      const stripped = line.replace(/\s+#.*$/, '');
      const flowRef = extractFlowRef(stripped);
      const blockRef = stripped.match(/^\s*['"]?ref['"]?\s*:\s*(.+?)\s*$/)?.[1]?.trim();
      const refVal = flowRef ?? blockRef;
      if (refVal) assert.match(refVal, /^['"]?\$\{\{\s*github\.sha\s*\}\}['"]?$/);
    }
  }
});

test('tree-equivalence certification, pre-merge base movement, and pending integration CI failure abort merges', async () => {
  const source = workflow.split(/ {10}script: \|\r?\n/)[1]
    .split(/\r?\n/).map(line => line.replace(/^ {12}/, '')).join('\n');
  const scriptWithoutCall = source.replace(/\nawait runAutoMerge\([\s\S]*$/, '\nmodule.exports = { runAutoMerge };');
  const mod = { exports: {} };
  vm.runInNewContext(scriptWithoutCall, { module: mod, exports: mod.exports, process: { env: {} }, Date, Math, JSON, RegExp, Set, Map, Array, Object, Error, Number, String, Boolean, Promise });
  const { runAutoMerge } = mod.exports;

  const SHA_BASE = '1'.repeat(40);
  const SHA_H1 = '2'.repeat(40);
  const SHA_H2 = '3'.repeat(40);
  const SHA_OLD = '4'.repeat(40);
  const M_SHA = 'a1'.repeat(20);
  const T_SHA = 'b2'.repeat(20);
  const BAD_T = 'c3'.repeat(20);
  const NEW_M = 'd4'.repeat(20);

  const runTreeCase = async ({
    testedTree = T_SHA,
    testedParents = [SHA_OLD, SHA_H1],
    extraRuns = [],
    ancestorConclusion = 'success',
    failIntegrationOnCommentRead = false,
    failPrCiOnCommentRead = false,
    failMidRunTipAfterFirst = false,
    moveBaseOnCommentRead = false,
    landedParentOverride = null,
    landedTreeOverride = null,
    prNumbers = [10],
  } = {}) => {
    const mergedTree = [];
    const createdStatuses = [];
    let currentBase = SHA_BASE;
    const M10_SHA = 'e5'.repeat(20);
    const T10_SHA = 'f6'.repeat(20);
    const LAND10_SHA = '9'.repeat(40);
    const tRuns = [
      { id: 0, path: `.github/workflows/${ciFile}`, event: 'push', head_sha: SHA_OLD, head_branch: base, status: 'completed', conclusion: ancestorConclusion, created_at: '2026-12-07T23:00:00Z' },
      { id: 1, path: `.github/workflows/${ciFile}`, event: 'push', head_sha: SHA_BASE, head_branch: base, status: 'in_progress', conclusion: null, created_at: '2026-12-08T00:00:00Z' },
      { id: 2, path: `.github/workflows/${ciFile}`, event: 'pull_request', head_sha: SHA_H1, display_title: `PR #9 ${SHA_H1} -> ${base}@${SHA_OLD} merge:${M_SHA}`, status: 'completed', conclusion: 'success', created_at: '2026-12-08T00:10:00Z', html_url: 'https://example.invalid/ci9' },
      { id: 3, path: `.github/workflows/${ciFile}`, event: 'pull_request', head_sha: SHA_H2, display_title: `PR #10 ${SHA_H2} -> ${base}@${SHA_BASE} merge:${M10_SHA}`, status: 'completed', conclusion: 'success', created_at: '2026-12-08T00:20:00Z', html_url: 'https://example.invalid/ci10' },
      { id: 5, path: `.github/workflows/${ciFile}`, event: 'pull_request', head_sha: SHA_H2, display_title: `PR #11 ${SHA_H2} -> ${base}@${SHA_BASE}`, status: 'completed', conclusion: 'success', created_at: '2026-12-08T00:25:00Z', html_url: 'https://example.invalid/ci11' },
      ...extraRuns,
    ];
    let commentReads = 0;
    const tGithub = {
      rest: {
        repos: {
          getBranch: async () => ({ data: { commit: { sha: currentBase }, protected: true, protection: { enabled: true, required_status_checks: { enforcement_level: 'everyone', contexts: ['Repository CI', 'agent-review'] } } } }),
          listCommitStatusesForRef: async () => ({ data: [{ state: 'success', context: 'auto-merge/tree-verified', description: `tree:${T_SHA} merge:${M_SHA} PR #9`, target_url: 'https://example.invalid/ci9', creator: { login: 'github-actions[bot]' } }] }),
          createCommitStatus: async (args) => { createdStatuses.push(args); },
        },
        git: {
          getCommit: async ({ commit_sha }) => {
            if (commit_sha === M_SHA) return { data: { parents: testedParents.map(sha => ({ sha })), tree: { sha: testedTree } } };
            if (commit_sha === M10_SHA) return { data: { parents: [{ sha: SHA_BASE }, { sha: SHA_H2 }], tree: { sha: T10_SHA } } };
            if (commit_sha === LAND10_SHA) return { data: { parents: [{ sha: landedParentOverride || SHA_BASE }, { sha: SHA_H2 }], tree: { sha: landedTreeOverride || T10_SHA } } };
            return { data: { parents: [{ sha: SHA_OLD }, { sha: SHA_H1 }], tree: { sha: T_SHA } } };
          },
        },
        pulls: {
          list() {}, listFiles() {},
          get: async ({ pull_number }) => ({ data: { number: pull_number, title: 'T', state: 'open', draft: false, base: { ref: base, sha: currentBase }, head: { sha: SHA_H2, repo: { full_name: 'sachamm/test-repo' } }, user: { login: 'sachamm' }, labels: [], changed_files: 1, mergeable_state: 'clean' } }),
          merge: async (args) => {
            mergedTree.push(args.pull_number);
            const sha = args.pull_number === 10 ? LAND10_SHA : '8'.repeat(40);
            if (args.pull_number === 10 && failMidRunTipAfterFirst) {
              tRuns.push({ id: 99, path: `.github/workflows/${ciFile}`, event: 'push', head_sha: sha, head_branch: base, status: 'completed', conclusion: 'failure', created_at: '2026-12-08T00:30:00Z' });
            }
            currentBase = sha;
            return { data: { merged: true, sha } };
          },
        },
        actions: { listWorkflowRunsForRepo() {}, createWorkflowDispatch: async () => {} },
        issues: { listComments() {}, createComment: async () => ({ data: {} }) },
      },
      paginate: async (method, args) => {
        if (method === tGithub.rest.pulls.list) return prNumbers.map(number => ({ number }));
        if (method === tGithub.rest.pulls.listFiles) return [{ filename: 'src/ok.js' }];
        if (method === tGithub.rest.actions.listWorkflowRunsForRepo) return tRuns.filter(r => r.head_sha === args.head_sha && (!args.event || r.event === args.event));
        if (method === tGithub.rest.issues.listComments) {
          commentReads++;
          if (commentReads >= 2 && failIntegrationOnCommentRead) {
            tRuns[1] = { ...tRuns[1], status: 'completed', conclusion: 'failure' };
          }
          if (commentReads >= 2 && failPrCiOnCommentRead) {
            tRuns[3] = { ...tRuns[3], run_attempt: 2, status: 'in_progress', conclusion: null };
          }
          if (commentReads >= 2 && moveBaseOnCommentRead) {
            currentBase = '8'.repeat(40);
          }
          return [{ id: 1, created_at: '2026-12-08T00:00:00Z', updated_at: '2026-12-08T00:00:00Z', user: { login: 'reviewer[bot]' }, html_url: 'https://example.invalid/r', body: `<!-- agent-review-state:v1 ${JSON.stringify({ commit_sha: SHA_H2, base_ref: base, base_sha: SHA_BASE, status: 'completed', has_unresolved_findings: false })} -->` }];
        }
        return [];
      },
      graphql: async () => ({ repository: { pullRequest: { reviewThreads: { nodes: [], pageInfo: { hasNextPage: false } } } } }),
    };
    await runAutoMerge({
      github: tGithub,
      context: { repo: { owner: 'sachamm', repo: 'test-repo' }, eventName: 'workflow_dispatch', payload: { inputs: {} } },
      core: { info: () => {}, warning: () => {} },
      targetBase: base, ciWorkflowName: 'CI', ciWorkflowFile: ciFile, agentReviewer: 'reviewer[bot]', dispatchToken: 'tok',
      batchMerge: false,
      fetchImpl: async () => ({ ok: true, status: 204 }),
    });
    return { merged: mergedTree, createdStatuses };
  };
  assert.deepEqual((await runTreeCase({ testedTree: BAD_T })).merged, []);
  assert.deepEqual((await runTreeCase({ testedParents: ['7'.repeat(40), SHA_H1] })).merged, []);
  assert.deepEqual((await runTreeCase({ ancestorConclusion: 'failure' })).merged, []);
  assert.deepEqual((await runTreeCase({ extraRuns: [{ id: 4, path: `.github/workflows/${ciFile}`, event: 'pull_request', head_sha: SHA_H1, display_title: `PR #9 ${SHA_H1} -> ${base}@${SHA_OLD} merge:${NEW_M}`, status: 'completed', conclusion: 'failure', created_at: '2026-12-08T00:15:00Z', html_url: 'https://example.invalid/ci9b' }] })).merged, []);
  assert.deepEqual((await runTreeCase({ failIntegrationOnCommentRead: true })).merged, []);
  assert.deepEqual((await runTreeCase({ failPrCiOnCommentRead: true })).merged, []);
  assert.deepEqual((await runTreeCase({ failMidRunTipAfterFirst: true, prNumbers: [10, 11] })).merged, [10]);
  assert.deepEqual((await runTreeCase({ moveBaseOnCommentRead: true })).merged, []);
  // Certificate is published when landed tree & parents match, skipped on tree mismatch, and loop stops on parent mismatch
  const okCert = await runTreeCase({ prNumbers: [10, 11] });
  assert.deepEqual(okCert.merged, [10, 11]);
  assert.equal(okCert.createdStatuses.length, 1);
  assert.equal(okCert.createdStatuses[0].context, 'auto-merge/tree-verified');
  const treeMismatch = await runTreeCase({ landedTreeOverride: BAD_T, prNumbers: [10, 11] });
  assert.deepEqual(treeMismatch.merged, [10]);
  assert.equal(treeMismatch.createdStatuses.length, 0);
  const parentRace = await runTreeCase({ landedParentOverride: '7'.repeat(40), prNumbers: [10, 11] });
  assert.deepEqual(parentRace.merged, [10]);
  assert.equal(parentRace.createdStatuses.length, 0);

  // Overlapping integration rerun (run_attempt: 2 in_progress) is not masked by a newer dispatch (in_progress OR completed success)
  for (const newerStatus of [{ status: 'in_progress', conclusion: null }, { status: 'completed', conclusion: 'success' }]) {
    const overlappingTip = await runTreeCase({
      extraRuns: [
        { id: 90, path: `.github/workflows/${ciFile}`, event: 'push', head_sha: SHA_BASE, head_branch: base, status: 'in_progress', conclusion: null, run_attempt: 2, created_at: '2026-12-08T00:00:00Z' },
        { id: 91, path: `.github/workflows/${ciFile}`, event: 'workflow_dispatch', head_sha: SHA_BASE, head_branch: base, ...newerStatus, run_attempt: 1, created_at: '2026-12-08T00:05:00Z' },
      ],
    });
    assert.deepEqual(overlappingTip.merged, []);
  }

  // While PR CI is pending: missing review does NOT duplicate-dispatch (owned by dispatch-review.yml),
  // whereas an errored review retries once under lease dedup and suppresses after CI failure or unknown->dirty.
  const pendingRuns = [defaultRuns()[0], { ...defaultRuns()[1], status: 'in_progress', conclusion: null }];
  const parallelMissing = await evaluateDetailed([], { runs: pendingRuns });
  assert.equal(parallelMissing.merged.length, 0);
  assert.equal(parallelMissing.hubDispatches.length, 0);
  const erroredPending = cleanComment({ status: 'error', has_unresolved_findings: true });
  const parallelFirst = await evaluateDetailed([erroredPending], { runs: pendingRuns });
  assert.equal(parallelFirst.merged.length, 0);
  assert.equal(parallelFirst.hubDispatches.length, 1);
  assert.equal(parallelFirst.hubDispatches[0].event_type, 'review-pr');
  const parallelLease = { user: { login: 'github-actions[bot]' }, created_at: new Date().toISOString(), body: parallelFirst.createdComments[0].body };
  const parallelDedup = await evaluateDetailed([erroredPending, parallelLease], { runs: pendingRuns });
  assert.equal(parallelDedup.hubDispatches.length, 0);
  const failedRuns = [defaultRuns()[0], { ...defaultRuns()[1], status: 'completed', conclusion: 'failure' }];
  const parallelFailed = await evaluateDetailed([erroredPending], { runs: failedRuns });
  assert.equal(parallelFailed.hubDispatches.length, 0);
  const unknownNoCi = await evaluateDetailed([erroredPending], { pr: { mergeable_state: 'unknown' }, runs: [defaultRuns()[0]] });
  assert.equal(unknownNoCi.hubDispatches.length, 0);

  // Existing trusted batch failure/suspect/interrupted markers remain enforced even with batchMerge: false
  for (const marker of [
    `<!-- auto-merge-batch-failed:v1 ${JSON.stringify({ commit_sha: HEAD, base_ref: base })} -->`,
    `<!-- auto-merge-batch-suspect:v1 ${JSON.stringify({ commit_sha: HEAD, base_ref: base })} -->`,
    `<!-- auto-merge-batch-interrupted:v1 ${JSON.stringify({ commit_sha: HEAD, base_ref: base, base_sha: BASE })} -->`,
  ]) {
    const blocked = await evaluateDetailed([
      cleanComment(),
      { id: 99, user: { login: 'github-actions[bot]' }, created_at: new Date().toISOString(), body: marker },
    ]);
    assert.equal(blocked.merged.length, 0);
  }
});
