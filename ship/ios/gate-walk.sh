#!/usr/bin/env bash
# THE RELEASE GATE'S WALK (the owner, 2026-11-02: "NOTHING DEPLOYS WITHOUT PASSING IT … One scripted real-user walk,
# on the iOS simulator with the real wrapper and a cleared install, on a throttled 4G profile, against the canary
# build"). Run by ship/demo/drive.sh when the marker ship/demo/walk-gate exists (a mirror branch only; nothing is
# signed or uploaded). The marker names the run:
#
#   run:      <gate run stamp>               version:  <Cloudflare Worker version id to pin, or empty = what is live>
#   sha:      <the commit that version must report at /version>
#   email:    gate+<id>@scrollanytime.com     code:     <its six digits, read from the lane by scripts/gate/run.mjs>
#
# THE PIN: every request the Simulator makes goes through mitmproxy on this runner, which adds
# `Cloudflare-Workers-Version-Overrides: zerem="<version>"` to each one to scrollanytime.com — the page, its
# scripts, the API, the media AND the service worker's own requests (a header set by a test harness never reaches
# those). The proxy's CA is trusted by the Simulator only. THE NETWORK: the perf harness's `lte` profile on the
# runner's interface (dummynet: 5000 kbit/s down, 1000 up, 40 ms each way), so the proxy's upstream is throttled.
#
# THE LEGS, each an XCUITest method (ship/ios/pwa-shellUITests/GateWalkUITests.swift) with the device set up first:
#   THE WALK IS A PERSON ON THE NEW INTERFACE SINCE 2026-12-16 (the shell's watcher sets `zerem.nu.person`; GateWalkUITests
#   presses by the watcher's own handles). A new device opens straight into the feed as a guest (2026-11-12) and signs
#   in at the sheet that rises at the third clip — there is no welcome screen to wait for.
#   new       keychain reset, app deleted and installed: the first clip as a guest, the three tips, the sign-in sheet
#             at the third clip, Google/Apple from it, the email code at it, the new account's onboarding (Skip, Skip),
#             five swipes from five heights, 60 clips, the counting clip and the reminder island, Save (memory sampled
#             throughout)
#   relaunch  the app relaunched: still signed in (an ACCOUNT's session, not just a playing feed), no tip again, and the
#             reminder island when the new leg's session owed it to the next open
#   tour      (its own runner) a fresh install, the same account by the sheet's email code: a playing clip keeps its
#             buttons, Share → Save to Photos, Share → WhatsApp, My Torah, the navigation (A, B, the tab rule, G), Parsha,
#             VoiceOver on the clip's buttons
#   lock      (the tour's runner) the Shabbat lock's thirty moments and a cold open on Shabbat
#   reinstall app deleted and installed, the Keychain kept: a fresh install reaches the feed signed in
#   later     the runner's clock 48 hours ahead: still signed in
#   wiped     the whole web data store wiped at launch: still signed in
#   xxxl      Dynamic Type at its largest: no label clipped on Feed, My Torah, Rabbis, Profile
#   notch     (the owner, 2026-11-04; the OLD interface, -saGateOldUi: it is that header's check) on a fresh iPhone 15 Pro and a fresh iPhone SE Simulator: the Rabbis tab scrolled
#             to the bottom, the search bar's top edge at or below the status bar and never moved, a screenshot each
#
# Output (the workflow uploads crash/*, shots/*.png, ax/*.json): crash/gate-checks.jsonl (one {name,pass,detail}
# a check), crash/gate-events.jsonl (everything the shell and the page reported, the shell's clock),
# crash/gate-memory.tsv, crash/gate-marks.tsv (the test's own moments), crash/gate-log.txt, shots/gate-*.png.
set -uo pipefail
cd "$(dirname "$0")/../.."
UDID="${UDID:?boot a simulator first}"
OUT="${OUT:-ship/build/demo}"
G="$OUT/gate"
mkdir -p "$G" "$OUT/shots" "$OUT/ax" "$OUT/crash"
LOG="$OUT/crash/gate-log.txt"
exec > >(tee -a "$LOG") 2>&1
MARK=ship/demo/walk-gate
val() { sed -n "s/^$1:[[:space:]]*//p" "$MARK" | head -1 | tr -d '\r'; }
RUN="$(val run)"; VERSION="$(val version)"; SHA="$(val sha)"; EMAIL="$(val email)"; CODE="$(val code)"
# notch FIRST (2026-11-06): the new leg takes ~18 min on this VM and the notch leg, last, had 12 s left (202611060011)
LEGS="$(val legs)"; LEGS="${LEGS:-new relaunch reinstall later wiped tour xxxl notch}"
APP_ID=com.scrollanytime.app
GATE_DIR=/tmp/sa-gate
CHECKS="$OUT/crash/gate-checks.jsonl"; : > "$CHECKS"
MARKS="$OUT/crash/gate-marks.tsv"; : > "$MARKS"
# the budget runs on the monotonic clock: the 48-hour leg moves the wall clock
mono() { python3 -c 'import time; print(int(time.monotonic()))'; }
T_START=$(mono)
BUDGET_S="${GATE_BUDGET_S:-1980}"   # the job has 45 minutes; ~8 go before this script and ~3 after it
# THE BUDGET IS THE JOB'S (deploy15, 2026-11-06): the runner's setup took 9 to 15 minutes before this script (deploy10's
# 14.7), so a fixed 33 minutes ran past the job's 45 and deploy15's record was never uploaded. The job's own age is the
# runner's worker process's: what is left of the 45 minutes, less 6 for the steps after this one, is the budget.
JOB_PID="$(pgrep -f 'Runner.Worker' | head -1)"
JOB_AGE="$( [ -n "$JOB_PID" ] && ps -o etime= -p "$JOB_PID" 2>/dev/null | python3 -c '
import sys
t = sys.stdin.read().strip()
if not t: sys.exit(0)
d = 0
if "-" in t: d, t = t.split("-"); d = int(d)
p = [int(x) for x in t.split(":")]
while len(p) < 3: p.insert(0, 0)
print(d * 86400 + p[0] * 3600 + p[1] * 60 + p[2])' 2>/dev/null)"
# A SECOND READING OF THE JOB'S AGE (2026-11-11, mirror run 42945824747: the walk ran six minutes past the budget this
# age gave it and the job's limit took the record). The checkout's own birth (.git, made in the job's first steps) is the
# other clock: the OLDER of the two is the job's age, and both are printed so the next overrun can be read.
GIT_AGE="$(python3 -c '
import os, time
a = int(time.time() - os.stat(".git").st_birthtime)
print(a if 0 < a < 2700 else "")' 2>/dev/null)"
echo "  the job's age: the runner's worker ${JOB_AGE:-unread} s, the checkout ${GIT_AGE:-unread} s"
if [ -n "$GIT_AGE" ] && { [ -z "$JOB_AGE" ] || [ "$GIT_AGE" -gt "$JOB_AGE" ]; }; then JOB_AGE="$GIT_AGE"; fi
if [ -z "${GATE_BUDGET_S:-}" ] && [ -n "$JOB_AGE" ]; then
  BUDGET_S=$(( 2700 - JOB_AGE - 360 ))
  echo "  the job is $(( JOB_AGE / 60 )) min $(( JOB_AGE % 60 )) s old: the walk's budget is $(( BUDGET_S / 60 )) min"
else
  echo "  the job's age could not be read: the walk's budget is the fixed $(( BUDGET_S / 60 )) min"
fi
# THE WALK ENDS ITSELF IN TIME TO UPLOAD (2026-11-11, mirror run 42945824747, gate run 202611110223-7e3c6b): the walk
# step was still running 37 minutes in, past its own budget, when the job's 45-minute limit stopped it: no upload step
# ran, no record came back, and a build whose every other check had passed was refused on a walk nobody saw. Only the
# leg's xcodebuild had a bound (run_for); a simctl, xcresulttool or sntp call that hangs on a bad VM had none. This
# watchdog counts the same monotonic budget: once it is spent it ends whatever of those is still running, every 10 s,
# until the script reaches its end (cleanup ends the watchdog), so the record is uploaded and an unfinished leg is a
# FAIL row ("leg … ran"), never a silence.
(
  while [ $(( $(mono) - T_START )) -lt $(( BUDGET_S + 30 )) ]; do sleep 15 >/dev/null 2>&1; done
  echo "::warning::the walk's budget is spent ($(( BUDGET_S / 60 )) min): ending what is still running so the record is uploaded"
  SIG=TERM
  while :; do
    pkill "-$SIG" -x xcodebuild >/dev/null 2>&1
    pkill "-$SIG" -x xcresulttool >/dev/null 2>&1
    pkill "-$SIG" -f 'simctl (io|install|uninstall|keychain|privacy|terminate|bootstatus|boot|shutdown|delete|create|ui) ' >/dev/null 2>&1
    sudo pkill "-$SIG" -x sntp >/dev/null 2>&1
    sudo pkill "-$SIG" -x systemsetup >/dev/null 2>&1
    SIG=KILL
    sleep 10 >/dev/null 2>&1
  done
) &
DOG_PID=$!
check() { # name, 1|0, detail
  python3 -c 'import json,sys; print(json.dumps({"name":sys.argv[1],"pass":sys.argv[2]=="1","detail":sys.argv[3][:1500]}))' "$1" "$2" "${3:-}" >> "$CHECKS"
  echo "  CHECK $([ "$2" = 1 ] && echo PASS || echo FAIL)  $1  ${3:-}"
}
echo "── THE RELEASE GATE'S WALK ── run ${RUN:-?} · $(date -u +%FT%TZ)"
echo "  tree: $(git rev-parse --short=12 HEAD 2>/dev/null) · version ${VERSION:-(live)} · sha ${SHA:-?} · legs: $LEGS"
echo "  runner: $(sw_vers -productVersion) $(uname -m), $(sysctl -n hw.ncpu) cpus; $(xcrun simctl list devices | grep "$UDID" | sed 's/^ *//')"
pkill -f idb_companion >/dev/null 2>&1 || true

