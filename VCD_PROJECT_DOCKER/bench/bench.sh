#!/usr/bin/env bash
# bench.sh - hypervisor benchmark suite (CPU, memory, disk, network).
# Same script, same parameters on: bare host, VirtualBox guest, KVM/Proxmox guest (Linux).
#
#   ./bench.sh <label> [server_IP]              run the suite   (e.g. host, virtualbox, proxmox)
#   ./bench.sh compare <ref_dir> <dir> [dir..]  overhead table of each dir vs the reference dir
#
# Tests (same families as the dissertation, with more meaningful metrics):
#   cpu      sysbench cpu, 1 thread and all threads  -> events/s, latency avg/p95, CPU steal %
#   unixbench (optional, if UnixBench dir found)     -> single/multi System Benchmarks Index + per-test index
#   mem      sysbench memory seq read/write 1..N thr -> MiB/s (scope=local: one private buffer per thread.
#            With sysbench's default scope=global all threads scan the SAME buffer, trailing threads hit the
#            caches filled by leading ones, and the multi-thread result exceeds what DRAM can deliver.)
#   stream   (optional, needs stream.c + gcc)        -> Copy/Scale/Add/Triad MB/s, 1 thread and all threads
#   disk     fio, direct I/O: seq 1M r/w (MB/s), rand 4k QD32 (IOPS), rand 4k QD1 (latency),
#            rand 4k write + fsync (fsync_lat_* = flush latency; clat_* = the write call only)
#   iozone   same operations as the report (write, rewrite, read, re-read, random, backward,
#            stride, mixed) with direct I/O -> MiB/s
#   net      iperf3 TCP fwd/rev, UDP at several rates (receiver-side), ping  (needs server_IP;
#            run `iperf3 -s` on the other machine first)
#
# Env: RUNS=5 DUR=60 TESTS="cpu mem disk net unixbench" TESTDIR=./bench_data NOTES="text"
#      UDP_RATES="500M 800M 1G" FIO_SIZE=16G IOZ_SIZE=1g IOZ_REC=128k MEM_BLOCK=256M
#      MEM_SCOPE=local|global (sysbench memory; MUST stay "local": see note below)
#      UB_RUNS=1 UB_ITER=3 UNIXBENCH=/path/to/UnixBench QUICK=1 (smoke test: 1 run, 5 s tests)
#      STREAM_SRC=/path/stream.c STREAM_ELEMS=40000000 (array elements; same value on every machine!)
#      MIN_FREE_GB=20 POWER_PROFILE=performance FORCE=1 (FORCE=1 = carry on despite failed preflight checks)
#      NET_PAUSE=10 (seconds between iperf3 tests; failed iperf3 tests are retried 3x)
#      FIO_ENGINE=libaio|io_uring|psync (force the fio engine; default: auto-probe, same on every machine!)
#
# Preflight guards (abort before running anything, unless FORCE=1):
#   - iperf3 server answers on server_IP (when net tests are selected)
#   - power profile equals POWER_PROFILE (checked via powerprofilesctl when available)
#   - at least MIN_FREE_GB free on the TESTDIR disk (when disk tests are selected)
# A failing test never stops the others: problems are listed at the end.
# Install (Debian/Ubuntu/Proxmox): apt install sysbench fio iozone3 iperf3 python3
#   (iozone3 may need the "non-free"/"multiverse" repo)
# STREAM (memory bandwidth, replaces ramspeed): apt install gcc; the script compiles it itself, just fetch the source:
#   wget https://raw.githubusercontent.com/jeffhammond/STREAM/master/stream.c   (keep it in the script's folder)
# UnixBench (not in apt): apt install build-essential git perl
#   git clone https://github.com/kdlucas/byte-unixbench && cd byte-unixbench/UnixBench && make
#   then set UNIXBENCH=<that dir> (or leave the dir as ./UnixBench or ./byte-unixbench/UnixBench)
#
# Good practice: idle machine, same VM resources every time, TESTDIR on the disk under test,
# identical tool versions everywhere, and put vCPUs/RAM/disk/NIC type in NOTES.
# iperf3: one server, ONE client at a time (never run host and VM tests simultaneously), plain
# `iperf3 -s` (no --server-max-duration/-1), same iperf3 version on server and clients.

set -u -o pipefail

