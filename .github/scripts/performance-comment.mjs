import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

const scenariosV1 = [
  'warm_env_zsh', 'warm_env_json', 'cached_tool_exec', 'cached_script_run',
  'shell_activate_and_exec', 'warm_sync_noop', 'cold_sync', 'warm_rust_env_json',
];
const scenariosV2 = [...scenariosV1, 'warm_mixed_tools_env_json'];
const scenariosBySchema = new Map([
  [1, scenariosV1],
  [2, scenariosV2],
]);
const sizes = ['binary_bytes', 'binary_gzip_bytes'];
const marker = '<!-- marrow-performance-v1 -->';
const limits = 'Latency requires both median and minimum to rise by >15% and >1.5 ms. ' +
  'Size requires an increase of >5% and >16,384 bytes.';
const positive = value => Number.isSafeInteger(value) && value > 0;
const sha = value => typeof value === 'string' && /^[0-9a-f]{40}$/.test(value);

function check(condition, message = 'Invalid performance report') {
  if (!condition) throw new Error(message);
}

function verifySamples(stats) {
  check(stats && typeof stats === 'object');
  const { samples_us: values, count, min_us, median_us, p95_us } = stats;
  // Schemas 1 and 2 store sorted samples. For 21 samples the nearest-rank p95 is #20.
  check(Array.isArray(values) && values.length === 21 && count === 21 &&
    values.every((v, i) => positive(v) && (!i || values[i - 1] <= v)) &&
    min_us === values[0] && median_us === values[10] && p95_us === values[19]);
}

function cells(base, head, ms = false) {
  const format = n => ms ? (n / 1000).toFixed(3) : String(n);
  return `${format(base)} | ${format(head)} | ${head > base ? '+' : ''}${format(head - base)}`;
}

function change(base, head, percent, absolute) {
  const delta = head - base;
  if (Math.abs(delta) <= absolute || Math.abs(delta) * 100 <= base * percent) return 'neutral';
  return delta > 0 ? 'regression' : 'improvement';
}

function transfers(rows) {
  if (!Array.isArray(rows) || rows.length !== 2) return null;
  const lines = [
    'Fixture transfers measured outside timed samples. These counts exclude internet traffic.',
    '',
    '| Sync | Payload bytes (base → head) | Requests (base → head) |',
    '| --- | ---: | ---: |',
  ];
  for (const name of ['cold_sync', 'warm_sync_online_repeat']) {
    const row = rows.find(r => r?.name === name);
    if (row?.status !== 'ok') return null;
    const cold = name === 'cold_sync';
    const bytes = row.expected_bytes;
    const requests = cold ? 8 : 0;
    if ((cold ? !positive(bytes) : bytes !== 0) || row.expected_requests !== requests ||
        row.base_requests !== requests || row.head_requests !== requests ||
        row.base_bytes !== bytes || row.head_bytes !== bytes || row.delta_requests !== 0 ||
        row.delta_bytes !== 0 || row.delta_bytes_pct_x100 !== 0) return null;
    lines.push(`| \`${name}\` | ${row.base_bytes} → ${row.head_bytes} | ${row.base_requests} → ${row.head_requests} |`);
  }
  return lines.join('\n');
}

// Only return text built from local names, computed statuses and checked numbers.
export function render(report, base, head) {
  check(report && typeof report === 'object' &&
    report.thresholds && typeof report.thresholds === 'object' &&
    report.summary && typeof report.summary === 'object');
  const { thresholds: t, summary: s } = report;
  const scenarios = scenariosBySchema.get(report.schema_version);
  check(scenarios && report.iterations === 21 && report.warmup === 3 &&
    report.base_label === `base:${base.slice(0, 12)}` && report.head_label === `head:${head.slice(0, 12)}` &&
    t.latency_relative_pct_x100 === 1500 && t.latency_absolute_us === 1500 &&
    t.size_relative_pct_x100 === 500 && t.size_absolute_bytes === 16384 &&
    Array.isArray(report.scenarios) && report.scenarios.length === scenarios.length &&
    Array.isArray(report.size_metrics) && report.size_metrics.length === sizes.length &&
    s.scenario_count === scenarios.length && s.size_metric_count === sizes.length);

  const lines = [
    '| Scenario (ms) | Base median | Head median | Δ median | Base p95 | Head p95 | Δ p95 | Result |',
    '| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |',
  ];
  let latency = 0;
  let size = 0;
  for (const name of scenarios) {
    const row = report.scenarios.find(r => r?.name === name);
    check(row);
    const { base: b, head: h } = row;
    verifySamples(b);
    verifySamples(h);
    const median = change(b.median_us, h.median_us, 15, 1500);
    const result = median === change(b.min_us, h.min_us, 15, 1500) ? median : 'neutral';
    check(row.status === result && row.delta_us === h.median_us - b.median_us &&
      row.min_delta_us === h.min_us - b.min_us);
    if (result === 'regression') latency++;
    lines.push(`| \`${name}\` | ${cells(b.median_us, h.median_us, true)} | ${cells(b.p95_us, h.p95_us, true)} | ${result} |`);
  }
  lines.push('', '| Binary (bytes) | Base | Head | Δ | Result |', '| --- | ---: | ---: | ---: | --- |');
  for (const name of sizes) {
    const row = report.size_metrics.find(r => r?.name === name);
    check(row && positive(row.base_bytes) && positive(row.head_bytes));
    const result = change(row.base_bytes, row.head_bytes, 5, 16384);
    check(row.status === result && row.delta_bytes === row.head_bytes - row.base_bytes);
    if (result === 'regression') size++;
    lines.push(`| \`${name}\` | ${cells(row.base_bytes, row.head_bytes)} | ${result} |`);
  }
  check(s.latency_regressions === latency && s.size_regressions === size &&
    s.total_regressions === latency + size && s.invalid_count === 0 && report.verification_ok === true &&
    report.status === (latency + size ? 'regression' : 'ok') &&
    Array.isArray(report.failure_reasons) && report.failure_reasons.length === latency + size);
  const transfer = transfers(report.transfer_metrics);
  lines.push('', transfer ?? '**Fixture transfers failed.** Measurements are missing, invalid or outside the budget.');
  return { passed: latency + size === 0 && transfer !== null, table: lines.join('\n') };
}