# ── the build: the real shell (Release, ad-hoc) and its XCUITest, on the derived data the workflow already filled ─
DD=ship/build/sim
set -o pipefail
if ! xcodebuild build-for-testing \
    -project ship/ios/pwa-shell.xcodeproj -scheme pwa-shell -configuration Release \
    -sdk iphonesimulator -destination "id=$UDID" -derivedDataPath "$DD" \
    CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=YES \
    DEVELOPMENT_TEAM="" PROVISIONING_PROFILE_SPECIFIER="" > "$G/build.log" 2>&1; then
  grep -E "error:|BUILD FAILED" "$G/build.log" | head -40
  tail -20 "$G/build.log"
  check "the walk builds" 0 "xcodebuild build-for-testing failed: $(grep -m1 'error:' "$G/build.log")"
  exit 1
fi
set +o pipefail
XCTESTRUN="$(ls "$DD"/Build/Products/*.xctestrun | head -1)"
APP="$(find "$DD/Build/Products" -maxdepth 2 -name '*.app' ! -name '*Runner.app' | head -1)"
RUNNER="$(find "$DD/Build/Products" -maxdepth 2 -name '*Runner.app' | head -1)"
EXE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Info.plist")"
echo "  built $(basename "$APP") ($(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Info.plist") build $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Info.plist")), executable $EXE"

# ── the pin ─────────────────────────────────────────────────────────────────────────────────────────────────────
PROXY_PID=""; PROXY_ON=0
SERVICES="$(networksetup -listallnetworkservices 2>/dev/null | tail -n +2 | sed 's/^\*//')"
proxy_off() {
  [ "$PROXY_ON" = 1 ] || return 0
  while IFS= read -r svc; do [ -n "$svc" ] && { sudo networksetup -setwebproxystate "$svc" off; sudo networksetup -setsecurewebproxystate "$svc" off; } >/dev/null 2>&1; done <<< "$SERVICES"
  [ -n "$PROXY_PID" ] && { kill "$PROXY_PID" >/dev/null 2>&1; sleep 1; }   # SIGTERM: the addon flushes its record
  sudo -n launchctl bootout "system/com.scrollanytime.gate.pin" >/dev/null 2>&1 || true
  PROXY_ON=0
}
if [ -n "$VERSION" ]; then
  echo "── the pin: every request → zerem version $VERSION ──"
  # THE PROXY MUST BE FOUND, AND A MISSING ONE MUST SAY WHY (2026-12-16). On GitHub's macOS image 26.7.3 (first met by
  # the notch of 12-09; the main walk of 12-11 and both walks of 12-16) no proxy ever started — "the proxy's priority
  # could not be raised", no CA file, /version through the pin empty — while 26.7.2 the same nights was fine. pip's
  # output went to /dev/null and mitm.log is not in an unfit runner's record, so three nights said nothing about why,
  # and every walk on that image was thrown away as "the walk's path is too slow" (0 kbit/s through a proxy that was
  # not there). Now: pip's words are kept, mitmdump is looked for where pip may have put it (not only on PATH) and must
  # RUN ("--version"), then a virtual environment of its own with each Python the image has, then Homebrew; whichever
  # worked is said, and a proxy that still is not there prints pip's and its own last lines here, in the log the
  # record always carries.
  MITMDUMP=""
  mitm_find() {
    local c
    for c in "$(command -v mitmdump 2>/dev/null)" \
             "$(python3 -c 'import site,os; print(os.path.join(site.getuserbase(), "bin", "mitmdump"))' 2>/dev/null)" \
             "$(python3 -c 'import sysconfig,os; print(os.path.join(sysconfig.get_path("scripts"), "mitmdump"))' 2>/dev/null)" \
             "$G/venv/bin/mitmdump" /opt/homebrew/bin/mitmdump /usr/local/bin/mitmdump; do
      [ -n "$c" ] && [ -x "$c" ] && "$c" --version >> "$G/pip.log" 2>&1 && { MITMDUMP="$c"; return 0; }
    done
    return 1
  }
  : > "$G/pip.log"
  HOW=""
  if mitm_find; then HOW="already on the runner"; fi
  if [ -z "$MITMDUMP" ]; then
    { python3 -m pip install --quiet --break-system-packages mitmproxy || python3 -m pip install --quiet mitmproxy; } >> "$G/pip.log" 2>&1
    mitm_find && HOW="pip, $(python3 --version 2>&1)"
  fi
  if [ -z "$MITMDUMP" ]; then
    for PY in python3 python3.13 python3.12 python3.11 /usr/bin/python3; do
      command -v "$PY" >/dev/null 2>&1 || continue
      rm -rf "$G/venv"
      { echo "── venv with $PY ($("$PY" --version 2>&1))"; "$PY" -m venv "$G/venv" && "$G/venv/bin/python" -m pip install --quiet mitmproxy; } >> "$G/pip.log" 2>&1
      mitm_find && { HOW="its own virtual environment, $("$PY" --version 2>&1)"; break; }
    done
  fi
  if [ -z "$MITMDUMP" ] && command -v brew >/dev/null 2>&1; then
    { echo "── brew install mitmproxy"; HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 brew install mitmproxy; } >> "$G/pip.log" 2>&1
    mitm_find && HOW="Homebrew"
  fi
  if [ -n "$MITMDUMP" ]; then
    echo "  the proxy: $("$MITMDUMP" --version 2>/dev/null | head -1) at $MITMDUMP ($HOW)"
  else
    echo "::warning::no mitmdump could be installed on this runner ($(python3 --version 2>&1), $(sw_vers -productVersion)); the installer's last lines:"
    tail -n 25 "$G/pip.log" | sed 's/^/    | /'
    MITMDUMP=mitmdump
  fi
  cat > "$G/pin.py" <<'PY'
import os, queue, threading
V = os.environ["GATE_VERSION"]
N = {"pinned": 0}
# NOTHING OF THE ADDON'S OWN ON THE PROXY'S LOOP (2026-12-16): every line it keeps (a request's times, the count, a
# stall) is handed to one writer thread. Until then each response opened, appended and closed a file ON the event loop
# every byte of the walk passes through — on a VM whose disk is busy paging, a write that waits stops every request.
_Q = queue.SimpleQueue()
def _writer():
    while True:
        item = _Q.get()
        if item is None:
            return
        try:
            with open(item[0], item[1]) as f:
                f.write(item[2])
        except Exception:
            pass
_W = threading.Thread(target=_writer, daemon=True)
_W.start()
def keep(path, text, mode="a"):
    _Q.put((path, mode, text))
def request(flow):
    h = flow.request.pretty_host
    if h == "scrollanytime.com" or h.endswith(".scrollanytime.com"):
        flow.request.headers["Cloudflare-Workers-Version-Overrides"] = f'zerem="{V}"'
        N["pinned"] += 1
        if N["pinned"] % 25 == 1:
            keep(os.environ["GATE_PIN_COUNT"], str(N["pinned"]), "w")
# THE PROXY'S OWN VIDEO TIMES (deploy17, 2026-11-07): 47 of the sixty were left with no byte buffered in 5 s while the
# shaped path measured 3-4 Mbit/s before the walk. Every video request's time through the proxy and its size, so a
# walk says whether the bytes came late to the proxy, from the proxy, or never
# …AND THE HLS ONES (deploy21, 2026-11-08): the feed plays HLS, so the record held six MP4 lines of a walk that left 72
# clips with no byte; every playlist and segment is timed now, and the gate reads the upstream first byte to tell a
# stalled VM from a build (run.mjs mediaUnfit)
def response(flow):
    # EVERY REQUEST, NOT ONLY MEDIA (deploy22, 2026-11-08): the welcome came 11.6 s after the document where the same
    # app code read 2.6-6.6 s, and nothing said which request the onboarding's first screen waited for (its hero, a
    # font, the boot). The judge reads media from this file by path (run.mjs mediaStalls).
    if True:
        try:
            ms = (flow.response.timestamp_end - flow.request.timestamp_start) * 1000
            first = ((flow.response.timestamp_start or flow.request.timestamp_start) - flow.request.timestamp_start) * 1000
            keep(os.environ["GATE_PIN_COUNT"] + ".video.tsv", f"{int(flow.request.timestamp_start * 1000)}\t{flow.response.status_code}\t{int(first)}\t{int(ms)}\t{len(flow.response.raw_content or b'')}\t{flow.request.path[:120]}\t{where(flow)}\n")
        except Exception:
            pass