# ======================= compare mode =======================
if [ "${1:-}" = "compare" ]; then
  shift
  [ $# -ge 2 ] || { echo "usage: $0 compare <ref_dir> <dir> [dir...]"; exit 1; }
  python3 - "$@" <<'PY'
import csv, os, re, sys
dirs = sys.argv[1:]
LOWER = re.compile(r"(lat|rtt|jitter|loss|retrans|steal)", re.I)   # lower is better
SKIP  = re.compile(r"(_cpu_pct|sent_Mbps|_min_|_max_|_index$)", re.I)       # informative only
def load(d):
    out = {}
    for r in csv.DictReader(open(os.path.join(d, "summary.csv"))):
        out[(r["test"], r["metric"])] = float(r["mean"])
    return out
data = [load(d) for d in dirs]
names = [os.path.basename(os.path.normpath(d)).rsplit("_", 2)[0] for d in dirs]
ref = data[0]
rows = []
for key in sorted(ref):
    t, m = key
    if SKIP.search(m): continue
    row = [t, m, ref[key]]
    for d in data[1:]:
        v = d.get(key)
        if v is None or ref[key] == 0:
            row += [v if v is not None else "", ""]
        else:
            ov = (v - ref[key]) / ref[key] * 100 if LOWER.search(m) else (ref[key] - v) / ref[key] * 100
            row += [v, ov]
    rows.append(row)
hdr = ["test", "metric", names[0]]
for n in names[1:]: hdr += [n, n + "_overhead_%"]
out = os.path.join(os.path.dirname(os.path.normpath(dirs[-1])) or ".", "compare.csv")
with open(out, "w", newline="") as f:
    w = csv.writer(f); w.writerow(hdr)
    for r in rows: w.writerow([("%.4f" % x if isinstance(x, float) else x) for x in r])
print("overhead %: positive = worse than reference (" + names[0] + ")\n")
print("%-22s %-20s %12s" % tuple(hdr[:3]) + "".join(" %12s %9s" % (n[:12], "ovh%") for n in names[1:]))
for r in rows:
    line = "%-22s %-20s %12.3f" % (r[0], r[1], r[2])
    for i in range(3, len(r), 2):
        v, o = r[i], r[i + 1]
        line += " %12s %9s" % ("%.3f" % v if isinstance(v, float) else "-", "%.2f" % o if isinstance(o, float) else "-")
    print(line)
print("\nwritten:", out)
PY
  exit $?
fi

# ======================= run mode =======================
LABEL="${1:?usage: $0 <label> [server_IP]   |   $0 compare <ref_dir> <dir>...}"
SERVER="${2:-}"
RUNS="${RUNS:-5}"; DUR="${DUR:-60}"; RAMP=5; PAUSE=5; NET_PAUSE="${NET_PAUSE:-10}"; PING_COUNT=100
TESTS="${TESTS:-cpu mem disk net unixbench}"
UDP_RATES="${UDP_RATES:-500M 800M 1G}"
FIO_SIZE="${FIO_SIZE:-16G}"; DISK_DUR="${DISK_DUR:-10}"; DISK_RAMP="${DISK_RAMP:-3}"; COOLDOWN="${COOLDOWN:-10}"
IOZ_SIZE="${IOZ_SIZE:-2g}"; IOZ_REC="${IOZ_REC:-1m}"; IOZ_THREADS="${IOZ_THREADS:-4}"
ENGINE=""; IODEPTH_BIG=8; IODEPTH_Q=32
MEM_BLOCK="${MEM_BLOCK:-256M}"; MEM_SCOPE="${MEM_SCOPE:-local}"; PRIME="${PRIME:-20000}"; UB_RUNS="${UB_RUNS:-1}"; UB_ITER="${UB_ITER:-3}"
TESTDIR="${TESTDIR:-./bench_data}"
STREAM_ELEMS="${STREAM_ELEMS:-40000000}"
MIN_FREE_GB="${MIN_FREE_GB:-20}"; POWER_PROFILE="${POWER_PROFILE:-performance}"
NCPU=$(nproc)
if [ "${QUICK:-0}" = 1 ]; then
  RUNS=1; DUR=5; RAMP=1; PAUSE=1; NET_PAUSE=2; PING_COUNT=20; FIO_SIZE=256M; IOZ_SIZE=64m; MEM_BLOCK=64M
  TESTS="${TESTS//unixbench/}"
fi
THREADS="${THREADS:-}"; if [ -z "$THREADS" ]; then THREADS="1"; [ "$NCPU" -gt 1 ] && THREADS="1 $NCPU"; fi

OUT="results/${LABEL}_$(date -u +%Y%m%d_%H%M%S)"
mkdir -p "$OUT/raw" "$TESTDIR"
CSV="$OUT/results.csv"; echo "test,run,metric,value" > "$CSV"
HELPER=$(mktemp)
trap 'rm -f "$HELPER" "$OUT/stream.bin"; rm -rf "$TESTDIR/fio.dat" "$TESTDIR/.fioprobe" "$TESTDIR"/ioz*' EXIT

has() { command -v "$1" > /dev/null 2>&1; }
want() { [[ " $TESTS " == *" $1 "* ]]; }
warn() { echo "   ! $*"; }
csv_add() { echo "$1,$2,$3,$4" >> "$CSV"; }   # test run metric value

# ---------- parser helper (one python file for every tool) ----------
cat > "$HELPER" <<'PY'
import json, re, sys
kind, path, test, run, csvp = sys.argv[1:6]
txt = open(path, errors="replace").read()
rows = []
def add(m, v): rows.append((m, v))
def slug(s): return re.sub(r"[^a-z0-9]+", "_", s.lower()).strip("_")
def cpu(e):
    c = e.get("cpu_utilization_percent", {})
    if "host_total" in c: add("client_cpu_pct", c["host_total"])
    if "remote_total" in c: add("server_cpu_pct", c["remote_total"])
try:
    if kind == "iperf_tcp":
        d = json.loads(txt)
        if "error" in d: raise ValueError(d["error"])
        e = d["end"]
        add("throughput_Mbps", e["sum_received"]["bits_per_second"] / 1e6)
        add("retransmits", e["sum_sent"].get("retransmits", 0)); cpu(e)
    elif kind == "iperf_udp":
        d = json.loads(txt)
        if "error" in d: raise ValueError(d["error"])
        e = d["end"]
        add("throughput_Mbps", e["sum_received"]["bits_per_second"] / 1e6)   # delivered, not sent
        add("sent_Mbps", e["sum_sent"]["bits_per_second"] / 1e6)
        add("jitter_ms", e["sum"]["jitter_ms"]); add("loss_pct", e["sum"]["lost_percent"]); cpu(e)
    elif kind == "ping":
        m = re.search(r"= ([\d.]+)/([\d.]+)/([\d.]+)/([\d.]+) ms", txt)
        l = re.search(r"([\d.]+)% packet loss", txt)
        if m:
            add("rtt_min_ms", m.group(1)); add("rtt_avg_ms", m.group(2))
            add("rtt_max_ms", m.group(3)); add("rtt_mdev_ms", m.group(4))
        if l: add("loss_pct", l.group(1))
    elif kind == "sysbench_cpu":
        add("events_per_sec", re.search(r"events per second:\s+([\d.]+)", txt).group(1))
        try:   # sysbench prints avg with 2 decimals only; sum/events keeps the precision
            add("lat_avg_ms", float(re.search(r"\n\s+sum:\s+([\d.]+)", txt).group(1)) /
                              int(re.search(r"total number of events:\s+(\d+)", txt).group(1)))
        except (AttributeError, ZeroDivisionError):
            add("lat_avg_ms", re.search(r"\bavg:\s+([\d.]+)", txt).group(1))
        add("lat_p95_ms", re.search(r"95th percentile:\s+([\d.]+)", txt).group(1))
    elif kind == "sysbench_mem":
        add("throughput_MiBps", re.search(r"\(([\d.]+) MiB/sec\)", txt).group(1))
    elif kind == "fio":
        job = json.loads(txt[txt.index("{"):])["jobs"][0]
        for d in ("read", "write"):
            s = job[d]
            if s.get("io_bytes", 0) <= 0: continue
            bw = s["bw_bytes"] if "bw_bytes" in s else s["bw"] * 1024
            add("bw_MBps", bw / 1e6)
            if not test.startswith("fio_seq"):
                add("iops", s["iops"])
                c = s.get("clat_ns")
                if c:
                    add("clat_mean_us", c["mean"] / 1000)
                    p = c.get("percentile", {})
                    k = next((k for k in p if k.startswith("99.0")), None)
                    if k: add("clat_p99_us", p[k] / 1000)
        sy = job.get("sync", {}); sl = sy.get("lat_ns")
        if sy.get("total_ios", 0) > 0 and sl:      # the real flush latency (only for --fsync jobs)
            add("fsync_lat_mean_us", sl["mean"] / 1000)
            sp = sl.get("percentile", {}); k = next((k for k in sp if k.startswith("99.0")), None)
            if k: add("fsync_lat_p99_us", sp[k] / 1000)
    elif kind == "iozone":
        for m in re.finditer(r"Children see throughput for\s+\d+\s+(.+?)\s*=\s*([\d.]+)\s+kB/sec", txt):
            add(slug(m.group(1)) + "_MiBps", float(m.group(2)) / 1024)
    elif kind == "stream":
        if "Solution Validates" not in txt: raise ValueError("STREAM validation failed or did not finish")
        for line in txt.splitlines():
            m = re.match(r"\s*(Copy|Scale|Add|Triad):\s+([\d.]+)", line)
            if m: add(m.group(1).lower() + "_best_MBps", m.group(2))
    elif kind == "unixbench":
        mode = None; inidx = False; units = {}
        for line in txt.splitlines():
            m = re.match(r"\s*(\S.*?)\s+([\d.]+)\s+(\S+)\s+\([\d.]+ s, \d+ samples?\)", line)
            if m and mode:
                units[(mode, slug(m.group(1)))] = slug(m.group(3)); continue
            m = re.search(r"running (\d+) parallel cop", line)
            if m:
                mode = "single" if m.group(1) == "1" else "multi"; inidx = False; continue
            if "System Benchmarks Index Values" in line:
                inidx = True; continue
            m = re.match(r"\s*System Benchmarks Index Score\s+([\d.]+)", line)
            if m and mode:
                add(mode + "_score", m.group(1)); inidx = False; continue
            if inidx and mode:
                m = re.match(r"\s*(\S.*?)\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)\s*$", line)
                if m:
                    k = slug(m.group(1))
                    add(mode + "_" + k + "_result_" + units.get((mode, k), "raw"), m.group(3))
                    add(mode + "_" + k + "_index", m.group(4))
except Exception as ex:
    print(f"   ! parse error ({kind}, {path}): {ex}"); sys.exit(0)
if not rows:
    print(f"   ! no metrics parsed from {path}")
with open(csvp, "a") as o:
    for m, v in rows: o.write(f"{test},{run},{m},{v}\n")
PY
PARSE_ERR=0
parse() {   # kind rawfile test run
  local o; o=$(python3 "$HELPER" "$1" "$2" "$3" "$4" "$CSV" 2>&1)
  if [ -n "$o" ]; then echo "$o"; PARSE_ERR=$((PARSE_ERR + 1)); fi
  return 0
}
FAILED=""
# Run one test section; never abort the script. Flags the section if it returned an error,
# a parser found no/bad data, or it added no rows at all.
run_safe() {   # name function run
  local name=$1 fn=$2 i=$3 rows0 rows1 err0=$PARSE_ERR rc
  rows0=$(wc -l < "$CSV")
  "$fn" "$i"; rc=$?
  rows1=$(wc -l < "$CSV")
  if [ "$rc" -ne 0 ] || [ "$PARSE_ERR" -gt "$err0" ] || [ "$rows1" -le "$rows0" ]; then
    warn "$name (run $i) failed or incomplete; continuing with the next test"
    FAILED="$FAILED $name#$i"
  fi
  return 0
}

# iperf3 client call with retries. The server handles ONE test at a time; if it is still cleaning up
# after the previous test, or aborted it on its side, the client gets an error JSON: wait and retry.
iperf_run() {   # out_json iperf3-args...
  local out=$1 try rc msg; shift
  for try in 1 2 3; do
    iperf3 -c "$SERVER" "$@" -J > "$out" 2> "${out%.json}.err"; rc=$?
    if [ "$rc" -eq 0 ] && [ -s "$out" ] && ! grep -q '"error"' "$out"; then return 0; fi
    msg=$(grep -m1 '"error"' "$out" 2>/dev/null | sed 's/^ *//'); [ -z "$msg" ] && msg=$(head -1 "${out%.json}.err" 2>/dev/null)
    warn "iperf3 attempt $try/3 failed (rc=$rc): ${msg:-no output}"
    [ "$try" -lt 3 ] && sleep $((NET_PAUSE * 2))
  done
  return 1
}

# ---------- environment info + sanity checks ----------
FS=$(df -T "$TESTDIR" 2>/dev/null | awk 'NR==2{print $2}')   # stat -f reports ext4 as "ext2/ext3"
DIRECT=1
if ! dd if=/dev/zero of="$TESTDIR/.dtest" bs=4k count=1 oflag=direct 2> /dev/null; then DIRECT=0; fi
rm -f "$TESTDIR/.dtest"
NIC=""; [ -n "$SERVER" ] && NIC=$(ip route get "$SERVER" 2>/dev/null | sed -n 's/.* dev \([^ ]*\).*/\1/p' | head -1)
{
  echo "label=$LABEL server=${SERVER:-none} runs=$RUNS dur=$DUR tests=$TESTS"
  echo "notes=${NOTES:-}"; echo "date_utc=$(date -u '+%F %T')"
  echo "--- system"; uname -a
  v=$(systemd-detect-virt 2>/dev/null); echo "virt=${v:-unknown}"   # prints "none" AND exits 1 on bare metal
  [ -r /etc/os-release ] && echo "os=$(. /etc/os-release; echo "$PRETTY_NAME")"
  echo "governor=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || echo n/a)"
  echo "epp=$(cat /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference 2>/dev/null || echo n/a)"
  echo "no_turbo=$(cat /sys/devices/system/cpu/intel_pstate/no_turbo 2>/dev/null || echo n/a)"
  echo "--- cpu/mem"
  lscpu 2>/dev/null | grep -E 'Model name|^CPU\(s\)|Thread|Core|MHz|Hypervisor|Virtualization' || true
  echo "cpu_flags_virt=$(grep -o -w -E 'vmx|svm|hypervisor' /proc/cpuinfo | sort -u | tr '\n' ' ')"
  free -m | head -2
  echo "--- disk (testdir=$TESTDIR fs=$FS direct_io=$DIRECT)"
  df -h "$TESTDIR" | tail -1; lsblk -d -e7 -o NAME,SIZE,ROTA,MODEL 2>/dev/null || true
  echo "--- network (nic=$NIC)"
  if [ -n "$NIC" ]; then
    ethtool -i "$NIC" 2>/dev/null | grep -E 'driver|version' || true
    ethtool "$NIC" 2>/dev/null | grep -E 'Speed|Duplex' || true
    echo "mtu=$(cat /sys/class/net/$NIC/mtu 2>/dev/null)"
  fi
  echo "--- tool versions"
  for t in sysbench fio iperf3; do has $t && echo "$t: $($t --version 2>&1 | head -1)"; done
  has iozone && echo "iozone: $(iozone -v 2>&1 | grep -m1 Revision | sed 's/^ *//')"
} > "$OUT/info.txt" 2>&1

load=$(cut -d' ' -f1 /proc/loadavg)
awk -v l="$load" -v n="$NCPU" 'BEGIN{exit !(l > 0.3*n)}' && warn "load average $load is high for $NCPU CPUs: results may be noisy (close other programs)"
case "$FS" in tmpfs|overlayfs|overlay) warn "TESTDIR is on $FS, not a real disk: disk results will be meaningless (set TESTDIR)";; esac
[ "$DIRECT" = 0 ] && warn "O_DIRECT not supported on this filesystem: disk results include page-cache effects"

