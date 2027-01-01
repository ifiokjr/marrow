import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { publish, render } from './performance-comment.mjs';

const head = 'a'.repeat(40);
const base = 'b'.repeat(40);
const repo = 'org/project';
const hostile = '@everyone [click](https://example.invalid) <!-- injected -->';
const mixedToolScenario = 'warm_mixed_tools_env_json';
const names = [
  'warm_env_zsh', 'warm_env_json', 'cached_tool_exec', 'cached_script_run',
  'shell_activate_and_exec', 'warm_sync_noop', 'cold_sync', 'warm_rust_env_json',
  mixedToolScenario,
];

function samples(us) {
  return {
    count: 21, min_us: us, median_us: us, p95_us: us + 100,
    samples_us: [...Array(19).fill(us), us + 100, us + 200],
  };
}

function metric(name, requests, bytes) {
  return {
    name, status: 'ok', description: hostile, delta_bytes_pct: hostile,
    expected_requests: requests, base_requests: requests, head_requests: requests, delta_requests: 0,
    expected_bytes: bytes, base_bytes: bytes, head_bytes: bytes, delta_bytes: 0, delta_bytes_pct_x100: 0,
  };
}

function scenarioRow(name) {
  return {
    name, description: hostile, status: 'neutral', delta_us: 200, min_delta_us: 200,
    base: samples(1000), head: samples(1200),
  };
}

function comparisonV2() {
  return {
    schema_version: 2, iterations: 21, warmup: 3, status: 'ok', verification_ok: true,
    base_label: 'base:bbbbbbbbbbbb', head_label: 'head:aaaaaaaaaaaa', failure_reasons: [],
    thresholds: {
      latency_relative_pct_x100: 1500, latency_absolute_us: 1500,
      size_relative_pct_x100: 500, size_absolute_bytes: 16384,
    },
    summary: {
      scenario_count: names.length, size_metric_count: 2, total_regressions: 0, invalid_count: 0,
      latency_regressions: 0, size_regressions: 0,
    },
    scenarios: names.map(scenarioRow),
    size_metrics: ['binary_bytes', 'binary_gzip_bytes'].map(name => ({
      name, status: 'neutral', base_bytes: 100000, head_bytes: 99000, delta_bytes: -1000,
    })),
    transfer_metrics: [metric('cold_sync', 8, 5712), metric('warm_sync_online_repeat', 0, 0)],
  };
}

function comparisonV1() {
  const report = comparisonV2();
  report.schema_version = 1;
  report.scenarios.pop();
  report.summary.scenario_count = 8;
  return report;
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
    run, pr, pulls: [pr], runs: [run], report: comparisonV2(), comments: [], writes: [],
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
  assert.match(body, /outside timed samples/);
  assert.match(body, /cold_sync.*5712 → 5712.*8 → 8/);
  assert.match(body, /warm_sync_online_repeat.*0 → 0.*0 → 0/);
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

test('the workflow and publisher require both exact transfer budgets', () => {
  const workflow = readFileSync(new URL('../workflows/benchmark.yml', import.meta.url), 'utf8');
  const [, filter] = workflow.match(/jq -e '([^']+)' benchmark-results\/compare\.json/);
  const reportV2 = comparisonV2();
  const reportV1 = comparisonV1();
  const [cold, warm] = reportV2.transfer_metrics;
  function verify(rows, passed) {
    reportV2.transfer_metrics = rows;
    reportV1.transfer_metrics = rows;
    const input = JSON.stringify(reportV2);
    const result = spawnSync('jq', ['-e', filter], { input, encoding: 'utf8', timeout: 5000 });
    const message = JSON.stringify(rows) ?? 'missing transfer_metrics';
    assert.equal(result.status, passed ? 0 : 1, result.stderr || message);
    assert.equal(render(reportV2, base, head).passed, passed, message);
    assert.throws(() => render(reportV1, base, head), /Invalid performance report/, message);
  }
  verify([cold, warm], true);
  verify([warm, metric('cold_sync', 8, 1234)], true);
  for (const rows of [
    undefined, null, {}, [], [cold], [cold, null], [cold, cold], [warm, warm],
    [cold, warm, warm], [cold, { ...warm, name: hostile }],
    [metric('cold_sync', 9, 5712), warm], [metric('cold_sync', 8, -1), warm],
    [metric('cold_sync', 8, 0), warm], [metric('cold_sync', 8, Number.MAX_SAFE_INTEGER + 1), warm],
    [metric('cold_sync', 8, 0.5), warm], [cold, metric('warm_sync_online_repeat', 0, 5)],
    [{ ...cold, head_bytes: 5713 }, warm], [{ ...cold, base_requests: '8' }, warm],
    [{ ...cold, base_bytes: 5711 }, warm], [{ ...cold, head_requests: 7 }, warm],
    [{ ...cold, expected_bytes: undefined }, warm], [cold, { ...warm, head_requests: 1 }],
    [cold, { ...warm, base_bytes: 1 }], [cold, { ...warm, base_requests: 1 }],
    [{ ...cold, delta_requests: 1 }, warm], [cold, { ...warm, delta_bytes: 1 }],
    [{ ...cold, delta_bytes_pct_x100: 1 }, warm], [cold, { ...warm, status: 'invalid' }],
  ]) verify(rows, false);
});

