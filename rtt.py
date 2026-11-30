#!/usr/bin/env python3
"""Idle request/reply RTT over one persistent TCP connection.
Usage: rtt.py HOST PORT COUNT   -> JSON with per-probe RTTs in milliseconds."""
import json, socket, sys, time

host, port, count = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
probe = b"x" * 63 + b"\n"
rtts = []
with socket.create_connection((host, port), timeout=10) as sock:
    sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    sock.settimeout(5)
    reader = sock.makefile("rb")
    for _ in range(count):
        t0 = time.perf_counter()
        sock.sendall(probe)
        line = reader.readline()
        t1 = time.perf_counter()
        if line != probe:
            break
        rtts.append((t1 - t0) * 1000.0)
        time.sleep(0.005)
print(json.dumps({"host": host, "port": port, "n": len(rtts), "rtts_ms": rtts}))