# ---------- preflight guards (abort early; FORCE=1 downgrades them to warnings) ----------
echo ">> Preflight checks"
PRE_FAIL=0
pre_fail() { echo "   X $*"; PRE_FAIL=1; }

# 1) iperf3 server reachable (real 2 s test, so it also catches a busy server / closed firewall)
if want net && [ -n "$SERVER" ]; then
  if ! has iperf3; then pre_fail "iperf3 is not installed here (apt install iperf3)"
  else
    echo "   client: $(iperf3 --version | head -1)"
    ok=0; for try in 1 2; do
      msg=$(timeout 20 iperf3 -c "$SERVER" -t 2 2>&1); rc=$?
      if [ $rc -eq 0 ]; then ok=1; break; fi
      [ $try -lt 2 ] && sleep 5
    done
    if [ $ok = 1 ]; then echo "   ok: iperf3 server at $SERVER answers"; sleep "$NET_PAUSE"   # let the server reset
    else pre_fail "no working iperf3 server at $SERVER:5201 ($(echo "$msg" | tail -1)). Run 'iperf3 -s' there (no -1, no --server-max-duration) and allow port 5201 in its firewall"; fi
  fi
fi

# 2) CPU power profile
CUR_PROFILE=""
if has powerprofilesctl; then
  CUR_PROFILE=$(powerprofilesctl get 2>/dev/null)
  if [ -z "$CUR_PROFILE" ]; then warn "powerprofilesctl gave no answer (power-profiles-daemon not running?); cannot verify the profile"
  elif [ "$CUR_PROFILE" != "$POWER_PROFILE" ]; then
    pre_fail "power profile is '$CUR_PROFILE', expected '$POWER_PROFILE' (fix: powerprofilesctl set $POWER_PROFILE)"
  else echo "   ok: power profile is '$CUR_PROFILE'"; fi
