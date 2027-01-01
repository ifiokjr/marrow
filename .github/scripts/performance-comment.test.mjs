import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { publish, render } from './performance-comment.mjs';

const head = 'a'.repeat(40);
const base = 'b'.repeat(40);
const repo = 'org/project';
const hostile = '@everyone [click](https://example.invalid) <!-- injected -->';
const names = [
  'warm_env_zsh', 'warm_env_json', 'cached_tool_exec', 'cached_script_run',
  'shell_activate_and_exec', 'warm_sync_noop', 'cold_sync', 'warm_rust_env_json',
];

function samples(us) {
  return {
    count: 21, min_us: us, median_us: us, p95_us: us + 100,
    samples_us: [...Array(19).fill(us), us + 100, us + 200],
  };
}

function comparisonV1() {
  return {
    schema_version: 1, iterations: 21, warmup: 3, status: 'ok', verification_ok: true,
    base_label: 'base:bbbbbbbbbbbb', head_label: 'head:aaaaaaaaaaaa', failure_reasons: [],
    thresholds: {
      latency_relative_pct_x100: 1500, latency_absolute_us: 1500,
      size_relative_pct_x100: 500, size_absolute_bytes: 16384,
    },
    summary: {
      scenario_count: 8, size_metric_count: 2, total_regressions: 0, invalid_count: 0,
      latency_regressions: 0, size_regressions: 0,
    },
    scenarios: names.map(name => ({
      name, description: hostile, status: 'neutral', delta_us: 200, min_delta_us: 200,
      base: samples(1000), head: samples(1200),
    })),
    size_metrics: ['binary_bytes', 'binary_gzip_bytes'].map(name => ({
      name, status: 'neutral', base_bytes: 100000, head_bytes: 99000, delta_bytes: -1000,
    })),
  };
}

function archive(report) {
  const cwd = mkdtempSync(join(tmpdir(), 'fixture-'));
  try {
    writeFileSync(join(cwd, 'compare.json'), JSON.stringify(report));
    writeFileSync(join(cwd, 'compare.md'), hostile);
    return execFileSync('zip', ['-q', '-', 'compare.json', 'compare.md'], { cwd, timeout: 5000 });
  } finally {
    rmSync(cwd, { recursive: true });
  }
}

function fixture() {
  const repository = { id: 1, full_name: repo, owner: { login: 'org' } };
  const fork = { id: 2, owner: { login: 'fork' } };
  const workflow = { id: 3, path: '.github/workflows/benchmark.yml' };
  const run = {
    id: 40, run_attempt: 2, run_number: 4, name: 'Performance', path: workflow.path,
    repository, workflow_id: workflow.id, event: 'pull_request', head_repository: fork,
    head_branch: 'feature/test', head_sha: head, status: 'completed', conclusion: 'success',
    pull_requests: [], created_at: '2026-01-02T00:00:00Z',
  };
  const pr = {
    number: 5, state: 'open', created_at: '2026-01-01T00:00:00Z',
    head: { repo: fork, ref: run.head_branch, sha: head },
    base: { repo: repository, ref: 'stack', sha: 'c'.repeat(40) },
  };
  const data = {
    run, pr, pulls: [pr], runs: [run], report: comparisonV1(), comments: [], writes: [],
    artifacts: [{
      id: 6, name: 'performance-results-40-2', expired: false, size_in_bytes: 1024,
      workflow_run: { id: 40, head_sha: head },
    }],
    publish: () => publish({ action: 'completed', repository, workflow, workflow_run: run }, repo, api),
  };
  async function api(path, method = 'GET', payload) {
    if (path === '/actions/runs/40') return data.latest ?? run;
    if (path === `/actions/workflows/benchmark.yml/runs?event=${run.event}&head_sha=${head}&per_page=100`) {
      return { workflow_runs: data.runs, total_count: data.runs.length };
    }
    if (path === '/pulls?state=open&head=fork%3Afeature%2Ftest&per_page=2') return data.pulls;
    if (path === `/compare/${run.event === 'merge_group' ? 'main' : pr.base.sha}...${head}?per_page=1`) {
      return { merge_base_commit: { sha: base } };
    }
    if (path === '/actions/runs/40/artifacts?name=performance-results-40-2') {
      return { artifacts: data.artifacts, total_count: data.artifacts.length };
    }
    if (path === '/actions/artifacts/6/zip') return [archive(data.report)];
    if (path === '/issues/5/comments?per_page=100&page=1') return data.comments;
    data.writes.push({ path, method, ...payload });
    if (path === `/statuses/${head}` && method === 'POST') return;
    if (data.denyComment) throw new Error('Comment denied');
    if (path === '/issues/5/comments' && method === 'POST') {
      data.comments.push({ id: 7, user: { login: 'github-actions[bot]', type: 'Bot' }, ...payload });
      data.afterCreate?.();
      return;
    }
    if (path === '/issues/comments/7' && method === 'PATCH') {
      data.comments.at(-1).body = payload.body;
      return;
    }
    assert.fail(`Unexpected request ${method} ${path}`);
  }
  return data;
}

