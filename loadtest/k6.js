// Load test: ramps up, holds, ramps down, so the HPA must scale pods out and back in.
// run:  k6 run -e BASE_URL=https://<alb-dns-name> loadtest/k6.js
// (the certificate is self-signed, so k6 needs --insecure-skip-tls-verify)
import http from "k6/http";
import { check, sleep } from "k6";

export const options = {
  insecureSkipTLSVerify: true,
  stages: [
    { duration: "2m", target: 20 }, // warm up
    { duration: "5m", target: 150 }, // peak: CPU goes above 60%
    { duration: "5m", target: 150 },
    { duration: "4m", target: 0 }, // down: pods scale in
  ],
  thresholds: {
    http_req_failed: ["rate<0.01"],
    http_req_duration: ["p(95)<1000"],
  },
};

export default function () {
  const base = __ENV.BASE_URL;
  const created = http.post(`${base}/api/items`, JSON.stringify({ title: "team " + __VU + "-" + __ITER, description: "hackathon team" }), {
    headers: { "Content-Type": "application/json" },
  });
  check(created, { "created 201": (r) => r.status === 201 });
  const list = http.get(`${base}/api/items?limit=20`);
  check(list, { "list 200": (r) => r.status === 200 });
  http.get(`${base}/info`);
  sleep(0.2);
}
