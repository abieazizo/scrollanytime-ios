# THE SAFE-AREA WALK'S PROXY (ship/demo/walk-safearea.sh; mitmproxy addon). Everything the test adds to the real shell
# is added HERE, on the runner, between the Simulator and the site — the shell and the site are untouched:
#   1 the build under test: the document and the build's own files are answered from NUSAFE_DIST (app/dist of the
#     commit being tested), everything else — the API, the video, the posters — is production's, as
#     scripts/_localbuild.mjs does it for the laptop's tests. With no NUSAFE_DIST the live build itself is walked.
#   2 the switch, for the walk's own throwaway guest only: GET /me is answered with user.new_ui = "on" (and, so that
#     Profile draws an account's rows, as an account by name). Nobody's row is changed; the owner's switch is the
#     server's and stays the only real one.
#   3 the walk: ship/demo/nu-safearea.js is put into the document (a same-origin script, /__nusafe/walk.js), and its
#     reports are taken here — each stop is a screenshot of the Simulator (simctl) and a line of findings.
#   4 no service worker (a 404 for /sw*.js): it would serve its own copy of the app and hide the build under test.
#   5 the onboarding's two reads BEFORE their server is deployed: when the branch carries ship/demo/nu-first/
#     (topics.json, rabbis.json — written by scripts/newui/simwalk.mjs --rig from this checkout's own logic over public
#     rows), GET /nu/first/topics and /nu/first/rabbis are answered from it. With no such folder they are production's.
import asyncio
import datetime
import json
import mimetypes
import os
import re
import signal
import subprocess
import threading
import time

from mitmproxy import http

HOST = "scrollanytime.com"
DIST = os.environ.get("NUSAFE_DIST", "")
OUT = os.environ["NUSAFE_OUT"]
WALK = open(os.environ["NUSAFE_WALK"], encoding="utf-8").read()
STATE = os.path.join(OUT, "safe-current.json")
TAG = '<script src="/__nusafe/walk.js"></script>'
TYPES = {".js": "text/javascript; charset=utf-8", ".css": "text/css; charset=utf-8", ".html": "text/html; charset=utf-8", ".woff2": "font/woff2", ".webmanifest": "application/manifest+json", ".svg": "image/svg+xml", ".png": "image/png", ".ico": "image/x-icon", ".json": "application/json; charset=utf-8"}
COUNT = {"dist": 0, "me": 0, "stops": 0, "first": 0}
FIRST = os.path.join(os.path.dirname(os.environ["NUSAFE_WALK"]), "nu-first")
# THE TEXT MAPS before they are in the database (12-07): the rows textmap.py read, shipped beside the build
TEXT = {}
try:
    TEXT = json.load(open(os.path.join(DIST, "nu-textmap.json"), encoding="utf-8")) if DIST else {}
except Exception:
    TEXT = {}
# THE INFO BLOCK'S SEVEN CASES (the owner's clip-title.html): set in the feed's first answer of the "cases" pass
LONG = "Why the smallest act of kindness, done quietly and with nobody watching, can outweigh a lifetime of great public deeds"
# (the long name is plainly a test's: it is drawn beside a real rabbi's photograph, and a real-sounding name there was
# read as the app naming him wrongly — the owner, 12-09)
CASES = [
    ("short-title", lambda it: (it.update(title="Why We Light", topics=["emunah"]), it["rabbi"].update(followed=False))),
    ("long-title", lambda it: (it.update(title=LONG, topics=["emunah"]), it["rabbi"].update(followed=False))),
    ("no-title", lambda it: (it.update(title="", topics=["emunah"]), it["rabbi"].update(followed=False))),
    ("no-topic", lambda it: (it.update(topics=[]), it["rabbi"].update(followed=False))),
    ("long-name", lambda it: (it.update(topics=["emunah"]), it["rabbi"].update(display_name='Rabbi Test Name Long-Enough-To-Be-Cut', followed=False))),
    ("followed", lambda it: (it.update(topics=["emunah"]), it["rabbi"].update(followed=True))),
    ("not-followed", lambda it: (it.update(topics=["emunah"]), it["rabbi"].update(followed=False))),
]
SERVED = {"n": 0}
REC = {"p": None}
DONE_OB = {"v": False}
# the two islands the main pass asks for the way the owner's Ops rows do ("Play milestone", "Play reminder"): each is in
# the walk's guest's GET /me/nu until the app says it showed it (PATCH /me/nu {replayed}), which is answered here
REPLAYED = set()


