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

test('with batchMerge enabled by default, unbatched fallback caps to one ready PR per run and dispatches integration CI', async () => {
  const result = await evaluateDetailed(undefined, { prNumbers: [1, 2], eventName: 'workflow_dispatch', payload: { inputs: {} } });
  assert.deepEqual(result.merged, [1]);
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

  const dirtyNoCi = await evaluateDetailed([], { pr: { mergeable_state: 'dirty' }, runs: [defaultRuns()[0]] });
  assert.equal(dirtyNoCi.hubDispatches.length, 0);
  assert.equal(dirtyNoCi.merged.length, 0);
});

test('authority guard blocks GitHub Actions merge job when local coordinator owns merges', () => {
  assert.match(workflow, /vars\.AGENT_MERGE_AUTHORITY != 'coordinator'/);
  assert.match(ciWorkflow, /merge:\{4\}/);
});

test('Bors staging enforces failure markers on revalidation, pre-dispatch diff checks, interrupted retry limits, oversized exact-base CI, batch cap=1, and suspect review dispatch', async () => {
  const source = workflow.split(/ {10}script: \|\r?\n/)[1]
    .split(/\r?\n/).map(line => line.replace(/^ {12}/, '')).join('\n');
  const scriptWithoutCall = source.replace(/\nawait runAutoMerge\([\s\S]*$/, '\nmodule.exports = { runAutoMerge, processBorsBatch, parseBatchManifest, hasBatchFailureMarker, hasBatchSuspectMarker, hasBatchInterruptedMarker };');
  const mod = { exports: {} };
  vm.runInNewContext(scriptWithoutCall, { module: mod, exports: mod.exports, process: { env: {} }, Date, Math, JSON, RegExp, Set, Map, Array, Object, Error, Number, String, Boolean, Promise });
  const { runAutoMerge, processBorsBatch, parseBatchManifest, hasBatchFailureMarker, hasBatchSuspectMarker, hasBatchInterruptedMarker } = mod.exports;

  const SHA_BASE = '1'.repeat(40);
  const SHA_H1 = '2'.repeat(40);
  const SHA_H2 = '3'.repeat(40);
  const SHA_OLD = '4'.repeat(40);
  const makeBatchEnv = () => {
    const refs = new Map([[`heads/${base}`, SHA_BASE]]);
    const commits = new Map([[SHA_BASE, { parents: [], message: 'base', tree: { sha: '0'.repeat(40) } }]]);
    const statuses = new Map();
    const runs = [];
    const commentsByPr = new Map([[10, []], [11, []]]);
    const dispatches = [];
    let seq = 1;
    let compareOverride = null;
    let failDelete = false;
    const github = {
      rest: {
        repos: {
          getBranch: async ({ branch }) => {
            const sha = refs.get(`heads/${branch}`);
            if (!sha) { const e = new Error('Not Found'); e.status = 404; throw e; }
            const c = commits.get(sha);
            return { data: { commit: { sha, commit: { message: c?.message || '' } }, protected: true,
              protection: { enabled: true, required_status_checks: { enforcement_level: 'everyone', contexts: ['Repository CI', 'agent-review'] } } } };
          },
          merge: async ({ base: b, head, commit_message }) => {
            const parent = refs.get(`heads/${b}`);
            const s = seq++;
            const newSha = `a${String(s).padStart(39, '0')}`;
            const treeSha = `b${String(s).padStart(39, '0')}`;
            commits.set(newSha, { parents: [{ sha: parent }, { sha: head }], message: commit_message, tree: { sha: treeSha } });
            refs.set(`heads/${b}`, newSha);
            return { status: 201, data: { sha: newSha } };
          },
          createCommitStatus: async ({ sha, state, context, description }) => {
            const list = statuses.get(sha) || [];
            list.unshift({ state, context, description, created_at: new Date().toISOString(), creator: { login: 'github-actions[bot]' } });
            statuses.set(sha, list);
          },
          listCommitStatusesForRef: async ({ ref }) => ({ data: statuses.get(ref) || [] }),
          compareCommits: async (args) => {
            if (compareOverride) return compareOverride(args);
            const m = parseBatchManifest(commits.get(args.head)?.message);
            const files = (m?.prs || []).map(p => ({ filename: p.number === 10 ? 'src/a.js' : 'src/b.js' }));
            return { data: { status: 'ahead', files } };
          },
        },
        git: {
          getCommit: async ({ commit_sha }) => ({ data: commits.get(commit_sha) }),
          updateRef: async ({ ref, sha }) => { refs.set(ref, sha); return { data: { object: { sha } } }; },
          createRef: async ({ ref, sha }) => { refs.set(ref.replace(/^refs\//, ''), sha); return { data: { object: { sha } } }; },
          deleteRef: async ({ ref }) => { refs.delete(ref); },
        },
        pulls: {
          get: async ({ pull_number }) => ({ data: {
            number: pull_number, title: pull_number === 10 ? 'A' : 'B', state: 'open', draft: false,
            base: { ref: base, sha: refs.get(`heads/${base}`) },
            head: { sha: pull_number === 10 ? SHA_H1 : SHA_H2, repo: { full_name: 'sachamm/test-repo' } },
            user: { login: 'sachamm' }, labels: [], changed_files: 1, mergeable_state: 'clean',
          } }),
        },
        actions: { createWorkflowDispatch: async (args) => { dispatches.push(args); } },
        issues: {
          createComment: async ({ issue_number, body }) => {
            const list = commentsByPr.get(issue_number) || [];
            const c = { id: list.length + 1, created_at: new Date().toISOString(), user: { login: 'github-actions[bot]' }, body };
            list.push(c);
            commentsByPr.set(issue_number, list);
            return { data: c };
          },
        },
      },
      graphql: async (q, vars) => {
        if (q.includes('reviewThreads')) {
          return { repository: { pullRequest: { reviewThreads: { nodes: [], pageInfo: { hasNextPage: false } } } } };
        }
        if (q.includes('repository(')) return { repository: { id: 'R_CONSUMER' } };
        if (q.includes('updateRefs(')) {
          const refKey = vars.refName.replace(/^refs\//, '');
          if (refs.get(refKey) !== vars.beforeOid) throw new Error('beforeOid mismatch');
          if (vars.afterOid === '0000000000000000000000000000000000000000') {
            if (failDelete) throw new Error('cleanup failed');
            refs.delete(refKey);
          } else refs.set(refKey, vars.afterOid);
          return { updateRefs: { clientMutationId: 'c1' } };
        }
        return {};
      },
    };
    const prA = () => ({ number: 10, title: 'A', headSha: SHA_H1, comments: commentsByPr.get(10), matchedReviews: [], changedFiles: [{ filename: 'src/a.js' }] });
    const prB = () => ({ number: 11, title: 'B', headSha: SHA_H2, comments: commentsByPr.get(11), matchedReviews: [], changedFiles: [{ filename: 'src/b.js' }] });
    const runBatch = (extra = {}) => processBorsBatch({
      github, owner: 'sachamm', repo: 'test-repo', targetBase: base, baseSha: refs.get(`heads/${base}`),
      ciWorkflowName: 'CI', ciWorkflowFile: ciFile, agentReviewer: 'reviewer[bot]',
      batchCandidates: [prA(), prB()], totalOpenPrCount: 2,
      isCiWorkflow: (r) => r.path === `.github/workflows/${ciFile}`,
      listRuns: async (sha) => runs.filter(r => r.head_sha === sha),
      latestRun: (list) => list[list.length - 1],
      revalidateCandidate: async (num, sha) => ({
        number: num, headSha: sha, comments: commentsByPr.get(num), matchedReviews: [],
        changedFiles: [{ filename: num === 10 ? 'src/a.js' : 'src/b.js' }],
      }),
      core: { info: () => {}, warning: () => {} },
      ...extra,
    });
    return { github, refs, runs, commentsByPr, dispatches, prA, prB, runBatch,
      setCompare: (fn) => { compareOverride = fn; }, setFailDelete: (v) => { failDelete = v; } };
  };

  // 0. Successful multi-PR batch promotion refreshes live pulls.get metadata and lands via atomic updateRefs
  const eLand = makeBatchEnv();
  const sLand = await eLand.runBatch();
  assert.equal(sLand.action, 'started_batch');
  eLand.runs.push({ id: 100, path: `.github/workflows/${ciFile}`, head_sha: sLand.built.stagingSha, head_branch: 'auto-merge/staging', event: 'workflow_dispatch', status: 'completed', conclusion: 'success', html_url: 'https://example.invalid/land' });
  const landedMulti = await eLand.runBatch();
  assert.equal(landedMulti.action, 'landed');
  assert.deepEqual([...landedMulti.landedPrs], [10, 11]);
  assert.equal(eLand.refs.get(`heads/${base}`), sLand.built.stagingSha);
  assert.equal(eLand.refs.has('heads/auto-merge/staging'), false);

  // 0b. End-to-end bisection: [10, 11] fails -> marks both suspects -> bisects to [10] -> [10] lands -> pending [11] fails and is isolated
  const eBisect = makeBatchEnv();
  const sb0 = await eBisect.runBatch();
  eBisect.runs.push({ id: 101, path: `.github/workflows/${ciFile}`, head_sha: sb0.built.stagingSha, head_branch: 'auto-merge/staging', event: 'workflow_dispatch', status: 'completed', conclusion: 'failure', html_url: 'https://example.invalid/f0' });
  const sb1 = await eBisect.runBatch();
  assert.equal(sb1.action, 'bisected');
  assert.deepEqual([...sb1.built.prs.map(p => p.number)], [10]);
  assert.equal(hasBatchSuspectMarker(eBisect.commentsByPr.get(10), SHA_H1, base, new Set(['github-actions[bot]'])), true);
  assert.equal(hasBatchSuspectMarker(eBisect.commentsByPr.get(11), SHA_H2, base, new Set(['github-actions[bot]'])), true);
  eBisect.runs.push({ id: 102, path: `.github/workflows/${ciFile}`, head_sha: sb1.built.stagingSha, head_branch: 'auto-merge/staging', event: 'workflow_dispatch', status: 'completed', conclusion: 'success', html_url: 'https://example.invalid/s1' });
  const sbLand10 = await eBisect.runBatch();
  assert.equal(sbLand10.action, 'landed');
  assert.deepEqual([...sbLand10.landedPrs], [10]);
  assert.equal(eBisect.refs.get(`heads/${base}`), sb1.built.stagingSha);
  assert.ok(sbLand10.nextBatch?.stagingSha);
  eBisect.runs.push({ id: 103, path: `.github/workflows/${ciFile}`, head_sha: sbLand10.nextBatch.stagingSha, head_branch: 'auto-merge/staging', event: 'workflow_dispatch', status: 'completed', conclusion: 'failure', html_url: 'https://example.invalid/f11' });
  const sbIso11 = await eBisect.runBatch({ batchCandidates: [eBisect.prB()], totalOpenPrCount: 1 });
  assert.equal(sbIso11.action, 'isolated_failure');
  assert.equal(sbIso11.culprit, 11);
  assert.equal(hasBatchFailureMarker(eBisect.commentsByPr.get(11), SHA_H2, base, new Set(['github-actions[bot]'])), true);

  // 1. Failure marker enforced during final revalidation after cleanup failure + CI rerun
  const e1 = makeBatchEnv();
  const st1 = await e1.runBatch({ batchCandidates: [e1.prA()], batchMinSize: 1, totalOpenPrCount: 1 });
  e1.runs.push({ id: 1, path: `.github/workflows/${ciFile}`, head_sha: st1.built.stagingSha, head_branch: 'auto-merge/staging', event: 'workflow_dispatch', status: 'completed', conclusion: 'failure', html_url: 'https://example.invalid/1' });
  e1.setFailDelete(true);
  assert.equal((await e1.runBatch({ batchCandidates: [e1.prA()], batchMinSize: 1, totalOpenPrCount: 1 })).action, 'isolated_failure');
  e1.setFailDelete(false);
  e1.runs.push({ id: 2, path: `.github/workflows/${ciFile}`, head_sha: st1.built.stagingSha, head_branch: 'auto-merge/staging', event: 'workflow_dispatch', status: 'completed', conclusion: 'success', html_url: 'https://example.invalid/2' });
  assert.equal((await e1.runBatch({ batchCandidates: [e1.prA()], batchMinSize: 1, totalOpenPrCount: 1 })).action, 'revalidation_failed');
  assert.equal(e1.refs.get(`heads/${base}`), SHA_BASE);

  // 2. Pre-dispatch diff check rejects protected path before publishing staging or dispatching CI
  const e2 = makeBatchEnv();
  e2.setCompare(async () => ({ data: { status: 'ahead', files: [{ filename: '.github/workflows/ci.yml' }] } }));
  assert.equal((await e2.runBatch()).action, 'staging_diff_rejected');
  assert.equal(e2.dispatches.length, 0);

  // 3. Interrupted retry exhaustion persists marker keyed to (headSha, baseSha) and stops rebuilding
  const e3 = makeBatchEnv();
  const st3 = await e3.runBatch();
  e3.runs.push({ id: 3, path: `.github/workflows/${ciFile}`, head_sha: st3.built.stagingSha, head_branch: 'auto-merge/staging', event: 'workflow_dispatch', status: 'completed', conclusion: 'timed_out' });
  assert.equal((await e3.runBatch()).action, 'retried_interrupted_ci');
  e3.runs.push({ id: 4, path: `.github/workflows/${ciFile}`, head_sha: st3.built.stagingSha, head_branch: 'auto-merge/staging', event: 'workflow_dispatch', status: 'completed', conclusion: 'timed_out' });
  assert.equal((await e3.runBatch()).action, 'staging_interrupted');
  assert.equal(hasBatchInterruptedMarker(e3.commentsByPr.get(10), SHA_H1, base, SHA_BASE, new Set(['github-actions[bot]'])), true);
  assert.equal((await e3.runBatch()).handled, false);
  assert.equal(e3.dispatches.length, 2);

  // 4. Suspect still gets review dispatched; oversized stale-CI fallback blocks merge; batch cap=1
  const resSuspect = await evaluateDetailed([
    { id: 9, user: { login: 'github-actions[bot]' }, created_at: new Date().toISOString(),
      body: `<!-- auto-merge-batch-suspect:v1 ${JSON.stringify({ commit_sha: HEAD, base_ref: base })} -->` },
  ]);
  assert.equal(resSuspect.merged.length, 0);
  assert.equal(resSuspect.hubDispatches[0].event_type, 'review-pr');

  const mergedOversized = [];
  const hubOversized = [];
  const e4 = makeBatchEnv();
  const bigFiles = Array.from({ length: 285 }, (_, i) => ({ filename: `src/f${i}.js` }));
  const ovRuns = [
    { id: 1, path: `.github/workflows/${ciFile}`, event: 'push', head_sha: SHA_BASE, head_branch: base, status: 'completed', conclusion: 'success', created_at: '2026-12-08T00:00:00Z' },
    { id: 2, path: `.github/workflows/${ciFile}`, event: 'pull_request', head_sha: SHA_H1, display_title: `PR #10 ${SHA_H1} -> ${base}@${SHA_OLD}`, status: 'completed', conclusion: 'success', created_at: '2026-12-08T00:00:00Z', html_url: 'https://example.invalid/ci10' },
    { id: 3, path: `.github/workflows/${ciFile}`, event: 'pull_request', head_sha: SHA_H2, display_title: `PR #11 ${SHA_H2} -> ${base}@${SHA_OLD}`, status: 'completed', conclusion: 'success', created_at: '2026-12-08T00:00:00Z', html_url: 'https://example.invalid/ci11' },
  ];
  const ovGithub = {
    ...e4.github,
    rest: {
      ...e4.github.rest,
      pulls: {
        list() {}, listFiles() {},
        get: async ({ pull_number }) => ({ data: {
          number: pull_number, title: `Big ${pull_number}`, state: 'open', draft: false,
          base: { ref: base, sha: SHA_BASE }, head: { sha: pull_number === 10 ? SHA_H1 : SHA_H2, repo: { full_name: 'sachamm/test-repo' } },
          user: { login: 'sachamm' }, labels: [], changed_files: 285, mergeable_state: 'clean',
        } }),
        merge: async (args) => { mergedOversized.push(args.pull_number); return { data: { merged: true, sha: '9'.repeat(40) } }; },
      },
      actions: { ...e4.github.rest.actions, listWorkflowRunsForRepo() {} },
      issues: { ...e4.github.rest.issues, listComments() {} },
    },
    paginate: async (method, args) => {
      if (method === ovGithub.rest.pulls.list) return [{ number: 10 }, { number: 11 }];
      if (method === ovGithub.rest.pulls.listFiles) return bigFiles;
      if (method === ovGithub.rest.actions.listWorkflowRunsForRepo) return ovRuns.filter(r => r.head_sha === args.head_sha && (!args.event || r.event === args.event));
      if (method === ovGithub.rest.issues.listComments) {
        const sha = args.issue_number === 10 ? SHA_H1 : SHA_H2;
        return [{ id: 1, created_at: '2026-12-08T00:00:00Z', updated_at: '2026-12-08T00:00:00Z', user: { login: 'reviewer[bot]' }, html_url: 'https://example.invalid/r',
          body: `<!-- agent-review-state:v1 ${JSON.stringify({ commit_sha: sha, base_ref: base, base_sha: SHA_BASE, status: 'completed', has_unresolved_findings: false })} -->` }];
      }
      return [];
    },
  };
  await runAutoMerge({
    github: ovGithub,
    context: { repo: { owner: 'sachamm', repo: 'test-repo' }, eventName: 'workflow_dispatch', payload: { inputs: {} } },
    core: { info: () => {}, warning: () => {} },
    targetBase: base, ciWorkflowName: 'CI', ciWorkflowFile: ciFile, agentReviewer: 'reviewer[bot]', dispatchToken: 'tok',
    fetchImpl: async (_, init) => { hubOversized.push(JSON.parse(init.body)); return { ok: true, status: 204 }; },
  });
  assert.equal(mergedOversized.length, 0);
  assert.equal(hubOversized[0].event_type, 'update-pr-branch');

  // 5. Ordinary fallback merges at most 1 PR when batching is active and a 2nd PR becomes ready mid-run
  let pr11Reads = 0;
  const mergedCap = [];
  const capGithub = {
    ...ovGithub,
    rest: {
      ...ovGithub.rest,
      pulls: {
        ...ovGithub.rest.pulls,
        get: async ({ pull_number }) => {
          const isSecond = pull_number === 11;
          if (isSecond) pr11Reads++;
          return { data: {
            number: pull_number, title: `PR ${pull_number}`, state: 'open', draft: isSecond && pr11Reads === 1,
            base: { ref: base, sha: SHA_BASE }, head: { sha: isSecond ? SHA_H2 : SHA_H1, repo: { full_name: 'sachamm/test-repo' } },
            user: { login: 'sachamm' }, labels: [], changed_files: 1, mergeable_state: 'clean',
          } };
        },
        merge: async (args) => { mergedCap.push(args.pull_number); return { data: { merged: true, sha: '9'.repeat(40) } }; },
      },
    },
    paginate: async (method, args) => {
      if (method === capGithub.rest.pulls.list) return [{ number: 10 }, { number: 11 }];
      if (method === capGithub.rest.pulls.listFiles) return [{ filename: 'src/ok.js' }];
      return ovGithub.paginate(method, args);
    },
  };
  await runAutoMerge({
    github: capGithub,
    context: { repo: { owner: 'sachamm', repo: 'test-repo' }, eventName: 'workflow_dispatch', payload: { inputs: {} } },
    core: { info: () => {}, warning: () => {} },
    targetBase: base, ciWorkflowName: 'CI', ciWorkflowFile: ciFile, agentReviewer: 'reviewer[bot]', dispatchToken: 'tok',
    fetchImpl: async () => ({ ok: true, status: 204 }),
  });
  assert.deepEqual(mergedCap, [10]);

  // 6. Fast-forward rejection stored on baseSha blocks re-staging even for brand-new PRs on the same base
  const eFf = makeBatchEnv();
  const sFf = await eFf.runBatch();
  eFf.runs.push({ id: 9, path: `.github/workflows/${ciFile}`, head_sha: sFf.built.stagingSha, head_branch: 'auto-merge/staging', event: 'workflow_dispatch', status: 'completed', conclusion: 'success', html_url: 'https://example.invalid/ff' });
  const origFfGraphql = eFf.github.graphql;
  eFf.github.graphql = async (q, vars) => {
    if (q.includes('updateRefs(') && vars.refName === `refs/heads/${base}`) {
      const e = new Error('Protected branch cannot be updated'); e.status = 422; throw e;
    }
    return origFfGraphql(q, vars);
  };
  assert.equal((await eFf.runBatch()).fastForwardRejected, true);
  const prNew1 = { number: 20, title: 'C', headSha: '5'.repeat(40), comments: [], matchedReviews: [], changedFiles: [{ filename: 'src/c.js' }] };
  const prNew2 = { number: 21, title: 'D', headSha: '6'.repeat(40), comments: [], matchedReviews: [], changedFiles: [{ filename: 'src/d.js' }] };
  const afterFf = await eFf.runBatch({ batchCandidates: [prNew1, prNew2], totalOpenPrCount: 2 });
  assert.equal(afterFf.handled, false);
  assert.equal(afterFf.fastForwardBlockedOnBase, true);

  // 7. Tree-equivalence certification verifies exact tested merge tree, parents, and newest CI run
  const M_SHA = 'a1'.repeat(20);
  const T_SHA = 'b2'.repeat(20);
  const BAD_T = 'c3'.repeat(20);
  const NEW_M = 'd4'.repeat(20);
  const runTreeCase = async ({ testedTree = T_SHA, testedParents = [SHA_OLD, SHA_H1], extraRuns = [] } = {}) => {
    const mergedTree = [];
    const tRuns = [
      { id: 1, path: `.github/workflows/${ciFile}`, event: 'push', head_sha: SHA_BASE, head_branch: base, status: 'in_progress', conclusion: null, created_at: '2026-12-08T00:00:00Z' },
      { id: 2, path: `.github/workflows/${ciFile}`, event: 'pull_request', head_sha: SHA_H1, display_title: `PR #9 ${SHA_H1} -> ${base}@${SHA_OLD} merge:${M_SHA}`, status: 'completed', conclusion: 'success', created_at: '2026-12-08T00:10:00Z', html_url: 'https://example.invalid/ci9' },
      { id: 3, path: `.github/workflows/${ciFile}`, event: 'pull_request', head_sha: SHA_H2, display_title: `PR #10 ${SHA_H2} -> ${base}@${SHA_BASE}`, status: 'completed', conclusion: 'success', created_at: '2026-12-08T00:20:00Z', html_url: 'https://example.invalid/ci10' },
      ...extraRuns,
    ];
    const tGithub = {
      rest: {
        repos: {
          getBranch: async () => ({ data: { commit: { sha: SHA_BASE }, protected: true, protection: { enabled: true, required_status_checks: { enforcement_level: 'everyone', contexts: ['Repository CI', 'agent-review'] } } } }),
          listCommitStatusesForRef: async () => ({ data: [{ state: 'success', context: 'auto-merge/tree-verified', description: `tree:${T_SHA} merge:${M_SHA} PR #9`, target_url: 'https://example.invalid/ci9', creator: { login: 'github-actions[bot]' } }] }),
        },
        git: {
          getCommit: async ({ commit_sha }) => ({
            data: commit_sha === M_SHA
              ? { parents: testedParents.map(sha => ({ sha })), tree: { sha: testedTree } }
              : { parents: [{ sha: SHA_OLD }, { sha: SHA_H1 }], tree: { sha: T_SHA } },
          }),
        },
        pulls: {
          list() {}, listFiles() {},
          get: async () => ({ data: { number: 10, title: 'T', state: 'open', draft: false, base: { ref: base, sha: SHA_BASE }, head: { sha: SHA_H2, repo: { full_name: 'sachamm/test-repo' } }, user: { login: 'sachamm' }, labels: [], changed_files: 1, mergeable_state: 'clean' } }),
          merge: async (args) => { mergedTree.push(args.pull_number); return { data: { merged: true, sha: '9'.repeat(40) } }; },
        },
        actions: { listWorkflowRunsForRepo() {}, createWorkflowDispatch: async () => {} },
        issues: { listComments() {}, createComment: async () => ({ data: {} }) },
      },
      paginate: async (method, args) => {
        if (method === tGithub.rest.pulls.list) return [{ number: 10 }];
        if (method === tGithub.rest.pulls.listFiles) return [{ filename: 'src/ok.js' }];
        if (method === tGithub.rest.actions.listWorkflowRunsForRepo) return tRuns.filter(r => r.head_sha === args.head_sha && (!args.event || r.event === args.event));
        if (method === tGithub.rest.issues.listComments) return [{ id: 1, created_at: '2026-12-08T00:00:00Z', updated_at: '2026-12-08T00:00:00Z', user: { login: 'reviewer[bot]' }, html_url: 'https://example.invalid/r', body: `<!-- agent-review-state:v1 ${JSON.stringify({ commit_sha: SHA_H2, base_ref: base, base_sha: SHA_BASE, status: 'completed', has_unresolved_findings: false })} -->` }];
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
    return mergedTree;
  };
  assert.deepEqual(await runTreeCase({ testedTree: BAD_T }), []);
  assert.deepEqual(await runTreeCase({ testedParents: ['7'.repeat(40), SHA_H1] }), []);
  assert.deepEqual(await runTreeCase({ extraRuns: [{ id: 4, path: `.github/workflows/${ciFile}`, event: 'pull_request', head_sha: SHA_H1, display_title: `PR #9 ${SHA_H1} -> ${base}@${SHA_OLD} merge:${NEW_M}`, status: 'completed', conclusion: 'failure', created_at: '2026-12-08T00:15:00Z', html_url: 'https://example.invalid/ci9b' }] }), []);
  assert.deepEqual(await runTreeCase(), [10]);
});
