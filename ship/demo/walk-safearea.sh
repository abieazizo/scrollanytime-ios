#!/usr/bin/env bash
# THE SAFE AREAS OF THE NEW INTERFACE, IN THE REAL iOS SHELL (the owner, 2026-12-07: "browser tests are not enough for
# safe areas. Test in the real iOS wrapper on simulators for iPhone SE (no notch), iPhone 13 or 14 (notch) and iPhone
# 15 or 16 Pro (Dynamic Island), portrait, and take a screenshot of every new screen on each").
# Run by drive.sh when the marker ship/demo/walk-safearea exists (pushed ONLY to a mirror branch, never main;
# scripts/newui/simwalk.mjs pushes it, dispatches the run and reads the result).
#
# THE SHELL is the one built from this tree, launched with its test arguments alone (no test target is compiled):
#   -saUITest -saUITestToken/-saUITestUser   the walk's own throwaway guest, the suites' storage flags (no tips)
#   -saGate -saGateProxy 127.0.0.1:8080      every request of the web view through the runner's proxy
#   -saStartURL https://scrollanytime.com/?app=ios&nusafe=1
# THE PROXY (ship/demo/nu-safearea-proxy.py) serves the build under test (ship/demo/nu-dist, when the branch carries
# one; else the live build), answers the guest's /me with the switch on, puts ship/demo/nu-safearea.js into the page
# and takes a Simulator screenshot at every stop of its walk. env(safe-area-inset-*) is the DEVICE'S OWN here.
#
# Per device: every screen at rest, in the middle and at the end; no readable or pressable element may show inside
# the top or the bottom inset; the tab bar clears the home indicator by 8 px at least. Evidence (all under crash/,
# which the workflow uploads): safe-<device>-NN-<stop>.jpg, safe-<device>.jsonl, safearea-summary.txt, safearea-log.txt.
set -uo pipefail

UDID="${UDID:?boot a simulator first}"
OUT="${OUT:-ship/build/demo}"
BUNDLE=com.scrollanytime.app
S="$OUT/crash"
mkdir -p "$S" "$OUT/shots"
S="$(cd "$S" && pwd)"
LOG="$S/safearea-log.txt"
exec > >(tee -a "$LOG") 2>&1
T0=$(date +%s)
BUDGET_S="${SAFEAREA_BUDGET_S:-1500}"
# what is left of the job's 45 minutes, less five for the steps after this one (the gate walk's rule: the job's age is
# its checkout's)
GIT_AGE="$(python3 -c '
import os, time
a = int(time.time() - os.stat(".git").st_birthtime)
print(a if 0 < a < 2700 else "")' 2>/dev/null)"
if [ -z "${SAFEAREA_BUDGET_S:-}" ] && [ -n "$GIT_AGE" ]; then BUDGET_S=$(( 2700 - GIT_AGE - 300 )); fi
WANT="$(sed -n 's/^devices:[[:space:]]*//p' ship/demo/walk-safearea | head -1)"; WANT="${WANT:-se notch island}"
echo "── THE SAFE AREAS, IN THE REAL SHELL ── $(date -u +%FT%TZ)  devices: $WANT"
echo "  tree: $(git rev-parse --short=12 HEAD 2>/dev/null)   live site: $(curl -s -m 10 https://scrollanytime.com/version | cut -c1-70)"
echo "  the job is ${GIT_AGE:-of unread age} s old: the walk has $BUDGET_S s"
echo "  runner: $(sw_vers -productVersion) $(uname -m), Xcode $(xcodebuild -version | head -1)"
pkill -f idb_companion >/dev/null 2>&1 || true

APP="$(find ship/build/sim/Build/Products -maxdepth 2 -name '*.app' | head -1)"
[ -n "$APP" ] || { echo "::error::no .app built"; exit 1; }