elif [ -r /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor ]; then
  warn "powerprofilesctl not found: cannot verify '$POWER_PROFILE'; governor is $(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor) (keep it identical on every run)"
else
  echo "   (no CPU power profile exposed here, typical inside a VM: check skipped)"
fi
echo "power_profile=${CUR_PROFILE:-n/a} (expected $POWER_PROFILE)" >> "$OUT/info.txt"

# 3) free disk space where the disk tests write
if want disk; then
  FREE_GB=$(df -B1G --output=avail "$TESTDIR" 2>/dev/null | tail -1 | tr -dc '0-9')
  if [ -z "$FREE_GB" ]; then warn "cannot determine free space on $TESTDIR"
  elif [ "$FREE_GB" -lt "$MIN_FREE_GB" ]; then pre_fail "only ${FREE_GB} GB free on $TESTDIR (need at least ${MIN_FREE_GB} GB)"
  else echo "   ok: ${FREE_GB} GB free on $TESTDIR"; fi
fi

if [ "$PRE_FAIL" = 1 ]; then
  if [ "${FORCE:-0}" = 1 ]; then warn "preflight problems ignored (FORCE=1)"
  else echo; echo "Aborting: fix the problems marked X above (or run with FORCE=1 to ignore them)."; rm -rf "$OUT"; exit 1; fi
