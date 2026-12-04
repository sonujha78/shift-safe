import http from 'k6/http';
import { check } from 'k6';

// Open model: requests keep arriving at a fixed rate even when the service stalls,
// so a stall shows up in p95 (the closed-model load.js hides it because its VUs wait).
export const options = {
  scenarios: {
    open: {
      executor: 'constant-arrival-rate',
      rate: 200,
      timeUnit: '1s',
      duration: __ENV.DURATION || '60s',
      preAllocatedVUs: 100,
      maxVUs: 2000,
    },
  },
  thresholds: {
    http_req_failed: ['rate==0'],
    http_req_duration: ['p(95)<300'],
  },
};

const BASE = __ENV.BASE_URL || 'http://ssf-proxy:80';

export default function () {
  const id = 1 + Math.floor(Math.random() * 2000000);
  const r = http.get(`${BASE}/customers/${id}`);
  check(r, { 'get 200': (x) => x.status === 200 });
  if (Math.random() < 0.3) {
    const body = JSON.stringify({ full_name: `Open User${__VU}x${__ITER}`, email: `open${__VU}_${__ITER}@example.com` });
    const p = http.post(`${BASE}/customers`, body, { headers: { 'Content-Type': 'application/json' } });
    check(p, { 'post 201': (x) => x.status === 201 });
  }
}
