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

test('late Codex refresh is independent of the completed local review request lease', async () => {
  const requested = await evaluateDetailed([]);
  const lease = body => ({ user: { login: 'github-actions[bot]' }, created_at: new Date().toISOString(), body });
  const comments = [cleanComment(), lease(requested.createdComments[0].body), {
    user: { login: 'chatgpt-codex-connector[bot]' }, created_at: new Date().toISOString(),
    body: `<!-- codex-review-state:v1 ${JSON.stringify({ code_review: {
      commit_sha: 'old-head', status: 'completed', has_unresolved_findings: false,
    }, security_review: { status: null } })} -->`,
  }];
  const refresh = await evaluateDetailed(comments);
  assert.equal(refresh.hubDispatches.length, 1);
  assert.equal(refresh.hubDispatches[0].event_type, 'review-pr');
  assert.match(refresh.createdComments[0].body, /agent-codex-refresh-request:v1/);
  const repeated = await evaluateDetailed([...comments, lease(refresh.createdComments[0].body)]);
  assert.equal(repeated.hubDispatches.length, 0);
  assert.equal(repeated.merged.length, 0);
  const lateSecurity = { user: { login: 'chatgpt-codex-connector[bot]' },
    created_at: new Date(Date.now() + 1).toISOString(),
    body: `<!-- codex-review-state:v1 ${JSON.stringify({
      code_review: { commit_sha: HEAD, status: 'completed', has_unresolved_findings: false },
      security_review: { commit_sha: 'old-head', status: 'completed', has_unresolved_findings: false },
    })} -->`,
  };
  const security = await evaluateDetailed([...comments, lease(refresh.createdComments[0].body), lateSecurity]);
  assert.equal(security.hubDispatches.length, 1);
  assert.deepEqual(JSON.parse(security.createdComments[0].body.match(/\{.*\}/)[0]).channels, ['security']);
});

test('local review is bound to the head and target base ref, not the base SHA', async () => {
  for (const fields of [{ base_ref: 'another-base' }, { base_ref: null, base_sha: null }]) {
    const result = await evaluateDetailed([cleanComment(fields)]);
    assert.equal(result.merged.length, 0);
    assert.equal(result.hubDispatches[0].event_type, 'review-pr');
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

test('every ready PR merges in one run, then integration CI is dispatched once', async () => {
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
  assert.equal(snapshotSteps.length, [...ciWorkflow.matchAll(/uses: actions\/checkout@/g)].length);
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

test('queued review requests are leased to the trusted current head', async () => {
  const first = await evaluateDetailed([]);
  assert.equal(first.hubDispatches.length, 1);
  const request = { user: { login: 'github-actions[bot]' }, created_at: new Date().toISOString(),
    body: first.createdComments[0].body };
  const repeated = await evaluateDetailed([request]);
  assert.equal(repeated.hubDispatches.length, 0);
  assert.equal(repeated.merged.length, 0);
  for (const change of [
    { user: { login: 'untrusted' } }, { created_at: new Date(Date.now() - 3600001).toISOString() },
    { body: request.body.replace(HEAD, 'old-head') },
  ]) {
    assert.equal((await evaluateDetailed([{ ...request, ...change }])).hubDispatches.length, 1);
  }
  // A request made before the base moved still covers the same head.
  assert.equal((await evaluateDetailed([{ ...request, body: request.body.replace(BASE, 'old-base') }])).hubDispatches.length, 0);
});

test('a failed review dispatch does not block another ready PR', async () => {
  const result = await evaluateDetailed(undefined, { prNumbers: [2, 1], payload: { issue: { number: 2 } },
    commentsByPr: { 2: [] }, reviewDispatchFails: true });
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
});