fi

# ---------- tool availability ----------
# STREAM is compiled here with a fixed array size so every machine runs the identical test
STREAMBIN=""
if want mem; then
  SSRC="${STREAM_SRC:-}"
  if [ -z "$SSRC" ]; then for f in ./stream.c "$(dirname "$0")/stream.c" ~/stream.c ./STREAM/stream.c; do [ -f "$f" ] && SSRC=$f && break; done; fi
  if [ -z "$SSRC" ]; then echo "   (stream.c not found: STREAM skipped; wget https://raw.githubusercontent.com/jeffhammond/STREAM/master/stream.c)"
  elif ! has gcc; then warn "gcc not found, skipping STREAM (apt install gcc)"
  else
    MC=""; [ $((STREAM_ELEMS * 24)) -gt 2000000000 ] && MC="-mcmodel=medium"
    need_mb=$((STREAM_ELEMS * 24 / 1048576 + 300)); avail_mb=$(free -m | awk '/^Mem:/{print $7}')
    if [ -n "$avail_mb" ] && [ "$avail_mb" -lt "$need_mb" ]; then
      warn "STREAM needs about ${need_mb} MB RAM but only ${avail_mb} MB are available: skipping (lower STREAM_ELEMS, same value everywhere)"
    elif gcc -O3 -fopenmp $MC -DSTREAM_ARRAY_SIZE="$STREAM_ELEMS" -DNTIMES=10 "$SSRC" -o "$OUT/stream.bin" 2> "$OUT/raw/stream_build.log"; then
      STREAMBIN="$OUT/stream.bin"
    else warn "STREAM failed to compile (see $OUT/raw/stream_build.log): skipping"; fi
  fi
  echo "sysbench_mem_scope=$MEM_SCOPE block=$MEM_BLOCK" >> "$OUT/info.txt"
  echo "stream_elems=$STREAM_ELEMS (each array $((STREAM_ELEMS * 8 / 1048576)) MiB)" >> "$OUT/info.txt"