test('fork without associations publishes one safe comment before success and updates only its own', async () => {
  const f = fixture();
  const fake = { user: { login: 'other[bot]', type: 'Bot' }, body: '<!-- marrow-performance-v1 -->\nfake' };
  f.comments.push(fake);
  await f.publish();
  const body = f.comments[1].body;
  assert.match(body, /Fixture transfers unavailable/);
  for (const name of names) assert.ok(body.includes(`\`${name}\` | 1.000 | 1.200 | +0.200 | 1.100 | 1.300 | +0.200`));
  for (const name of ['binary_bytes', 'binary_gzip_bytes']) assert.ok(body.includes(`\`${name}\` | 100000 | 99000 | -1000`));
  for (const text of ['PASS', head, base, '/runs/40/attempts/2', '15%', '1.5 ms', '5%', '16,384']) assert.ok(body.includes(text));
  assert.ok(!body.includes(hostile));
  assert.deepEqual(f.writes.map(w => w.state ?? w.method), ['pending', 'POST', 'success']);
  assert.equal(f.writes.at(-1).context, 'Performance report');
  await f.publish();
  assert.equal(f.writes.filter(w => w.body).length, 1);
  f.run.conclusion = 'failure';
  await assert.rejects(f.publish(), /Performance report failed/);
  assert.equal(f.writes.at(-2).method, 'PATCH');
  assert.equal(f.writes.at(-1).state, 'failure');
  assert.match(f.comments[1].body, /FAIL/);
  assert.equal(f.comments.length, 2);
  assert.equal(fake.body, '<!-- marrow-performance-v1 -->\nfake');
});

test('transfer budgets use fixture bytes and require both exact request counts and payloads', async () => {
  const f = fixture();
  const metric = (name, requests, bytes) => ({
    name, status: 'ok', description: hostile, delta_bytes_pct: hostile,
    expected_requests: requests, base_requests: requests, head_requests: requests, delta_requests: 0,
    expected_bytes: bytes, base_bytes: bytes, head_bytes: bytes, delta_bytes: 0, delta_bytes_pct_x100: 0,
  });
  const cold = metric('cold_sync', 8, 5712);
  const warm = metric('warm_sync_online_repeat', 0, 0);
  f.report.transfer_metrics = [cold, warm];
  await f.publish();
  assert.match(f.comments[0].body, /outside timed samples/);
  assert.match(f.comments[0].body, /cold_sync.*5712 → 5712.*8 → 8/);
  assert.match(f.comments[0].body, /warm_sync_online_repeat.*0 → 0.*0 → 0/);
  assert.ok(!f.comments[0].body.includes(hostile));
  for (const rows of [
    null, [], [cold], [cold, cold], [cold, warm, warm], [cold, { ...warm, name: hostile }],
    [metric('cold_sync', 9, 5712), warm], [metric('cold_sync', 8, -1), warm],
    [metric('cold_sync', 8, 0.5), warm], [cold, metric('warm_sync_online_repeat', 0, 5)],
    [{ ...cold, head_bytes: 5713 }, warm], [{ ...cold, base_requests: '8' }, warm],
    [{ ...cold, delta_bytes_pct_x100: 1 }, warm], [cold, { ...warm, status: 'invalid' }],
  ]) {
    f.report.transfer_metrics = rows;
    assert.equal(render(f.report, base, head).passed, false);
  }
  warm.head_requests = 1;
  f.report.transfer_metrics = [cold, warm];
  await assert.rejects(f.publish(), /Performance report failed/);
  assert.match(f.comments[0].body, /Fixture transfers failed/);
  assert.equal(f.writes.at(-1).state, 'failure');
});