# ── the proxy ────────────────────────────────────────────────────────────
python3 -m pip install --quiet --break-system-packages mitmproxy >/dev/null 2>&1 || python3 -m pip install --quiet mitmproxy >/dev/null 2>&1
DIST=""; [ -f ship/demo/nu-dist/index.html ] && DIST="$(cd ship/demo/nu-dist && pwd)"
UNDER="the live build"
if [ -n "$DIST" ]; then UNDER="the one this branch carries, ship/demo/nu-dist, $(cat ship/demo/nu-dist/BUILD 2>/dev/null)"; fi
echo "  build under test: $UNDER"
NUSAFE_BUNDLE="$BUNDLE" NUSAFE_DIST="$DIST" NUSAFE_OUT="$S" NUSAFE_WALK="$(pwd)/ship/demo/nu-safearea.js" mitmdump -q --listen-host 127.0.0.1 --listen-port 8080 -s ship/demo/nu-safearea-proxy.py \
  --set stream_large_bodies=256k --set block_global=false > "$S/safearea-mitm.log" 2>&1 &
MITM=$!
trap 'kill $MITM >/dev/null 2>&1 || true' EXIT
# every clip's bytes pass through this proxy: at the runner's ordinary priority no clip moved in a minute (12-07, the
# island walk), so it gets the gate walk's priority
sudo renice -n -20 -p "$MITM" >/dev/null 2>&1 && echo "  the proxy (pid $MITM) runs at priority -20" || echo "  the proxy's priority could not be raised"
for i in $(seq 60); do [ -f ~/.mitmproxy/mitmproxy-ca-cert.pem ] && nc -z 127.0.0.1 8080 2>/dev/null && break; sleep 0.5; done
PX=(-x http://127.0.0.1:8080 --cacert ~/.mitmproxy/mitmproxy-ca-cert.pem)
echo "  proxy: $(curl -s -m 20 "${PX[@]}" https://scrollanytime.com/version | cut -c1-60)"

RT="$(xcrun simctl list devices -j | python3 -c "
import json,sys
d=json.load(sys.stdin)['devices']
print(next((k for k,v in d.items() for x in v if x['udid']=='$UDID'), ''))")"
echo "  runtime: $RT"

device_for() { # key, then device type names in order of preference: a new simulator of the first type the runner has
  local key="$1"; shift
  local t u
  for t in "$@"; do
    u="$(xcrun simctl create "nusafe-$key" "$t" "$RT" 2>/dev/null)" && [ -n "$u" ] && { echo "$u|$t"; return 0; }
  done
  return 1
}

left() { echo $(( BUDGET_S - ($(date +%s) - T0) )); }

walk_device() { # key, udid, type name
  local key="$1" u="$2" tname="$3"
  echo "── $key: $tname ($u) ── $(left) s left"
  xcrun simctl boot "$u" >/dev/null 2>&1 || true
  xcrun simctl bootstatus "$u" -b >/dev/null 2>&1 || true
  echo "  $key: booted, $(left) s left"
  xcrun simctl keychain "$u" add-root-cert ~/.mitmproxy/mitmproxy-ca-cert.pem >/dev/null 2>&1 || echo "  ::warning::the proxy's CA could not be added"
  xcrun simctl uninstall "$u" "$BUNDLE" >/dev/null 2>&1 || true
  xcrun simctl install "$u" "$APP" || { echo "  FAIL $key: the app could not be installed"; return 1; }
  echo "  $key: installed, $(left) s left"
  # THE CAMERA WARMED (12-07, run 47916305112): the first photograph of a fresh Simulator took over 80 s and the walk's
  # first stop lost its picture to it. One is taken now, beside the prime pass, and thrown away (macOS has no timeout).
  ( perl -e 'alarm 150; exec @ARGV' xcrun simctl io "$u" screenshot --type=jpeg --mask=black "$S/safe-$key-warm.jpg" >/dev/null 2>&1; rm -f "$S/safe-$key-warm.jpg" ) &
  # the walk's own guest (deleted below)
  local g tok usr
  g="$(curl -s -m 30 -X POST https://scrollanytime.com/auth/guest -H 'Content-Type: application/json' -H 'User-Agent: Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148 SAUITest safearea' -d '{}')"
  tok="$(printf '%s' "$g" | python3 -c "import json,sys; print(json.load(sys.stdin)['token'])" 2>/dev/null)"
  usr="$(printf '%s' "$g" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['user']))" 2>/dev/null)"
  [ -n "$tok" ] || { echo "  FAIL $key: no guest could be made ($(printf '%s' "$g" | cut -c1-120))"; return 1; }
  local pass url wait
  # THE ONBOARDING BEFORE THE LONG WALK (12-07): it is a minute, and a job that runs out of its 45 minutes in the main
  # pass (22 screens and the three islands) has still walked it. Then the info block's cases (the sibling walk's), and the main pass takes what is left, ten
  # minutes at most.
  # (the marker may name the passes — "passes: prime cases" — when a walk is for one thing only: a job has 45 minutes)
  local passes; passes="$(sed -n 's/^passes:[[:space:]]*//p' ship/demo/walk-safearea 2>/dev/null | head -1)"; [ -n "$passes" ] || passes="prime onboarding cases main"
  for pass in $passes; do
    [ "$pass" != prime ] && [ "$(left)" -lt 150 ] && { echo "  $key: no time left for the $pass pass ($(left) s)"; break; }
    printf '{"udid":"%s","key":"%s","pass":"%s","account":true}' "$u" "$key" "$pass" > "$S/safe-current.json"
    url="https://scrollanytime.com/?app=ios&nusafe=1&recap=1&nuweek=1"; wait=$(( $(left) - 60 )); [ "$wait" -gt 600 ] && wait=600
    [ "$pass" = prime ] && { url="https://scrollanytime.com/?app=ios&nuprime=1"; wait=170; }
    # 330 s: on run 47867447484 its nine stops took four minutes on the runner (a relaunch, then 8 to 40 s a stop), ran past
    # the 150 s it had, and its "done" was filed as the next pass's
    [ "$pass" = onboarding ] && { url="https://scrollanytime.com/?app=ios&nusafe=1&nuob=1"; wait=330; }
    # the info block's seven cases and one clip arriving, recorded (the owner's clip-title.html, 12-07)
    [ "$pass" = cases ] && { url="https://scrollanytime.com/?app=ios&nucases=1"; wait=260; }
    # THE TAB BAR UNDER A REAL FINGER (the owner, 2026-12-08: "the bottom bar rides up the screen"): Profile, My Torah,
    # Rabbis and a rabbi's page dragged, flicked and pulled past both ends by idb, each recorded; the Feed; the keyboard;
    # the background. The touches need a companion for THIS phone (the workflow's own was for the phone it booted).
    if [ "$pass" = bar ]; then
      url="https://scrollanytime.com/?app=ios&nubar=1"; wait=430
      # ONE companion for this phone, on a port the client is told of: with none connected every `idb ui` call found
      # and started its own, half a minute a touch (the first bar walk, 12-08 19:19Z: two pages in ten minutes)
      pkill -f idb_companion >/dev/null 2>&1 || true
      ( idb_companion --udid "$u" --grpc-port 10882 > "$S/safe-$key-idb.log" 2>&1 & ) ; sleep 5
      idb connect localhost 10882 >/dev/null 2>&1 || true
      t1=$(python3 -c 'import time; print(int(time.time()*1000))'); idb ui describe-all --udid "$u" >/dev/null 2>&1; t2=$(python3 -c 'import time; print(int(time.time()*1000))')
      echo "  $key bar: idb sees $(idb list-targets 2>/dev/null | grep -c "$u") target(s) for this phone; one call takes $(( t2 - t1 )) ms"
    fi
    xcrun simctl terminate "$u" "$BUNDLE" >/dev/null 2>&1 || true
    xcrun simctl launch "$u" "$BUNDLE" -saUITest -saUITestToken "$tok" -saUITestUser "$usr" -saGate -saGateProxy 127.0.0.1:8080 -saStartURL "$url" >/dev/null 2>&1 || echo "  $key: simctl launch said no"
    local t=0
    while [ ! -f "$S/safe-$key-done-$pass.json" ] && [ "$t" -lt "$wait" ] && [ "$(left)" -gt 20 ]; do sleep 3; t=$((t + 3)); done
    if [ -f "$S/safe-$key-done-$pass.json" ]; then echo "  $key $pass: walked in $t s — $(cut -c1-200 "$S/safe-$key-done-$pass.json")"
    else echo "  $key $pass: the walk did not finish in $t s"; xcrun simctl io "$u" screenshot --type=jpeg "$S/safe-$key-unfinished-$pass.jpg" >/dev/null 2>&1 || true; fi
    if [ "$pass" = bar ]; then
      pkill -f idb_companion >/dev/null 2>&1 || true
      # THE BAR IN EVERY FRAME of each page's recording, read here: the recordings are far too big to carry away.
      # A copy a third the size is kept for a person to watch; the first, the last and the two laid over each other.
      echo "  $key bar: the recordings — $(ls -la "$S"/safe-$key-bar-*.mp4 2>/dev/null | awk '{printf "%s %d MB; ", $NF, $5/1000000}')"
      perl -e 'alarm 330; exec @ARGV' python3 ship/demo/nu-barframes.py "$S" --phone "$key" --out "$S" --small --drop --max-frames 700 --seconds 50 2>&1 | sed 's/^/  /' | tee "$S/safe-$key-barframes.txt" || true
    fi
  done
  xcrun simctl terminate "$u" "$BUNDLE" >/dev/null 2>&1 || true
  curl -s -m 20 -X DELETE https://scrollanytime.com/me -H "Authorization: Bearer $tok" -o /dev/null -w "  $key: the walk's guest deleted (%{http_code})\n"
}

