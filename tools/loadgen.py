#!/usr/bin/env python3
"""Minimal `hey`-style load generator (fallback when `hey` is not installed).

python3 tools/loadgen.py --url http://localhost:8080/v1/models/x:predict \
    --host x.lab2.example.com --data test-data/iris-input.json --duration 60 --concurrency 20
"""
import argparse
import statistics
import threading
import time
import urllib.request
from collections import Counter


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--url", required=True)
    p.add_argument("--host", required=True, help="Host header (KServe service hostname)")
    p.add_argument("--data", required=True, help="JSON request body file")
    p.add_argument("--duration", type=float, default=30)
    p.add_argument("--concurrency", type=int, default=20)
    a = p.parse_args()

    body = open(a.data, "rb").read()
    deadline = time.time() + a.duration
    latencies, codes, lock = [], Counter(), threading.Lock()

    def worker() -> None:
        while time.time() < deadline:
            req = urllib.request.Request(a.url, data=body, method="POST",
                                         headers={"Host": a.host, "Content-Type": "application/json"})
            t0 = time.time()
            try:
                with urllib.request.urlopen(req, timeout=30) as r:
                    r.read()
                    code = r.status
            except urllib.error.HTTPError as e:
                code = e.code
            except Exception:
                code = "error"
            with lock:
                latencies.append(time.time() - t0)
                codes[code] += 1

    start = time.time()
    threads = [threading.Thread(target=worker) for _ in range(a.concurrency)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    total = time.time() - start

    lat = sorted(latencies)
    print("Summary:")
    print(f"  Total:        {total:.2f} secs")
    print(f"  Requests:     {len(lat)}")
    print(f"  Requests/sec: {len(lat) / total:.2f}")
    if lat:
        print(f"  Average:      {statistics.mean(lat):.4f} secs")
        print(f"  p50:          {lat[len(lat) // 2]:.4f} secs")
        print(f"  p95:          {lat[int(len(lat) * 0.95) - 1]:.4f} secs")
    print("Status code distribution:")
    for code, n in codes.most_common():
        print(f"  [{code}] {n} responses")


if __name__ == "__main__":
    main()