const maxBytes = 256 * 1024;

async function download(api, run) {
  const name = `performance-results-${run.id}-${run.run_attempt}`;
  const { artifacts, total_count } = await api(`/actions/runs/${run.id}/artifacts?name=${name}`);
  const [artifact] = artifacts;
  check(total_count === 1 && artifacts.length === 1 && artifact.name === name &&
    positive(artifact.id) && artifact.expired === false && positive(artifact.size_in_bytes) &&
    artifact.size_in_bytes <= maxBytes && artifact.workflow_run.id === run.id &&
    artifact.workflow_run.head_sha === run.head_sha);
  const archive = await api(`/actions/artifacts/${artifact.id}/zip`);
  const chunks = [];
  let bytes = 0;
  for await (const chunk of archive) {
    bytes += chunk.length;
    check(bytes <= maxBytes);
    chunks.push(chunk);
  }

  // Never extract files into the workspace. Bound decompression independently of ZIP metadata.
  const dir = mkdtempSync(join(tmpdir(), 'performance-'));
  try {
    const file = join(dir, 'report.zip');
    writeFileSync(file, Buffer.concat(chunks));
    const unzip = (...args) => {
      const result = spawnSync('/usr/bin/unzip', args, {
        env: {}, cwd: dir, maxBuffer: maxBytes, timeout: 5000, killSignal: 'SIGKILL',
      });
      check(!result.error && result.status === 0 && result.stdout.length <= maxBytes);
      return result.stdout.toString('utf8');
    };
    check(unzip('-Z1', file, 'compare.json') === 'compare.json\n');
    return JSON.parse(unzip('-p', file, 'compare.json'));
  } finally {
    rmSync(dir, { recursive: true });
  }
}

async function currentTarget(api, run) {
  const latest = await api(`/actions/runs/${run.id}`);
  check(['id', 'workflow_id', 'path', 'event', 'head_sha', 'head_branch', 'run_number',
    'run_attempt', 'status', 'conclusion'].every(key => latest[key] === run[key]) &&
    latest.repository.id === run.repository.id && latest.head_repository.id === run.head_repository.id,
    'Run changed or was retried');

  const query = `event=${run.event}&head_sha=${run.head_sha}&per_page=100`;
  const { workflow_runs: runs, total_count } = await api(`/actions/workflows/benchmark.yml/runs?${query}`);
  check(total_count === runs.length && runs.some(r => r.id === run.id && r.run_attempt === run.run_attempt) &&
    !runs.some(r => r.head_repository?.id === run.head_repository.id && r.head_branch === run.head_branch &&
      r.run_number > run.run_number), 'Superseded or unverifiable run');

  if (run.event === 'merge_group') {
    check(run.head_repository.id === run.repository.id && run.head_branch.startsWith('gh-readonly-queue/main/'),
      'Unexpected merge group');
    return { base: 'main' };
  }

  // GitHub may omit pull_requests for forks. Resolve the unique open source branch
  // in the base repository, then verify immutable repository IDs and the exact SHA.
  const head = encodeURIComponent(`${run.head_repository.owner.login}:${run.head_branch}`);
  const pulls = await api(`/pulls?state=open&head=${head}&per_page=2`);
  const [pr] = pulls;
  check(pulls.length === 1 && positive(pr.number) && pr.state === 'open' &&
    pr.base.repo.id === run.repository.id && sha(pr.base.sha) &&
    pr.head.repo?.id === run.head_repository.id && pr.head.ref === run.head_branch &&
    pr.head.sha === run.head_sha && Date.parse(pr.created_at) <= Date.parse(run.created_at),
    'Ambiguous, closed or stale pull request');
  for (const links of [run.pull_requests, latest.pull_requests]) {
    const [link] = links;
    check(links.length === 0 || (links.length === 1 && link.number === pr.number &&
      link.head.sha === pr.head.sha && link.head.repo.id === pr.head.repo.id &&
      link.head.ref === pr.head.ref && link.base.repo.id === pr.base.repo.id &&
      link.base.ref === pr.base.ref), 'Pull request association changed');
  }
  return { number: pr.number, base: run.pull_requests[0]?.base.sha ?? pr.base.sha, ref: pr.base.ref };
}

