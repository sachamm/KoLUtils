const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { test } = require('node:test');

const workflow = fs.readFileSync(path.join(__dirname, '../workflows/auto-merge.yml'), 'utf8');
const base = workflow.match(/base\.ref == '([^']+)'/)[1];
let nextId = 0;
function state(extra = {}) {
  return { commit_sha: 'current', base_ref: base, base_sha: 'base-current', status: 'completed', has_unresolved_findings: false, ...extra };
}
function comment(kind = 'agent', extra = {}, options = {}) {
  const id = ++nextId;
  const raw = kind === 'codex'
    ? { code_review: state(extra), security_review: { status: null }, ...options.raw }
    : { ...state(extra), agent: 'claude', ...options.raw };
  return {
    id, user: { login: kind === 'codex' ? 'chatgpt-codex-connector[bot]' : 'sachamm', ...options.user },
    created_at: new Date(1700000000000 + id * 1000).toISOString(),
    updated_at: options.updated_at || new Date(1700000000000 + id * 1000).toISOString(),
    html_url: `https://example.invalid/reviews/${id}`,
    body: `<!-- ${kind}-review-state:v1 ${JSON.stringify(raw)} -->`,
  };
}
const { evaluate } = require('./consumer-fixture.cjs');

test('a current clean review permits merging', async () => {
  assert.equal(await evaluate([comment()]), true);
});
test('hosted Codex markers are ignored by default when local review is clean', async () => {
  assert.equal(
    await evaluate([comment('codex', { has_unresolved_findings: true }), comment()]),
    true
  );
});
test('Codex clean review cannot override local findings', async () => {
  assert.equal(await evaluate([comment('agent', { has_unresolved_findings: true }), comment('codex')]), false);
});
test('independent local agents cannot override each other', async () => {
  assert.equal(await evaluate([
    comment('agent', { has_unresolved_findings: true }),
    comment('agent', {}, { raw: { agent: 'codex' } }),
  ]), false);
});
test('local findings stick to their commit: a newer clean re-run of the same head cannot merge', async () => {
  assert.equal(await evaluate([comment('agent', { has_unresolved_findings: true }), comment()]), false);
});
test('local findings on an older head do not block a clean review of the new head', async () => {
  assert.equal(await evaluate([comment('agent', { commit_sha: 'old', has_unresolved_findings: true }), comment()]), true);
});
test('a clean Codex review alone cannot merge without a current local review', async () => {
  assert.equal(await evaluate([comment('codex')]), false);
  assert.equal(await evaluate([comment('agent', { commit_sha: 'old' }), comment('codex')]), false);
});
test('an edited local review marker blocks merging', async () => {
  assert.equal(await evaluate([comment('agent', {}, { updated_at: '2099-01-01' })]), false);
});
test('agent markers are trusted only from AGENT_REVIEW_LOGIN once it is set', async () => {
  const bot = { user: { login: 'reviewer[bot]', type: 'Bot' } };
  assert.equal(await evaluate([comment()], { agentReviewLogin: 'reviewer[bot]' }), false);
  assert.equal(await evaluate([comment('agent', {}, bot)], { agentReviewLogin: 'reviewer[bot]' }), true);
  assert.equal(await evaluate([comment('agent', {}, bot)]), false);
});
test('the Codex bot cannot post a trusted local review marker', async () => {
  assert.equal(await evaluate([comment('agent', {}, { user: { login: 'chatgpt-codex-connector[bot]' } })]), false);
});
test('PRs that change .github/ are never auto-merged', async () => {
  assert.equal(await evaluate([comment()], { pr: { changed_files: 5000 } }), false);
  assert.equal(await evaluate([comment()], { files: ['.github/workflows/ci.yml'] }), false);
  assert.equal(await evaluate([comment()], { files: ['src/a.js', '.github/tests/auto-merge.test.cjs'] }), false);
});
test('editing an older clean comment cannot override newer findings', async () => {
  assert.equal(await evaluate([
    comment('agent', {}, { updated_at: '2099-01-01' }),
    comment('agent', { has_unresolved_findings: true }),
  ]), false);
});
test('pending local review blocks a clean Codex result', async () => {
  assert.equal(await evaluate([comment('agent', { status: 'in_progress' }), comment('codex')]), false);
});
test('security findings cannot be overridden by a clean local result', async () => {
  assert.equal(
    await evaluate([
      comment('agent', {}, { raw: { code_review: state(), security_review: state({ has_unresolved_findings: true }) } }),
      comment()
    ]),
    false
  );
});
test('security review uses its own commit even when code review is stale', async () => {
  assert.equal(
    await evaluate([
      comment('agent', { commit_sha: 'old' }, { raw: { code_review: state({ commit_sha: 'old' }), security_review: state({ status: 'in_progress' }) } }),
      comment()
    ]),
    false
  );
});
test('security evidence for another commit does not certify current code', async () => {
  assert.equal(await evaluate([
    comment('codex', {}, { raw: { security_review: state({ commit_sha: 'old' }) } }),
  ]), false);
});
test('stale and untrusted clean comments do not authorize merges', async () => {
  assert.equal(await evaluate([comment('agent', { commit_sha: 'old' })]), false);
  assert.equal(await evaluate([comment('agent', {}, { user: { login: 'other-bot[bot]', type: 'Bot' } })]), false);
});
test('prior reviewers must re-review a new head before another reviewer can authorize merging', async () => {
  assert.equal(
    await evaluate([
      comment('agent', { commit_sha: 'old', has_unresolved_findings: true }),
      comment('codex')
    ]),
    false
  );
  assert.equal(
    await evaluate([
      comment('agent', { commit_sha: 'old' }, { raw: { code_review: state({ commit_sha: 'old' }), security_review: state({ commit_sha: 'old' }) } }),
      comment()
    ]),
    false
  );
});
test('the local review service may rotate engines between heads without erasing same-head disagreements', async () => {
  assert.equal(await evaluate([
    comment('agent', { commit_sha: 'old', has_unresolved_findings: true }),
    comment('agent', {}, { raw: { agent: 'codex' } }), comment('codex'),
  ]), true);
});
test('author allowlist, fork, hold, draft, CI and conversation gates remain enforced', async () => {
  for (const pr of [
    { user: { login: 'dependabot[bot]' } }, { draft: true }, { labels: [{ name: 'hold' }] },
    { head: { sha: 'current', repo: { full_name: 'external/fork' } } },
  ]) assert.equal(await evaluate([comment()], { pr }), false);
  assert.equal(await evaluate([comment()], { ci: 'failure' }), false);
  assert.equal(await evaluate([comment()], { threads: [{ isResolved: false }] }), false);
});

require('./consumer-regressions.cjs');