LAST = {"key": None}


def cur():
    try:
        c = json.load(open(STATE, encoding="utf-8"))
    except Exception:
        return {}
    # another phone: what the last one was shown is not this one's
    if c.get("key") != LAST["key"]:
        LAST["key"] = c.get("key")
        REPLAYED.clear()
        DONE_OB["v"] = False
    return c


def inject(html):
    return html.replace("<head>", "<head>" + TAG, 1) if "<head>" in html else TAG + html


def ok(body=b"", status=204, ctype="text/plain"):
    return http.Response.make(status, body, {"Content-Type": ctype, "Cache-Control": "no-store"})


# THE CAMERA NEVER HOLDS THE PROXY (12-07, run 47916305112): a stop's photograph was taken inside this hook, on the
# proxy's one loop — and the first photograph of a fresh Simulator hung twice for 40 s. For those 80 s NOTHING the app
# asked for was answered: its Rabbis list timed out and the onboarding's second step stayed empty. A stop is handled on a
# thread now (the walk still waits for its answer, so the picture is of the stop); everything else goes on meanwhile.
LOCK = threading.Lock()
# one photograph at a time (run 47925332254: the feed's first stop and the milestone's were taken at once, each took
# three seconds, and the milestone's picture shows it folding back into the chip)
CAMERA = threading.Lock()


async def request(flow: http.HTTPFlow):
    rq = flow.request
    # a stop's photograph, a real touch, the recorder and the shell's own commands each wait on a process: off the loop
    if rq.pretty_host == HOST and rq.method == "POST" and rq.path.split("?")[0] in ("/__nusafe/stop", "/__nusafe/swipe", "/__nusafe/tap", "/__nusafe/shell", "/__nusafe/record"):
        await asyncio.get_running_loop().run_in_executor(None, handle, flow)
    else:
        handle(flow)


