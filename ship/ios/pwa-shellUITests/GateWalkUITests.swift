import XCTest

/// THE RELEASE GATE'S WALK (the owner, 2026-11-02: "NOTHING DEPLOYS WITHOUT PASSING IT"). The real shell on the iOS
/// Simulator, a cleared install, throttled 4G, every request pinned to the build being judged (ship/ios/gate-walk.sh
/// sets all of that up and runs one method a leg). The shell runs with -saGate: the page's REAL first-run path,
/// watched — what it put on screen, every clip's start, the route, the shell's own moments — in a host folder
/// (UITestHooks.gateScript / record). This test drives it like a person and polls that record instead of slow
/// accessibility queries on the feed. Every verdict is printed as `SA-GATE-CHECK {json}`, every moment as
/// `SA-GATE-MARK <ms>\t<what>\t<detail>`; scripts/gate/run.mjs reads both with what the server and the record say.
///
/// THE WALK IS A PERSON ON THE NEW INTERFACE (2026-12-16). Everybody has drawn app/src/nu/ since 2026-12-08, and since
/// 2026-11-12 a new device opens straight into the feed as a guest and signs in at the sheet that rises at the third
/// clip; until this rewrite the walk waited for a welcome screen nobody gets and judged an interface nobody draws. The
/// shell's watcher sets the one key that makes the run a person (`zerem.nu.person`), and posts the interface's own
/// handles — where each control can be pressed, the sign-in sheet, the onboarding, the island, the flame — so the legs
/// press and read by those. Only the notch leg keeps the old interface (`-saGateOldUi`): it is that interface's check.
final class GateWalkUITests: XCTestCase {
    static let appId = "com.scrollanytime.app"
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let env = ProcessInfo.processInfo.environment
    var dir: String { env["GATE_DIR"] ?? "/tmp/sa-gate" }
    var leg: String { env["GATE_LEG"] ?? "?" }
    var flags: [String] { (env["GATE_FLAGS"] ?? "").split(separator: " ").map(String.init).filter { !$0.isEmpty } }
    var shotN = 0

    /// the words whose first appearance the walk waits for (the app's own strings, copied verbatim)
    static let watch: [[String]] = [
        ["welcome", "Endless Torah."], ["email", "One email. No password."], ["checkEmail", "Check your email"],
        ["codeWrong", "That code is not right."], ["name", "What should we call you?"], ["rabbis", "o do you want to hear from?"],
        ["seder", "How much Torah a day?"], ["building", "Building your feed"], ["back", "Good to have you back"],
        ["tip1", "Swipe up for the next clip."], ["tip2", "Hold the right side to play faster."], ["tip3", "Tap Save to keep a clip."],
        ["allset", "You’re all set"], ["ask", "Want a reminder tomorrow?"], ["counts", "Today counts."],
        ["photos", "Saved to Photos"], ["offline", "You’re offline"], ["couldnt", "Couldn’t connect"],
        ["shellWall", "needs a connection for your first open"], ["parsha", "Parashat "],
        ["googleFail", "Google sign-in didn’t go through"], ["appleFail", "Apple sign-in didn’t go through"],
        ["myTorah", "Tap Save on any clip to keep it here."], ["milestone", "days of Torah in a row"],
        // THE SHABBAT LOCK’S SCREEN (2026-11-07)
        ["rest", "Scroll Anytime is resting."],
        // THE WALK IS A PERSON ON THE NEW INTERFACE (2026-12-16): the sign-in sheet at the third clip, the new account's
        // onboarding, the reminder and the milestone as islands
        ["wallTitle", "Sign in to keep scrolling"], ["askNu", "Remind you tomorrow?"], ["milestoneNu", "DAYS OF TORAH IN A ROW"],
        ["obWelcome", "Two quick picks and your feed is yours."], ["obTopics", "Tap the ones you want."], ["obRabbis", "Now follow a few rabbis"],
        ["obReady", "Your feed is ready"],
    ]
    static var watchJSON: String {
        String(data: (try? JSONSerialization.data(withJSONObject: watch)) ?? Data("[]".utf8), encoding: .utf8) ?? "[]"
    }

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    // MARK: the record

    func now() -> Double { (Date().timeIntervalSince1970 * 1000).rounded() }

    func check(_ name: String, _ pass: Bool, _ detail: String = "") {
        let o: [String: Any] = ["name": name, "pass": pass, "detail": String(detail.prefix(1400)), "leg": leg]
        if let d = try? JSONSerialization.data(withJSONObject: o), let s = String(data: d, encoding: .utf8) { print("SA-GATE-CHECK \(s)") }
    }

    func mark(_ what: String, _ detail: String = "") {
        print("SA-GATE-MARK \(Int(now()))\t\(what)\t\(detail.replacingOccurrences(of: "\n", with: " ").prefix(600))")
    }