# WHERE A SLOW REQUEST WAITED (2026-12-16, three runners of image 26.7.3 whose proxy answered in bursts 12-28 s apart
# and played no clip): after the path, each line carries the request's own upload (ms), the upstream connection's TCP
# and TLS setup relative to the request's start (ms; negative = the connection was already up, blank = not known), the
# upstream and client connection ids, the HTTP version and the host. run.mjs reads the first six columns only.
def where(flow):
    try:
        t0 = flow.request.timestamp_start
        rel = lambda t: "" if not t else str(int((t - t0) * 1000))
        sc, cc = flow.server_conn, flow.client_conn
        return "\t".join([rel(flow.request.timestamp_end), rel(getattr(sc, "timestamp_start", None)), rel(getattr(sc, "timestamp_tcp_setup", None)),
                          rel(getattr(sc, "timestamp_tls_setup", None)), str(getattr(sc, "id", ""))[:6], str(getattr(cc, "id", ""))[:6],
                          str(flow.request.http_version), flow.request.pretty_host[:40]])
    except Exception:
        return ""
# THE PROXY'S OWN STALLS: a task that sleeps a quarter second and writes down every time it woke more than 200 ms
# late — a proxy starved of the CPU, or blocked in its own code, shows here; a slow upstream does not.
# …AND WHERE IT STOOD (2026-12-16, gate run 202612161732-63895e VM 3: the loop woke late 298 times in 17 minutes, 473 s
# of them in all, the longest 16.5 s, while the process used 2 % of a CPU — and 111 of the 112 requests that waited
# over 3 s for a first byte waited INSIDE those stalls, their upstream connection up and their upload done in 0.1 s).
# A second thread watches the loop's heartbeat: when it is more than 1.5 s stale it writes the loop thread's own stack,
# its own lateness (a thread that slept late too = the whole process was not running), and what the process was
# charged meanwhile: CPU ms, major page faults (its memory was on disk), involuntary context switches.
import asyncio, resource, sys, time, traceback
_LAG = []
_BEAT = {"t": time.monotonic()}
async def _lag():
    while True:
        t = time.monotonic()
        await asyncio.sleep(0.25)
        _BEAT["t"] = time.monotonic()
        late = (_BEAT["t"] - t - 0.25) * 1000
        if late > 200:
            keep(os.environ["GATE_PIN_COUNT"] + ".lag.tsv", f"{int(time.time() * 1000)}\t{int(late)}\n")
def _usage():
    r = resource.getrusage(resource.RUSAGE_SELF)
    return (r.ru_utime + r.ru_stime) * 1000, r.ru_majflt, r.ru_nivcsw, r.ru_inblock, r.ru_oublock
def _watch():
    main = threading.main_thread().ident
    last, u0, told = time.monotonic(), _usage(), 0.0
    while True:
        time.sleep(0.25)
        now = time.monotonic()
        own, last = (now - last - 0.25) * 1000, now
        stale = (now - _BEAT["t"]) * 1000
        u = _usage()
        if (stale > 1500 or own > 1000) and now - told > 1.0:
            told = now
            try:
                fr = sys._current_frames().get(main)
                stack = " < ".join(f"{os.path.basename(x.filename)}:{x.lineno} {x.name}" for x in traceback.extract_stack(fr)[-7:][::-1]) if fr else ""
            except Exception:
                stack = "?"
            keep(os.environ["GATE_PIN_COUNT"] + ".stall.tsv",
                 f"{int(time.time() * 1000)}\t{int(stale)}\t{int(own)}\t{int(u[0] - u0[0])}\t{u[1] - u0[1]}\t{u[2] - u0[2]}\t{u[3] - u0[3]}\t{u[4] - u0[4]}\t{threading.active_count()}\t{stack}\n")
        if stale < 500:
            u0 = u
def running():
    try:
        _LAG.append(asyncio.get_running_loop().create_task(_lag()))
        threading.Thread(target=_watch, daemon=True).start()
    except Exception:
        pass
def done():
    keep(os.environ["GATE_PIN_COUNT"], str(N["pinned"]), "w")
    _Q.put(None)
    _W.join(5)