fi
UB="${UNIXBENCH:-}"; [ -f "$UB" ] && UB=$(dirname "$UB")
if [ -z "$UB" ]; then for d in ./UnixBench ./byte-unixbench/UnixBench ~/UnixBench ~/byte-unixbench/UnixBench; do [ -x "$d/Run" ] && UB=$d && break; done; fi
[ -n "$UB" ] && [ -x "$UB/Run" ] && UB=$(cd "$UB" && pwd) || UB=""

# fio engine: decided by running a real 1 MB job, not by parsing "fio --enghelp" (an engine can be
# listed and still fail, e.g. in containers or on some filesystems; and the list format varies).
# Order: libaio, io_uring. Only if both fail: psync with numjobs standing in for iodepth (flagged below).
if want disk && has fio; then
  if [ -n "${FIO_ENGINE:-}" ]; then ENGINE=$FIO_ENGINE; echo "   fio engine forced: $ENGINE"
  else
    for e in libaio io_uring; do
      if fio --name=probe --filename="$TESTDIR/.fioprobe" --size=1M --rw=write --bs=4k --iodepth=4 \
           --ioengine=$e --direct="$DIRECT" --output-format=json > "$OUT/raw/fio_probe_$e.txt" 2>&1 \
         && ! grep -q '"error" *: *[1-9]' "$OUT/raw/fio_probe_$e.txt"; then ENGINE=$e; break; fi
    done
    rm -f "$TESTDIR/.fioprobe"
    if [ -n "$ENGINE" ]; then echo "   ok: fio engine $ENGINE works"
    else ENGINE=psync
      warn "fio: neither libaio nor io_uring runs here (see $OUT/raw/fio_probe_*.txt). Using psync with numjobs instead of iodepth: NOT comparable with machines that use libaio"
    fi
  fi
  echo "fio_engine=$ENGINE (big-block depth=$IODEPTH_BIG, random depth=$IODEPTH_Q)" >> "$OUT/info.txt"
fi
# iodepth arguments per engine (psync cannot queue: random tests use parallel jobs, sequential stay at 1)
qd_args()  { if [ "$ENGINE" = psync ]; then echo "--numjobs=$1 --iodepth=1"; else echo "--iodepth=$1"; fi; }
seq_args() { if [ "$ENGINE" = psync ]; then echo "--iodepth=1"; else echo "--iodepth=$1"; fi; }
need() { if has "$1"; then return 0; else warn "$1 not found, skipping $2 (apt install $3)"; return 1; fi; }

cpu_snap() { awk '/^cpu /{t=0; for(i=2;i<=9;i++)t+=$i; print $9, t}' /proc/stat; }