test('missing transfers and unexpected warm requests visibly fail an otherwise successful run', async () => {
  for (const mutate of [
    report => { delete report.transfer_metrics; },
    report => { report.transfer_metrics[1].head_requests = 1; },
  ]) {
    const f = fixture();
    mutate(f.report);
    await assert.rejects(f.publish(), /Performance report failed/);
    assert.match(f.comments[0].body, /Fixture transfers failed/);
    assert.match(f.comments[0].body, /warm_env_zsh/);
    assert.equal(f.writes.at(-1).state, 'failure');
  }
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
    const report = comparisonV2();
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

test('schema 2 reports validate and publish all nine scenarios including warm_mixed_tools_env_json', async () => {
  const f = fixture();
  await f.publish();
  const body = f.comments[0].body;
  for (const name of names) {
    assert.ok(body.includes(`\`${name}\` | 1.000 | 1.200 | +0.200 | 1.100 | 1.300 | +0.200`));
  }
  assert.match(body, /PASS/);
  assert.match(body, /cold_sync.*5712 → 5712.*8 → 8/);
  assert.match(body, /warm_sync_online_repeat.*0 → 0.*0 → 0/);
  assert.ok(!body.includes(hostile));
  assert.deepEqual(f.writes.map(w => w.state ?? w.method), ['pending', 'POST', 'success']);

  const improved = comparisonV2();
  Object.assign(improved.scenarios[8], {
    base: samples(5000), head: samples(3000), status: 'improvement', delta_us: -2000, min_delta_us: -2000,
  });
  const rendered = render(improved, base, head);
  assert.equal(rendered.passed, true);
  assert.match(rendered.table, /`warm_mixed_tools_env_json` \| 5\.000 \| 3\.000 \| -2\.000 \| 5\.100 \| 3\.100 \| -2\.000 \| improvement/);

  const reg = fixture();
  reg.run.conclusion = 'failure';
  reg.report.status = 'regression';
  reg.report.failure_reasons = [hostile];
  Object.assign(reg.report.summary, { total_regressions: 1, latency_regressions: 1 });
  Object.assign(reg.report.scenarios[8], {
    head: samples(3000), status: 'regression', delta_us: 2000, min_delta_us: 2000,
  });
  await assert.rejects(reg.publish(), /Performance report failed/);
  assert.match(reg.comments[0].body, /`warm_mixed_tools_env_json`.*regression/);
  assert.ok(!reg.comments[0].body.includes(hostile));
  assert.equal(reg.writes.at(-1).state, 'failure');

  const mq = fixture();
  Object.assign(mq.run, { event: 'merge_group', head_repository: mq.run.repository, head_branch: 'gh-readonly-queue/main/pr-5' });
  await mq.publish();
  assert.deepEqual(mq.writes.map(w => w.state), ['pending', 'success']);
  assert.equal(mq.comments.length, 0);

  const badTransfer = fixture();
  badTransfer.report.transfer_metrics[1].head_requests = 1;
  await assert.rejects(badTransfer.publish(), /Performance report failed/);
  assert.match(badTransfer.comments[0].body, /`warm_mixed_tools_env_json`/);
  assert.match(badTransfer.comments[0].body, /Fixture transfers failed/);
  assert.equal(badTransfer.writes.at(-1).state, 'failure');
});

test('a complete eight-scenario schema 1 report fails with a safe comment even after a successful run', async () => {
  const f = fixture();
  f.report = comparisonV1();
  assert.throws(() => render(f.report, base, head), /Invalid performance report/);
  await assert.rejects(f.publish(), /Performance report failed/);
  assert.deepEqual(f.writes.map(w => w.state ?? w.method), ['pending', 'POST', 'failure']);
  assert.match(f.comments[0].body, /Report missing or invalid/);
  assert.ok(!f.comments[0].body.includes(hostile));
});

test('schema 1 and schema 2 fail closed on mismatched counts, dropped metrics, unknown names and unsupported versions', async () => {
  for (const mutate of [
    r => { r.scenarios.push(scenarioRow(mixedToolScenario)); r.summary.scenario_count = 9; },
    r => { r.scenarios[7].name = mixedToolScenario; },
    r => { r.scenarios.pop(); r.summary.scenario_count = 7; },
    r => { r.schema_version = 2; },
  ]) {
    const report = comparisonV1();
    mutate(report);
    assert.throws(() => render(report, base, head), /Invalid performance report/);
  }

  for (const mutate of [
    r => { r.schema_version = 1; },
    r => { r.schema_version = 3; },
    r => { r.schema_version = 0; },
    r => { r.schema_version = '2'; },
    r => { r.schema_version = 1.5; },
    r => { r.schema_version = '__proto__'; },
    r => { r.schema_version = 'constructor'; },
    r => { r.scenarios.pop(); r.summary.scenario_count = 8; },
    r => { r.scenarios.pop(); },
    r => { r.summary.scenario_count = 8; },
    r => { r.scenarios.push(scenarioRow('extra_scenario')); r.summary.scenario_count = 10; },
    r => { r.scenarios[8].name = hostile; },
    r => { r.scenarios[8].name = 'warm_unknown_env_json'; },
    r => { r.scenarios[8].name = 'warm_rust_env_json'; },
    r => { r.scenarios[0].name = mixedToolScenario; },
    r => { r.scenarios[8] = null; },
    r => { r.scenarios[8].base = null; },
    r => { r.scenarios[8].head = null; },
    r => { r.scenarios[8].head.samples_us.pop(); },
    r => { r.scenarios[8].delta_us = 0; },
    r => { r.scenarios[8].min_delta_us = 0; },
    r => { Object.assign(r.scenarios[8], { head: samples(3000), status: 'regression', delta_us: 2000, min_delta_us: 2000 }); },
  ]) {
    const report = comparisonV2();
    mutate(report);
    assert.throws(() => render(report, base, head), /Invalid performance report/);
  }

  for (const malformed of [null, undefined, {}, { schema_version: 2, thresholds: null, summary: {} }]) {
    assert.throws(() => render(malformed, base, head), /Invalid performance report/);
  }

  for (const makeBadReport of [
    () => {
      const r = comparisonV2();
      r.scenarios.pop();
      r.summary.scenario_count = 8;
      return r;
    },
    () => {
      const r = comparisonV2();
      r.scenarios[8].name = hostile;
      return r;
    },
    () => {
      const r = comparisonV1();
      r.scenarios.push(scenarioRow(mixedToolScenario));
      r.summary.scenario_count = 9;
      return r;
    },
    () => {
      const r = comparisonV2();
      r.schema_version = 3;
      return r;
    },
  ]) {
    const f = fixture();
    f.report = makeBadReport();
    await assert.rejects(f.publish(), /Performance report failed/);
    assert.match(f.comments[0].body, /Report missing or invalid/);
    assert.ok(!f.comments[0].body.includes(hostile));
    assert.equal(f.writes.at(-1).state, 'failure');
  }
});

test('the workflow validator requires schema 2 with all nine scenarios including warm_mixed_tools_env_json', () => {
  const workflow = readFileSync(new URL('../workflows/benchmark.yml', import.meta.url), 'utf8');
  const [, filter] = workflow.match(/jq -e '([^']+)' benchmark-results\/compare\.json/);
  const checkWorkflow = (report, expectedOk, label) => {
    const result = spawnSync('jq', ['-e', filter], {
      input: JSON.stringify(report), encoding: 'utf8', timeout: 5000,
    });
    assert.equal(result.status, expectedOk ? 0 : 1, `${label}: ${result.stderr}`);
  };

  checkWorkflow(comparisonV2(), true, 'valid schema 2 report');
  checkWorkflow(comparisonV1(), false, 'schema 1 report rejected by v2 workflow validator');

  for (const [label, mutate] of [
    ['wrong schema_version 1', r => { r.schema_version = 1; }],
    ['wrong schema_version 3', r => { r.schema_version = 3; }],
    ['missing ninth scenario', r => { r.scenarios.pop(); r.summary.scenario_count = 8; }],
    ['mismatched scenario_count 8', r => { r.summary.scenario_count = 8; }],
    ['extra tenth scenario', r => { r.scenarios.push(scenarioRow('extra')); r.summary.scenario_count = 10; }],
    ['unknown ninth scenario name', r => { r.scenarios[8].name = 'warm_unknown_env_json'; }],
    ['duplicate scenario name', r => { r.scenarios[8].name = 'warm_rust_env_json'; }],
    ['empty base samples in ninth scenario', r => { r.scenarios[8].base.samples_us = []; }],
    ['empty head samples in ninth scenario', r => { r.scenarios[8].head.samples_us = []; }],
    ['verification_ok false', r => { r.verification_ok = false; }],
    ['regression status', r => { r.status = 'regression'; r.summary.total_regressions = 1; }],
  ]) {
    const report = comparisonV2();
    mutate(report);
    checkWorkflow(report, false, label);
  }
});
