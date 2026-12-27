// Generated consumer fixture source maintained in sachamm/agent-ops.
/* global __dirname */
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const workflow = fs.readFileSync(path.join(__dirname, '../workflows/auto-merge.yml'), 'utf8').replace(/\r\n/g, '\n');
const source = workflow.split(/ {10}script: \|\r?\n/)[1]
  .split(/\r?\n/).map(line => line.replace(/^ {12}/, '')).join('\n');
const base = workflow.match(/base\.ref == '([^']+)'/)[1];
const ciName = workflow.match(/workflows: \["([^"]+)"\]/)[1];
const ciFile = workflow.match(/ciWorkflowFile: '([^']+)'/)[1];
const ciWorkflow = fs.readFileSync(path.join(__dirname, '../workflows', ciFile), 'utf8').replace(/\r\n/g, '\n');
const HEAD = 'current';
const BASE = 'base-current';
const MERGED = 'merged';
const binding = (number = 1, sha = BASE) => `PR #${number} ${HEAD} -> ${base}@${sha}`;

function cleanComment(fields = {}) {
  return { id: 1, created_at: '2026-12-08T00:00:00Z', updated_at: '2026-12-08T00:00:00Z',
    user: { login: 'sachamm' }, html_url: 'https://example.invalid/review',
    body: `<!-- agent-review-state:v1 ${JSON.stringify({ commit_sha: HEAD, base_ref: base,
      base_sha: BASE, status: 'completed', has_unresolved_findings: false, agent: 'fixture', ...fields })} -->` };
}

function defaultRuns() {
  const common = { name: ciName, path: `.github/workflows/${ciFile}`, status: 'completed',
    conclusion: 'success', created_at: '2026-12-08T00:00:00Z', html_url: 'https://example.invalid/ci' };
  return [
    { ...common, id: 1, event: 'push', head_sha: BASE, head_branch: base },
    ...[1, 2].map(number => ({ ...common, id: number + 1, event: 'pull_request', head_sha: HEAD,
      name: binding(number), display_title: binding(number),
      pull_requests: [{ number, head: { sha: HEAD }, base: { ref: base, sha: BASE } }] })),
  ];
}

async function evaluateDetailed(comments = [cleanComment()], options = {}) {
  const merged = [], ciDispatches = [], hubDispatches = [], createdComments = [], logs = [];
  const landedCommits = new Map();
  let currentBase = options.baseSha || BASE;
  const repo = 'test-repo';
  const pr = { number: 1, title: 'Test PR', state: 'open', draft: false, base: { ref: base, sha: currentBase },
    head: { ref: 'codex/task', sha: HEAD, repo: { full_name: `sachamm/${repo}` } },
    user: { login: 'sachamm' }, labels: [], changed_files: 1, mergeable_state: 'clean', ...options.pr };
  const runs = options.runs || defaultRuns();
  if (options.ci) runs.filter(run => run.event === 'pull_request').forEach(run => { run.conclusion = options.ci; });
  const github = {
    rest: {
      repos: { getBranch: async () => ({ data: { commit: { sha: currentBase }, protected: options.protected !== false,
        protection: { enabled: true, required_status_checks: {
          enforcement_level: options.enforcement || 'everyone', contexts: ['Repository CI', 'agent-review'],
        } },
      } }) },
      git: {
        getCommit: async ({ commit_sha }) => ({ data: landedCommits.get(commit_sha) || { parents: [] } }),
      },
      pulls: {
        listFiles() {}, get: async ({ pull_number }) => ({ data: { ...pr, number: pull_number,
          ...(options.draftPrs?.includes(pull_number) ? { draft: true } : {}) } }),
        list() {},
        merge: async args => {
          assert.equal(args.sha, HEAD);
          const refusal = options.mergeErrors?.[args.pull_number];
          if (refusal) throw Object.assign(new Error(refusal.message), { status: refusal.status });
          const prevBase = currentBase;
          const sha = merged.length === 0 ? MERGED : `${MERGED}-${merged.length + 1}`;
          merged.push(args.pull_number);
          landedCommits.set(sha, { parents: [{ sha: prevBase }, { sha: args.sha }] });
          currentBase = sha;
          return { data: { merged: true, sha } };
        },
      },
      actions: {
        listWorkflowRunsForRepo() {},
        createWorkflowDispatch: async args => {
          if (options.dispatchFails) throw new Error('fixture dispatch failed');
          ciDispatches.push({ ...args });
        },
      },
      issues: { listComments() {}, createComment: async args => { createdComments.push(args); } },
    },
    paginate: async (method, args) => {
      if (method === github.rest.pulls.list) return (options.prNumbers || [1]).map(number => ({ number, head: { sha: HEAD } }));
      if (method === github.rest.actions.listWorkflowRunsForRepo) {
        return runs.filter(run => run.head_sha === args.head_sha && (!args.event || run.event === args.event));
      }
      if (method === github.rest.pulls.listFiles) return (options.files || ['src/example.js']).map(filename => ({ filename }));
      if (method === github.rest.issues.listComments) return options.commentsByPr?.[args.issue_number] || comments;
      throw new Error('Unexpected pagination method');
    },
    graphql: async () => ({ repository: { pullRequest: { reviewThreads: {
      nodes: options.threads || [], pageInfo: { hasNextPage: false },
    } } } }),
  };
  const run = vm.runInNewContext(`(async () => { ${source}\n })`, {
    github, context: { repo: { owner: 'sachamm', repo }, eventName: options.eventName || 'issue_comment',
      payload: options.payload || { issue: { number: 1 } } },
    core: { info: message => logs.push(message), warning: message => logs.push(message) },
    process: { env: { AGENT_REVIEW_LOGIN: options.agentReviewLogin || '', AGENT_OPS_DISPATCH_TOKEN: 'fixture-token' } },
    fetch: async (url, init) => {
      const request = JSON.parse(init.body);
      hubDispatches.push(request);
      return { ok: !(options.reviewDispatchFails && request.event_type === 'review-pr'), status: 503 };
    },
  });
  await run();
  return { merged, ciDispatches, hubDispatches, createdComments, logs };
}

module.exports = { workflow, ciWorkflow, base, ciName, ciFile, HEAD, BASE, MERGED, binding, cleanComment, defaultRuns,
  evaluateDetailed, evaluate: async (comments, options) => (await evaluateDetailed(comments, options)).merged.length > 0 };
