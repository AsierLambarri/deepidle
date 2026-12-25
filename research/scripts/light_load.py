# Light "office/SSH" activity: a short burst of work every 200 ms for SECONDS. Usage: python3 light_load.py SECONDS [BUSY_MS]
import sys, time, hashlib
secs = float(sys.argv[1]); busy = float(sys.argv[2]) / 1000 if len(sys.argv) > 2 else 0.02
end = time.time() + secs; data = b'x' * 4096; work = 0
while time.time() < end:
    t = time.perf_counter(); n = 0
    while n < 400: hashlib.sha256(data).digest(); n += 1   # fixed amount of work per tick (time depends on CPU speed)
    work += n; dt = time.perf_counter() - t
    time.sleep(max(0.0, 0.2 - dt))
print(f"light load: {work} units, {work / secs:.0f}/s")