PY
  # ── THE PROXY IS STARTED BY THE SYSTEM, NOT AS A CHILD OF THE JOB (2026-12-17) ──────────────────────────────────────
  # THE CAUSE OF THE CLIPS THAT NEVER LOADED ON A RUNNER, READ ON THE RUNNER (gate run 202612162001-e01012, the tour's
  # second VM, crash/gate-sched.txt): GitHub starts the job as a standard daemon, and macOS holds every process of
  # such a job — this shell, xcodebuild, the proxy — under a UTILITY clamp: taskinfo "req qos clamp:
  # THREAD_QOS_UTILITY", ps priority 20, whatever its nice. The Simulator's own processes are not the job's: its
  # SpringBoard ran at priority 55, its daemons at 31 and up. So "the proxy runs at priority -20" (deploy17, 11-07)
  # never moved the proxy at all — it stayed at 20, behind every thread of a Simulator that keeps a 3-CPU VM's load
  # at 100 to 400 — and every byte the app plays passes through it: its loop was preempted hundreds of times a stall
  # for 20 to 100 ms of CPU, stood still 1.5 to 66 s up to 146 times a walk, and EVERY request that waited over 3 s
  # for its first byte (289 of 289, 111 of 112, 29 of 30 on three runners) waited inside such a stall, its upstream
  # connection already up; in 56 of 59 long stalls the app and its page went on logging. taskpolicy cannot lift a
  # clamp from a running process (-B and tiers 0 answered 0 and the priority stayed 20). A clamp is inherited by
  # children and by nothing else, so the proxy is handed to launchd as a job of its own, ProcessType Interactive
  # ("the same resource limitations as apps, that is to say, none"), under the runner's user, and the walk prints
  # the priority it then has. If the system's job does not listen in 20 s the proxy is started the old way, as a
  # child, and the line says so (the walk is then as slow as before, and the fit rules still throw the runner away).
  sched_line() { ps -o pid=,pri=,nice=,comm= -p "$1" 2>/dev/null | awk '{printf "pid %s priority %s nice %s", $1, $2, $3}'; }
  mkdir -p "$OUT/crash"
  SCHED="$OUT/crash/gate-sched.txt"
  G_ABS="$(cd "$G" && pwd)"
  MITM_ABS="$(command -v "$MITMDUMP" 2>/dev/null || echo "$MITMDUMP")"; case "$MITM_ABS" in /*) ;; *) MITM_ABS="$PWD/$MITM_ABS";; esac
  PIN_LABEL="com.scrollanytime.gate.pin"
  : > "$G/mitm.log"
  cat > "$G/pin.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$PIN_LABEL</string>
  <key>ProgramArguments</key><array>
    <string>$MITM_ABS</string><string>-q</string>
    <string>--listen-host</string><string>127.0.0.1</string><string>--listen-port</string><string>8080</string>
    <string>-s</string><string>$G_ABS/pin.py</string>
    <string>--set</string><string>stream_large_bodies=256k</string><string>--set</string><string>block_global=false</string>
  </array>
  <key>EnvironmentVariables</key><dict>
    <key>GATE_VERSION</key><string>$VERSION</string>
    <key>GATE_PIN_COUNT</key><string>$G_ABS/pinned.txt</string>
    <key>HOME</key><string>$HOME</string>
    <key>PATH</key><string>/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>UserName</key><string>$(id -un)</string>
  <key>WorkingDirectory</key><string>$PWD</string>
  <key>StandardOutPath</key><string>$G_ABS/mitm.log</string>
  <key>StandardErrorPath</key><string>$G_ABS/mitm.log</string>
  <key>ProcessType</key><string>Interactive</string>
  <key>RunAtLoad</key><true/>
</dict></plist>
PL
  PIN_HOW="by launchd"
  PIN_ERR="$( { sudo -n install -o root -g wheel -m 644 "$G/pin.plist" "/Library/LaunchDaemons/$PIN_LABEL.plist" && sudo -n launchctl bootstrap system "/Library/LaunchDaemons/$PIN_LABEL.plist"; } 2>&1 )" || PIN_HOW=""
  if [ -n "$PIN_HOW" ]; then
    for i in $(seq 40); do nc -z 127.0.0.1 8080 2>/dev/null && break; sleep 0.5; done
    PROXY_PID="$(sudo -n launchctl print "system/$PIN_LABEL" 2>/dev/null | awk '$1 == "pid" && $2 == "=" { print $3; exit }')"
    [ -n "$PROXY_PID" ] || PROXY_PID="$(pgrep -f "$G_ABS/pin.py" 2>/dev/null | head -1)"
    if ! nc -z 127.0.0.1 8080 2>/dev/null || [ -z "$PROXY_PID" ]; then
      PIN_ERR="not listening after 20 s (pid ${PROXY_PID:-none}): $(tail -n 3 "$G/mitm.log" 2>/dev/null | tr '\n' ' ' | cut -c1-300)"
      sudo -n launchctl bootout "system/$PIN_LABEL" >/dev/null 2>&1
      [ -n "$PROXY_PID" ] && sudo -n kill "$PROXY_PID" >/dev/null 2>&1
      PROXY_PID=""; PIN_HOW=""; sleep 1
    fi
  fi
  if [ -z "$PIN_HOW" ]; then
    echo "::warning::the system could not start the proxy as its own job (${PIN_ERR:0:400}): started as the job's child, under the job's clamp"
    PIN_HOW="as the job's child (the system's job failed)"
    GATE_VERSION="$VERSION" GATE_PIN_COUNT="$G_ABS/pinned.txt" "$MITM_ABS" -q --listen-host 127.0.0.1 --listen-port 8080 -s "$G_ABS/pin.py" \
      --set stream_large_bodies=256k --set block_global=false > "$G/mitm.log" 2>&1 &
    PROXY_PID=$!
  fi
  # nice still orders the proxy among its equals once it is out of the clamp (deploy17's rule, which the clamp made a no-op)
  sudo -n renice -n -20 -p "$PROXY_PID" >/dev/null 2>&1 || true
  SB_PID="$(pgrep -x SpringBoard 2>/dev/null | head -1)"
  { echo "== the proxy, started $PIN_HOW · $(sched_line "$PROXY_PID")"; sudo -n taskinfo "$PROXY_PID" 2>&1 | grep -iE 'apptype|role|clamp|ceiling|darwin BG:|tier|coalition|^nice' | head -30
    echo "== this shell · $(sched_line $$)"; sudo -n taskinfo $$ 2>&1 | grep -iE 'apptype|role|clamp|ceiling|darwin BG:|coalition|^nice' | head -20; } >> "$SCHED" 2>&1
  PIN_CLAMP="$(sudo -n taskinfo "$PROXY_PID" 2>/dev/null | awk -F': ' '/eff qos clamp/{print $2; exit}')"
  echo "  the proxy was started $PIN_HOW: $(sched_line "$PROXY_PID"), clamp ${PIN_CLAMP:-unread} · this shell $(sched_line $$) · the Simulator's SpringBoard $( [ -n "$SB_PID" ] && sched_line "$SB_PID" || echo 'not up yet')"
  for i in $(seq 40); do [ -f ~/.mitmproxy/mitmproxy-ca-cert.pem ] && nc -z 127.0.0.1 8080 2>/dev/null && break; sleep 0.5; done
  if ! { [ -f ~/.mitmproxy/mitmproxy-ca-cert.pem ] && nc -z 127.0.0.1 8080 2>/dev/null; }; then
    echo "::warning::the proxy is not listening 20 s after it was started ($(kill -0 "$PROXY_PID" 2>/dev/null && echo 'its process is alive' || echo 'its process has ended')); its own last lines:"
    tail -n 25 "$G/mitm.log" 2>/dev/null | sed 's/^/    | /'
  fi
  xcrun simctl keychain "$UDID" add-root-cert ~/.mitmproxy/mitmproxy-ca-cert.pem || echo "::warning::the proxy's CA could not be added to the Simulator"
  while IFS= read -r svc; do [ -n "$svc" ] && { sudo networksetup -setwebproxy "$svc" 127.0.0.1 8080; sudo networksetup -setsecurewebproxy "$svc" 127.0.0.1 8080; } >/dev/null 2>&1; done <<< "$SERVICES"
  PROXY_ON=1
  GOT="$(curl -s -m 20 -x http://127.0.0.1:8080 --cacert ~/.mitmproxy/mitmproxy-ca-cert.pem https://scrollanytime.com/version)"
  echo "  /version through the pin: $GOT"
  case "$GOT" in *"\"sha\":\"$SHA"*) check "the walk is pinned to build ${SHA:0:8}" 1 "version $VERSION answers $SHA through the proxy";;
    *) check "the walk is pinned to build ${SHA:0:8}" 0 "through the proxy /version said: ${GOT:0:200}";; esac
else
  GOT="$(curl -s -m 20 https://scrollanytime.com/version)"
  echo "  no pin: the walk is on what is live: $GOT"
  case "$GOT" in *"\"sha\":\"$SHA"*) check "the walk is on build ${SHA:0:8}" 1 "live answers $SHA";;
    *) check "the walk is on build ${SHA:0:8}" 0 "live /version said: ${GOT:0:200}";; esac
fi

# ── the runner's own link first (2026-11-06): a VM whose upstream cannot carry 5 Mbit/s cannot walk lte ──────────
# deploy3's walk (run 202611052220) measured 956 kbit/s THROUGH a 5000 kbit/s pipe: the runner's link, not the shaping —
# and every timed check downstream failed with it (the first screen 51 s, the feed 79 s). A reading like that convicts
# nothing: it is written to crash/gate-unfit.txt and the walk stops here; scripts/gate/run.mjs reads the file and
# dispatches the walk again on another VM. Three samples, the best one counts (one slow TCP start is not a slow link).
RAW_BEST=0
for i in 1 2 3; do
  RAW="$(curl -s -m 20 -o /dev/null -w '%{speed_download}' 'https://speed.cloudflare.com/__down?bytes=2000000' 2>/dev/null || echo 0)"
  RAW_K="$(python3 -c "print(round(float('${RAW:-0}')*8/1000))")"
  [ "$RAW_K" -gt "$RAW_BEST" ] && RAW_BEST="$RAW_K"
done
echo "  the runner's own link: $RAW_BEST kbit/s down (best of 3 × 2 MB)"
if [ "$RAW_BEST" -lt 8000 ]; then
  echo "the runner's link is $RAW_BEST kbit/s down: it cannot carry the lte profile (5000 kbit/s). Unfit: the gate re-dispatches the walk." | tee "$OUT/crash/gate-unfit.txt"
  check "the runner's link can carry lte" 0 "$RAW_BEST kbit/s down unshaped (lte needs 5000; the walk was not run on this VM)"
  exit 0
fi
check "the runner's link can carry lte" 1 "$RAW_BEST kbit/s down unshaped"

# ── the network: lte, as the perf harness shapes it ─────────────────────────────────────────────────────────────
IF="$(route -n get default 2>/dev/null | awk '/interface:/{print $2}')"; IF="${IF:-en0}"
PF_TOKEN=""
{ cat /etc/pf.conf; echo 'dummynet-anchor "gate"'; echo 'anchor "gate"'; } > "$G/pf.conf"
net_restore() {
  sudo pfctl -a gate -F all >/dev/null 2>&1 || true
  sudo dnctl -q flush >/dev/null 2>&1 || true
  sudo pfctl -f /etc/pf.conf >/dev/null 2>&1 || true
  [ -n "$PF_TOKEN" ] && sudo pfctl -X "$PF_TOKEN" >/dev/null 2>&1 || true
  PF_TOKEN=""
}
CLOCK_MOVED=0
clock_restore() {
  [ "$CLOCK_MOVED" = 1 ] || return 0
  sudo sntp -sS time.apple.com >/dev/null 2>&1 || sudo sntp -sS pool.ntp.org >/dev/null 2>&1 || true
  sudo systemsetup -setusingnetworktime on >/dev/null 2>&1 || true
  CLOCK_MOVED=0; CLOCK_SHIFT=0
  echo "  clock restored: $(date -u +%FT%TZ)"
}
cleanup() {
  [ -n "${FIT_PID:-}" ] && kill "$FIT_PID" >/dev/null 2>&1   # the new leg's fit watch, if the script ends under it
  clock_restore
  net_restore
  proxy_off
  xcrun simctl ui "$UDID" content_size large >/dev/null 2>&1 || true
  kill "$DOG_PID" >/dev/null 2>&1 || true   # the budget watchdog, last: it covers the restores above too
}
trap cleanup EXIT
sudo pfctl -f "$G/pf.conf" >/dev/null 2>&1 || true
PF_TOKEN="$(sudo pfctl -E 2>&1 | awk '/Token/{print $NF}')"
sudo dnctl pipe 1 config bw 5000Kbit/s delay 40
sudo dnctl pipe 2 config bw 1000Kbit/s delay 40
# NO HTTP/3 (2026-11-04): network.framework makes QUIC connections AROUND a configured HTTP proxy — the 11-03 walk's
# log: "Connected Path: satisfied … proxy", then QUIC straight to Cloudflare's address, 6 MB of video in one of them,
# not one connection to :8080. With UDP 443 dropped every request falls back to TCP, which takes the proxy (the pin).
printf 'dummynet in quick on %s all pipe 1\ndummynet out quick on %s all pipe 2\n%s\n' "$IF" "$IF" \
  "$([ "$PROXY_ON" = 1 ] && echo 'block drop out quick proto udp from any to any port 443')" | sudo pfctl -a gate -f - 2>&1 | grep -v -i altq || true
# THE SHAPED LINK, THREE TRIES; ONE THAT CARRIES NOTHING IS AN UNFIT VM (2026-11-11, run 202611110534-9a5160). That run's
# VM read 0 kbit/s here in its one try (its raw link 186811), and then nothing of the sign-in worked on it: iOS never
# asked for Google's hand-off in 60 s, and the app's email step said "Could not send the email" (the app's fallback line,
# shown only for an answer that is not the Worker's JSON). The four VMs of run 202611102249-09c747 read 3913 to 4088 here
# and did both; the same pinned build signed in by email on the 9a5160 tour's runner. One try only wrote a FAIL row and
# walked on. Now: best of three, each try's HTTP status and curl exit in the log; a best of 0 is written to
# crash/gate-unfit.txt and the walk stops (run.mjs walks it again on another VM, up to its MAX_VMS). A reading that is not 0
# and outside 3000 to 5600 stays the FAIL row it was.
SHAPED_BEST=0; SHAPED_TRIES=""
for i in 1 2 3; do
  R="$(curl -s -m 15 -o /dev/null -w '%{speed_download} %{http_code}' 'https://speed.cloudflare.com/__down?bytes=1000000' 2>/dev/null)"; RC=$?
  S_K="$(python3 -c "
import sys
p = (sys.argv[1].split() + ['0', '000'])[:2]
try: print(round(float(p[0]) * 8 / 1000) if p[1] == '200' else 0)
except Exception: print(0)" "$R" 2>/dev/null)"
  S_K="${S_K:-0}"
  SHAPED_TRIES="$SHAPED_TRIES${SHAPED_TRIES:+, }$S_K kbit/s (HTTP ${R##* }, curl exit $RC)"
  [ "$S_K" -gt "$SHAPED_BEST" ] && SHAPED_BEST="$S_K"
done
echo "  shaped on $IF: 1 MB down at $SHAPED_BEST kbit/s (best of 3: $SHAPED_TRIES)"
if [ "$SHAPED_BEST" -eq 0 ]; then
  echo "the shaped link carried nothing in three tries ($SHAPED_TRIES) through the 5000 kbit/s pipe, on a runner whose own link read $RAW_BEST kbit/s. Unfit: the gate re-dispatches the walk." | tee "$OUT/crash/gate-unfit.txt"
  check "the walk runs on throttled 4G" 0 "the shaped link measured 0 kbit/s down in three tries (lte is 5000; the walk was not run on this VM)"
  exit 0
fi
if [ "$SHAPED_BEST" -ge 3000 ] && [ "$SHAPED_BEST" -le 5600 ]; then
  check "the walk runs on throttled 4G" 1 "dummynet lte (5000/1000 kbit/s, 80 ms): measured $SHAPED_BEST kbit/s down (best of 3)"
else
  check "the walk runs on throttled 4G" 0 "the shaped link measured $SHAPED_BEST kbit/s down (lte is 5000; tries: $SHAPED_TRIES)"
fi

# ── the walk's own path (deploy12, 11-06): shaped AND through the pinning proxy, to scrollanytime.com ─────────────
# The two readings above go to speed.cloudflare.com around the proxy. deploy12's VM passed both, and then the shell's
# first document took 33.6 s through the proxy (live's controls: 1.6–9.1 s) and no clip buffered a byte in 5 s. Here the
# page and its biggest script come the way the Simulator gets them, best of 3: a page over 8 s, or the script under
# 1000 kbit/s, is a VM that cannot judge timings — unfit, walked again elsewhere (scripts/gate/run.mjs also reads the
# first document's time from the record afterwards, over 20 s = unfit).
if [ "$PROXY_ON" = 1 ]; then
  PX=(-x http://127.0.0.1:8080 --cacert ~/.mitmproxy/mitmproxy-ca-cert.pem)
  DOC_BEST=999; JS_BEST=0; JS=""
  for i in 1 2 3; do
    T="$(curl -s -m 30 "${PX[@]}" -o "$G/doc.html" -w '%{time_total}' 'https://scrollanytime.com/?app=ios' 2>/dev/null || echo 999)"
    DOC_BEST="$(python3 -c "import sys; print(min(float(sys.argv[1]), float(sys.argv[2] or 999)))" "$DOC_BEST" "$T")"
    [ -z "$JS" ] && JS="$(grep -oE '/assets/[^"]+\.js' "$G/doc.html" 2>/dev/null | head -1)"
    if [ -n "$JS" ]; then
      S="$(curl -s -m 30 "${PX[@]}" -H 'cache-control: no-cache' -o /dev/null -w '%{speed_download}' "https://scrollanytime.com$JS?fit=$i" 2>/dev/null || echo 0)"
      K="$(python3 -c "print(round(float('${S:-0}')*8/1000))")"
      [ "$K" -gt "$JS_BEST" ] && JS_BEST="$K"
    fi
  done
  echo "  the walk's path (shaped, through the pin): the page in ${DOC_BEST} s, its script ${JS:-?} at $JS_BEST kbit/s (best of 3)"
  if python3 -c "import sys; sys.exit(0 if float(sys.argv[1]) > 8 or int(sys.argv[2]) < 1000 else 1)" "$DOC_BEST" "$JS_BEST"; then
    echo "the walk's own path is too slow to judge timings: the page in ${DOC_BEST} s, the script at $JS_BEST kbit/s through the proxy. Unfit: the gate re-dispatches the walk." | tee "$OUT/crash/gate-unfit.txt"
    check "the walk's path can carry lte" 0 "the page in ${DOC_BEST} s, the script at $JS_BEST kbit/s (shaped, through the pin; the walk was not run on this VM)"
    exit 0
  fi
  check "the walk's path can carry lte" 1 "the page in ${DOC_BEST} s, the script ${JS:-?} at $JS_BEST kbit/s (shaped, through the pin, best of 3)"
  # THE API THROUGH THE PIN, BEFORE THE WALK LEANS ON IT (2026-11-11, run 202611110534-9a5160): the page and its script
  # came through that VM's pin and then the email step's request did not come back as the Worker's answer. An EMPTY
  # sign-in request is answered by any build's validator with a 400 in JSON (nothing is sent, nothing is counted, no row
  # is written). Three tries; an answer that is JSON is the Worker's, whatever its status, and the walk goes on. No JSON
  # in three tries is a path that does not carry the app's requests on this VM: unfit, walked again elsewhere.
  API_OK=0; API_TRIES=""
  for i in 1 2 3; do
    A="$(curl -s -m 20 "${PX[@]}" -X POST -H 'content-type: application/json' -d '{}' -o "$G/api-probe.txt" -w '%{http_code} %{content_type}' 'https://scrollanytime.com/auth/request-code' 2>/dev/null)"; ARC=$?
    API_TRIES="$API_TRIES${API_TRIES:+; }HTTP ${A:-none} (curl exit $ARC): $(head -c 120 "$G/api-probe.txt" 2>/dev/null | tr '\n' ' ')"
    case "$A" in *application/json*) grep -q '"error"' "$G/api-probe.txt" 2>/dev/null && { API_OK=1; break; } ;; esac
    sleep 2
  done
  echo "  the app's API (shaped, through the pin): $API_TRIES"
  if [ "$API_OK" != 1 ]; then
    echo "the app's API did not answer through the pin in three tries ($API_TRIES). Unfit: the gate re-dispatches the walk." | tee "$OUT/crash/gate-unfit.txt"
    check "the walk's path carries the app's requests" 0 "no answer from the Worker to an empty sign-in request in three tries (the walk was not run on this VM)"
    exit 0
  fi
  check "the walk's path carries the app's requests" 1 "an empty sign-in request was answered by the Worker in JSON (shaped, through the pin)"
fi

# ── memory, sampled the whole walk: the app and its web content process (phys_footprint, MB) ───────────────────
MEM="$OUT/crash/gate-memory.tsv"; : > "$MEM"
cat > "$G/mem.py" <<'PY'
# every 2 s: epoch ms, the app's pid, its footprint, its web content process's footprint (MB), the content pids
import re, subprocess, sys, time
app_pat, out = sys.argv[1], sys.argv[2]
def pids(pat):
    r = subprocess.run(['pgrep', '-f', pat], capture_output=True, text=True)
    return [p for p in r.stdout.split() if p.isdigit()]
def mb(pid):
    r = subprocess.run(['footprint', '-p', pid], capture_output=True, text=True)
    m = re.search(r'[Ff]ootprint:\s*([\d.]+)\s*([KMG])B', r.stdout)
    if m:
        v = float(m.group(1))
        return v / 1024 if m.group(2) == 'K' else v * 1024 if m.group(2) == 'G' else v
    r = subprocess.run(['ps', '-o', 'rss=', '-p', pid], capture_output=True, text=True)
    return float(r.stdout.strip() or 0) / 1024
while True:
    a = pids(app_pat)
    w = pids('CoreSimulator.*com.apple.WebKit.WebContent')
    am = mb(a[0]) if a else 0
    wm = max([mb(p) for p in w] or [0])
    with open(out, 'a') as f:
        f.write(f"{int(time.time()*1000)}\t{a[0] if a else ''}\t{am:.1f}\t{wm:.1f}\t{','.join(w)}\n")
    time.sleep(2)
PY
python3 "$G/mem.py" "$(basename "$APP")/$EXE" "$MEM" &
MEM_PID=$!

# ── THE RUNNER ITSELF, SAMPLED THE WHOLE WALK (2026-12-16) ──────────────────────────────────────────────────────
# Three runners of image 26.7.3 played no clip in two minutes and nothing in the record said what the machine was
# doing: the proxy's answers came in bursts 12-28 s apart. crash/gate-host.tsv, every 4 s: epoch ms, the load average,
# swap used (MB), bytes in / out per second on the shaped interface and on loopback, the six busiest processes
# (%cpu name), and every third line the processes that moved the most bytes since the one before (nettop). Every
# command has a deadline: a sampler that waits on a busy machine has gaps exactly where the reading matters.
cat > "$G/host.py" <<'PY'
import os, re, subprocess, sys, time
iface, out = sys.argv[1], sys.argv[2]
def run(cmd, t=3):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=t).stdout
    except Exception:
        return ''
def nbytes(i):
    for line in run(['netstat', '-ibn', '-I', i]).splitlines():
        p = line.split()
        if len(p) >= 10 and p[2].startswith('<Link'):
            try:
                return int(p[-5]), int(p[-2])     # Ibytes, Obytes
            except Exception:
                return None
    return None
def top_net(prev):
    cur = {}
    for line in run(['nettop', '-P', '-L', '1', '-x', '-J', 'bytes_in,bytes_out'], 6).splitlines()[1:]:
        p = line.split(',')
        if len(p) >= 3:
            try:
                cur[p[0]] = (int(p[1] or 0), int(p[2] or 0))
            except Exception:
                pass
    moved = sorted(((cur[k][0] - prev.get(k, (0, 0))[0], cur[k][1] - prev.get(k, (0, 0))[1], k) for k in cur), reverse=True)
    return cur, ' '.join(f"{k}:{i // 1000}k/{o // 1000}k" for i, o, k in moved[:5] if i + o > 20000)
last, lastt, net, n, lastvm = {}, time.time(), {}, 0, {}
while True:
    t = time.time()
    load = run(['sysctl', '-n', 'vm.loadavg']).strip().strip('{} ')
    m = re.search(r'used = ([\d.]+)M', run(['sysctl', '-n', 'vm.swapusage']))
    rates = []
    for i in (iface, 'lo0'):
        b = nbytes(i)
        if b and i in last:
            dt = max(t - lastt, 0.5)
            rates.append(f"{int((b[0] - last[i][0]) / dt)}/{int((b[1] - last[i][1]) / dt)}")
        else:
            rates.append('')
        if b:
            last[i] = b
    lastt = t
    busy = []
    for line in run(['ps', '-Ao', 'pcpu=,comm=', '-r']).splitlines()[:6]:
        p = line.strip().split(None, 1)
        if len(p) == 2:
            busy.append(f"{p[0]} {os.path.basename(p[1])[:28]}")
    moved = ''
    if n % 3 == 0:
        net, moved = top_net(net)
    # MEMORY (2026-12-16): the pages free and in the compressor, what was paged in and out and swapped since the last
    # sample (vm_stat's counters), and the five largest processes — a proxy that stops without using the CPU is on disk
    vm = {}
    for line in run(['vm_stat']).splitlines():
        k, _, v = line.partition(':')
        try:
            vm[k.strip().strip('"')] = int(v.strip().rstrip('.'))
        except Exception:
            pass
    d = lambda k: str(vm.get(k, 0) - lastvm.get(k, 0)) if lastvm else ''
    mem = f"free {vm.get('Pages free', 0) * 16 // 1024}M comp {vm.get('Pages occupied by compressor', 0) * 16 // 1024}M pagein {d('Pageins')} pageout {d('Pageouts')} swapin {d('Swapins')} swapout {d('Swapouts')}"
    lastvm = vm
    # IS THE VM ITSELF GIVEN THE CPU (2026-12-16)? top's own line over one second: user, sys, idle. A proxy that is not
    # run while this says the CPUs are idle is a VM its host is not running (a neighbour's load): nothing in here mends it
    cpu = ''
    for line in run(['top', '-l', '2', '-n', '0', '-s', '1'], 6).splitlines():
        if line.startswith('CPU usage:'):
            cpu = line[len('CPU usage:'):].strip()
    mem = cpu + ' | ' + mem
    big = []
    for line in run(['ps', '-Ao', 'rss=,comm=', '-m']).splitlines()[:5]:
        p = line.strip().split(None, 1)
        if len(p) == 2:
            try:
                big.append(f"{int(p[0]) // 1024}M {os.path.basename(p[1])[:24]}")
            except Exception:
                pass
    n += 1
    try:
        with open(out, 'a') as f:
            f.write('\t'.join([str(int(t * 1000)), load, m.group(1) if m else '', rates[0], rates[1], '; '.join(busy), moved, mem, '; '.join(big)]) + '\n')
    except Exception:
        pass
    time.sleep(12)   # 4 s until the cause was read: ps over every process three times a sample is sysmond's work too
PY
python3 "$G/host.py" "$IF" "$OUT/crash/gate-host.tsv" &
HOST_PID=$!
echo "  the runner's Pythons: $(ls /opt/homebrew/bin/python3* /usr/local/bin/python3* 2>/dev/null | xargs -n1 basename 2>/dev/null | sort -u | tr '\n' ' '); /usr/bin/python3 is $(/usr/bin/python3 --version 2>&1)"

# THE LOAD AVERAGE DOES NOT TELL A FIT RUNNER (2026-12-16, tried and taken out): gate run 202612161732-63895e VM 1
# started the app at a one-minute load of 51 on 3 CPUs and was unfit (script 3.68 s after its document); VM 3 started
# at 119 and was fit (0.30 s). A wait for the load to fall would have waited on the fit one. The reading stays in the log.
echo "  the runner's load before the walk: $(sysctl -n vm.loadavg 2>/dev/null | tr -d '{}' | xargs) on $(sysctl -n hw.ncpu 2>/dev/null) CPUs, $(( $(sysctl -n hw.memsize 2>/dev/null || echo 0) / 1073741824 )) GB"

# ── THE RUNNER'S CPU IS READ IN THE WALK'S FIRST MINUTE, NOT AFTER IT (2026-11-11, gate run 202611110738-cff008) ──
# scripts/gate/run.mjs holds three lines for the new leg's VM: the shell's first document over 20 s after launch, the
# app's script over 1.5 s after its document, the test runner over 20 s to start the app. It read them from the record
# AFTER the whole walk: that run's three runners read 2.63 s, 3.11 s and 21.5 s, each walked 25 to 37 minutes first, and
# the gate spent 97 minutes on walks it then threw away (five of the seven main-walk runners of 11-10/11 were unfit by
# these lines; every one of the readings was in the record 6 to 15 s after launch, the runner's start by the welcome).
# This watch reads the same three from the host record and the leg's own log while the leg runs, with the same numbers
# and the same sentences, only on readings that EXIST (a document that never came is not judged here, as it is not
# there). On the first one over its line it writes crash/gate-unfit.txt and ends the leg's xcodebuild; the walk stops,
# the record goes up, and run.mjs dispatches the next runner. run.mjs still reads the three afterwards, unchanged.
cat > "$G/fit.py" <<'PY'
import json, re, subprocess, sys, time
events, log, out = sys.argv[1:4]
try:
    sys.stdout.reconfigure(encoding='utf-8', errors='replace')   # the sentences carry an en dash; a C locale must not stop the watch
except Exception:
    pass
def readings():
    ev = []
    try:
        with open(events, errors='ignore') as f:
            for line in f:
                try:
                    e = json.loads(line)
                except Exception:
                    continue
                if isinstance(e, dict) and isinstance(e.get('t'), (int, float)):
                    ev.append(e)
    except OSError:
        pass
    launch = next((e for e in ev if e.get('ev') == 'launch'), None)
    doc = next((e for e in ev if e.get('ev') == 'doc' and e['t'] > launch['t']), None) if launch else None
    build = next((e for e in ev if e.get('ev') == 'build' and e['t'] > doc['t']), None) if doc else None
    start = None
    try:
        with open(log, errors='ignore') as f:
            for line in f:
                # THE RUNNER'S START HAS A MARK OF ITS OWN (2026-12-16): the walk's first CHECK is now the first clip
                # playing, which a slow VM prints a minute or two in — the test marks "runner-start <ms>" the moment the
                # shell says it launched, and that is read first; the check's own sentence still counts when it comes
                if 'SA-GATE-MARK' in line:
                    m = re.search(r'\trunner-start\t(\d+)', line)
                    if m:
                        start = int(m.group(1))
                        break
                if 'SA-GATE-CHECK' in line:
                    m = re.search(r'test runner took (\d+) ms', line)
                    if m:
                        start = int(m.group(1))
                        break
    except OSError:
        pass
    return (doc['t'] - launch['t'] if doc else None, build['t'] - doc['t'] if build else None, start)
while True:
    doc, js, start = readings()
    why = None
    if doc is not None and doc > 20000:
        why = f"the shell's first document came {doc / 1000:.1f} s after launch through the proxy (live's controls 1.6–9.1 s; over 20 s the VM cannot judge timings). Unfit: the gate re-dispatches the walk."
    elif js is not None and js > 1500:
        why = f"the app's script started {js / 1000:.2f} s after its document (live's controls 0.41–0.58 s; over 1.5 s the VM's CPU cannot judge timings). Unfit: the gate re-dispatches the walk."
    elif start is not None and start > 20000:
        why = f"the test runner took {start / 1000:.1f} s to start the app on the fresh install (live's controls 3.0–12.2 s; over 20 s the VM cannot judge timings). Unfit: the gate re-dispatches the walk."
    if why:
        with open(out, 'w', encoding='utf-8') as f:
            f.write(why)
        print(f"  the fit watch: {why}", flush=True)
        for sig in ('-TERM', '-KILL'):
            try:
                subprocess.run(['pkill', sig, '-x', 'xcodebuild'], capture_output=True)
            except Exception:
                pass
            time.sleep(10)
        sys.exit(0)
    if doc is not None and js is not None and start is not None:
        print(f"  the fit watch: the runner can judge timings (first document {doc} ms after launch, script {js} ms after it, test runner start {start} ms)", flush=True)
        sys.exit(0)
    time.sleep(1)
PY
FIT_PID=""

# ── WHO HOLDS THE RUNNER'S MEMORY, ONCE A LEG (2026-12-16) ───────────────────────────────────────────────────────────
# crash/gate-memory-account.txt: vm_stat, the memory held by the Simulator's processes against everything else's, and
# the forty largest. Read on gate run 202612162001-e01012 VM 3: 36 to 60 % of memory free by the system's own count
# through the whole walk — the runner is NOT out of memory (55 to 70 MB of "Pages free" is how macOS always reads).
# TRIED AND TAKEN OUT the same day: ending the Simulator's first-boot background processes by name before each leg
# (40 ended; launchd started most again; two runners, the proxy's stalls unchanged: 7 in 229 s, 135 in 1144 s) and
# turning the Mac's Spotlight off. Neither is the cause; see the scheduling band at the proxy's start.
vm_line() { vm_stat 2>/dev/null | awk '/Pages free/{f=$3} /occupied by compressor/{c=$5} END{printf "%d MB free, %d MB compressed", f*16/1024, c*16/1024}'; }
memory_account() {
  {
    echo "== $1 · $(date -u +%H:%M:%S) · $(sysctl -n hw.memsize 2>/dev/null | awk '{printf "%d MB", $1/1048576}') · $(memory_pressure 2>/dev/null | tail -1)"
    vm_stat 2>/dev/null | awk 'NR>1{gsub(/\./,"",$NF); printf "%s %d MB; ", substr($0,1,index($0,":")-1), $NF*16/1024} END{print ""}'
    ps -Ao rss=,comm= 2>/dev/null | awk '{r=$1; $1=""; sim=($0 ~ /simruntime|CoreSimulator\/(Volumes|Profiles)/); if(sim){s+=r;ns++}else{h+=r;nh++}} END{printf "the Simulator: %d processes, %d MB · everything else: %d processes, %d MB\n", ns, s/1024, nh, h/1024}'
    ps -Ao rss=,comm= -m 2>/dev/null | head -40 | awk '{r=$1; $1=""; n=split($0,p,"/"); printf "%d MB %s%s; ", r/1024, p[n], ($0 ~ /simruntime|CoreSimulator\/(Volumes|Profiles)/ ? " (sim)" : "")} END{print ""}'
  } >> "$OUT/crash/gate-memory-account.txt" 2>/dev/null
}

# ── one leg ────────────────────────────────────────────────────────────────────────────────────────────────────
CLOCK_SHIFT=0   # while the clock is moved 48 hours ahead, the budget still counts real time
# macOS has no `timeout`: perl's alarm ends the command after N seconds (SIGALRM), exactly as timeout would
run_for() { local s="$1"; shift; perl -e 'alarm shift; exec @ARGV' "$s" "$@"; }
leg() { # name, test method, extra launch flags for the test (TEST_RUNNER_GATE_FLAGS)
  local name="$1" method="$2" flags="${3:-}"
  local left=$(( BUDGET_S - ($(mono) - T_START) ))
  if [ "$left" -lt 120 ]; then check "leg $name ran" 0 "not run: the job's time ran out (${left}s left)"; return; fi
  echo "── leg $name → $method ($(( left / 60 )) min left)"
  memory_account "$name"
  printf '%s\tleg-start\t%s\n' "$(python3 -c 'import time; print(int(time.time()*1000))')" "$name" >> "$MARKS"
  local started; started=$(date +%s)
  if [ "$name" = new ]; then
    python3 "$G/fit.py" "$GATE_DIR/events.jsonl" "$G/$name.log" "$OUT/crash/gate-unfit.txt" &
    FIT_PID=$!
  fi
  TEST_RUNNER_GATE_EMAIL="$EMAIL" TEST_RUNNER_GATE_CODE="$CODE" TEST_RUNNER_GATE_DIR="$GATE_DIR" TEST_RUNNER_GATE_FLAGS="$flags" \
  TEST_RUNNER_GATE_LEG="$name" TEST_RUNNER_GATE_SHA="$SHA" TEST_RUNNER_GATE_PROXY="$([ "$PROXY_ON" = 1 ] && echo 127.0.0.1:8080)" \
  TEST_RUNNER_GATE_SAMPLE_DWELL_S="${GATE_SAMPLE_DWELL_S:-20}" \
    run_for "$(( left - 45 ))" xcodebuild test-without-building -xctestrun "$XCTESTRUN" -destination "id=${LEG_UDID:-$UDID}" \
    ${LEG_UDID2:+-destination "id=$LEG_UDID2"} ${LEG_UDID2:+-maximum-concurrent-test-simulator-destinations 2} \
    -only-testing:"pwa-shellUITests/GateWalkUITests/$method" \
    -resultBundlePath "$G/$name.xcresult" > "$G/$name.log" 2>&1
  local code=$?
  if [ -n "$FIT_PID" ]; then kill "$FIT_PID" >/dev/null 2>&1; wait "$FIT_PID" 2>/dev/null; FIT_PID=""; fi
  # the test's checks and moments, as it printed them
  grep -o 'SA-GATE-CHECK .*' "$G/$name.log" | sed 's/^SA-GATE-CHECK //' >> "$CHECKS"
  grep -o 'SA-GATE-MARK .*' "$G/$name.log" | sed 's/^SA-GATE-MARK //' >> "$MARKS"
  grep -E "SA-GATE-CHECK|error: |Test Case .* (passed|failed)|Executed" "$G/$name.log" | sed 's/^/   /' | cut -c1-300 | head -80
  # the fit watch ended this leg: one row that says so, no attachments from a walk nobody will judge
  if [ "$name" = new ] && [ -f "$OUT/crash/gate-unfit.txt" ]; then
    check "leg $name ran" 0 "ended early on an unfit runner: $(cut -c1-300 "$OUT/crash/gate-unfit.txt")"
    echo "   leg $name: ended after $(( $(date +%s) - started )) s (exit $code)"
    return
  fi
  if ! grep -q "Test Case .* \(passed\|failed\)" "$G/$name.log"; then
    check "leg $name ran" 0 "the XCUITest did not finish (exit $code): $(grep -m1 -E 'error:|Terminating|crash' "$G/$name.log" | cut -c1-200)"
  fi
  # bounded since 2026-11-11 (see the budget watchdog above): a hung Simulator call ate the rest of the walk
  run_for 60 xcrun simctl io "${LEG_UDID:-$UDID}" screenshot "$OUT/shots/gate-$name-end.png" >/dev/null 2>&1 || true
  if run_for 240 xcrun xcresulttool export attachments --path "$G/$name.xcresult" --output-path "$G/att-$name" >/dev/null 2>&1; then
    python3 - "$G/att-$name" "$OUT/shots" "$name" <<'PY' || true
import json, os, shutil, sys
src, out, name = sys.argv[1:4]
try:
    manifest = json.load(open(os.path.join(src, 'manifest.json')))
except Exception:
    manifest = []
n = 0
for test in manifest:
    for a in test.get('attachments', []):
        f = a.get('exportedFileName')
        label = (a.get('suggestedHumanReadableName') or f or 'shot').split('_0_')[0].replace(' ', '-').replace('/', '-')
        if f and os.path.exists(os.path.join(src, f)) and f.lower().endswith('.png'):
            n += 1
            shutil.copy(os.path.join(src, f), os.path.join(out, f'gate-{name}-{n:02d}-{label}.png'))
print(f'   {n} screenshots from {name}')
PY
  fi
  echo "   leg $name: exit $code in $(( $(date +%s) - started )) s"
}

reinstall() { # keep|reset — the Keychain
  xcrun simctl terminate "$UDID" "$APP_ID" >/dev/null 2>&1 || true
  xcrun simctl uninstall "$UDID" "$APP_ID" >/dev/null 2>&1 || true
  [ "$1" = reset ] && xcrun simctl keychain "$UDID" reset >/dev/null 2>&1
  # the pin's CA goes with a keychain reset: put it back
  [ "$1" = reset ] && [ "$PROXY_ON" = 1 ] && xcrun simctl keychain "$UDID" add-root-cert ~/.mitmproxy/mitmproxy-ca-cert.pem >/dev/null 2>&1
  xcrun simctl install "$UDID" "$APP"
  xcrun simctl install "$UDID" "$RUNNER" >/dev/null 2>&1 || true
  xcrun simctl privacy "$UDID" grant photos-add "$APP_ID" >/dev/null 2>&1 || true
}

# THE NOTCH LEG's devices: a fresh Simulator of each on the runner's own runtime, the pin's CA trusted, the app installed
notch_device() { # display name, device type id(s) to try: prints the new UDID
  local name="$1"; shift
  local rt t u
  rt="$(xcrun simctl list devices -j | python3 -c "
import json,sys
d=json.load(sys.stdin)['devices']
print(next((k for k,v in d.items() for x in v if x['udid']=='$UDID'), ''))")"
  for t in "$@"; do
    u="$(xcrun simctl create "gate-notch-$name" "$t" "$rt" 2>/dev/null)" && [ -n "$u" ] && { echo "$u"; return 0; }
  done
  return 1
}
# ONE PHONE AT A TIME, ON ITS OWN WALK (2026-11-06). Both phones in one concurrent xcodebuild (7bc1169a) never produced a
# reading: on deploy7's VM the test exited 0 in 102 s with nothing reported, on deploy8's the two boots took 20 minutes and
# the test ran out its alarm. The notch leg now has a walk of its own (scripts/gate/run.mjs WALK_GROUPS), so the phones go
# in turn, as on 11-05 when the 15 Pro passed: create, boot, install, test, delete — each inside the walk's budget.
notch_phone() { # display name, device type id(s)
  local name="$1"; shift
  local u left=$(( BUDGET_S - ($(mono) - T_START) ))
  if [ "$left" -lt 420 ]; then echo "  $name: not run, ${left}s left"; return; fi
  if ! u="$(notch_device "$name" "$@")"; then echo "  $name: the runner could not create the Simulator ($*)"; return; fi
  echo "  $name Simulator $u"
  xcrun simctl boot "$u" >/dev/null 2>&1 || true
  run_for 300 xcrun simctl bootstatus "$u" -b >/dev/null 2>&1 || echo "  $name: bootstatus did not answer in 300 s"
  [ "$PROXY_ON" = 1 ] && xcrun simctl keychain "$u" add-root-cert ~/.mitmproxy/mitmproxy-ca-cert.pem >/dev/null 2>&1
  xcrun simctl install "$u" "$APP"
  xcrun simctl install "$u" "$RUNNER" >/dev/null 2>&1 || true
  LEG_UDID="$u" leg "notch-$(echo "$name" | tr ' ' '-')" testRabbisHeaderNotch
  xcrun simctl io "$u" screenshot "$OUT/shots/gate-notch-$(echo "$name" | tr ' ' '-')-end.png" >/dev/null 2>&1 || true
  xcrun simctl shutdown "$u" >/dev/null 2>&1 || true
  xcrun simctl delete "$u" >/dev/null 2>&1 || true
}
notch_legs() {
  local n
  notch_phone "iPhone 15 Pro" com.apple.CoreSimulator.SimDeviceType.iPhone-15-Pro
  notch_phone "iPhone SE" com.apple.CoreSimulator.SimDeviceType.iPhone-SE-3rd-generation com.apple.CoreSimulator.SimDeviceType.iPhone-SE--2nd-generation-
  # a phone whose test never reported is a FAIL, never a silence
  for n in "iPhone 15 Pro" "iPhone SE"; do
    grep -q "\"$n: the Rabbis search bar stays below the status bar\"" "$CHECKS" \
      || check "$n: the Rabbis search bar stays below the status bar" 0 "no reading: the $n test did not report (see crash/notch-*.log)"
    grep -q "\"$n: the Rabbis search bar never moves on scroll\"" "$CHECKS" \
      || check "$n: the Rabbis search bar never moves on scroll" 0 "no reading: the $n test did not report (see crash/notch-*.log)"
  done
}

rm -rf "$GATE_DIR"; mkdir -p "$GATE_DIR"
for L in $LEGS; do
  # an unfit runner walks no further (the fit watch above): what it recorded still goes up below
  if [ -f "$OUT/crash/gate-unfit.txt" ]; then echo "  the runner is unfit: the legs from $L on are not walked on it"; break; fi
  case "$L" in
    new) reinstall reset; leg new testNewPerson ;;
    relaunch) leg relaunch testRelaunch ;;
    reinstall) reinstall keep; leg reinstall testFreshInstallReturning ;;
    later)
      sudo systemsetup -setusingnetworktime off >/dev/null 2>&1 || true
      AHEAD="$(python3 -c 'import time; print(time.strftime("%m%d%H%M%Y.%S", time.gmtime(time.time() + 48*3600)))')"
      if sudo date -u "$AHEAD" >/dev/null 2>&1; then
        CLOCK_MOVED=1; CLOCK_SHIFT=172800; echo "  the clock moved 48 hours ahead: $(date -u +%FT%TZ)"
        printf '%s\tclock\t+48h\n' "$(python3 -c 'import time; print(int(time.time()*1000))')" >> "$MARKS"
        leg later testAfter48Hours
        clock_restore
      else check "still signed in 48 hours later" 0 "the runner's clock could not be moved (sudo date refused)"; fi ;;
    wiped) leg wiped testStorageWiped "-saUITestWipeWebData" ;;
    # the signed-in tour (its own runner since deploy16): the same account by its email code on this runner's install
    tour)
      xcrun simctl privacy "$UDID" grant photos-add "$APP_ID" >/dev/null 2>&1 || true
      leg tour testSignedInTour ;;
    xxxl)
      xcrun simctl ui "$UDID" content_size accessibility-extra-extra-extra-large >/dev/null 2>&1 \
        && leg xxxl testDynamicTypeXXXL \
        || check "Dynamic Type xxxLarge clips no label" 0 "simctl could not set the content size"
      xcrun simctl ui "$UDID" content_size large >/dev/null 2>&1 || true ;;
    # THE SHABBAT LOCK'S SIMULATOR TEST (2026-11-07): thirty moments set in the app, the screen only on Shabbat
    lock) leg lock testShabbatLock ;;
    notch)
      # the walk's own phone rests meanwhile: two booted Simulators on a free runner starve each other
      xcrun simctl shutdown "$UDID" >/dev/null 2>&1 || true
      notch_legs
      xcrun simctl boot "$UDID" >/dev/null 2>&1 || true ;;
  esac
done
kill "$MEM_PID" >/dev/null 2>&1 || true
kill "${HOST_PID:-}" >/dev/null 2>&1 || true
[ -f "$G/pinned.txt.stall.tsv" ] && cp "$G/pinned.txt.stall.tsv" "$OUT/crash/gate-proxy-stall.tsv" && echo "  the proxy's loop stood still over 1.5 s $(wc -l < "$G/pinned.txt.stall.tsv" | tr -d ' ') times (crash/gate-proxy-stall.tsv: where)"
[ -f "$G/pinned.txt.lag.tsv" ] && cp "$G/pinned.txt.lag.tsv" "$OUT/crash/gate-proxy-lag.tsv" && echo "  the proxy woke late $(wc -l < "$G/pinned.txt.lag.tsv" | tr -d ' ') times (crash/gate-proxy-lag.tsv)"
cp "$GATE_DIR/events.jsonl" "$OUT/crash/gate-events.jsonl" 2>/dev/null || echo "::warning::no events were recorded at $GATE_DIR"
cp "$GATE_DIR/state.json" "$OUT/crash/gate-state.json" 2>/dev/null || true
[ -f "$G/pinned.txt" ] && echo "  requests pinned by the proxy: $(cat "$G/pinned.txt")" && cp "$G/pinned.txt" "$OUT/crash/gate-pinned.txt"
[ -f "$G/pinned.txt.video.tsv" ] && cp "$G/pinned.txt.video.tsv" "$OUT/crash/gate-video.tsv" && echo "  video requests through the proxy: $(wc -l < "$G/pinned.txt.video.tsv")"
cp "$G"/*.log "$OUT/crash/" 2>/dev/null || true
ls ~/Library/Logs/DiagnosticReports/ 2>/dev/null | grep -i -E "pwa-shell|$EXE|WebContent" | sed 's/^/  crash report: /' || true
cp ~/Library/Logs/DiagnosticReports/*.ips "$OUT/crash/" 2>/dev/null || true
N=$(wc -l < "$CHECKS" | tr -d ' '); F=$(grep -c '"pass": false' "$CHECKS" || true)
echo "── the walk: $N checks, $F failed ($(( ($(mono) - T_START) / 60 )) min) ──"
exit 0