# THE PHONE THE WORKFLOW BOOTED IS WALKED WHEN IT IS OF THE KIND ASKED FOR (12-07): simwalk.mjs asks the workflow for
# the kind's own phone, and a Simulator made here took 16 to 20 of the job's 45 minutes to boot beside the workflow's
# (runs 47780859078 and 47800984760: no walk finished). One that must be made boots alone: the workflow's is shut down
# first.
OWN="$(xcrun simctl list devices | grep "$UDID" | sed 's/ (.*//; s/^ *//' | head -1)"
echo "  the workflow's phone: $OWN; the runner has: $(xcrun simctl list devices available | grep -o 'iPhone [^(]*' | sed 's/ *$//' | sort -u | tr '\n' ',' | cut -c1-300)"
for key in $WANT; do
  [ "$(left)" -lt 200 ] && { echo "── $key: not walked, $(left) s left of the job ──"; continue; }
  pick=""
  case "$key" in
    se)     case "$OWN" in "iPhone SE"*|"iPhone 8") pick="$UDID|$OWN" ;; esac ;;
    notch)  case "$OWN" in "iPhone 17e"|"iPhone 16e"|"iPhone 14"|"iPhone 14 Plus"|"iPhone 13"|"iPhone 13 mini"|"iPhone 12") pick="$UDID|$OWN" ;; esac ;;
    island) case "$OWN" in *" Pro"*|"iPhone 15"|"iPhone 15 Plus"|"iPhone 16"|"iPhone 16 Plus"|"iPhone 17"|"iPhone Air") pick="$UDID|$OWN" ;; esac ;;
    *) echo "unknown device kind $key"; continue ;;
  esac
  if [ -z "$pick" ]; then
    xcrun simctl shutdown "$UDID" >/dev/null 2>&1 || true
    case "$key" in
      se)     pick="$(device_for se 'iPhone SE (3rd generation)' 'iPhone SE (2nd generation)' 'iPhone 8')" ;;
      notch)  pick="$(device_for notch 'iPhone 16e' 'iPhone 14' 'iPhone 13' 'iPhone 14 Plus' 'iPhone 13 mini' 'iPhone 12')" ;;
      island) pick="$(device_for island 'iPhone 17 Pro' 'iPhone 16 Pro' 'iPhone 15 Pro' 'iPhone 16' 'iPhone 15')" ;;
    esac
  fi
  [ -n "$pick" ] || { echo "── $key: the runner has no such phone ──"; continue; }
  walk_device "$key" "${pick%%|*}" "${pick#*|}"
  if [ "${pick%%|*}" != "$UDID" ]; then
    xcrun simctl shutdown "${pick%%|*}" >/dev/null 2>&1 || true
    xcrun simctl delete "${pick%%|*}" >/dev/null 2>&1 || true
  fi
