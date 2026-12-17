// Tiny dependency-free load generator (Node 18+), used instead of hey/ab/wrk.
// Usage: node monitoring/loadgen.mjs [baseUrl] [seconds] [concurrency] [mode]
//   mode = mixed  : health + task API traffic (throughput panel)
//   mode = login  : bcrypt-heavy logins -> pushes p95 latency up (latency alert)
//   mode = errors : hammers invalid requests -> 4xx traffic
const [base = 'http://127.0.0.1', seconds = '60', concurrency = '20', mode = 'mixed'] = process.argv.slice(2);
const deadline = Date.now() + Number(seconds) * 1000;
const email = `load-${Date.now()}@test.local`;
const password = 'secret123';
const stats = { ok: 0, fail: 0, total: 0 };

async function call(path, init = {}) {
  try {
    const res = await fetch(base + path, {
      ...init,
      headers: { 'Content-Type': 'application/json', ...(init.headers || {}) }
    });
    await res.arrayBuffer();
    stats.total++;
    res.status < 500 ? stats.ok++ : stats.fail++;
    return res;
  } catch {
    stats.total++; stats.fail++;
  }
}

await call('/api/auth/register', { method: 'POST', body: JSON.stringify({ name: 'Load', email, password }) });
const login = await fetch(base + '/api/auth/login', {
  method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ email, password })
}).then(r => r.json()).catch(() => ({}));
const auth = { Authorization: `Bearer ${login.token}` };

async function worker(id) {
  let i = 0;
  while (Date.now() < deadline) {
    i++;
    if (mode === 'login') {
      await call('/api/auth/login', { method: 'POST', body: JSON.stringify({ email, password }) });
    } else if (mode === 'errors') {
      await call('/api/tasks', { headers: { Authorization: 'Bearer invalid' } });
    } else {
      await call('/health');
      await call('/api/tasks', { headers: auth });
      if (i % 10 === 0) await call('/api/tasks', { method: 'POST', headers: auth, body: JSON.stringify({ title: `load ${id}-${i}` }) });
    }
  }
}

const started = Date.now();
await Promise.all(Array.from({ length: Number(concurrency) }, (_, n) => worker(n)));
const secs = (Date.now() - started) / 1000;
console.log(`mode=${mode} requests=${stats.total} ok=${stats.ok} fail=${stats.fail} rps=${(stats.total / secs).toFixed(1)}`);