def handle(flow: http.HTTPFlow):
    rq = flow.request
    if rq.pretty_host != HOST:
        return
    path = rq.path.split("?")[0]
    if path == "/__nusafe/walk.js":
        flow.response = ok(WALK.encode("utf-8"), 200, "text/javascript; charset=utf-8")
        return
    if path in ("/__nusafe/stop", "/__nusafe/done") and rq.method == "POST":
        c = cur()
        key = c.get("key", "device")
        try:
            rec = json.loads(rq.get_text() or "{}")
        except Exception:
            rec = {}
        if path.endswith("/stop"):
            name = re.sub(r"[^a-z0-9-]", "", str(rec.get("name", "stop")).lower())
            with LOCK:
                COUNT["stops"] += 1
                shot = os.path.join(OUT, f"safe-{key}-{COUNT['stops']:02d}-{name}.jpg")
            if not rec.get("noshot"):  # a stop that wants no photograph leaves the camera to the next one
                CAMERA.acquire()
                try:
                    # --mask=black: the picture as the glass shows it (the rounded corners and the notch blacked out)
                    r = subprocess.run(["xcrun", "simctl", "io", c.get("udid", "booted"), "screenshot", "--type=jpeg", "--mask=black", shot], timeout=40, capture_output=True)
                    if r.returncode != 0 or not os.path.isfile(shot):
                        subprocess.run(["xcrun", "simctl", "io", c.get("udid", "booted"), "screenshot", "--type=jpeg", shot], timeout=40, capture_output=True)
                except Exception as e:  # the findings are kept whatever the camera did
                    rec["shot_error"] = str(e)[:120]
                finally:
                    CAMERA.release()
                rec["shot"] = os.path.basename(shot)
            with LOCK, open(os.path.join(OUT, f"safe-{key}.jsonl"), "a", encoding="utf-8") as f:
                f.write(json.dumps(rec) + "\n")
        else:
            # a walk says which pass it was (one that ends late must not be taken for the next pass's)
            which = re.sub(r"[^a-z]", "", str(rec.get("pass") or c.get("pass", "main")).lower()) or "main"
            with open(os.path.join(OUT, f"safe-{key}-done-{which}.json"), "w", encoding="utf-8") as f:
                json.dump(rec, f)
        flow.response = ok()
        return
    if path == "/__nusafe/record" and rq.method == "POST":
        # a screen recording of the Simulator itself (one clip arriving): started and stopped by the walk
        c = cur()
        try:
            asked = json.loads(rq.get_text() or "{}")
            want = asked.get("on")
        except Exception:
            asked, want = {}, False
        # which recording this is (the bar pass makes one a page: bar-profile, bar-mytorah …); "arrival" when not said
        recname = re.sub(r"[^a-z0-9-]", "", str(asked.get("name") or "arrival").lower()) or "arrival"
        try:
            if want and REC["p"] is None:
                REC["p"] = subprocess.Popen(["xcrun", "simctl", "io", c.get("udid", "booted"), "recordVideo", "--codec=h264", "--force", os.path.join(OUT, f"safe-{c.get('key', 'device')}-{recname}.mp4")], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            elif not want and REC["p"] is not None:
                REC["p"].send_signal(signal.SIGINT)
                try:
                    REC["p"].wait(timeout=15)
                except Exception:
                    REC["p"].kill()
                REC["p"] = None
        except Exception:
            pass
        flow.response = ok()
        return
    if path in ("/__nusafe/swipe", "/__nusafe/tap") and rq.method == "POST":
        # A REAL TOUCH (the bar pass, 2026-12-08): idb delivers it to the Simulator as a finger would — the web view's
        # own scrolling, momentum and bounce follow. Points, the page's own coordinates (the web view is the whole screen).
        c = cur()
        try:
            a = json.loads(rq.get_text() or "{}")
        except Exception:
            a = {}
        udid = c.get("udid", "booted")
        try:
            if path.endswith("/swipe"):
                cmd = ["idb", "ui", "swipe", "--udid", udid, str(int(a["x1"])), str(int(a["y1"])), str(int(a["x2"])), str(int(a["y2"])), "--duration", str(float(a.get("duration", 0.2)))]
            else:
                cmd = ["idb", "ui", "tap", "--udid", udid, str(int(a["x"])), str(int(a["y"]))]
            t0 = time.time()
            r = subprocess.run(cmd, timeout=40, capture_output=True)
            COUNT["touches"] = COUNT.get("touches", 0) + 1
            # how long the touch took to be delivered: the walk makes fewer of them on a runner where each is slow
            out = {"ok": r.returncode == 0, "ms": int((time.time() - t0) * 1000)}
            if r.returncode != 0:
                out["error"] = ((r.stderr or b"").decode("utf-8", "replace") or "idb said no")[-160:]
        except Exception as e:
            out = {"ok": False, "error": str(e)[:160]}
        flow.response = ok(json.dumps(out).encode("utf-8"), 200, "application/json; charset=utf-8")
        return
    if path == "/__nusafe/shell" and rq.method == "POST":
        # the app sent to the background (Settings comes to the front) and brought back (launching a running app only
        # brings it forward: nothing is restarted)
        c = cur()
        try:
            do = json.loads(rq.get_text() or "{}").get("do")
        except Exception:
            do = None
        udid = c.get("udid", "booted")
        try:
            if do == "background":
                subprocess.run(["xcrun", "simctl", "launch", udid, "com.apple.Preferences"], timeout=30, capture_output=True)
            elif do == "foreground":
                subprocess.run(["xcrun", "simctl", "launch", udid, os.environ.get("NUSAFE_BUNDLE", "")], timeout=30, capture_output=True)
        except Exception:
            pass
        flow.response = ok()
        return
    if rq.method == "GET" and path in ("/nu/first/topics", "/nu/first/rabbis") and os.path.isfile(os.path.join(FIRST, "topics.json")):
        try:
            if path.endswith("/topics"):
                body = open(os.path.join(FIRST, "topics.json"), "rb").read()
            else:
                by = json.load(open(os.path.join(FIRST, "rabbis.json"), encoding="utf-8"))
                asked = ",".join(sorted(t for t in (rq.query.get("topics", "") or "").split(",") if t))
                body = json.dumps(by.get(asked) or (by.get("*") if asked else by.get("")) or by.get("")).encode("utf-8")
            COUNT["first"] += 1
            flow.response = ok(body, 200, "application/json; charset=utf-8")
            return
        except Exception:
            pass
    if path == "/me/nu" and rq.method == "PATCH" and cur().get("pass") == "onboarding":
        # THE ONBOARDING'S SAVE is answered here: the server knows the walk's guest as a guest (the account is this
        # proxy's word), so its own answer says nothing about the build — and until "onboarded" was heard the proxy
        # went on saying the onboarding was due, which brought it back over the feed it had just opened
        body = rq.get_text() or ""
        if "onboarded" in body:
            DONE_OB["v"] = True
        COUNT["obSaves"] = COUNT.get("obSaves", 0) + 1
        flow.response = ok(b'{"weekly_goal_minutes":60,"onboarded_at":1,"picks":null,"onboarding_due":false}', 200, "application/json; charset=utf-8")
        return
    if path == "/me/nu" and rq.method == "PATCH" and cur().get("pass") == "main":
        try:
            said = json.loads(rq.get_text() or "{}").get("replayed")
        except Exception:
            said = None
        if said in ("milestone", "reminder"):
            REPLAYED.add(said)
            COUNT["replayed"] = COUNT.get("replayed", 0) + 1
            flow.response = ok(b"{}", 200, "application/json; charset=utf-8")
            return
    if re.match(r"^/sw(\.[^/]+)?\.js$", path):
        flow.response = ok(b"", 404)
        return
    if DIST and rq.method == "GET":
        doc = rq.headers.get("sec-fetch-dest", "") == "document" or path in ("/", "/index.html") or (rq.headers.get("sec-fetch-mode", "") == "navigate")
        build = doc or re.match(r"^/(assets|icons|fonts)/", path) or re.search(r"\.(webmanifest|png|svg|ico|woff2)$", path)
        if build:
            file = os.path.join(DIST, "index.html" if doc else path.lstrip("/"))
            if os.path.isfile(file):
                body = open(file, "rb").read()
                ext = os.path.splitext(file)[1]
                if doc:
                    body = inject(body.decode("utf-8")).encode("utf-8")
                COUNT["dist"] += 1
                flow.response = http.Response.make(200, body, {"Content-Type": TYPES.get(ext) or mimetypes.guess_type(file)[0] or "application/octet-stream", "Cache-Control": "no-store"})


def response(flow: http.HTTPFlow):
    rq, rs = flow.request, flow.response
    if rq.pretty_host != HOST or rs is None:
        return
    path = rq.path.split("?")[0]
    ctype = rs.headers.get("content-type", "")
    if "text/html" in ctype and rq.method == "GET" and rs.status_code == 200 and not path.startswith("/__nusafe"):
        try:
            rs.text = inject(rs.get_text())
        except Exception:
            pass
        return
    if "json" not in ctype:
        return
    c = cur()
    try:
        if path == "/me" and rq.method == "GET" and rs.status_code == 200:
            j = json.loads(rs.get_text())
            if isinstance(j, dict) and isinstance(j.get("user"), dict):
                j["user"]["new_ui"] = "on"
                if c.get("account"):
                    j["user"].update({"kind": "account", "email": "abie@example.com", "display_name": "Abie"})
                rs.text = json.dumps(j)
                COUNT["me"] += 1
        elif path == "/clips/nu-meta" and rq.method == "GET" and rs.status_code == 200:
            j = json.loads(rs.get_text())
            if isinstance(j, dict) and isinstance(j.get("clips"), dict):
                if TEXT and "text" not in j:
                    j["text"] = TEXT
                    j["v"] = str(j.get("v", "")) + ".t%d" % len(TEXT)
                if c.get("pass") in ("prime", "cases"):
                    # each case's topic is the item's own in this pass
                    for k in j["clips"]:
                        j["clips"][k][2] = -1
                    j["v"] = str(j.get("v", "")) + ".cases"
                rs.text = json.dumps(j)
        elif path == "/feed" and rq.method == "GET" and rs.status_code == 200 and c.get("pass") in ("prime", "cases"):
            # (the warm-up launch too: the app keeps the page it was served and opens on it again — the first walk on the
            # island met the real titles because no second /feed was ever asked)
            j = json.loads(rs.get_text())
            if isinstance(j, dict) and isinstance(j.get("items"), list):
                # each pass's own first seven: the warm-up used them up for the cases pass, whose app asked a new page
                # and met the real titles (the notch walk of 12-07)
                k = "n-" + str(c.get("pass"))
                for it in j["items"]:
                    if SERVED.get(k, 0) < len(CASES):
                        CASES[SERVED.get(k, 0)][1](it)
                        SERVED[k] = SERVED.get(k, 0) + 1
                rs.text = json.dumps(j)
        elif path == "/me/nu" and rq.method == "GET" and rs.status_code == 200 and c.get("pass") == "main":
            # THE WEEK'S ISLAND: the walk's guest is given a last week of 38 minutes. He learned nothing last week, and
            # a week of nothing has nothing to say — so since the server sends the week itself (12-07 23:14Z) his real
            # answer is 0 and the island never came (the SE walk of 12-08: "the island (week) did not come", nothing
            # waiting). A week the server does hold for him is left as it is.
            j = json.loads(rs.get_text())
            if isinstance(j, dict) and not j.get("last_week_minutes"):
                today = datetime.datetime.utcnow().date()
                sunday = today - datetime.timedelta(days=(today.weekday() + 1) % 7)
                j.update({"week_start": sunday.isoformat(), "last_week_minutes": 38, "best_week_before": {"this": 38, "last": 30}, "week_banner": None})
            if isinstance(j, dict):
                # THE ISLANDS: the milestone and the reminder asked for until each was shown (the week's follows them)
                ask = {k: True for k in ("milestone", "reminder") if k not in REPLAYED}
                if ask:
                    j["replay"] = ask
                    COUNT["replayAsked"] = COUNT.get("replayAsked", 0) + 1
                # the onboarding is its own pass (walked before this one): never here, whatever the server holds
                j["onboarding_due"] = False
                rs.text = json.dumps(j)
        elif path == "/me/nu" and rq.method == "GET" and rs.status_code == 200 and c.get("pass") in ("prime", "cases"):
            j = json.loads(rs.get_text())
            if isinstance(j, dict):
                j["onboarding_due"] = False
                rs.text = json.dumps(j)
        elif path == "/me/nu" and c.get("pass") == "onboarding":
            if rq.method == "PATCH":
                if rs.status_code == 200 and "onboarded" in (rq.get_text() or ""):
                    DONE_OB["v"] = True
            elif rq.method == "GET" and rs.status_code == 200 and not DONE_OB["v"]:
                j = json.loads(rs.get_text())
                j["onboarding_due"] = True
                rs.text = json.dumps(j)
    except Exception:
        pass


def done():
    with open(os.path.join(OUT, "safe-proxy-counts.json"), "w", encoding="utf-8") as f:
        json.dump(COUNT, f)
