import http from 'k6/http';
import { check, sleep } from 'k6';

export const options = {
  vus: 20,
  duration: __ENV.DURATION || '60s',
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
    const body = JSON.stringify({
      full_name: `Load User${__VU}x${__ITER}`,
      email: `load${__VU}_${__ITER}@example.com`,
    });
    const p = http.post(`${BASE}/customers`, body, { headers: { 'Content-Type': 'application/json' } });
    check(p, { 'post 201': (x) => x.status === 201 });
  }
  sleep(0.1);
}
