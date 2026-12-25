# Disk workload helper for ssd_safety_test.sh. Modes:
#   randread DEV SECONDS MAXGAP_MS : 4 KiB O_DIRECT random reads (read-only), random idle gap 0..MAXGAP between reads
#   syncwrite FILE SECONDS MAXGAP_MS : 4 KiB write + fdatasync at random offsets in a 64 MiB file, random gaps
#   seqverify FILE SIZE_MB : write SIZE_MB pseudo-random data + fsync, drop it from cache, read back, compare sha256
import os, sys, time, random, mmap, hashlib
def pct(lat):
    lat.sort(); n = len(lat); p = lambda q: lat[min(n - 1, int(q * n))]
    return (f"n={n} p50={p(.5):.0f}us p90={p(.9):.0f}us p99={p(.99):.0f}us p99.9={p(.999):.0f}us max={lat[-1]:.0f}us "
            f">1ms={sum(1 for x in lat if x > 1000)} >10ms={sum(1 for x in lat if x > 10000)}")
mode = sys.argv[1]
if mode == "randread":
    dev, secs, gap = sys.argv[2], float(sys.argv[3]), float(sys.argv[4]) / 1000
    size = int(open(f"/sys/block/{os.path.basename(dev)}/size").read()) * 512
    fd = os.open(dev, os.O_RDONLY | os.O_DIRECT); buf = mmap.mmap(-1, 4096); lat = []; end = time.time() + secs
    while time.time() < end:
        off = random.randrange(0, size // 4096) * 4096
        t = time.perf_counter(); os.preadv(fd, [buf], off); lat.append((time.perf_counter() - t) * 1e6)
        if gap: time.sleep(random.uniform(0, gap))
    print("  random 4K reads:", pct(lat))
elif mode == "syncwrite":
    path, secs, gap = sys.argv[2], float(sys.argv[3]), float(sys.argv[4]) / 1000
    fd = os.open(path, os.O_RDWR | os.O_CREAT, 0o600); os.ftruncate(fd, 64 << 20); lat = []; end = time.time() + secs
    while time.time() < end:
        data = os.urandom(4096); off = random.randrange(0, (64 << 20) // 4096) * 4096
        t = time.perf_counter(); os.pwrite(fd, data, off); os.fdatasync(fd); lat.append((time.perf_counter() - t) * 1e6)
        if gap: time.sleep(random.uniform(0, gap))
    os.close(fd); os.unlink(path); print("  4K write+sync:", pct(lat))
elif mode == "seqverify":
    path, mb = sys.argv[2], int(sys.argv[3]); pat = os.urandom(64 << 20); h = hashlib.sha256()
    fd = os.open(path, os.O_RDWR | os.O_CREAT | os.O_TRUNC, 0o600); t = time.perf_counter()
    for i in range(mb):
        o = (i * 7919 % 63) << 20; blk = i.to_bytes(8, "little") + pat[o + 8:o + (1 << 20)]
        h.update(blk); os.write(fd, blk)
    os.fsync(fd); w = time.perf_counter() - t
    os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_DONTNEED); os.lseek(fd, 0, 0); h2 = hashlib.sha256(); t = time.perf_counter()
    while True:
        b = os.read(fd, 1 << 20)
        if not b: break
        h2.update(b)
    r = time.perf_counter() - t; os.close(fd); os.unlink(path)
    print(f"  {mb} MB write {mb / w:.0f} MB/s, read back {mb / r:.0f} MB/s, data check: {'OK' if h.digest() == h2.digest() else 'MISMATCH !!!'}")