# ---------- test functions ----------
run_cpu() { local i=$1 t s e raw
  for t in $THREADS; do
    echo "   cpu: sysbench $t thread(s)..."
    raw="$OUT/raw/cpu_t${t}_$i.txt"; s=$(cpu_snap)
    sysbench cpu --cpu-max-prime="$PRIME" --threads="$t" --time="$DUR" run > "$raw" 2>&1
    e=$(cpu_snap); parse sysbench_cpu "$raw" "cpu_t$t" "$i"
    csv_add "cpu_t$t" "$i" steal_pct "$(echo "$s $e" | awk '{dt=$4-$2; print (dt>0)? ($3-$1)/dt*100 : 0}')"
    sleep "$PAUSE"
  done
}
run_mem() { local i=$1 op t raw
  for op in read write; do for t in $THREADS; do
    echo "   mem: sysbench $op $t thread(s)..."
    raw="$OUT/raw/mem_${op}_t${t}_$i.txt"
    sysbench memory --memory-block-size="$MEM_BLOCK" --memory-scope="$MEM_SCOPE" --memory-total-size=100T \
      --memory-oper="$op" --threads="$t" --time="$DUR" run > "$raw" 2>&1
    parse sysbench_mem "$raw" "mem_${op}_t$t" "$i"; sleep 2
  done; done
}
run_stream() { local i=$1 t raw
  local ST="$THREADS";
  for t in $ST; do
    echo "   mem: STREAM $t thread(s) (pinned)..."; raw="$OUT/raw/stream_t${t}_$i.txt"
    OMP_NUM_THREADS=$t OMP_PROC_BIND=close OMP_PLACES=cores "$STREAMBIN" > "$raw" 2>&1
    parse stream "$raw" "stream_t$t" "$i"; sleep 2
  done
}
fio_job() { local name=$1 i=$2; shift 2; local raw="$OUT/raw/${name}_$i.json"
  echo "   disk: fio $name..."
  fio --name="$name" --filename="$TESTDIR/fio.dat" --size="$FIO_SIZE" --direct="$DIRECT" --ioengine=$ENGINE \
      --time_based --runtime="$DISK_DUR" --ramp_time="$DISK_RAMP" --group_reporting --randrepeat=0 \
      --refill_buffers --numjobs=1 \
      --output-format=json "$@" > "$raw" 2> "${raw%.json}.err"
  parse fio "$raw" "$name" "$i"; sleep "$COOLDOWN"
}
run_fio() { local i=$1
  fio_job fio_seq_read_q8     "$i" --rw=read      --bs=1M --iodepth=8
  fio_job fio_seq_write_q8    "$i" --rw=write     --bs=1M --iodepth=8
  fio_job fio_seq_read_q1     "$i" --rw=read      --bs=1M --iodepth=1
  fio_job fio_seq_write_q1    "$i" --rw=write     --bs=1M --iodepth=1
  fio_job fio_rand_read_qd32  "$i" --rw=randread  --bs=4k $(qd_args $IODEPTH_Q)
  fio_job fio_rand_write_qd32 "$i" --rw=randwrite --bs=4k $(qd_args $IODEPTH_Q)
  fio_job fio_rand_read_qd1   "$i" --rw=randread  --bs=4k --iodepth=1
  fio_job fio_rand_write_fsync "$i" --rw=randwrite --bs=4k --iodepth=1 --fsync=1
  rm -f "$TESTDIR/fio.dat"
}
run_iozone() { local i=$1 raw="$OUT/raw/iozone_$i.txt" dflag="" files="" n
  [ "$DIRECT" = 1 ] && dflag="-I"
  for n in $(seq 1 "$IOZ_THREADS"); do files="$files ioz$n"; done
  echo "   disk: iozone ($IOZ_THREADS threads, $IOZ_SIZE each, record $IOZ_REC)..."
  ( cd "$TESTDIR" && iozone -t "$IOZ_THREADS" -s "$IOZ_SIZE" -r "$IOZ_REC" -i 0 -i 1 -i 2 -i 3 -i 5 -i 8 -e $dflag \
      -F $files ) > "$raw" 2>&1
  parse iozone "$raw" iozone "$i"; rm -f "$TESTDIR"/ioz*; sleep "$COOLDOWN"
}
run_net() { local i=$1 rate
  echo "   net: TCP (client -> server)..."
  iperf_run "$OUT/raw/tcp_$i.json" -t "$DUR"
  parse iperf_tcp "$OUT/raw/tcp_$i.json" net_tcp "$i"; sleep "$NET_PAUSE"
  echo "   net: TCP reverse (server -> client)..."
  iperf_run "$OUT/raw/tcp_rev_$i.json" -R -t "$DUR"
  parse iperf_tcp "$OUT/raw/tcp_rev_$i.json" net_tcp_rev "$i"; sleep "$NET_PAUSE"
  for rate in $UDP_RATES; do
    echo "   net: UDP $rate..."
    iperf_run "$OUT/raw/udp_${rate}_$i.json" -u -b "$rate" -t "$DUR"
    parse iperf_udp "$OUT/raw/udp_${rate}_$i.json" "net_udp_$rate" "$i"; sleep "$NET_PAUSE"
  done
  echo "   net: ping x$PING_COUNT..."
  ping -c "$PING_COUNT" -i 0.2 "$SERVER" > "$OUT/raw/ping_$i.txt" 2>&1
  parse ping "$OUT/raw/ping_$i.txt" net_ping "$i"; sleep "$PAUSE"
}
run_unixbench() { local i=$1 raw="$OUT/raw/unixbench_$i.txt"
  echo "   unixbench (-i $UB_ITER, 1 and $NCPU copies) - takes a long time (tens of minutes)..."
  # show UnixBench's live progress on screen (minus the long per-CPU banner) and keep the full output
  ( cd "$UB" && ./Run -c 1 -c "$NCPU" -i "$UB_ITER" ) 2>&1 | tee "$raw" | grep --line-buffered -v '^   '
  parse unixbench "$raw" unixbench "$i"; sleep "$PAUSE"
}