done
kill $MITM >/dev/null 2>&1 || true

# ── the verdict ──────────────────────────────────────────────────────────
python3 - "$S" $WANT <<'PY' | tee "$S/safearea-summary.txt"
import json, os, sys
S, kinds = sys.argv[1], sys.argv[2:]
fail = 0
# a walk for one thing names its passes (the marker's "passes:" line): only those are owed. No line: all of them.
ASKED = None
try:
    for line in open('ship/demo/walk-safearea', encoding='utf-8'):
        if line.startswith('passes:'):
            ASKED = line.split(':', 1)[1].split()
except Exception:
    ASKED = None
owed = lambda p: ASKED is None or p in ASKED
print('THE SAFE AREAS OF THE NEW INTERFACE, IN THE REAL iOS SHELL')
for k in kinds:
    p = os.path.join(S, f'safe-{k}.jsonl')
    if not os.path.isfile(p):
        print(f'{k}: NOT WALKED (no record)'); fail += 1; continue
    stops = [json.loads(l) for l in open(p, encoding='utf-8') if l.strip()]
    done = os.path.isfile(os.path.join(S, f'safe-{k}-done-main.json')) or not owed('main')
    ins = stops[0]['insets'] if stops else {}
    bad = [(s['name'], b) for s in stops for b in s.get('bad', [])]
    nu = all(s['insets'].get('newInterface') for s in stops) if stops else False
    print(f"{k}: {'PASS' if done and stops and not bad and nu else 'FAIL'} — {len(stops)} stops · env(safe-area-inset) top {ins.get('envTop')} bottom {ins.get('envBottom')} · the interface's own top {ins.get('st')} bottom {ins.get('sb')} · view {ins.get('vw')}x{ins.get('vh')} · screen {ins.get('screen')} · viewport \"{ins.get('viewport')}\"{'' if done else ' · THE WALK DID NOT FINISH'}{'' if nu else ' · THE NEW INTERFACE WAS NOT ON'}")
    f = next((s.get('feed') for s in stops if s.get('feed')), None)
    if f: print(f"   the Feed: buttons {' '.join(f['buttons'])}, {'/'.join(str(g) for g in f['gaps'])} apart, {f['buttonsRight']} from the edge, icons {f['icon']}; left edges row {f['rowLeft']} / line {f['progressLeft']} / bar {f['barLeft']}; lens off its tab {f.get('lensOff')}; bar {f.get('lineToBar')} under the line; topic \"{f.get('topic') or ''}\"; picture {f['picture']} of {f['screen']}")
    bar = next((s.get('bar') for s in stops if s.get('bar')), None)
    if bar: print(f"   the tab bar: {bar['aboveHomeIndicator']} px above the home indicator's area, {bar['aboveScreenBottom']} px above the screen's bottom")
    # THE ONBOARDING (the owner's 12-07 brief): its screens, each photographed, nothing under the notch or the island
    ob = [s for s in stops if str(s.get('name', '')).startswith('onboarding-')]
    obdone = os.path.isfile(os.path.join(S, f'safe-{k}-done-onboarding.json'))
    if ob:
        obbad = sum(len(s.get('bad', [])) for s in ob)
        print(f"   the onboarding: {'ok' if obdone and not obbad and len(ob) >= 9 else 'WRONG'} — {len(ob)} screens ({', '.join(s['name'][11:] for s in ob)}), {obbad} thing(s) under the notch, the island or the home indicator, {'walked to the feed' if obdone else 'THE WALK DID NOT FINISH'}")
        if obbad or not obdone or len(ob) < 9: fail += 1
    elif owed('onboarding'):
        print('   the onboarding: NOT WALKED'); fail += 1
    h = next((s.get('held') for s in stops if s.get('name') == 'feed-2x-released'), None)
    pz = next((s.get('pill') for s in stops if s.get('name') == 'feed-paused'), None)
    if h:
        if not h.get('moving'):
            print("   2x and the pill: NOT JUDGED — no clip moved on this runner's link in a minute")
        else:
            ok2 = h.get('badge') and h.get('rate') == 2 and (h.get('clipSecondsInOne') or 0) > 1.5 and h.get('rateAfter') == h.get('before') and not h.get('badgeAfter')
            okp = (h.get('pillWhilePlaying') is not None and h.get('pillWhilePlaying') < 0.1) and (pz is not None and float(pz) > 0.9)
            print(f"   2x on a right-side hold: {'ok' if ok2 else 'WRONG'} — sign {'shown' if h.get('badge') else 'MISSING'}, the player's rate {h.get('before')} -> {h.get('rate')} -> {h.get('rateAfter')} on release, {h.get('clipSecondsInOne')} s of clip a second while held")
            print(f"   the topic pill: {'ok' if okp else 'WRONG'} — {h.get('pillWhilePlaying')} while a clip plays, {pz} on a pause")
            if not (ok2 and okp): fail += 1
    # THE ISLAND, three times (the milestone, the reminder, the week's): one 64 px pill 8 px under the top inset, on the
    # top row's own line, 16 px from each side, the chip and the tabs away while it is up, gone by itself, the clip playing on
    for kind, stay in (('milestone', 3000), ('remind', 5000), ('week', 6000)):
        wk = next((s.get('island') for s in stops if s.get('name') == f'feed-island-{kind}-left'), None)
        if wk:
            b = wk['box']; it = ins.get('st') or 0
            okw = abs(b[1] - (it + 8)) < 0.6 and abs(b[1] - wk['rowTop']) < 0.6 and abs(b[0] - 16) < 0.6 and abs(wk['width'] - b[2] - 16) < 0.6 and abs(b[3] - b[1] - 64) < 1 and wk.get('leftAfterMs') and wk['leftAfterMs'] < stay + 2500 and wk.get('clipPaused') is False and (wk.get('clipAdvanced') or 0) > 0.5 and wk.get('chipAway') is not False and wk.get('tabsAway') is not False
            print(f"   the island ({kind}): {'ok' if okw else 'WRONG'} — \"{' '.join(wk['words'].split())}\" top {b[1]} (inset {it}, the top row {wk['rowTop']}), sides {b[0]} / {round(wk['width'] - b[2], 1)}, {round(b[3] - b[1], 1)} tall; chip away {wk.get('chipAway')}, tabs away {wk.get('tabsAway')}; left by itself after {wk.get('leftAfterMs')} ms; the clip moved {wk.get('clipAdvanced')} s, paused {wk.get('clipPaused')}")
            if not okw: fail += 1
        elif owed('main'):
            print(f"   the island ({kind}): NOT SEEN"); fail += 1
    # THE INFO BLOCK'S CASES (the owner's clip-title.html and his layout correction): where the block and the buttons
    # were on each (the same point on every clip), and where the picture was
    cases = [s for s in stops if str(s.get('name', '')).startswith('case-')]
    for cz in cases:
        pic = cz.get('picture') or [0, 0, 0, 0]; scr = cz.get('screen') or [0, 0]; inf = cz.get('info') or [0, 0, 0, 0]; btn = cz.get('buttons') or []
        edge = 'edge to edge' if abs(pic[0]) <= 0.2 and abs(pic[0] + pic[2] - scr[0]) <= 0.2 else 'A GAP AT A SIDE'
        if edge != 'edge to edge': fail += 1
        ground = str(cz.get('ground'))
        if 'rgb(8, 8, 10)' not in ground or cz.get('ambient') != 'none': fail += 1
        print(f"   {cz['name']}: block at ({inf[0]}, {inf[1]}) {inf[2]}x{inf[3]} opacity {cz.get('infoOpacity')} · buttons {' '.join('(%s, %s)' % (b_[0], b_[1]) for b_ in btn)} opacity {cz.get('railOpacity')} · picture {pic[0]}..{round(pic[0] + pic[2], 1)} of {scr[0]}, top {pic[1]}, {pic[3]} tall, {edge}, ground {ground}, blurred light {cz.get('ambient')} · tag {cz.get('tag')!r} {cz.get('tagGap')} px over the name · title {cz.get('titleLines')} line(s){' cut' if cz.get('titleCut') else ''} {('[' + str(cz.get('more')) + ']') if cz.get('more') else ''} · badge {'yes' if cz.get('badge') else 'no'} · own text under the block {cz.get('covers')} · clip {'moving' if cz.get('moving') else 'as the link gave it'} {(cz.get('clip') or {}).get('t')} s")
    dc = None
    try: dc = json.load(open(os.path.join(S, f"safe-{k}-done-cases.json")))
    except Exception: dc = None
    if dc:
        print(f"   the seven cases: {dc.get('seven')} read, the block at {dc.get('block')}, the buttons at {dc.get('buttons')}, largest difference between cases {dc.get('spread')} px; problems: {dc.get('problems')}")
        if dc.get('problems'): fail += 1
    if not cases: print("   the info block's cases: not walked")
    # THE TAB BAR UNDER A REAL FINGER (the bar pass): where it was on the Feed, and on each page before the touches,
    # through them (every frame the page drew) and after; what the window did; the last row; the keyboard; the background
    db = None
    try: db = json.load(open(os.path.join(S, f"safe-{k}-done-bar.json")))
    except Exception: db = None
    if db:
        fb = db.get('feedBar') or [0, 0, 0, 0]
        print(f"   THE TAB BAR, UNDER A REAL FINGER: {'ok' if not db.get('problems') and db.get('touchesWork') else 'WRONG'} — on the Feed its box is {fb} of a {db.get('screen')} screen (top edge {fb[1]}); real touches {'moved the pages' if db.get('touchesWork') else 'DID NOT ARRIVE'}")
        for pg in db.get('pages', []):
            if pg.get('watch'):
                w = pg['watch']
                print(f"     {pg['name']}: the bar's top edge {pg['before'][1] if pg.get('before') else None} before, {pg['after'][1] if pg.get('after') else None} after; between {w['barTopLowest']} and {w['barTopHighest']} over {w['frames']} frames of {pg.get('swipes')} real touches ({pg.get('moved')} of them scrolled the page, {pg.get('room')} px of it); the window scrolled by {w['windowScrolledBy']}, the viewport moved by {w['viewportMovedBy']}; last row \"{(pg.get('last') or {}).get('what')}\" ends at {(pg.get('last') or {}).get('bottom')}; a band under the home indicator: {pg.get('band')}; document {pg.get('documentHeight')}")
            elif pg.get('feed'):
                f = pg['feed']
                print(f"     feed: clip {f.get('index')} -> {f.get('indexAfter')} -> {f.get('indexAfter2')} by two real swipes; the bar's top edge {f['before'][1] if f.get('before') else None} before, {f['after'][1] if f.get('after') else None} after, between {f['watch']['barTopLowest']} and {f['watch']['barTopHighest']} on the way")
            elif pg.get('keyboard'):
                kb = pg['keyboard']
                print(f"     the keyboard (Request a rabbi): field {'pressed' if kb.get('focused') else 'not focused'}, keyboard {'up' if kb.get('keyboardShown') else 'not shown by this Simulator'} (viewport {kb.get('viewportWith')}); after it the bar is at {kb.get('barAfter')}, the window at {kb.get('windowAfter')}, the viewport {kb.get('viewportAfter')}")
            elif pg.get('background'):
                bg = pg['background']
                print(f"     the background and back: the app {'went to the background' if bg.get('hiddenSeen') else 'was not seen to leave'}; the bar {bg.get('before')} before, {bg.get('after')} after; the window at {bg.get('window')}")
        for pr in db.get('problems') or []: print(f"     PROBLEM: {pr}")
        # the bar in every frame of each page's recording (ship/demo/nu-barframes.py, read on this runner)
        try:
            fr = json.load(open(os.path.join(S, f"safe-{k}-barframes.json")))
        except Exception:
            fr = None
        if fr:
            for r in fr:
                print(f"     the recording of {r['page']}: {'STILL' if r['largest_move_px'] < 1 else 'MOVED'} — {r['frames']} frames, the bar's top edge {r['bar_top_pt_first']} pt in the first and {r['bar_top_pt_last']} pt in the last, largest move in any frame {r['largest_move_px']} px, frames off their place {r['frames_moved']}, weakest match {r['weakest_match']}")
                if r['largest_move_px'] >= 1: fail += 1
        else:
            print('     the recordings: NOT READ'); fail += 1
        if db.get('problems') or not db.get('touchesWork'): fail += 1
    elif owed('bar') and ASKED is not None:
        print('   the tab bar under a real finger: NOT WALKED'); fail += 1
    for name, b in bad[:20]: print(f"   UNDER THE {b['zone'].upper()} INSET at {name}: {b['what']} \"{b['words']}\" {b['box']}")
    if not (done and stops and not bad and nu): fail += 1
sys.exit(1 if fail else 0)
PY
code=${PIPESTATUS[0]}
echo "── done in $(( $(date +%s) - T0 )) s, exit $code ──"
exit "$code"