async function stickyComment(api, number) {
  for (let page = 1; ; page++) {
    const comments = await api(`/issues/${number}/comments?per_page=100&page=${page}`);
    const match = comments.find(c => c.user?.login === 'github-actions[bot]' &&
      c.user.type === 'Bot' && c.body?.startsWith(`${marker}\n`));
    if (match || comments.length < 100) return match;
  }
}

export async function publish(event, repo, api) {
  const { workflow_run: run, repository, workflow } = event;
  check(event.action === 'completed' && repository.full_name === repo && positive(repository.id) &&
    run.repository.id === repository.id && run.repository.full_name === repo &&
    run.name === 'Performance' && workflow.path === '.github/workflows/benchmark.yml' &&
    run.path.split('@')[0] === workflow.path && workflow.id === run.workflow_id && positive(run.workflow_id) &&
    positive(run.id) && positive(run.run_attempt) && positive(run.run_number) &&
    positive(run.head_repository.id) && sha(run.head_sha) && run.head_branch &&
    run.status === 'completed' && ['pull_request', 'merge_group'].includes(run.event),
    'Unexpected Performance event');

  const target = await currentTarget(api, run);
  const { number, base } = target;
  const current = async () => {
    const now = await currentTarget(api, run);
    check(now.number === number && now.base === base && now.ref === target.ref, 'Target changed');
  };
  const url = `https://github.com/${repo}/actions/runs/${run.id}/attempts/${run.run_attempt}`;
  const status = (state, description) => api(`/statuses/${run.head_sha}`, 'POST', {
    context: 'Performance report', state, description, target_url: url,
  });
  await status('pending', 'Validating the Performance report');
  let baseline = 'unavailable';
  let table = '**Report missing or invalid.** See the Performance run for details.';
  let passed = false;
  try {
    check(sha(base) || (run.event === 'merge_group' && base === 'main'));
    const comparison = await api(`/compare/${base}...${run.head_sha}?per_page=1`);
    check(sha(comparison.merge_base_commit.sha));
    baseline = comparison.merge_base_commit.sha;
    const report = render(await download(api, run), baseline, run.head_sha);
    table = report.table;
    passed = report.passed && run.conclusion === 'success';
  } catch {
    // Never echo artifact content, unzip diagnostics or signed URLs in logs or Markdown.
    console.error('Could not verify the baseline or read a valid compare.json for this attempt.');
  }

  if (number) {
    const body = [
      marker, `## Performance — ${passed ? 'PASS' : 'FAIL'}`, '',
      `Head \`${run.head_sha}\` · Baseline \`${baseline}\` · [Performance run](${url})`, '',
      run.conclusion === 'success' ? 'Benchmark completed successfully.' : '**Benchmark did not succeed.**',
      '', table, '', limits,
    ].join('\n');
    try {
      const comment = await stickyComment(api, number);
      await current();
      if (comment) {
        if (comment.body !== body) await api(`/issues/comments/${comment.id}`, 'PATCH', { body });
      } else {
        await api(`/issues/${number}/comments`, 'POST', { body });
      }
    } catch (error) {
      await current();
      await status('failure', 'Could not publish the performance comment');
      throw error;
    }
  }

  await current();
  if (!passed) {
    await status('failure', 'Benchmark failed or comparison missing or invalid');
    throw new Error('Performance report failed');
  }
  await status('success', number ? 'Performance comparison published' : 'Merge group comparison verified');
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const { GITHUB_EVENT_PATH, GITHUB_REPOSITORY, GITHUB_TOKEN } = process.env;
  const api = async (path, method = 'GET', data) => {
    const response = await fetch(`https://api.github.com/repos/${GITHUB_REPOSITORY}${path}`, {
      method, headers: { Authorization: `Bearer ${GITHUB_TOKEN}`, 'Content-Type': 'application/json' },
      body: JSON.stringify(data), redirect: 'manual', signal: AbortSignal.timeout(30000),
    });
    if (path.endsWith('/zip')) {
      check(response.status === 302);
      const archive = await fetch(response.headers.get('location'), { signal: AbortSignal.timeout(30000) });
      check(archive.ok);
      return archive.body;
    }
    check(response.ok, `GitHub API request failed (${response.status})`);
    return response.json();
  };
  await publish(JSON.parse(readFileSync(GITHUB_EVENT_PATH, 'utf8')), GITHUB_REPOSITORY, api);
}