# ---------- enable/disable sections by tool availability ----------
DO_CPU=0; DO_MEM=0; DO_FIO=0; DO_IOZ=0; DO_NET=0; DO_UB=0; DO_STREAM=0
want cpu  && need sysbench cpu "sysbench" && DO_CPU=1
want mem  && { need sysbench memory "sysbench" && DO_MEM=1; [ -n "$STREAMBIN" ] && DO_STREAM=1; }
want disk && { need fio disk "fio" && DO_FIO=1; need iozone iozone "iozone3" && DO_IOZ=1; }
if want net; then
  if [ -z "$SERVER" ]; then echo "   (no server_IP given: skipping network tests)"
  elif need iperf3 network "iperf3"; then
    echo ">> Warm-up network (TCP 10 s, discarded)"
    if iperf_run "$OUT/raw/warmup.json" -t 10; then DO_NET=1; sleep "$NET_PAUSE"
    else warn "iperf3 cannot complete a test against $SERVER (see $OUT/raw/warmup.json): skipping network"; fi
  fi
fi
want unixbench && { if [ -n "$UB" ]; then DO_UB=1; else echo "   (UnixBench not found: skipped; build it and set UNIXBENCH=/path/to/UnixBench)"; fi; }

# ---------- main loop (sections interleaved per repetition to spread drift) ----------
for i in $(seq 1 "$RUNS"); do
  echo ">> Repetition $i/$RUNS"
  [ $DO_CPU = 1 ] && run_safe cpu run_cpu "$i"
  [ $DO_UB  = 1 ] && [ "$i" -le "$UB_RUNS" ] && run_safe unixbench run_unixbench "$i"
  [ $DO_MEM = 1 ] && run_safe mem run_mem "$i"
  [ $DO_STREAM = 1 ] && run_safe stream run_stream "$i"
  [ $DO_FIO = 1 ] && run_safe fio run_fio "$i"
  [ $DO_IOZ = 1 ] && run_safe iozone run_iozone "$i"
  [ $DO_NET = 1 ] && run_safe net run_net "$i"
done

# ---------- summary ----------
python3 - "$CSV" "$OUT/summary.csv" <<'PY'
import csv, statistics as st, sys
from collections import defaultdict
src, dst = sys.argv[1:3]
data = defaultdict(list)
for r in csv.DictReader(open(src)):
    try: data[(r["test"], r["metric"])].append(float(r["value"]))
    except ValueError: pass
rows = []
for (t, m), v in sorted(data.items()):
    sd = st.stdev(v) if len(v) > 1 else 0.0
    mean = st.mean(v)
    rows.append((t, m, len(v), mean, sd, (sd / mean * 100) if mean else 0.0, min(v), max(v)))
with open(dst, "w") as o:
    o.write("test,metric,n,mean,stdev,cv_pct,min,max\n")
    for r in rows: o.write("%s,%s,%d,%.4f,%.4f,%.2f,%.4f,%.4f\n" % r)
print("\n%-24s %-20s %3s %14s %11s %7s" % ("test", "metric", "n", "mean", "stdev", "cv%"))
for t, m, n, mean, sd, cv, _, _ in rows:
    print("%-24s %-20s %3d %14.3f %11.3f %7.2f" % (t, m, n, mean, sd, cv))
PY
echo
[ -n "$FAILED" ] && warn "sections with problems (section#run):$FAILED - see $OUT/raw/; those runs are missing or partial in the summary"
echo "Results in: $OUT (info.txt, results.csv, summary.csv, raw/)"
echo "Compare:    $0 compare results/host_[0-9]*_[0-9]* results/${LABEL}_[0-9]*_[0-9]*   (use the exact dirs if you have several runs per label)"