test('associated PR with verified regression gets metrics and failure, never raw reasons', async () => {
  const f = fixture();
  f.run.pull_requests = [f.pr];
  f.run.conclusion = 'failure';
  f.report.status = 'regression';
  f.report.failure_reasons = [hostile];
  Object.assign(f.report.summary, { total_regressions: 1, latency_regressions: 1 });
  Object.assign(f.report.scenarios[0], { head: samples(3000), status: 'regression', delta_us: 2000, min_delta_us: 2000 });
  await assert.rejects(f.publish(), /Performance report failed/);
  assert.match(f.comments[0].body, /warm_env_zsh.*regression/);
  assert.ok(!f.comments[0].body.includes(hostile));
  assert.equal(f.writes.at(-1).state, 'failure');
});

test('missing, wrong-attempt, oversized or hostile reports produce a safe failure comment', async () => {
  for (const mutate of [
    f => { f.artifacts = []; },
    f => { f.artifacts[0].name = 'performance-results-40-1'; },
    f => { f.artifacts[0].workflow_run.id++; },
    f => { f.artifacts[0].size_in_bytes = 300000; },
    f => { f.report.extra = 'a'.repeat(300000); },
    f => { f.report.scenarios[0].name = hostile; },
  ]) {
    const f = fixture();
    mutate(f);
    await assert.rejects(f.publish(), /Performance report failed/);
    assert.match(f.comments[0].body, /Report missing or invalid/);
    assert.ok(!f.comments[0].body.includes(hostile));
    assert.equal(f.writes.at(-1).state, 'failure');
  }
});

test('schema, labels, samples, thresholds and reported verdict must agree', () => {
  for (const mutate of [
    r => { r.schema_version++; },
    r => { r.head_label = hostile; },
    r => { r.base_label = 'base:cccccccccccc'; },
    r => { r.verification_ok = false; },
    r => { r.thresholds.latency_absolute_us++; },
    r => { r.scenarios[0].head.p95_us = hostile; },
    r => { r.scenarios[1].head.samples_us.pop(); },
    r => { r.scenarios[2].head.samples_us[0] = -5; },
    r => { r.size_metrics[0].name = 'binary_gzip_bytes'; },
    r => { r.size_metrics[1].base_bytes = Infinity; },
    r => { Object.assign(r.size_metrics[0], { head_bytes: 140000, delta_bytes: 40000 }); },
  ]) {
    const report = comparisonV1();
    mutate(report);
    assert.throws(() => render(report, base, head), /Invalid performance report/);
  }
});

test('wrong identity, ambiguous forks, stale heads, retries and superseded runs cannot write', async () => {
  for (const mutate of [
    f => { f.run.repository = { id: 50 }; },
    f => { f.run.path = '.github/workflows/fake.yml'; },
    f => { f.run.event = 'push'; },
    f => { f.run.pull_requests = [{ ...f.pr, number: 6 }]; },
    f => { f.pulls.push(f.pr); },
    f => { f.pr.state = 'closed'; },
    f => { f.pr.head.repo = { id: 9 }; },
    f => { f.pr.head.sha = base; },
    f => { f.latest = { ...f.run, run_attempt: 3 }; },
    f => { f.runs.push({ ...f.run, id: 41, run_number: 5, status: 'queued' }); },
  ]) {
    const f = fixture();
    mutate(f);
    await assert.rejects(f.publish());
    assert.deepEqual(f.writes, []);
  }
});

test('comment API failure and a push during publication both block success', async () => {
  const denied = fixture();
  denied.denyComment = true;
  await assert.rejects(denied.publish(), /Comment denied/);
  assert.equal(denied.writes.at(-1).state, 'failure');
  const stale = fixture();
  stale.afterCreate = () => { stale.pr.head.sha = base; };
  await assert.rejects(stale.publish(), /stale/);
  assert.ok(!stale.writes.some(w => w.state === 'success'));
});

test('merge queue receives the same status on its SHA without a PR comment', async () => {
  const f = fixture();
  Object.assign(f.run, { event: 'merge_group', head_repository: f.run.repository, head_branch: 'gh-readonly-queue/main/pr-5' });
  await f.publish();
  assert.deepEqual(f.writes.map(w => w.state), ['pending', 'success']);
  f.artifacts = [];
  await assert.rejects(f.publish(), /Performance report failed/);
  assert.equal(f.writes.at(-1).state, 'failure');
});