    func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shotN += 1
        a.name = String(format: "%02d %@", shotN, name)
        a.lifetime = .keepAlways
        add(a)
    }

    func state() -> [String: Any] {
        guard let d = FileManager.default.contents(atPath: "\(dir)/state.json"),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return [:] }
        return o
    }

    func num(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }
    /// the first clip's first moving frame (its [load] line) or a <video> seen playing, whichever came first; 0 = not yet
    func firstPlay() -> Double {
        let s = state()
        return [num(s["firstLoadAt"]), num(s["firstPlayingAt"])].compactMap { $0 }.filter { $0 > 0 }.min() ?? 0
    }
    /// when the app's own code started (the shell's launch moment): the test runner's launch takes up to a minute on a
    /// fresh install before the app exists at all, and that is the harness, never the app
    func appStart(_ fallback: Double) -> Double { num(state()["launchAt"]) ?? fallback }
    func seen(_ k: String) -> Double? { num((state()["seen"] as? [String: Any])?[k]) }
    func route() -> String { state()["route"] as? String ?? "" }
    func loads() -> Int { Int(num(state()["loads"]) ?? 0) }
    func streakText() -> String { state()["streak"] as? String ?? "" }

    @discardableResult
    func waitFor(_ timeout: TimeInterval, every: TimeInterval = 0.2, _ ok: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if ok() { return true }
            Thread.sleep(forTimeInterval: every)
        } while Date() < deadline
        return ok()
    }

    func waitSeen(_ k: String, _ timeout: TimeInterval) -> Double? {
        var t: Double?
        waitFor(timeout) { t = seen(k); return t != nil }
        return t
    }

    func waitRoute(_ timeout: TimeInterval, _ want: (String) -> Bool) -> String {
        var r = ""
        waitFor(timeout) { r = route(); return want(r) }
        return r
    }

    // MARK: the app

    /// the launch: the record's state is cleared first (its events stay), the moment before is marked
    @discardableResult
    func launch(_ extra: [String] = []) -> (XCUIApplication, Double) {
        try? FileManager.default.removeItem(atPath: "\(dir)/state.json")
        let app = XCUIApplication(bundleIdentifier: Self.appId)
        let proxy = (env["GATE_PROXY"] ?? "").isEmpty ? [] : ["-saGateProxy", env["GATE_PROXY"]!]
        app.launchArguments = ["-saGate", "-saGateDir", dir, "-saGateWatch", Self.watchJSON] + proxy + flags + extra
        let t = now()
        mark("launch", leg)
        app.launch()
        return (app, t)
    }

    /// an element by its accessibility label (exact, or how it starts), the first one a finger could hit
    func find(_ app: XCUIApplication, _ label: String, begins: Bool = false, type: XCUIElement.ElementType = .any, timeout: TimeInterval = 15) -> XCUIElement? {
        let pred = begins ? NSPredicate(format: "label BEGINSWITH %@", label) : NSPredicate(format: "label == %@", label)
        let q = (type == .any ? app.descendants(matching: .any) : app.descendants(matching: type)).matching(pred)
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            let first = q.firstMatch
            if first.exists {
                if first.isHittable { return first }
                if let e = q.allElementsBoundByIndex.first(where: { $0.exists && $0.isHittable }) { return e }
            }
            Thread.sleep(forTimeInterval: 0.4)
        } while Date() < deadline
        return nil
    }

    @discardableResult
    func tap(_ app: XCUIApplication, _ label: String, begins: Bool = false, type: XCUIElement.ElementType = .any, timeout: TimeInterval = 15) -> Bool {
        guard let e = find(app, label, begins: begins, type: type, timeout: timeout) else {
            mark("not-found", label)
            return false
        }
        e.tap()
        return true
    }

    func point(_ app: XCUIApplication, _ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
    }

    /// the walk's swipe: from the middle of the picture, clear of every control. On the new interface the rabbi's name is
    /// a button low on the left (where this swipe began until 2026-12-16, at 0.42 × 0.78), and a touch that starts on a
    /// control ends the new person's tips for good (app/src/feed/tips/TipsLayer.tsx); a swipe on the picture is the gesture.
    func swipeUp(_ app: XCUIApplication) {
        point(app, 0.45, 0.6).press(forDuration: 0.02, thenDragTo: point(app, 0.45, 0.08), withVelocity: .fast, thenHoldForDuration: 0)
    }

    /// a swipe that starts where a thumb does — any height of the screen (0 top, 1 bottom), 0.7 of the screen upward
    func swipeUp(_ app: XCUIApplication, from y: CGFloat) {
        point(app, 0.5, y).press(forDuration: 0.02, thenDragTo: point(app, 0.5, max(0.08, y - 0.7)), withVelocity: .fast, thenHoldForDuration: 0)
    }

    /// the feed's scroll index as the watcher posts it (SaveToPhotos.swift gateScript 'index'), -1 before the feed
    func index() -> Int { Int(num(state()["index"]) ?? -1) }

    /// a tap at an element's centre, read ONCE: the feed's accessibility tree is slow to query again
    func tapAt(_ app: XCUIApplication, _ frame: CGRect) {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
    }

    /// the walk must never meet an offline page while it is online
    func noWall(_ where_: String) {
        let s = state()
        let wall = (num(s["wall"]) ?? 0) > 0 || (s["seen"] as? [String: Any])?["offline"] != nil || (s["seen"] as? [String: Any])?["shellWall"] != nil
        check("the offline wall never appears while online", !wall, wall ? "an offline page showed (\(where_))" : "none (\(where_))")
    }

    /// the page's OWN requests reach the build being judged: its /version, read by the watcher at document start.
    /// curl's check through the proxy said "pinned" on 11-03 while every one of the app's connections went around it.
    func pinCheck() {
        let want = env["GATE_SHA"] ?? ""
        guard !want.isEmpty else { return }
        var got = ""
        waitFor(30) { got = state()["build"] as? String ?? ""; return !got.isEmpty }
        check("the app's own requests reach the build being judged", got == want,
              got.isEmpty ? "the page never read its /version (30 s)" : got == want ? "the page's /version answers \(want.prefix(8))" : "the page's /version answers \(got.prefix(8)), not \(want.prefix(8))")
    }

    /// signed in = the feed plays, the session is an ACCOUNT's (the page's own stored session, read by the watcher), and
    /// neither the old welcome nor the sign-in sheet comes. Since 2026-11-12 a device with no account still plays the
    /// feed — as a guest — so "the feed played" alone no longer says anyone is signed in.
    func signedInFeed(_ app: XCUIApplication, _ name: String, _ t0: Double) {
        pinCheck()
        // a clip moving — or the sign-in sheet, which only a guest is shown: the wait ends there and says so
        waitFor(90) { firstPlay() > 0 || wallUp() }
        let playing = firstPlay() > 0
        let welcome = seen("welcome")
        let at = firstPlay()
        // the session is restored before the first clip (the Keychain, the cookie); a slow restore is given its time
        let account = playing && waitFor(20) { who() == "account" }
        let sheet = wallUp()
        shot("\(leg)-feed")
        let whoNow: String = who().isEmpty ? "nobody" : "a \(who())"
        let why: String
        if !playing && sheet {
            why = "the sign-in sheet rose before a clip played: the feed is \(whoNow)'s, the account is gone from this device"
        } else if !playing {
            why = "the feed never played (90 s; the session: \(whoNow)); route \(route())"
        } else if welcome != nil {
            why = "the sign-in screen came back"
        } else if !account {
            why = "the feed played, but as \(whoNow): the account is gone from this device"
        } else if sheet {
            why = "the sign-in sheet rose over the feed"
        } else {
            why = "the feed played \(Int(at - appStart(t0))) ms after the app started, the session is the account's, nothing asked"
        }
        check(name, playing && welcome == nil && account && !sheet, why)
    }

    // MARK: the new interface's handles (the watcher's own readings: SaveToPhotos.swift gateScript, 2026-12-16)
    //
    // The walk is a person on the new interface (app/src/nu/). Its controls are pressed where the watcher says a finger
    // would land on them — `rects`: name → [x, y, w, h, press x, press y] in the page's points, given only once the
    // control has stood still — and its state is read from the same record. The feed's accessibility tree takes seconds
    // a query; labels stay the fallback, and what only XCUITest can see (the system's sheets, Safari) stays XCUITest's.

    func nuOn() -> Bool { (num(state()["nu"]) ?? 0) == 1 }
    /// "account", "guest", or "" before the page has a session
    func who() -> String { state()["who"] as? String ?? "" }
    /// the sign-in sheet at the third clip (html[data-wall]) — never `wall`, which is the offline page
    func wallUp() -> Bool { (num(state()["signinWall"]) ?? 0) == 1 }
    func wallStep() -> String { state()["wallStep"] as? String ?? "" }
    func wallTyped() -> Int { Int(num(state()["wallTyped"]) ?? 0) }
    func wallError() -> String { state()["wallError"] as? String ?? "" }
    /// the new account's onboarding ("Set up your feed")
    func obUp() -> Bool { (num(state()["ob"]) ?? 0) == 1 }
    func playingNow() -> Bool { (num(state()["playing"]) ?? 0) == 1 }
    /// the Save of the clip in view reads pressed
    func savedNow() -> Bool { (num(state()["saved"]) ?? 0) == 1 }
    func islandNow() -> String { state()["island"] as? String ?? "" }
    /// the flame's number ("12 days in a row. Open My Torah"); nil while it carries none
    func flameN() -> Int? {
        let s = streakText()
        guard s.contains("in a row"), let first = s.split(separator: " ").first else { return nil }
        return Int(first)
    }

    func rect(_ name: String) -> [Double]? {
        guard let r = (state()["rects"] as? [String: Any])?[name] as? [Any] else { return nil }
        let v = r.compactMap { num($0) }
        return v.count >= 6 ? v : nil
    }

    func waitRect(_ name: String, _ timeout: TimeInterval) -> [Double]? {
        var r: [Double]?
        waitFor(timeout) { r = rect(name); return r != nil }
        return r
    }

    /// where the page's (0, 0) is on the screen: the web view's corner, read once
    var webOrigin: CGPoint?
    func origin(_ app: XCUIApplication) -> CGPoint {
        if let o = webOrigin { return o }
        let w = app.webViews.firstMatch
        let o = w.exists ? w.frame.origin : .zero
        webOrigin = o
        mark("web-origin", "\(Int(o.x)),\(Int(o.y))")
        return o
    }

    /// a tap where the watcher says a finger lands on that control; false when the control never stood there
    @discardableResult
    func press(_ app: XCUIApplication, _ name: String, _ timeout: TimeInterval = 8) -> Bool {
        guard let r = waitRect(name, timeout) else {
            mark("no-handle", "\(name) (route \(route()))")
            return false
        }
        let o = origin(app)
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: o.x + CGFloat(r[4]), dy: o.y + CGFloat(r[5]))).tap()
        return true
    }

    /// a tab of the bar by its handle, by its label when the handle is not there
    @discardableResult
    func openTab(_ app: XCUIApplication, _ id: String, _ label: String) -> Bool {
        if press(app, "tab-\(id)", 6) { return true }
        return tap(app, label, type: .button, timeout: 8)
    }

    /// a sheet of the new interface (Share, a rabbi's, My Torah's saved clips) is up when one of its rows can be pressed
    func sheetRows() -> [String] {
        var rows = ["share-copy", "share-whatsapp", "share-keep", "see-all"].filter { rect($0) != nil }
        if route().hasPrefix("/saves") && rect("saved-clip") != nil { rows.append("saved-clip") }
        return rows
    }

    /// closed the way a person closes it: a tap above it, on the dimmed page; its own Close after two of those
    func closeNuSheet(_ app: XCUIApplication) {
        for i in 0..<3 {
            let rows = sheetRows()
            if rows.isEmpty { return }
            mark("sheet-closed", "\(i + 1): \(rows.joined(separator: ","))")
            if i < 2 { point(app, 0.5, 0.1).tap() } else if !press(app, "sheet-close", 2) { tap(app, "Close", type: .button, timeout: 3) }
            waitFor(3) { sheetRows().isEmpty }
            Thread.sleep(forTimeInterval: 0.6)
        }
    }

    /// NOTHING OVER THE FEED (2026-12-16; the walk of 12-10 swiped under the reminder card and read "STUCK"): a system
    /// alert, the onboarding, a sheet, a Moment's card are closed as a person closes them, and an island is given its
    /// five seconds to fold, before a step that needs the feed itself.
    func uncover(_ app: XCUIApplication, _ where_: String) {
        if springboard.alerts.firstMatch.exists { dismissAlerts(app) }
        if obUp() { _ = passOnboarding(app, wait: 0) }
        closeNuSheet(app)
        // the tab bar is the sign: a Moment's card takes it away, an island and a tip do not
        if !wallUp() && rect("tab-feed") == nil && waitRect("tab-feed", 3) == nil {
            for l in ["Not now", "Keep going", "Close", "Done", "Dismiss"] where tap(app, l, type: .button, timeout: 1) {
                mark("moment-closed", "\(where_): \(l)")
                Thread.sleep(forTimeInterval: 1.0)
                break
            }
        }
        if !islandNow().isEmpty {
            mark("island-up", "\(where_): \(islandNow())")
            waitFor(8) { islandNow().isEmpty }
        }
    }

    /// swipes until the sign-in sheet rises (a guest: clips 1, 2 and 3 are free)
    func reachWall(_ app: XCUIApplication) -> Bool {
        var n = 0
        while !wallUp() && n < 6 {
            n += 1
            swipeUp(app)
            waitFor(4) { wallUp() }
        }
        mark("signin-sheet", "\(wallUp())\t\(index())\t\(n)")
        return wallUp()
    }

    /// THE EMAIL CODE AT THE SHEET: "Continue with email" → the address → "Email me a sign-in link" → the code. Signed in
    /// = the sheet is gone and the page's session is an account's.
    func emailSignInAtSheet(_ app: XCUIApplication, _ email: String, _ code: String) -> (Bool, String) {
        if springboard.alerts.firstMatch.exists { dismissAlerts(app) }
        let onEmail = { () -> Bool in self.wallStep() == "email" || (self.wallStep().isEmpty && self.seen("email") != nil) }
        let onCode = { () -> Bool in self.wallStep() == "code" || (self.wallStep().isEmpty && self.seen("checkEmail") != nil) }
        if !onEmail() && !onCode() {
            if !press(app, "wall-email", 12) { tap(app, "Continue with email", timeout: 10) }
            if !waitFor(10, onEmail) {
                // a tap that landed on something over the button: the alerts go, and the button once more
                dismissAlerts(app)
                if !press(app, "wall-email", 5) { tap(app, "Continue with email", timeout: 10) }
            }
        }
        guard onCode() || waitFor(15, onEmail) else {
            shot("email-no-step")
            return (false, "the sheet's email step never opened (its step: \(wallStep().isEmpty ? "?" : wallStep()))")
        }
        if !onCode() {
            // the address, typed into the sheet's own field; Return sends it (the field's own key handler)
            var typed = false
            if press(app, "wall-field", 10), app.keyboards.firstMatch.waitForExistence(timeout: 10) {
                app.typeText(email)
                typed = waitFor(5) { wallTyped() == email.count }
            }
            if !typed {
                let field = app.textFields.matching(NSPredicate(format: "placeholderValue == %@", "you@example.com")).firstMatch
                guard field.waitForExistence(timeout: 20) else { return (false, "no email field on the sheet") }
                field.tap()
                let had = wallTyped()
                if had > 0 { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: had)) }
                field.typeText(email)
                mark("email-typed", "by the field's label (\(had) characters cleared first)")
            }
            keyboardTipOut()
            shot("email")
            app.typeText("\n")
            if !waitFor(8, onCode) && !onCode() {
                if !press(app, "wall-send", 5) { tap(app, "Email me a sign-in link", timeout: 10) }
            }
        }
        guard waitFor(30, onCode) else {
            shot("email-not-sent")
            return (false, "the code step never came\(wallError().isEmpty ? " (the send failed?)" : ": “\(wallError())”")")
        }
        // the code: the field takes the keyboard itself; pressed when it has not
        if !app.keyboards.firstMatch.waitForExistence(timeout: 4) {
            if !press(app, "wall-code", 6) {
                let otp = app.textFields["Six-digit code"]
                if otp.waitForExistence(timeout: 10) { otp.tap() }
            }
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 6)
        }
        let wrongBefore = seen("codeWrong")
        app.typeText(code)
        shot("code")
        waitFor(45) { (!wallUp() && who() == "account") || seen("codeWrong") != wrongBefore }
        let ok = !wallUp() && who() == "account"
        return (ok, ok ? "the code was accepted at the sheet: the sheet went, the session is the account's, the feed is on clip \(index() + 1)"
                    : seen("codeWrong") != wrongBefore ? "the code was refused (“\(wallError())”)"
                    : "nothing after the code in 45 s (the sheet \(wallUp() ? "still up" : "down"), the session \(who().isEmpty ? "nobody's" : "a \(who())'s")\(wallError().isEmpty ? "" : ", “\(wallError())”"))")
    }

    /// THE NEW ACCOUNT'S ONBOARDING ("Set up your feed"), the short way: its welcome goes by itself, each of the two
    /// picks has a Skip, "Your feed is ready" goes by itself. Returns (shown, gone, presses on Skip).
    func passOnboarding(_ app: XCUIApplication, wait: TimeInterval) -> (Bool, Bool, Int) {
        guard waitFor(wait, { obUp() }) else { return (false, true, 0) }
        shot("onboarding")
        var presses = 0
        let deadline = Date().addingTimeInterval(75)
        while obUp() && Date() < deadline {
            if waitRect("ob-skip", 5) != nil {
                press(app, "ob-skip", 1)
                presses += 1
                Thread.sleep(forTimeInterval: 1.6)
            } else if obUp(), presses < 2, tap(app, "Skip", type: .button, timeout: 3) {
                presses += 1
                mark("ob-skip", "by its label")
                Thread.sleep(forTimeInterval: 1.6)
            } else {
                Thread.sleep(forTimeInterval: 1.0)
            }
            if presses >= 8 { break }
        }
        waitFor(15) { !obUp() }
        shot("onboarding-end")
        mark("onboarding", "\(!obUp())\t\(presses)")
        return (true, !obUp(), presses)
    }

    // MARK: THE LEGS

    /// keychain reset, app deleted and installed: everything a new person does, AS PEOPLE GET IT (the owner, 2026-11-12:
    /// "sign-in is required at the third clip"; the new interface, 2026-12-08) — the feed first, as a guest, the three
    /// tips on its first clips, the sign-in sheet at the third, the hand-offs and the email code AT THAT SHEET, the new
    /// account's two-pick onboarding, and then the sixty, the counting clip, the reminder island and Save.
    func testNewPerson() throws {
        let email = env["GATE_EMAIL"] ?? ""
        let code = env["GATE_CODE"] ?? ""
        let (app, t0) = launch()

        // 1 · THE FEED, AS A GUEST: a new device opens straight into the feed, nothing asked first.
        // The test runner's own cost of starting the app is marked as soon as the shell says it started: gate-walk.sh's
        // fit watch reads it in the leg's first minute (the first check below can come a minute later on a slow VM).
        let started = waitFor(90) { state()["launchAt"] != nil }
        let start = appStart(t0)
        if started { mark("runner-start", "\(Int(start - t0))") }
        let runner = "the test runner took \(Int(start - t0)) ms to start it"
        let feedCame = waitFor(120) { index() >= 0 && who() == "guest" }
        let feedAt = Date().timeIntervalSince1970 * 1000
        waitFor(6) { nuOn() }
        shot("first-open")
        let asGuest = feedCame && nuOn() && !wallUp() && !obUp() && seen("welcome") == nil
        let whoNow: String = who().isEmpty ? "none" : who()
        let faceNow: String = nuOn() ? "the new one" : "THE OLD ONE"
        let sheetNow: String = wallUp() ? "UP before a clip was watched" : "not up"
        let obNow: String = obUp() ? "; AN ONBOARDING IS UP" : ""
        let guestWhy: String = feedCame
            ? "the feed came \(Int(feedAt - start)) ms after the app started; the interface: \(faceNow); the session: \(whoNow); the sign-in sheet: \(sheetNow)\(obNow)"
            : "no feed in 120 s (the session: \(whoNow); route \(route()))"
        check("a new device opens on the new interface as a guest, nothing asked first", asGuest, guestWhy)
        noWall("first open")
        pinCheck()

        // 1b · THE FIRST CLIP, UNTOUCHED: a clip moving, or the sign-in sheet, whichever comes first.
        // THE RUNNER'S FIRST MEDIA LOAD CAN OUTLAST THE THREE FREE CLIPS (2026-12-16, read in every record since 12-05):
        // GitHub's VM takes 15 to 40 s for a web process's first decode, the app passes a clip that never loaded at its
        // 15 s first-load cap, and the sheet rises at the third — on 12-09's and 12-10's healthy runners the old walk's
        // guest reached it with no clip played, as three runners of this walk did. That is the VM's, and the walk goes on
        // either way: it signs in at the sheet and the feed must then play (6 below). run.mjs judges the first clip's
        // time when one moved before the sheet, and writes a NOT RUN row, its reading said, when none did.
        let moved = waitFor(150) { firstPlay() > 0 || wallUp() }
        let played = firstPlay() > 0
        let firstMs = played ? Int(firstPlay() - start) : -1
        let sheetS = Int((Date().timeIntervalSince1970 * 1000 - feedAt) / 1000)
        mark("first-clip", "\(firstMs)\t\(Int(start - t0))\t\(played ? "played" : wallUp() ? "sheet" : "nothing")\t\(index())")
        let firstWhy: String
        if played {
            firstWhy = "the first clip moved \(firstMs) ms after the app started (\(runner))"
        } else if wallUp() {
            firstWhy = "no clip moved before the sign-in sheet: the app passed the free clips unplayed and the sheet rose on clip \(index() + 1), \(sheetS) s after the feed appeared (\(runner))"
        } else {
            firstWhy = "no clip played and no sign-in sheet in 150 s (route \(route()); \(runner))"
        }
        check("a fresh install plays its first clip in under 4 s", played && firstMs < 4000, firstWhy)
        guard moved else {
            // the words run.mjs reads for a VM that plays nothing ("no clip played within 60 s"): walked again on another
            let feedWord: String = feedCame ? "the feed was up" : "no feed"
            check("the onboarding ends on the playing feed", false, "no clip played within 60 s of the first open and no sign-in sheet came (\(feedWord); route \(route()))")
            return
        }

        // 2 · THE THREE TIPS, on the guest's first clips: swipe, hold the right side, tap Save.
        // Every touch here is on the video (TipsLayer: a press on any other control ends the tips for good), so the
        // swipes start mid-screen, clear of the rabbi's name, and Save is pressed by its own handle. A lesson the feed
        // already gave (a clip the app passed is the swipe's) is not given twice, and nothing is pressed under the sheet.
        let tip1 = wallUp() ? seen("tip1") : waitSeen("tip1", 25)
        shot("tip-1")
        if tip1 != nil && seen("tip2") == nil && !wallUp() { swipeUp(app) }
        let tip2 = wallUp() ? seen("tip2") : waitSeen("tip2", 15)
        shot("tip-2")
        // THE HOLD ON A PLAYING CLIP (deploy20, 2026-11-08): 2x lands only once a clip moves, and the lesson counts half
        // a second of it. The hold is on clip 2 — the third tip waits for the NEXT clip to start, and after clip 3 comes
        // the sign-in sheet — so a hold that found the clip still loading is held again on the same clip.
        if tip2 != nil && seen("tip3") == nil && !wallUp() {
            let playing = waitFor(12) { playingNow() || wallUp() } && playingNow()
            mark("tip2-hold", "1\t\(playing ? "playing" : "not playing")")
            if !wallUp() {
                // CLEAR OF EVERY CONTROL (deploy23, 2026-11-08): the 2x zone is x > 0.6; the clip's buttons sit lower
                point(app, 0.75, 0.35).press(forDuration: 1.3)
                Thread.sleep(forTimeInterval: 0.6)
            }
            if !playing, waitFor(10, { playingNow() || wallUp() }), playingNow(), !wallUp() {
                mark("tip2-hold", "2\tplaying")
                point(app, 0.75, 0.35).press(forDuration: 1.3)
                Thread.sleep(forTimeInterval: 0.6)
            }
            if index() < 2 && !wallUp() && seen("tip3") == nil { swipeUp(app) }
        }
        let tip3 = wallUp() ? seen("tip3") : waitSeen("tip3", 15)
        shot("tip-3")
        var tipSave = false
        if tip3 != nil && !wallUp() {
            press(app, "save", 10)
            tipSave = waitFor(6) { savedNow() }
        }
        let allSet = wallUp() ? seen("allset") : waitSeen("allset", 10)
        shot("tips-done")
        // the sheet came before the lessons could be given on a moving clip: the VM's first media load again (1b)
        let cutShort = wallUp() && !(tip1 != nil && tip2 != nil && tip3 != nil)
        let cutWhy: String = !cutShort ? "" : played ? "; cut short by the sign-in sheet" : "; cut short by the sign-in sheet before any clip moved"
        check("the three onboarding tips show", tip1 != nil && tip2 != nil && tip3 != nil,
              "tip 1 \(tip1 != nil ? "shown" : "MISSING"), tip 2 \(tip2 != nil ? "shown" : "MISSING"), tip 3 \(tip3 != nil ? "shown" : "MISSING"), all set \(allSet != nil ? "shown" : "not seen"); the Save the third tip asks for \(tip3 == nil ? "was never asked" : tipSave ? "took" : "did not take")\(cutWhy)")
        Thread.sleep(forTimeInterval: 1.5)

        // 3 · THE SIGN-IN SHEET AT THE THIRD CLIP: clips 1, 2 and 3 are free; a swipe past the third raises the sheet
        // (or the third's own end does), and it stays — no tap beside it and no swipe passes it.
        let earlyWall = wallUp() && index() < 2
        var swipesToWall = 0
        while !wallUp() && swipesToWall < 6 {
            swipesToWall += 1
            swipeUp(app)
            waitFor(3, { wallUp() })
        }
        let wallAt = index()
        let wallTitle = waitSeen("wallTitle", 6) != nil
        shot("signin-sheet")
        mark("signin-sheet", "\(wallUp())\t\(wallAt)\t\(swipesToWall)")
        point(app, 0.5, 0.08).tap()
        Thread.sleep(forTimeInterval: 0.8)
        point(app, 0.5, 0.3).press(forDuration: 0.02, thenDragTo: point(app, 0.5, 0.05), withVelocity: .fast, thenHoldForDuration: 0)
        Thread.sleep(forTimeInterval: 1.5)
        let held = wallUp() && index() == wallAt
        let sheetOK = wallUp() && !earlyWall && wallAt == 2 && wallTitle && held
        check("the sign-in sheet rises at the third clip and stays until sign-in", sheetOK,
              !wallUp() && !held ? "no sign-in sheet after \(swipesToWall) swipes past the tips (the feed is on clip \(index() + 1))"
              : "the sheet rose on clip \(wallAt + 1)\(earlyWall ? " — BEFORE the third" : "") after \(swipesToWall) swipe\(swipesToWall == 1 ? "" : "s")\(wallTitle ? ", “Sign in to keep scrolling”" : ", its title never read"); a tap beside it and a swipe: \(held ? "it stayed, the feed still on clip \(wallAt + 1)" : "IT WENT (the sheet \(wallUp() ? "up" : "down"), clip \(index() + 1))")")
        guard wallUp() else {
            check("sign in with email", false, "the sign-in sheet is not up: there is nowhere to sign in on the feed")
            check("the onboarding ends on the playing feed", false, "the walk never signed in (no sign-in sheet; route \(route()))")
            noWall("sign-in sheet")
            return
        }

        // 4 · GOOGLE AND APPLE, from the sheet: the system's own sheet opens, and closing it comes back to the card
        googleHandoff(app)
        appleHandoff(app)

        // 5 · EMAIL, through the sheet's real email step: the code typed, the sheet goes, the session is the account's
        var signedIn = false
        if email.isEmpty || code.isEmpty {
            check("sign in with email", false, "this build has no gate address to sign in with (the run's marker named none)")
        } else {
            let (ok, why) = emailSignInAtSheet(app, email, code)
            signedIn = ok
            check("sign in with email", ok, why)
        }
        mark("signed-in", "\(signedIn)\t\(streakText())")
        guard signedIn else {
            check("the onboarding ends on the playing feed", false, "the walk never signed in (route \(route()))")
            noWall("sign-in")
            return
        }

        // 6 · THE NEW ACCOUNT'S ONBOARDING ("Set up your feed": two quick picks), passed the short way — Skip, Skip —
        // and the feed plays on under it, from the fourth clip
        let (obShown, obGone, obPresses) = passOnboarding(app, wait: 20)
        let feedUp = obGone && waitFor(60) { playingNow() && !wallUp() && !obUp() }
        shot("feed")
        check("the onboarding ends on the playing feed", obShown && feedUp,
              !obGone ? "the onboarding never left (\(obPresses) presses on Skip in 75 s; route \(route()))"
              : !feedUp ? "no clip played within 60 s of the onboarding (route \(route()))"
              : obShown ? "the new account was shown “Set up your feed”, skipped in \(obPresses) press\(obPresses == 1 ? "" : "es"); the feed plays on clip \(index() + 1), route \(route())"
              : "the feed plays, but the new account was never shown its onboarding (20 s after the sign-in)")
        guard feedUp else { noWall("onboarding"); return }
        Thread.sleep(forTimeInterval: 1.5)

        // 6b · FIVE SWIPES FROM WHERE A THUMB STARTS (incident 2026-11-08, content/incidents/2026-11-08-first-swipe.md): the
        // band above the tab bar carried the seek bar's `touch-action: none` and ate every swipe that began on it.
        // Five swipes from five heights of the screen, the band included (0.86); each must move the feed to the next clip
        // within 3 s (the index the watcher posts). run.mjs judges the sixty's first five clips as distinct beside this.
        // NOTHING OVER THE FEED FIRST (2026-12-16): the walk of 12-10 swiped under the reminder card and read "STUCK".
        uncover(app, "five swipes")
        var swipeNotes: [String] = []
        var swipesMoved = 0
        for (k, y) in [0.6, 0.72, 0.8, 0.86, 0.5].enumerated() {
            let i0 = index()
            swipeUp(app, from: CGFloat(y))
            let moved = waitFor(3) { index() > i0 }
            if moved { swipesMoved += 1 }
            swipeNotes.append("\(k + 1) from \(Int(y * 100)) % down: \(moved ? "moved \(i0)→\(index())" : "STUCK at \(i0)")")
            Thread.sleep(forTimeInterval: 1.2)
        }
        shot("five-swipes")
        check("five swipes from five heights, the seek-bar band too, each move the feed", swipesMoved == 5, swipeNotes.joined(separator: " · "))

        // 7 · SIXTY CLIPS: a flick each (2.4 s: a quick look, never a counted watch)
        let before = loads()
        mark("scroll-start", "\(before)")
        var stuck = 0
        var i = 0
        while loads() - before < 60 && i < 80 {
            i += 1
            var n0 = loads() // a card that ate the swipe moves it (the sampled dwell below)
            swipeUp(app)
            // THE RUNNER'S SAMPLE (2026-11-06): on GitHub's 2-core VM nothing paints inside the flick, so every tenth clip
            // is given GATE_SAMPLE_DWELL_S to move — scripts/gate/run.mjs judges those against the runner's ceiling; the
            // rest stay the 2.4 s flick. A sampled clip is given the dwell to MOVE, then flicked like the rest.
            let dwell = Double(env["GATE_SAMPLE_DWELL_S"] ?? "") ?? 0
            if dwell > 0 && i % 10 == 1 {
                // A CARD OVER THE FEED IS CLOSED FIRST (deploy22, run 202611090241): the clip under a card does not load
                // (the app's own rule: nothing is passed behind a sheet). Under the new interface the reminder and the
                // milestone are an island that covers nothing; a Seder or Session Moment still takes the screen, and it
                // takes the tab bar away — so the labels are looked for only when the bar is gone.
                if rect("tab-feed") == nil && !wallUp() && waitRect("tab-feed", 2) == nil {
                    var cardLabel: String? = nil
                    for l in ["Keep going", "Not now", "Close", "Done", "Dismiss"] where find(app, l, type: .button, timeout: 1) != nil { cardLabel = l; break }
                    if let l = cardLabel, let moment = find(app, l, type: .button, timeout: 1) {
                        mark("moment-closed", "sample \(i): \(l)")
                        moment.tap()
                        Thread.sleep(forTimeInterval: 1.0)
                        // the card ate the swipe: swipe again, as a person does once it is gone, and sample that clip
                        n0 = loads()
                        swipeUp(app)
                    }
                }
                // THE SAMPLE IS MARKED (deploy17, 2026-11-07): the judge reads the dwell from this mark — how long the
                // person waited for a moving picture
                mark("sample", "\(i)\t\(n0)")
                let moved = waitFor(dwell) { loads() > n0 && !((state()["lastLoad"] as? String ?? "").contains(" left ")) }
                mark("sample-end", "\(i)\t\(moved ? "moved" : "none")\t\(loads())")
                // a card that came up DURING the dwell covered the clip the whole time: the judge reads this mark and
                // leaves the dwell out; the card is closed as a person closes it
                if !moved && rect("tab-feed") == nil && !wallUp() {
                    for l in ["Not now", "Keep going", "Close", "Done", "Dismiss"] where tap(app, l, timeout: 1) {
                        mark("sample-covered", "\(i)\t\(l)")
                        break
                    }
                }
                Thread.sleep(forTimeInterval: 1.0)
            } else { Thread.sleep(forTimeInterval: 2.4) }
            if loads() == n0 { stuck += 1 } else { stuck = 0 }
            if i == 1 || i == 30 || i == 60 { shot("clip-\(i)") }
            if stuck >= 4 {
                shot("scroll-stuck-\(i)")
                mark("scroll-stuck", "at swipe \(i), route \(route()), the sign-in sheet \(wallUp() ? "UP" : "down"), the onboarding \(obUp() ? "UP" : "down")")
                // something is over the feed (a sheet, a Moment): closed the way a person would
                if obUp() { _ = passOnboarding(app, wait: 0) }
                closeNuSheet(app)
                for l in ["Not now", "Keep going", "Close", "Done", "Dismiss"] where tap(app, l, timeout: 1) {
                    mark("moment-closed", "stuck at swipe \(i): \(l)")
                    break
                }
                stuck = 0
            }
        }
        mark("scroll-end", "\(loads())")
        let scrolled = loads() - before
        check("sixty clips scroll", scrolled >= 60, "\(scrolled) clips started or were left in \(i) swipes")
        let askEarly = seen("askNu")
        noWall("sixty clips")

        // 8 · THE COUNTING CLIP: one clip watched a minute (it loops), then left — the flame's number rises: today counts.
        // (The flame is the streak under the new interface: "12 days in a row. Open My Torah"; it takes the watch
        // report's answer, which comes once the clip is left.)
        uncover(app, "counting clip")
        let flame0 = flameN()
        mark("count-start", streakText())
        Thread.sleep(forTimeInterval: 66)
        swipeUp(app)
        mark("count-left", streakText())
        let counted = waitFor(25) { (flameN() ?? 0) > (flame0 ?? 0) }
        mark("counted", streakText())

        // 9 · THE REMINDER ASK: an island at the top of the feed ("Day N. Remind you tomorrow?") — on a clip that has
        // moved for 3.2 s, never over a sheet or a tip, and ONE island a session (nu/feed/islandQueue.ts: when another
        // took this session's, the ask waits for the next open — the relaunch leg looks for it). The walk never answers
        // it ("Yes, 8 PM" would raise iOS's own permission alert): it folds by itself in five seconds. Four clips, each
        // given 14 s; the verdict is the record's (scripts/gate/run.mjs reads the flame and the island in order).
        var ask = seen("askNu")
        var askSwipes = 0
        while ask == nil && askSwipes < 4 {
            ask = waitSeen("askNu", 14)
            if ask != nil { break }
            askSwipes += 1
            swipeUp(app)
        }
        shot("ask")
        mark("ask-seen", "\(Int(ask ?? 0))\t\(Int(askEarly ?? 0))\t\(counted)\t\(askSwipes)")
        mark("streak", streakText())
        Thread.sleep(forTimeInterval: 1.2)

        // 10 · SAVE: the clip in view, by its own button (the third tip's Save was the guest's, on another clip)
        uncover(app, "save")
        if savedNow() {
            swipeUp(app)
            Thread.sleep(forTimeInterval: 3)
        }
        var savedOK = false
        var saveTaps = 0
        for _ in 1...2 where !savedOK {
            guard press(app, "save", 10) else { break }
            saveTaps += 1
            // a person taps again; the record says so (a dropped first tap is in the detail, never silent)
            savedOK = waitFor(8) { savedNow() }
        }
        shot("saved")
        check("Save", savedOK, savedOK ? (saveTaps == 2 ? "the clip's Save reads pressed — after a SECOND tap (the first was dropped)" : "the clip's Save reads pressed") : "the clip's Save never read pressed (\(saveTaps) taps)")
        mark("saved-at", "\(Int(now()))")
        // Save to Photos, WhatsApp, My Torah, the navigation, Parsha and VoiceOver walk on the second runner
        // (testSignedInTour, since deploy16): the job's 45 minutes cannot hold them after the sixty
        noWall("the walk")
    }

    /// THE SIGNED-IN TOUR, on a runner of its own (deploy15/16, 2026-11-06): the new person's account (the one the first
    /// runner onboarded and saved a clip with) signs in on a fresh install the way a returning person does now — the
    /// feed as a guest, the sheet at the third clip, the email code — and walks what a signed-in person does after the
    /// sixty: the clip's buttons staying, Save to Photos and WhatsApp from the Share sheet, My Torah (the saved clip
    /// listed), the navigation, Parsha, VoiceOver on the clip's buttons. What needs the NEW install stays in testNewPerson.
    func testSignedInTour() throws {
        let email = env["GATE_EMAIL"] ?? ""
        let code = env["GATE_CODE"] ?? ""
        let (app, t0) = launch()
        guard !email.isEmpty, !code.isEmpty else {
            check("the tour signs in to the feed", false, "this run's marker named no gate address")
            return
        }
        // THE FEED, NOT A PLAYING CLIP (2026-12-16): the runner's first media load can outlast the three free clips (see
        // testNewPerson 1b) — the tour needs the guest's feed to be there, then swipes to the sheet and signs in
        guard waitFor(120, { index() >= 0 || wallUp() || firstPlay() > 0 }) else {
            shot("tour-no-feed")
            check("the tour signs in to the feed", false, "no clip played within 60 s of the first open and no feed came (120 s waited; route \(route()))")
            noWall("tour first open")
            return
        }
        pinCheck()
        let reached = reachWall(app)
        shot("tour-sheet")
        var accepted = false
        var why = "the sign-in sheet never rose in six swipes (the feed on clip \(index() + 1))"
        if reached { (accepted, why) = emailSignInAtSheet(app, email, code) }
        // a returning account goes straight on with the feed; if its onboarding shows anyway, it is passed through
        let ob = accepted ? passOnboarding(app, wait: 6) : (false, true, 0)
        let feedUp = accepted && ob.1 && waitFor(60) { playingNow() && !wallUp() && !obUp() }
        shot("tour-feed")
        check("the tour signs in to the feed", feedUp,
              !accepted ? "\(why) (route \(route()))"
              : feedUp ? "signed in at the sheet\(ob.0 ? ", the onboarding passed in \(ob.2) presses" : ""): the feed plays on clip \(index() + 1), \(Int(now() - appStart(t0))) ms after the app started"
              : "no clip played within 60 s of the sign-in (route \(route()))")
        guard feedUp else { noWall("tour"); return }
        buttonsStay(app)
        Thread.sleep(forTimeInterval: 2)

        // SAVE TO PHOTOS: Share → the keep row ("Save to Photos" in the shell)
        uncover(app, "photos")
        if press(app, "share", 12), waitRect("share-keep", 10) != nil {
            press(app, "share-keep", 2)
            let saw = waitSeen("photos", 150)
            shot("photos")
            check("Save to Photos", saw != nil, saw != nil ? "“Saved to Photos”" : "no “Saved to Photos” in 150 s")
        } else {
            shot("photos-row")
            check("Save to Photos", false, rect("share") == nil && rect("share-copy") == nil ? "no Share button on the clip" : "the Share sheet had no keep row")
        }
        Thread.sleep(forTimeInterval: 2)
        // A SHEET THAT STAYED IS CLOSED AS A PERSON CLOSES IT (deploy22, 2026-11-08): a save that ran past the walk's
        // 150 s left its sheet over the clip and the tab bar, and every later step failed on the sheet, not on itself
        closeNuSheet(app)
        whatsApp(app)
        closeNuSheet(app)
        myTorah(app)

        // THE NAVIGATION (B-006: the on-screen Back is one step toward the tab's root; 2026-12-09: a tab shows its own page)
        navigation(app)

        // PARSHA
        parsha(app)

        // VOICEOVER NAMES THE CLIP'S BUTTONS
        clipButtons(app)
        noWall("the tour")
    }

    /// THE CLIP'S BUTTONS STAY (2026-12-16; it takes the ghost probe's place). The new interface does not ghost
    /// (app/src/feed/Feed.tsx turns useGhostChrome off under it), so the old probe — the rail under 40 % within 300 ms
    /// of play, back above 95 % on a touch — judges nothing a person gets. What a person gets: three seconds into a
    /// clip that is still the one playing, its Save is there at full strength. The watcher reads it from outside the
    /// app's code (`nuchrome`: the Save's opacity times every ancestor's). Three clips, each watched past its reading.
    func buttonsStay(_ app: XCUIApplication) {
        let list = { () -> [[String: Any]] in (self.state()["nuChrome"] as? [[String: Any]]) ?? [] }
        var read = list().count
        var good: [[String: Any]] = []
        var bad: [[String: Any]] = []
        var left = 0
        var swipes = 0
        while good.count < 3 && swipes < 8 {
            swipes += 1
            swipeUp(app)
            // the reading comes three seconds after the clip starts moving
            waitFor(16) { list().count > read }
            let all = list()
            for r in all.dropFirst(read) {
                if (num(r["still"]) ?? 0) != 1 { left += 1; continue }
                if (num(r["o"]) ?? -1) >= 0.95 { good.append(r) } else { bad.append(r) }
            }
            read = all.count
        }
        shot("buttons-stay")
        let words = (good + bad).map { "clip start \(Int(num($0["n"]) ?? -1)): \(num($0["o0"]) ?? -1) → \(num($0["o"]) ?? -1)" }.joined(separator: ", ")
        check("a playing clip keeps its buttons at full strength (three clips)", good.count >= 3 && bad.isEmpty,
              good.isEmpty && bad.isEmpty ? "no clip played for three seconds in \(swipes) swipes (\(left) readings of a clip already left)"
              : "Save's strength at the start and three seconds in — \(words)\(bad.isEmpty ? "" : " — \(bad.count) UNDER 95 %"); \(swipes) swipes, \(left) readings of a clip already left")
    }

    /// THE SHABBAT LOCK'S SIMULATOR TEST (the owner, 2026-11-07, proof (b)): the clock set to twenty weekday moments and ten
    /// Shabbat ones across the seven cities — the app's own case runner (?lockCases=) sets each moment, and the server answers as
    /// of it, without a reload — and the screen must be on the page exactly on the Shabbat ones. These moments are
    /// shared/src/lockCases.ts's: worker/test/lockCases.test.ts holds this copy to it, and every expectation to hebcal. Then a
    /// cold open on a Shabbat moment: the screen, and nothing behind it.
    static let lockCases: [(Double, String, Bool)] = [
        (1794625200000, "brooklyn", true), // 2026-11-13T22:00 Friday night
        (1794675600000, "deal", true), // 2026-11-14T12:00 Shabbat noon
        (1795237200000, "los-angeles", true), // 2026-11-20T21:00 Friday night
        (1795298400000, "miami", true), // 2026-11-21T17:00 Shabbat afternoon — over in Brooklyn by now, not in Miami
        (1795870800000, "london", true), // 2026-11-28T13:00 Shabbat afternoon
        (1796414400000, "jerusalem", true), // 2026-12-04T22:00 Friday night
        (1796461200000, "tel-aviv", true), // 2026-12-05T11:00 Shabbat morning
        (1797084000000, "brooklyn", true), // 2026-12-12T09:00 Shabbat Chanukah morning
        (1797721200000, "los-angeles", true), // 2026-12-19T15:00 Shabbat afternoon, shortest days
        (1806130800000, "jerusalem", true), // 2027-03-27T10:00 the Shabbat after Israel springs forward
        (1794601800000, "brooklyn", false), // 2026-11-13T15:30 Friday afternoon, before candle lighting
        (1794697200000, "brooklyn", false), // 2026-11-14T18:00 Saturday night, after havdalah
        (1794837600000, "deal", false), // 2026-11-16T09:00 Monday morning
        (1794963600000, "brooklyn", false), // 2026-11-17T20:00 Tuesday night
        (1795024800000, "miami", false), // 2026-11-18T13:00 Wednesday
        (1795208400000, "miami", false), // 2026-11-20T16:00 Friday, an hour before candle lighting
        (1795370400000, "los-angeles", false), // 2026-11-22T10:00 Sunday morning
        (1795719600000, "tel-aviv", false), // 2026-11-26T21:00 Thursday night
        (1795788000000, "london", false), // 2026-11-27T14:00 Friday afternoon, before candle lighting
        (1795894200000, "london", false), // 2026-11-28T19:30 Saturday night, after havdalah
        (1796491800000, "jerusalem", false), // 2026-12-05T19:30 Saturday night, after havdalah
        (1796623200000, "tel-aviv", false), // 2026-12-07T08:00 Monday morning
        (1796857200000, "deal", false), // 2026-12-09T18:00 Wednesday evening, Chanukah
        (1797624000000, "los-angeles", false), // 2026-12-18T12:00 Friday noon
        (1798777800000, "brooklyn", false), // 2026-12-31T23:30 Thursday, the last night of the year
        (1799038800000, "jerusalem", false), // 2027-01-04T07:00 Monday morning
        (1805009400000, "brooklyn", false), // 2027-03-14T03:30 the night the US springs forward (a Sunday)
        (1806051600000, "tel-aviv", false), // 2027-03-26T12:00 the Friday Israel springs forward, before candle lighting
        (1806224400000, "london", false), // 2027-03-28T10:00 the Sunday Britain springs forward
        (1825565400000, "miami", false), // 2027-11-07T01:30 the night the US falls back (a Sunday)
    ]

    /// a phone IN that city: the zone it says to the server (the window is held to the phone's own calendar)
    static func lockZone(_ city: String) -> String {
        switch city {
        case "los-angeles": return "America/Los_Angeles"
        case "london": return "Europe/London"
        case "jerusalem", "tel-aviv": return "Asia/Jerusalem"
        default: return "America/New_York"
        }
    }

    func testShabbatLock() throws {
        let list = Self.lockCases.map { [$0.0, $0.1, Self.lockZone($0.1)] as [Any] }
        let data = (try? JSONSerialization.data(withJSONObject: list)) ?? Data("[]".utf8)
        let b64 = data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let (app, _) = launch(["-saStartURL", "https://scrollanytime.com/?lockCases=\(b64)"])
        pinCheck()
        var results: [[String: Any]] = []
        let finished = waitFor(420, every: 1) {
            results = (state()["lockCases"] as? [[String: Any]]) ?? []
            return !results.isEmpty
        }
        shot("lock-cases-end")
        if !finished || results.count != Self.lockCases.count {
            check("Shabbat lock: the screen appears on all ten Shabbat moments", false, "the case runner never finished (\(results.count) of \(Self.lockCases.count) in 420 s; route \(route()))")
            check("Shabbat lock: the screen appears on none of the twenty weekday moments", false, "the case runner never finished")
        } else {
            var shabbatOk = 0
            var weekdayOk = 0
            var wrong: [String] = []
            for (i, c) in Self.lockCases.enumerated() {
                let r = results[i]
                let locked = (r["locked"] as? Bool) ?? false
                let screen = r["screen"] as? String
                let place = r["place"] as? String ?? ""
                let words = screen.map { ($0.hasPrefix("Shabbat Shalom") || $0.hasPrefix("Chag Sameach")) && $0.contains("Scroll Anytime is resting.") && $0.contains("Back ") } ?? false
                let onTop = (r["onTop"] as? Bool) ?? false
                let ok = c.2 ? (locked && words && onTop && place == c.1) : (!locked && screen == nil && !onTop && place == c.1)
                if ok {
                    if c.2 { shabbatOk += 1 } else { weekdayOk += 1 }
                } else {
                    wrong.append("\(c.1) \(Int(c.0)): locked \(locked), screen \(screen ?? "none"), place \(place)")
                }
            }
            let tail = wrong.isEmpty ? "" : " · wrong: " + wrong.prefix(4).joined(separator: " · ")
            check("Shabbat lock: the screen appears on all ten Shabbat moments", shabbatOk == 10, "\(shabbatOk)/10\(tail)")
            check("Shabbat lock: the screen appears on none of the twenty weekday moments", weekdayOk == 20, "\(weekdayOk)/20\(tail)")
        }
        app.terminate()
        // a cold open on a Shabbat moment: the screen and nothing else
        let fri = Self.lockCases[0]
        let (app2, _) = launch(["-saStartURL", "https://scrollanytime.com/?lockAt=\(Int(fri.0))&lockCity=\(fri.1)&lockTz=\(Self.lockZone(fri.1))&lockNoExempt=1"])
        let rest = waitSeen("rest", 60)
        Thread.sleep(forTimeInterval: 3)
        shot("lock-shabbat")
        let played = firstPlay() > 0
        check("Shabbat lock: a cold open on Shabbat shows the screen and nothing else", rest != nil && !played && seen("welcome") == nil,
              rest == nil ? "no screen in 60 s (route \(route()))" : played ? "a clip played behind it" : seen("welcome") != nil ? "the welcome came up behind it" : "the screen, no clip, no onboarding")
        app2.terminate()
    }

    /// the app relaunched: still signed in, and no tip again
    func testRelaunch() throws {
        let (app, t0) = launch()
        signedInFeed(app, "still signed in after a relaunch", t0)
        Thread.sleep(forTimeInterval: 10)
        swipeUp(app)
        Thread.sleep(forTimeInterval: 6)
        let again = ["tip1", "tip2", "tip3"].filter { seen($0) != nil }
        shot("relaunch-no-tips")
        check("the tips never show again", again.isEmpty, again.isEmpty ? "16 s on the feed after a relaunch: no tip" : "shown again: \(again.joined(separator: ", "))")
        // THE REMINDER ASK MAY BE OWED HERE (2026-12-16): one island a session (app/src/nu/feed/islandQueue.ts), so when
        // the milestone took the new leg's, the ask waits for the next open the same day — this one. Two more clips,
        // 14 s each; marked, never answered ("Yes, 8 PM" raises iOS's own alert). scripts/gate/run.mjs reads it.
        var ask = seen("askNu")
        for _ in 0..<2 where ask == nil {
            ask = waitSeen("askNu", 14)
            if ask == nil { swipeUp(app) }
        }
        mark("ask-relaunch", "\(Int(ask ?? 0))\t\(streakText())")
        shot("relaunch-ask")
        noWall("relaunch")
    }

    /// app deleted and installed, the Keychain kept: a fresh install reaches the feed signed in
    func testFreshInstallReturning() throws {
        let (app, t0) = launch()
        signedInFeed(app, "still signed in after a fresh install", t0)
        let at = firstPlay()
        let start = appStart(t0)
        let ms = at > 0 ? Int(at - start) : -1
        mark("fresh-feed", "\(ms)\t\(Int(start - t0))")
        check("a fresh install reaches the feed in under 4 s", at > 0 && ms < 4000, at > 0 ? "the first clip moved \(ms) ms after the app started (the test runner took \(Int(start - t0)) ms to start it)" : "no clip played")
        noWall("fresh install")
    }

    /// the runner's clock moved 48 hours ahead
    func testAfter48Hours() throws {
        let (app, t0) = launch()
        signedInFeed(app, "still signed in 48 hours later", t0)
        noWall("48 hours later")
    }

    /// the whole web data store wiped at launch (-saUITestWipeWebData)
    func testStorageWiped() throws {
        let (app, t0) = launch()
        signedInFeed(app, "still signed in after a storage wipe", t0)
        noWall("storage wipe")
    }

    /// Dynamic Type at its largest: no label clipped on the four tabs
    func testDynamicTypeXXXL() throws {
        let (app, _) = launch()
        _ = waitFor(90) { firstPlay() > 0 }
        var clipped: [String] = []
        for (id, tab) in [("feed", "Feed"), ("mytorah", "My Torah"), ("rabbis", "Rabbis"), ("profile", "Profile")] {
            if id != "feed" { openTab(app, id, tab); Thread.sleep(forTimeInterval: 2.5) }
            shot("xxxl-\(tab)")
            do {
                try app.performAccessibilityAudit(for: [.textClipped]) { issue in
                    clipped.append("\(tab): \(issue.element?.label ?? "?") — \(issue.compactDescription)")
                    return true
                }
            } catch {
                clipped.append("\(tab): the audit failed (\(error.localizedDescription))")
            }
        }
        check("Dynamic Type xxxLarge clips no label", clipped.isEmpty, clipped.isEmpty ? "Feed, My Torah, Rabbis, Profile: no clipped text" : clipped.prefix(12).joined(separator: " · "))
    }

    /// iOS's first-use keyboard tip ("Speed up your typing by sliding your finger…") sits over the page with a
    /// "Continue" of its own the first time a fresh Simulator shows a keyboard: it goes before any page tap
    func keyboardTipOut() {
        let app = XCUIApplication(bundleIdentifier: Self.appId)
        let tip = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Speed up your typing'")).firstMatch
        guard tip.waitForExistence(timeout: 1.5) else { return }
        mark("keyboard-tip", "dismissed")
        let below = tip.frame.maxY
        if let b = app.buttons.matching(NSPredicate(format: "label == 'Continue'")).allElementsBoundByIndex.first(where: { $0.exists && $0.isHittable && $0.frame.minY >= below }) {
            b.tap()
        } else {
            app.buttons["Continue"].firstMatch.tap()
        }
        Thread.sleep(forTimeInterval: 0.8)
    }

    /// any system alert over the app (iOS's Apple Account answer, a permission prompt) closed the way a person would
    func dismissAlerts(_ app: XCUIApplication) {
        for _ in 0..<4 {
            var closed = false
            for target in [springboard, app] where target.alerts.firstMatch.exists {
                let alert = target.alerts.firstMatch
                for l in ["Close", "Cancel", "Not Now", "OK", "Don’t Allow", "Don't Allow"] where alert.buttons[l].exists {
                    mark("alert-closed", "\(alert.label) → \(l)")
                    alert.buttons[l].tap()
                    closed = true
                    break
                }
                if closed { break }
            }
            if !closed { return }
            Thread.sleep(forTimeInterval: 0.8)
        }
    }

    /// the More sheet (its "Copy link" row on show) dragged down by its handle, twice at most
    func closeMoreSheet(_ app: XCUIApplication) {
        for _ in 0..<2 {
            guard let row = find(app, "Copy link", type: .button, timeout: 2), row.isHittable else { return }
            mark("sheet-dragged", "more")
            point(app, 0.5, 0.2).press(forDuration: 0.1, thenDragTo: point(app, 0.5, 0.97))
            Thread.sleep(forTimeInterval: 1.5)
        }
    }

    /// a sheet or Moment a step left open would hide every later step: closed the way a person closes it
    func closeSheets(_ app: XCUIApplication) {
        dismissAlerts(app)
        for _ in 0..<3 {
            var closed = false
            // "Keep going" closes a Moment (the milestone's: deploy22's sixty counted the day and "One week." stood
            // over the feed for a minute, under the walk's swipes and a sampled dwell)
            for l in ["Done", "Close", "Not now", "Keep going", "Dismiss", "Cancel"] {
                let b = app.buttons.matching(NSPredicate(format: "label == %@", l)).firstMatch
                if b.exists && b.isHittable { b.tap(); closed = true; Thread.sleep(forTimeInterval: 0.8); break }
            }
            if !closed { return }
        }
    }

    // MARK: the walk's parts

    /// the sign-in sheet is back on its first step, under nothing of the system's
    func sheetBack() -> Bool {
        wallUp() && (rect("wall-email") != nil || (wallStep().isEmpty && find(XCUIApplication(bundleIdentifier: Self.appId), "Continue with email", timeout: 1) != nil))
    }

    /// GOOGLE, FROM THE SHEET AT THE THIRD CLIP (2026-12-16; from the welcome screen until then)
    func googleHandoff(_ app: XCUIApplication) {
        guard press(app, "wall-google", 10) || tap(app, "Continue with Google", timeout: 10) else {
            check("Google sign-in opens Google and comes back", false, "no Continue with Google button on the sign-in sheet")
            return
        }
        var steps: [String] = []
        let alert = springboard.alerts.firstMatch
        // iOS'S OWN ASK CAN TAKE A MINUTE ON A SLOW RUNNER (run 202611082040, 2026-11-08): "Scroll Anytime Wants to Use
        // accounts.google.com to Sign In" came 60 s after the tap, 48 s after this wait had given up at 12 s, and the check
        // failed the build for the VM's latency ("Google's page never showed"). A person waits for the system's sheet; so
        // does the walk, up to 60 s, and the detail says how long iOS took.
        let askedAt = now()
        if alert.waitForExistence(timeout: 60) {
            steps.append("iOS asked after \(Int((now() - askedAt) / 1000)) s: \(alert.label)")
            shot("google-ask")
            for l in ["Continue", "Allow"] where alert.buttons[l].exists { alert.buttons[l].tap(); break }
        } else {
            steps.append("iOS never asked in 60 s")
        }
        let svc = XCUIApplication(bundleIdentifier: "com.apple.SafariViewService")
        let google = NSPredicate(format: "label CONTAINS[c] 'google' OR value CONTAINS[c] 'google'")
        let reached = waitFor(30, every: 1) { svc.descendants(matching: .any).matching(google).firstMatch.exists || app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'accounts.google.com'")).firstMatch.exists }
        steps.append(reached ? "Google's page was on screen" : "Google's page never showed")
        shot("google-sheet")
        // THE SHEET IS CLOSED WHEN THE PAGE HEARS IT (run 202612162228 vm5, 2026-12-17): XCUITest found the Close button,
        // computed its hit point as {-1, -1} "after scrolling to visible", and the tap landed nowhere — Google's page
        // stayed over the app, the sign-in sheet under it stayed busy (its buttons disabled, waiting for the shell's
        // answer), and Apple and email were then pressed on a sheet that could not hear them: the walk never signed in
        // and five checks after it failed for that. The proof of a closed sheet is the page leaving its busy state (the
        // shell's `gauth-result` reached it). Until then the button is pressed again — every second time by its frame's
        // own centre, which asks XCUITest for no hit point.
        func handedBack() -> Bool { (num(state()["wallBusy"]) ?? 0) == 0 }
        var closed = false
        var presses = 0
        for attempt in 0..<4 {
            var pressed = false
            for target in [svc, app] {
                for l in ["Cancel", "Close", "Done"] where target.buttons[l].exists {
                    if attempt % 2 == 0 { target.buttons[l].tap() } else { target.buttons[l].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
                    pressed = true; break
                }
                if pressed { break }
            }
            if pressed { closed = true; presses += 1 }
            if waitFor(pressed ? 12 : 4, every: 0.5, handedBack) { break }
        }
        if !closed { app.activate() }
        if presses > 1 { steps.append("its Close took \(presses) presses") }
        if !handedBack() { steps.append("the page never heard the sheet close (the sign-in sheet still busy)") }
        // back = the app in front with the sign-in sheet still up on its first step (a cancel keeps the card, one line
        // in the warning colour), the feed still held behind it
        let back = app.wait(for: .runningForeground, timeout: 10) && waitFor(15) { handedBack() && (seen("googleFail") != nil || sheetBack()) }
        shot("google-back")
        steps.append(back ? "back in the app, the sign-in sheet still up\(seen("googleFail") != nil ? " with its line" : "")" : "the app did not come back to its sign-in sheet")
        check("Google sign-in opens Google and comes back", reached && back && wallUp(), steps.joined(separator: "; "))
    }

    /// APPLE, FROM THE SHEET ("Continue with Apple" there; "Sign in with Apple" on the old welcome)
    func appleHandoff(_ app: XCUIApplication) {
        guard press(app, "wall-apple", 8) || tap(app, "Continue with Apple", timeout: 8) else {
            check("Apple sign-in opens Apple's sheet and comes back", false, "no Continue with Apple button on the sign-in sheet")
            return
        }
        // iOS's own answer can take its time on a slow runner (run 202611031017: it came after 4 s, was never closed, and
        // sat over the welcome for the rest of the walk): watched for up to 20 s
        let apple = NSPredicate(format: "label CONTAINS[c] 'Apple Account' OR label CONTAINS[c] 'Apple ID' OR label CONTAINS[c] 'iCloud' OR label CONTAINS[c] 'Sign in with Apple' OR label CONTAINS[c] 'Sign In with Apple'")
        var sheet = ""
        func look() -> Bool {
            if self.springboard.alerts.firstMatch.exists { sheet = "iOS: \(self.springboard.alerts.firstMatch.label)" }
            else if app.alerts.firstMatch.exists { sheet = "iOS: \(app.alerts.firstMatch.label)" }
            else if let e = self.springboard.descendants(matching: .any).matching(apple).allElementsBoundByIndex.first(where: { $0.exists }) { sheet = "iOS: \(e.label)" }
            else if app.sheets.firstMatch.exists { sheet = "a system sheet over the app" }
            return !sheet.isEmpty
        }
        // a tap the page dropped (run 202611111215-950640: 20 s with no sheet, on the code that showed it in two runs that
        // day) is tapped once more when the button is still there after 8 s
        var retapped = false
        if !waitFor(8, every: 0.5, look), seen("appleFail") == nil, rect("wall-apple") != nil {
            retapped = true
            mark("apple-retap", route())
            press(app, "wall-apple", 2)
            waitFor(20, every: 0.5, look)
        }
        if retapped && !sheet.isEmpty { sheet += " (the first tap was dropped, tapped again)" }
        shot("apple-sheet")
        dismissAlerts(app)
        if app.state != .runningForeground { app.activate() }
        let back = waitFor(15) { !springboard.alerts.firstMatch.exists && !app.alerts.firstMatch.exists && sheetBack() }
        shot("apple-back")
        check("Apple sign-in opens Apple's sheet and comes back", !sheet.isEmpty && back && wallUp(), "\(sheet.isEmpty ? "no Apple sheet was seen" : sheet); \(back ? "back in the app, the sign-in sheet still up" : "the app did not come back to its sign-in sheet")")
    }

    /// WHATSAPP: Share on the clip → the sheet's WhatsApp row (it was a button of its own on the old rail)
    func whatsApp(_ app: XCUIApplication) {
        uncover(app, "whatsapp")
        guard press(app, "share", 12), waitRect("share-whatsapp", 10) != nil else {
            shot("whatsapp-no-row")
            check("WhatsApp share", false, rect("share") == nil && sheetRows().isEmpty ? "no Share button on the clip" : "the Share sheet has no WhatsApp row")
            return
        }
        press(app, "share-whatsapp", 2)
        // no WhatsApp on a Simulator: the shell opens wa.me in Safari, with the clip's link in it
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        var opened = safari.wait(for: .runningForeground, timeout: 12)
        // a tap the page dropped is tapped once more while the app still shows the row
        if !opened, app.state == .runningForeground, rect("share-whatsapp") != nil {
            mark("whatsapp-retap", route())
            press(app, "share-whatsapp", 2)
            opened = safari.wait(for: .runningForeground, timeout: 20)
        }
        var url = ""
        if opened {
            Thread.sleep(forTimeInterval: 3)
            url = safari.textFields.firstMatch.exists ? String(describing: safari.textFields.firstMatch.value ?? "") : ""
            if url.isEmpty, let b = safari.buttons.matching(NSPredicate(format: "label CONTAINS 'wa.me' OR value CONTAINS 'wa.me' OR label CONTAINS 'whatsapp'")).allElementsBoundByIndex.first { url = b.label }
        }
        shot("whatsapp")
        mark("whatsapp", url)
        app.activate()
        _ = app.wait(for: .runningForeground, timeout: 10)
        Thread.sleep(forTimeInterval: 1.5)
        check("WhatsApp share", opened, opened ? "Share → WhatsApp: WhatsApp's send page opened (\(url.isEmpty ? "Safari, wa.me" : url))" : "nothing opened from the Share sheet's WhatsApp row")
    }

    /// MY TORAH: the saved clips are a stack a rabbi ("Rabbi X · 1 saved"); the stack opens its clips in a sheet
    func myTorah(_ app: XCUIApplication) {
        uncover(app, "my torah")
        guard openTab(app, "mytorah", "My Torah") else {
            check("the saved clip appears in My Torah", false, "no My Torah tab")
            return
        }
        let there = waitFor(8) { route().hasPrefix("/saves") }
        let text = { () -> String in self.state()["myTorah"] as? String ?? "" }
        waitFor(15) { !text().isEmpty }
        shot("my-torah")
        let stacks = text()
        var clips = ""
        if press(app, "saved-stack", 8) {
            // the sheet's rows join the page's reading once they stand still
            waitFor(8) { rect("saved-clip") != nil && text() != stacks }
            clips = text()
            shot("my-torah-stack")
        }
        let all = clips.isEmpty ? stacks : clips
        let tiles = all.components(separatedBy: " | ").filter { !$0.isEmpty }
        mark("my-torah", all)
        check("the saved clip appears in My Torah", there && !tiles.isEmpty && seen("myTorah") == nil,
              !there ? "the My Torah tab did not open its page (route \(route()))" : tiles.isEmpty ? "My Torah shows no saved clip" : "Saved: \(tiles.prefix(3).joined(separator: " | "))\(clips.isEmpty ? " (the stack did not open its clips)" : "")")
        if !press(app, "sheet-close", 2) { closeNuSheet(app) }
        waitFor(3) { sheetRows().isEmpty }
        openTab(app, "feed", "Feed")
        Thread.sleep(forTimeInterval: 2)
    }

    func navStep(_ seq: String, _ step: String, _ want: @escaping (String) -> Bool, _ wantWords: String, _ results: inout [String], _ ok: inout Bool) {
        let got = waitRoute(6) { want($0) }
        let pass = want(got)
        if !pass { ok = false }
        results.append("\(seq) \(step) → \(got.isEmpty ? "?" : got)\(pass ? "" : " (want \(wantWords))")")
        mark("nav", "\(seq) \(step) \(got)")
    }

    /// a tab tap the page dropped is tapped once more, only when the route never moved (run 202611111215-950640)
    func tabGo(_ app: XCUIApplication, _ id: String, _ label: String, _ want: (String) -> Bool, _ results: inout [String], _ seq: String) {
        let before = route()
        openTab(app, id, label)
        if !waitFor(4, { want(route()) }) && route() == before {
            results.append("\(seq) a dropped tab tap tapped again")
            mark("tab-retry", before)
            openTab(app, id, label)
        }
    }

    /// a step back by a control of the page: the player's Back pill ("‹ Rabbi X"), or a page's Back
    func backBy(_ app: XCUIApplication, _ handle: String) -> Bool {
        if press(app, handle, 8) { Thread.sleep(forTimeInterval: 1.2); return true }
        // the other one, when the page drew that (a player has the pill, a page its Back)
        let other = handle == "pill-back" ? "back" : "pill-back"
        if press(app, other, 2) { mark("back-by", "\(other) (no \(handle))"); Thread.sleep(forTimeInterval: 1.2); return true }
        if let b = find(app, "Back", begins: true, type: .button, timeout: 4) { b.tap(); mark("back-by", "label"); Thread.sleep(forTimeInterval: 1.2); return true }
        return false
    }

    /// Rabbis → a rabbi's page: a row (or the top card) opens his sheet, and "See all" there his page
    func openRabbiPage(_ app: XCUIApplication) -> Bool {
        let isRabbi: (String) -> Bool = { $0.hasPrefix("/rabbi/") && !$0.contains("/watch") }
        guard press(app, "rabbi-row", 15) || press(app, "rabbi-card", 5) else { return false }
        // the sheet stands still before its row is given; a row that went straight to the page is the page
        waitFor(10) { isRabbi(route()) || rect("see-all") != nil }
        if !isRabbi(route()) {
            guard press(app, "see-all", 4) else { return false }
            // a press the rising sheet dropped is pressed once more
            if !waitFor(5, { isRabbi(route()) }), rect("see-all") != nil { mark("see-all-retap", route()); press(app, "see-all", 2) }
        }
        Thread.sleep(forTimeInterval: 1.0)
        return true
    }

    /// "Try again" taps the rabbi page needed, named in the check's detail (never hidden)
    var pageRetries: [String] = []
    func openRabbiClip(_ app: XCUIApplication) -> Bool {
        // 30 s on the runner: the rabbi page's clips come late on the VM (nav G found none in 15 s, nav A took 9 s)
        var r = waitRect("rabbi-clip", 12)
        // A REQUEST THE VM DROPPED IS TRIED AGAIN, ONCE, AS A PERSON WOULD (deploy20, 2026-11-08): "Couldn't load this
        // rabbi." with its Try again; one tap, named in the detail; a second failure still fails the check.
        if r == nil, let again = find(app, "Try again", type: .button, timeout: 3) {
            pageRetries.append(route())
            mark("page-retry", route())
            again.tap()
        }
        if r == nil { r = waitRect("rabbi-clip", 12) }
        // HIS PAGE'S "Watch" WHEN NO ROW OF HIS IS ON SCREEN (the dry run of 2026-12-16 on Rabbi Shlomo Farhi's page: a
        // tall header, the first row under the fold, and a handle is given only for what a finger can reach): the same
        // player, his clips from the top. Named in the record.
        let by = r != nil ? "rabbi-clip" : "watch"
        if r == nil { mark("rabbi-clip", "no row on screen: his page's Watch (\(route()))") }
        guard press(app, by, r != nil ? 2 : 6) else { return false }
        // a tap the page dropped (deploy9: the route stayed on the rabbi) is tapped once more
        if !waitFor(4, { route().contains("/watch") }), rect(by) != nil { press(app, by, 2) }
        Thread.sleep(forTimeInterval: 1.5)
        return true
    }

    /// the rabbi's photo on the clip in view opens his page; a rabbi with no page yet has a photo that leads nowhere
    /// (three live clips make a page — lib/pendingRating.ts), so the next clip's is tried, three clips at most
    func openRabbiFromClip(_ app: XCUIApplication, swipeOn: Bool = true) -> Bool {
        let isRabbi: (String) -> Bool = { $0.hasPrefix("/rabbi/") && !$0.contains("/watch") }
        for i in 0..<3 {
            if press(app, "rabbi-photo", 10), waitFor(5, { isRabbi(route()) }) {
                Thread.sleep(forTimeInterval: 1.0)
                return true
            }
            guard swipeOn, i < 2 else { break }
            mark("rabbi-photo", "clip \(index() + 1): the photo opened no page; the next clip")
            swipeUp(app)
            Thread.sleep(forTimeInterval: 2.5)
        }
        return false
    }

    func navigation(_ app: XCUIApplication) {
        uncover(app, "navigation")
        guard waitRect("tab-rabbis", 10) != nil, rect("tab-feed") != nil else {
            check("Rabbis → rabbi → clip → Back, Back lands on Rabbis", false, "the tab bar was not found")
            return
        }
        let isFeed: (String) -> Bool = { $0 == "/" || $0.hasPrefix("/?") }
        let isRabbis: (String) -> Bool = { $0 == "/rabbis" }
        let isRabbi: (String) -> Bool = { $0.hasPrefix("/rabbi/") && !$0.contains("/watch") }
        let isWatch: (String) -> Bool = { $0.hasPrefix("/rabbi/") && $0.contains("/watch") }
        let retriesNote = { (r: inout [String]) in
            if !self.pageRetries.isEmpty { r.append("the rabbi page said it could not load, Try again tapped once (\(self.pageRetries.joined(separator: ", ")))"); self.pageRetries = [] }
        }
        let toFeed = {
            if !isFeed(self.route()) { self.closeNuSheet(app); self.openTab(app, "feed", "Feed"); Thread.sleep(forTimeInterval: 1.5) }
        }

        // A · Rabbis → a rabbi → a clip → Back (the player's pill) → Back (the page's) → the Rabbis list.
        // The list is the tab's root: it has no Back of its own (B-006), the tab bar is the way on.
        var r: [String] = []
        var ok = true
        tabGo(app, "rabbis", "Rabbis", isRabbis, &r, "A"); navStep("A", "Rabbis tab", isRabbis, "/rabbis", &r, &ok)
        if openRabbiPage(app) { navStep("A", "a rabbi", isRabbi, "/rabbi/<slug>", &r, &ok) } else { ok = false; r.append("A no rabbi row") }
        if openRabbiClip(app) { navStep("A", "a clip", isWatch, "the clip", &r, &ok) } else { ok = false; r.append("A no clip on the rabbi's page") }
        shot("nav-A-clip")
        if backBy(app, "pill-back") { navStep("A", "Back 1", isRabbi, "the rabbi", &r, &ok) } else { ok = false; r.append("A no Back 1") }
        if backBy(app, "back") { navStep("A", "Back 2", isRabbis, "Rabbis", &r, &ok) } else { ok = false; r.append("A no Back 2") }
        let sheetLeft = sheetRows()
        if !sheetLeft.isEmpty { ok = false; r.append("A a sheet was left open over the list (\(sheetLeft.joined(separator: ",")))") }
        shot("nav-A-end")
        retriesNote(&r)
        check("Rabbis → rabbi → clip → Back, Back lands on Rabbis", ok, r.joined(separator: " · "))
        toFeed()

        // B · Feed → the rabbi's photo on the clip → a clip → Back → Back
        r = []; ok = true
        uncover(app, "nav B")
        if openRabbiFromClip(app) { navStep("B", "the rabbi's photo", isRabbi, "/rabbi/<slug>", &r, &ok) } else { ok = false; r.append("B no rabbi's page from the clip") }
        if openRabbiClip(app) { navStep("B", "a clip", isWatch, "the clip", &r, &ok) } else { ok = false; r.append("B no clip on the rabbi's page") }
        if backBy(app, "pill-back") { navStep("B", "Back 1", isRabbi, "the rabbi", &r, &ok) } else { ok = false; r.append("B no Back 1") }
        if backBy(app, "back") { navStep("B", "Back 2", isFeed, "the Feed", &r, &ok) } else { ok = false; r.append("B no Back 2") }
        shot("nav-B-end")
        retriesNote(&r)
        check("Feed → rabbi → clip → Back ×2 lands on Feed", ok, r.joined(separator: " · "))
        toFeed()

        // THE TAB RULE (the owner, 2026-12-09: "I'm clicking on certain pages and it's not switching to the page"): a tab
        // tapped from another tab always lands on its own page — the Rabbis list, My Torah, Profile, the feed — whatever
        // was left open under it. (The old interface kept a tab "where it was left"; that check, E, judged the opposite.)
        r = []; ok = true
        tabGo(app, "rabbis", "Rabbis", isRabbis, &r, "T"); navStep("T", "Rabbis tab", isRabbis, "/rabbis", &r, &ok)
        if openRabbiPage(app) { navStep("T", "a rabbi", isRabbi, "/rabbi/<slug>", &r, &ok) } else { ok = false; r.append("T no rabbi row") }
        if openRabbiClip(app) { navStep("T", "his clip, left open", isWatch, "the clip", &r, &ok) } else { ok = false; r.append("T no clip on the rabbi's page") }
        tabGo(app, "feed", "Feed", isFeed, &r, "T"); navStep("T", "Feed tab", isFeed, "the Feed", &r, &ok)
        tabGo(app, "rabbis", "Rabbis", isRabbis, &r, "T"); navStep("T", "Rabbis tab: the list, not the clip left open", isRabbis, "/rabbis", &r, &ok)
        tabGo(app, "mytorah", "My Torah", { $0 == "/saves" }, &r, "T"); navStep("T", "My Torah tab", { $0 == "/saves" }, "/saves", &r, &ok)
        tabGo(app, "profile", "Profile", { $0 == "/profile" }, &r, "T"); navStep("T", "Profile tab", { $0 == "/profile" }, "/profile", &r, &ok)
        tabGo(app, "feed", "Feed", isFeed, &r, "T"); navStep("T", "Feed tab", isFeed, "the Feed", &r, &ok)
        let playsAgain = waitFor(12) { playingNow() }
        if !playsAgain { ok = false }
        r.append("T the feed \(playsAgain ? "plays again" : "DID NOT PLAY in 12 s") under its tab")
        shot("nav-T-end")
        retriesNote(&r)
        check("a tab tapped from another tab always lands on its own page", ok, r.joined(separator: " · "))

        // G · Rabbis → a rabbi → a clip → the rabbi's photo on it → Back (never the clip again)
        r = []; ok = true
        tabGo(app, "rabbis", "Rabbis", isRabbis, &r, "G"); navStep("G", "Rabbis tab", isRabbis, "/rabbis", &r, &ok)
        if openRabbiPage(app) { navStep("G", "a rabbi", isRabbi, "/rabbi/<slug>", &r, &ok) } else { ok = false; r.append("G no rabbi row") }
        if openRabbiClip(app) { navStep("G", "a clip", isWatch, "the clip", &r, &ok) } else { ok = false; r.append("G no clip on the rabbi's page") }
        if openRabbiFromClip(app, swipeOn: false) { navStep("G", "his photo on the clip", isRabbi, "the rabbi", &r, &ok) } else { ok = false; r.append("G no rabbi's page from his clip") }
        if backBy(app, "back") { navStep("G", "Back: not the clip again", { !isWatch($0) && (isRabbis($0) || isFeed($0)) }, "Rabbis", &r, &ok) } else { ok = false; r.append("G no Back") }
        shot("nav-G-end")
        retriesNote(&r)
        check("rabbi → clip → its rabbi → Back never returns to the clip", ok, r.joined(separator: " · "))
        toFeed()
    }

    /// PARSHA: the feed's top row ("Parsha · For you · Following"); the week's clips play under it. The new interface
    /// writes no "Parashat …" line: what the tab plays is read by its clips' own titles, and scripts/gate/run.mjs
    /// holds them to the week's list on the server.
    func parsha(_ app: XCUIApplication) {
        uncover(app, "parsha")
        guard press(app, "top-parsha", 10) || tap(app, "Parsha", type: .button, timeout: 10) else {
            check("Parsha shows this week's parsha with at least 3 clips", false, "no Parsha tab over the feed")
            return
        }
        let there = waitFor(10) { route().hasPrefix("/parsha") }
        let title = { () -> String in self.state()["title"] as? String ?? "" }
        var titles: [String] = []
        let note = { if !title().isEmpty && !titles.contains(title()) { titles.append(title()) } }
        waitFor(20) { playingNow() && !title().isEmpty }
        note()
        shot("parsha")
        let n0 = loads()
        for _ in 1...3 {
            swipeUp(app)
            Thread.sleep(forTimeInterval: 3)
            note()
        }
        let played = loads() - n0
        mark("parsha", "\(titles.joined(separator: " | "))\t\(played + 1)")
        shot("parsha-3")
        // the week is checked against the server's (scripts/gate/run.mjs): here, that the tab opens and plays
        check("Parsha shows this week's parsha with at least 3 clips", there && played >= 2 && !titles.isEmpty,
              !there ? "the Parsha tab did not open (route \(route()))" : "\(played + 1) clips played under Parsha: \(titles.prefix(3).joined(separator: " | "))")
        if !press(app, "top-foryou", 8) { tap(app, "For you", type: .button, timeout: 8) }
        waitFor(6) { route() == "/" }
        Thread.sleep(forTimeInterval: 2)
    }

    /// VOICEOVER NAMES THE CLIP'S BUTTONS (the old rail's check, on the new interface's clip): Like, Save, Share and the
    /// rabbi are each named, nothing on screen in that column is unnamed, and the system's own audit of it is clean.
    func clipButtons(_ app: XCUIApplication) {
        Thread.sleep(forTimeInterval: 1)
        uncover(app, "clip buttons")
        let w = app.frame.width
        let h = app.frame.height
        let kinds: [XCUIElement.ElementType] = [.button, .toggle, .switch, .link]
        // ON SCREEN (2026-11-10, run 202611092208-ab7034): with three sections mounted the NEXT clip's buttons sit below
        // the viewport and WebKit can report them hittable; VoiceOver's are the ones in view, so the frame must END
        // inside the screen. The column: right of 72 % of the width, between 30 % and 88 % of the height (the tab bar and
        // the feed's top row are not the clip's).
        let column = app.descendants(matching: .any).allElementsBoundByIndex.filter { kinds.contains($0.elementType) && $0.exists && $0.isHittable && $0.frame.minX > w * 0.72 && $0.frame.minY > h * 0.3 && $0.frame.maxY <= h * 0.88 }
        let labels = column.map { $0.label }
        let unnamedDump = column.filter { $0.label.trimmingCharacters(in: .whitespaces).isEmpty }.prefix(8).map { e -> String in
            let f = e.frame
            return "type\(e.elementType.rawValue)@\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))\(e.identifier.isEmpty ? "" : " id=\(e.identifier)")"
        }
        let hasLike = labels.contains("Like")
        let hasSave = labels.contains("Save")
        let hasShare = labels.contains("Share")
        // the rabbi, by his photo's handle: a button named by him, left of the column
        var rabbi = ""
        if let p = rect("rabbi-photo") {
            let o = origin(app)
            let at = CGPoint(x: o.x + CGFloat(p[4]), y: o.y + CGFloat(p[5]))
            rabbi = app.buttons.allElementsBoundByIndex.first(where: { $0.exists && $0.frame.contains(at) && $0.frame.width < w * 0.5 && !$0.label.isEmpty })?.label ?? ""
        }
        var issues: [String] = []
        do {
            try app.performAccessibilityAudit(for: [.sufficientElementDescription]) { issue in
                if let f = issue.element?.frame, f.minX > w * 0.72, f.minY > h * 0.3, f.maxY <= h * 0.88 { issues.append("\(issue.element?.label ?? "?"): \(issue.compactDescription)") }
                return true
            }
        } catch {
            issues.append("the audit failed: \(error.localizedDescription)")
        }
        shot("clip-buttons")
        let unnamed = unnamedDump.count
        let ok = hasLike && hasSave && hasShare && !rabbi.isEmpty && unnamed == 0 && issues.isEmpty
        check("VoiceOver reads the clip's buttons", ok, "the clip's buttons read: \(labels.joined(separator: " · "))\(rabbi.isEmpty ? "; the rabbi's photo has no name" : "; the rabbi: \(rabbi)")\(unnamed > 0 ? "; \(unnamed) unnamed (\(unnamedDump.joined(separator: " · ")))" : "")\(issues.isEmpty ? "" : "; audit: \(issues.prefix(6).joined(separator: " · "))")")
    }

    // MARK: notch — the Rabbis search header and the status bar (the owner, 2026-11-04)

    /// "On the Rabbis tab, scroll to the bottom and assert the search bar's top edge is at or below the status bar on an
    /// iPhone 15 Pro and an iPhone SE, with a screenshot of each." gate-walk.sh runs this once on each of those two
    /// Simulators. It is a layout check, not a person's first open: the page runs as a guest the test mints itself (the
    /// suites' storage flags, -saUITest; deleted after), opened straight on /rabbis, every request still through the pin.
    func testRabbisHeaderNotch() throws {
        // gate-walk.sh names its Simulators "gate-notch-<device>"
        let dev = (env["SIMULATOR_DEVICE_NAME"] ?? "?").replacingOccurrences(of: "gate-notch-", with: "")
        let model = env["SIMULATOR_MODEL_IDENTIFIER"] ?? "?"
        // the status bar's height on each device (its safe-area inset, points): the Dynamic Island phones 59 (16 Pro: 62),
        // the Home-button SE 20
        let insets: [String: Double] = ["iPhone16,1": 59, "iPhone16,2": 59, "iPhone15,4": 59, "iPhone15,5": 59, "iPhone17,1": 62, "iPhone17,2": 62,
                                        "iPhone17,3": 59, "iPhone17,4": 59, "iPhone14,6": 20, "iPhone12,8": 20]
        let statusBar = insets[model] ?? (dev.contains("SE") ? 20 : 59)
        let label = "\(dev)"
        var token: String?
        defer { if let token { _ = try? notchHTTP("DELETE", "/me", token: token) } }
        let (ms, minted) = try notchHTTP("POST", "/auth/guest", body: Data("{}".utf8))
        guard (200..<300).contains(ms), let o = (try? JSONSerialization.jsonObject(with: minted)) as? [String: Any],
              let t = o["token"] as? String, let user = o["user"],
              let ud = try? JSONSerialization.data(withJSONObject: user) else {
            check("\(label): the Rabbis search bar stays below the status bar", false, "the test's guest could not be minted (\(ms))")
            return
        }
        token = t
        // -saGateOldUi (2026-12-16): the walk's shell is a person on the new interface now; this layout check is of the
        // OLD interface's Rabbis header (what the kill switch brings back) — the new one's safe areas are simwalk.mjs's
        let (app, _) = launch(["-saGateOldUi", "-saUITest", "-saUITestToken", t, "-saUITestUser", String(decoding: ud, as: UTF8.self),
                               "-saStartURL", "https://scrollanytime.com/rabbis?app=ios"])
        mark("notch", "\(dev) \(model) status bar \(Int(statusBar)) pt")
        let pill = app.buttons.matching(NSPredicate(format: "label == %@", "Search rabbis, topics, words")).firstMatch
        // A REQUEST THE VM DROPPED IS TRIED AGAIN, ONCE, AS A PERSON WOULD (deploy21, 2026-11-08): the iPhone 15 Pro's
        // page answered "Couldn't load the rabbis." with its Retry (the app's own state for a failed request) while the
        // proxy waited 107 s for the first byte of the wall's previews; live answered the same requests in 0.12 s. One tap
        // on Retry, named in the check's detail; a second failure still fails.
        var retriedNote = ""
        let pillUp = waitFor(90, every: 1) {
            if pill.exists { return true }
            if retriedNote.isEmpty, let again = app.buttons.matching(NSPredicate(format: "label == 'Retry' OR label == 'Try again'")).allElementsBoundByIndex.first(where: { $0.exists && $0.isHittable }) {
                retriedNote = " · the page said it could not load the rabbis, Retry tapped once"
                mark("page-retry", "/rabbis")
                again.tap()
            }
            return false
        }
        guard pillUp else {
            shot("notch-\(dev)-no-wall")
            check("\(label): the Rabbis search bar stays below the status bar", false, "the Rabbis page never showed its search bar in 90 s")
            return
        }
        Thread.sleep(forTimeInterval: 2)
        let top0 = pill.frame.minY
        shot("notch \(dev) top")
        // to the bottom: swipe until the last row of the page ("Don't see your rabbi? Ask for him.") is on screen, then
        // twice more so the list rests against its end
        let last = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "see your rabbi")).firstMatch
        // on screen by its frame: web content keeps every element in the tree, and the floating tab bar can make a row
        // read as not hittable
        let screenH = app.frame.height
        let onScreen = { () -> Bool in last.exists && last.frame.minY >= 0 && last.frame.maxY <= screenH && last.frame.height > 0 }
        // the search bar is read after EVERY swipe on the way down, not only at the end: the bug the owner saw is in the
        // middle of the scroll (the old build's pill slid under the clock and a bar faded in only once it had left)
        var swipes = 0
        var lowest = top0
        var lowestAt = 0
        let sample = { (i: Int) in
            let y = pill.exists ? pill.frame.minY : -999
            if y < lowest { lowest = y; lowestAt = i }
        }
        while swipes < 60 && !onScreen() {
            app.swipeUp()
            swipes += 1
            sample(swipes)
        }
        let reached = onScreen()
        for i in 0..<2 { app.swipeUp(velocity: .fast); sample(swipes + i + 1) }
        Thread.sleep(forTimeInterval: 2)
        let f = pill.frame
        sample(swipes + 3)
        shot("notch \(dev) bottom")
        let below = f.minY >= statusBar - 0.5 && lowest >= statusBar - 0.5
        let still = abs(f.minY - top0) <= 1
        let numbers = "status bar \(Int(statusBar)) pt (\(model)); the search bar's top edge at \(String(format: "%.1f", f.minY)) pt at the bottom of the list (\(String(format: "%.1f", top0)) at the top, lowest \(String(format: "%.1f", lowest)) after swipe \(lowestAt)), \(swipes + 2) swipes\(retriedNote)"
        check("\(label): the Rabbis search bar stays below the status bar", reached && below,
              reached ? numbers : "the bottom of the list was never reached in \(swipes) swipes; \(numbers)")
        check("\(label): the Rabbis search bar never moves on scroll", reached && still, numbers)
    }

    func notchHTTP(_ method: String, _ path: String, token: String? = nil, body: Data? = nil) throws -> (Int, Data) {
        var last: Error?
        // a freshly booted Simulator can fail TLS (-1200) for its first minute or two: keep asking
        for attempt in 0..<8 {
            if attempt > 0 { Thread.sleep(forTimeInterval: attempt < 3 ? 3 : 12) }
            var req = URLRequest(url: URL(string: "https://scrollanytime.com" + path)!)
            req.httpMethod = method
            req.timeoutInterval = 30
            // the shell's marker: Ops files this guest under Test suite, never as a person
            req.setValue("ScrollAnytime-XCUITest SAUITest", forHTTPHeaderField: "User-Agent")
            if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            if let body {
                req.httpBody = body
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            let sem = DispatchSemaphore(value: 0)
            var result: (Int, Data)?
            URLSession.shared.dataTask(with: req) { data, response, error in
                if let error { last = error } else { result = ((response as? HTTPURLResponse)?.statusCode ?? 0, data ?? Data()) }
                sem.signal()
            }.resume()
            if sem.wait(timeout: .now() + 40) == .timedOut { last = URLError(.timedOut); continue }
            if let result, result.0 < 500 { return result }
        }
        throw last ?? URLError(.badServerResponse)
    }
}
