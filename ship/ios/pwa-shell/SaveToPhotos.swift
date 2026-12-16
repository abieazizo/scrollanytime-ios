import UIKit
import WebKit
import Photos
import AVFoundation
import Network

/// SAVE TO PHOTOS (the owner's spec of 2026-10-14) — the web app's `saveToPhotos` message handler.
/// app/src/lib/nativeSave.ts is the other side of this contract:
///
///   JS → shell   { action: "save", id, url, name }   download the clip's file, ask for add-only Photos
///                                                    access (never the whole library), write the video
///                                                    into the camera roll, delete the temporary copy
///                { action: "openSettings" }          this app's page in iOS Settings, where its Photos
///                                                    switch is
///   shell → JS   sa-photos  { id, phase: "progress", received, total }
///                           { id, phase: "saving" }                       the bytes are in, Photos writes
///                           { id, phase: "done", ok: true, duration }
///                           { id, phase: "done", ok: false, error }       denied · network · unsupported ·
///                                                                         disk_full · failed
///
/// Why native: a web page inside WKWebView cannot write to Photos at all, and a host app without
/// NSPhotoLibraryAddUsageDescription gets a share sheet with no "Save Video" in it (the owner's report).
/// With the key in Info.plist iOS can ask — once — and "Save Video" also returns to the share sheet.
///
/// Before the page's first script runs `window.__saShell.photos` is 1 (WebView.swift), so the page calls
/// this instead of the share sheet; an older shell has neither and the page falls back.
final class SaveToPhotos: NSObject, URLSessionDownloadDelegate {
    static let shared = SaveToPhotos()

    private struct Job {
        let id: String
        var sentAt: Date
        var total: Int64
        var checkedSpace: Bool
        /// the error this job already decided on (disk space), so the cancellation is not read as a network failure
        var decided: String?
    }

    /// taskIdentifier → job; touched only on `queue`
    private var jobs: [Int: Job] = [:]
    private let queue = DispatchQueue(label: "com.scrollanytime.save-to-photos")
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30 // no byte for 30 s: the link is gone, say so
        config.timeoutIntervalForResource = 15 * 60
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let ops = OperationQueue()
        ops.maxConcurrentOperationCount = 1
        ops.underlyingQueue = queue
        return URLSession(configuration: config, delegate: self, delegateQueue: ops)
    }()

    // MARK: the page's messages

    static func handle(_ message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let action = body["action"] as? String else { return }
        switch action {
        case "save":
            let id = (body["id"] as? String) ?? ""
            guard let raw = body["url"] as? String, let url = URL(string: raw), isOurs(url) else {
                // only the app's own files: the page is ours, but the shell checks anyway
                done(id, error: "failed")
                return
            }
            shared.save(id: id, url: url)
        case "openSettings":
            openSettings()
        default:
            break
        }
    }

    /// https on the app's own origin — the files are served from scrollanytime.com/video/…
    static func isOurs(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        return allowedOrigins.contains(host)
    }

    /// Settings → Scroll Anytime: the Photos row is there once the app has asked (Add Photos Only)
    static func openSettings() {
        DispatchQueue.main.async {
            guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
            UIApplication.shared.open(url)
        }
    }

    // MARK: events to the page

    static func emit(_ detail: [String: Any]) {
        NotifyBridge.emit("sa-photos", detail)
    }

    static func done(_ id: String, error: String) {
        emit(["id": id, "phase": "done", "ok": false, "error": error])
        log("save \(id) failed: \(error)")
    }

    static func log(_ line: String) {
        NSLog("SA-PHOTOS %@", line)
    }

    // MARK: one save

    /// Ask first, download second: a "Don't Allow" costs the person no data, and the prompt comes up the
    /// moment they tap rather than after the file has arrived.
    func save(id: String, url: URL) {
        Self.log("save \(id) asked for \(url.path)")
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if status == .notDetermined {
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { granted in
                Self.log("save \(id): the person answered \(granted.rawValue)")
                self.proceed(id: id, url: url, status: granted)
            }
        } else {
            proceed(id: id, url: url, status: status)
        }
    }

    private func proceed(id: String, url: URL, status: PHAuthorizationStatus) {
        switch status {
        case .authorized, .limited:
            queue.async {
                let task = self.session.downloadTask(with: url)
                self.jobs[task.taskIdentifier] = Job(id: id, sentAt: .distantPast, total: 0, checkedSpace: false, decided: nil)
                task.resume()
            }
        default:
            // denied or restricted: the page shows "Allow Scroll Anytime to save to Photos" + Open Settings
            Self.done(id, error: "denied")
        }
    }

    // MARK: URLSessionDownloadDelegate (on `queue`)

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard var job = jobs[downloadTask.taskIdentifier] else { return }
        let total = max(0, totalBytesExpectedToWrite)
        if !job.checkedSpace, total > 0 {
            job.checkedSpace = true
            // the temporary copy and Photos' own copy both need the room
            if let free = Self.freeBytes(), free < total * 2 + 50_000_000 {
                job.decided = "disk_full"
                jobs[downloadTask.taskIdentifier] = job
                downloadTask.cancel()
                return
            }
        }
        job.total = total
        let now = Date()
        // ten times a second is plenty for a ring; the last bytes always get through below
        if now.timeIntervalSince(job.sentAt) >= 0.1 {
            job.sentAt = now
            Self.emit(["id": job.id, "phase": "progress", "received": totalBytesWritten, "total": total])
        }
        jobs[downloadTask.taskIdentifier] = job
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard var job = jobs[downloadTask.taskIdentifier] else { return }
        let http = downloadTask.response as? HTTPURLResponse
        guard let http, http.statusCode == 200 else {
            job.decided = "network"
            jobs[downloadTask.taskIdentifier] = job
            Self.log("save \(job.id): HTTP \(http?.statusCode ?? -1)")
            return
        }
        // the file lives only until this method returns: move it now, under a name Photos can read
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sa-save-\(UUID().uuidString).mp4")
        do {
            try FileManager.default.moveItem(at: location, to: file)
        } catch {
            job.decided = Self.isOutOfSpace(error) ? "disk_full" : "failed"
            jobs[downloadTask.taskIdentifier] = job
            return
        }
        let type = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? 0
        Self.emit(["id": job.id, "phase": "progress", "received": size, "total": max(size, job.total)])
        job.decided = "saving"
        jobs[downloadTask.taskIdentifier] = job
        let id = job.id
        Self.emit(["id": id, "phase": "saving"])
        guard type.hasPrefix("video/mp4") || type.hasPrefix("video/quicktime") else {
            try? FileManager.default.removeItem(at: file)
            Self.log("save \(id): served as \(type)")
            Self.done(id, error: "unsupported")
            return
        }
        Self.writeToPhotos(id: id, file: file)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let job = jobs.removeValue(forKey: task.taskIdentifier) else { return }
        if job.decided == "saving" { return } // Photos has it from here
        if let decided = job.decided {
            Self.done(job.id, error: decided)
            return
        }
        if let error {
            Self.log("save \(job.id): \(error.localizedDescription)")
            Self.done(job.id, error: Self.isOutOfSpace(error) ? "disk_full" : "network")
        }
    }

    // MARK: Photos

    /// Photos takes the file, the temporary copy goes, the page hears how it went. The success haptic is
    /// played here, at the moment Photos says yes — the same moment the page draws its checkmark.
    private static func writeToPhotos(id: String, file: URL) {
        // what the file is, measured — the page's report and the XCUITest's log both carry it
        let duration = CMTimeGetSeconds(AVURLAsset(url: file).duration)
        guard UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(file.path) else {
            try? FileManager.default.removeItem(at: file)
            log("save \(id): Photos cannot play this file")
            done(id, error: "unsupported")
            return
        }
        var placeholder: String?
        PHPhotoLibrary.shared().performChanges({
            let request = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: file)
            placeholder = request?.placeholderForCreatedAsset?.localIdentifier
        }) { ok, error in
            try? FileManager.default.removeItem(at: file)
            if ok {
                log("save \(id) saved: asset \(placeholder ?? "?"), \(String(format: "%.2f", duration)) s")
                DispatchQueue.main.async {
                    let haptic = UINotificationFeedbackGenerator()
                    haptic.prepare()
                    haptic.notificationOccurred(.success)
                }
                emit(["id": id, "phase": "done", "ok": true, "duration": duration.isFinite ? duration : 0])
                return
            }
            log("save \(id): Photos refused — \(error.map { "\(($0 as NSError).domain) \(($0 as NSError).code) \($0.localizedDescription)" } ?? "no error")")
            done(id, error: photosError(error))
        }
    }

    private static func photosError(_ error: Error?) -> String {
        guard let error else { return "failed" }
        if isOutOfSpace(error) { return "disk_full" }
        if let e = error as? PHPhotosError {
            switch e.code {
            case .accessUserDenied, .accessRestricted: return "denied"
            case .notEnoughSpace: return "disk_full"
            case .invalidResource: return "unsupported"
            default: return "failed"
            }
        }
        return "failed"
    }

    private static func isOutOfSpace(_ error: Error) -> Bool {
        let e = error as NSError
        if e.domain == NSCocoaErrorDomain && e.code == NSFileWriteOutOfSpaceError { return true }
        if e.domain == NSPOSIXErrorDomain && e.code == Int(ENOSPC) { return true }
        if let under = e.userInfo[NSUnderlyingErrorKey] as? Error { return isOutOfSpace(under) }
        return false
    }

    private static func freeBytes() -> Int64? {
        let values = try? FileManager.default.temporaryDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }
}

/// THE XCUITEST'S HOOKS (2026-10-14) — dormant unless the app is launched with -saUITest, which only a
/// test runner (xcodebuild, simctl) can pass: an App Store install never receives launch arguments. With
/// it the page starts the way the automated suites start it — zerem.suite and the one-time flags, so no
/// sign-in step, card or coach stands between the feed and the More sheet — signed in as the guest the
/// test minted (-saUITestToken / -saUITestUser; the test deletes that guest afterwards), with " SAUITest"
/// on the user-agent so Ops files it under Test suite, never as a person, and -saStartURL opens the clip
/// the test chose (our origin only). ship/ios/pwa-shellUITests/SaveToPhotosUITests.swift drives it.
enum UITestHooks {
    static var on: Bool { ProcessInfo.processInfo.arguments.contains("-saUITest") }

    private static func value(_ flag: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// the clip the test opens on: https, our origin, nothing else
    static var startURL: URL? {
        guard on || gate, let raw = value("-saStartURL"), let url = URL(string: raw), SaveToPhotos.isOurs(url) else { return nil }
        return url
    }

    /// the page's storage before its first script, as the suites set it (scripts/perf/perf.mjs)
    static func documentStartScript() -> String? {
        guard on else { return gateScript() }
        var setup: [String: String] = ["zerem.suite": "1"]
        for k in ["zerem.onboarded", "zerem.landing.seen", "zerem.card.rabbis", "zerem.ask.account", "zerem.ask.goal", "zerem.ask.notify", "zerem.coach.swipe", "zerem.coach.doubletap", "zerem.coach.speed", "zerem.intro.done", "zerem.dlcard.seen"] {
            setup[k] = "1"
        }
        if let token = value("-saUITestToken"), let user = value("-saUITestUser") {
            setup["zerem.token"] = token
            setup["zerem.user"] = user
        }
        guard let data = try? JSONSerialization.data(withJSONObject: setup, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else { return nil }
        return "(function(){try{var s=\(json);for(var k in s){localStorage.setItem(k,s[k]);}sessionStorage.setItem('zerem.soundprompt','1');}catch(e){}})();" + sawScript
    }

    /// "Saved to Photos" is on screen for about three seconds (the row's checkmark, then the toast), and one
    /// accessibility snapshot of the feed can take longer than that — the test missed it (run 38655601404)
    /// although the save had worked. So, under the test only, the page's own words are watched as they
    /// appear and each appearance is posted to the shell, which keeps it where the test can read it at any
    /// time (`saw`). It records what the page put on screen; it changes nothing the page does.
    private static let sawScript = """
    (function(){var last=0;function hit(){var now=Date.now();if(now-last<1500)return;last=now;try{window.webkit.messageHandlers.sa.postMessage('uitest-saw:Saved to Photos')}catch(e){}}
    function has(n){var t=n&&n.textContent;return !!t&&t.indexOf('Saved to Photos')!==-1}
    new MutationObserver(function(ms){for(var i=0;i<ms.length;i++){var m=ms[i];if(m.type==='characterData'){if(has(m.target)){hit();return}continue}
    for(var j=0;j<m.addedNodes.length;j++){if(has(m.addedNodes[j])){hit();return}}}}).observe(document,{childList:true,subtree:true,characterData:true});})();
    """

    private static var sawCount = 0
    private static var markers: [String: UILabel] = [:]

    /// a native label only the test reads (2 pt, nearly transparent): `id` is its accessibility identifier.
    /// Early in a launch the web view may not be in a window yet: it tries again, for up to ten seconds.
    private static func marker(_ id: String, _ text: String, attempt: Int = 0) {
        let label: UILabel
        if let existing = markers[id] {
            label = existing
        } else {
            guard let window = PWAShell.webView?.window else {
                if attempt < 20 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { marker(id, text, attempt: attempt + 1) } }
                return
            }
            label = UILabel(frame: CGRect(x: 0, y: 0, width: 2, height: 2))
            label.alpha = 0.05
            label.isAccessibilityElement = true
            label.accessibilityIdentifier = id
            window.addSubview(label)
            markers[id] = label
        }
        label.accessibilityLabel = text
    }

    /// the page put "Saved to Photos" on screen: count it on a native label the test reads
    static func saw(_ text: String) {
        guard on || gate else { return }
        DispatchQueue.main.async {
            sawCount += 1
            marker("sa-uitest-saw", "SA-UITEST saw \(text) \(sawCount)")
            SaveToPhotos.log("the page said \"\(text)\" (\(sawCount))")
        }
    }

    /// THE SESSION'S KEYCHAIN COPY, AS THE TEST SEES IT (2026-10-22, SessionPersistUITests): the person the page
    /// last saved through the `session` bridge — "none" after a clear. It names the user id, nothing else.
    static func sessionSaved(_ json: String?) {
        guard on || gate else { return }
        var who = "none"
        if let json, let data = json.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let user = obj["user"] as? [String: Any], let id = user["id"] as? String {
            who = id
        }
        DispatchQueue.main.async {
            marker("sa-uitest-session", "SA-UITEST session \(who)")
            SaveToPhotos.log("the page saved its session to the Keychain (\(who))")
        }
    }

    private static var wiped = false
    /// `-saUITestWipeWebData`: once per launch, before the first page loads, the WHOLE web data store goes —
    /// localStorage, IndexedDB, caches and every cookie — as an evicted store would. True when the wipe started
    /// (the caller loads in `then`, once it is done); false otherwise, and nothing happens.
    static func wipeWebDataOnce(_ then: @escaping () -> Void) -> Bool {
        guard on || gate, ProcessInfo.processInfo.arguments.contains("-saUITestWipeWebData"), !wiped else { return false }
        wiped = true
        WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {
            DispatchQueue.main.async {
                // the shell's own platform cookie went with everything else: it is the shell's to put back
                if let webView = PWAShell.webView { setCustomCookie(webView: webView) }
                marker("sa-uitest-wiped", "SA-UITEST wiped")
                SaveToPhotos.log("the web data store was wiped (-saUITestWipeWebData)")
                then()
            }
        }
        return true
    }
}

// MARK: THE RELEASE GATE'S WALK (the owner, 2026-11-02: "NOTHING DEPLOYS WITHOUT PASSING IT")

/// `-saGate`: the release gate's walk (ship/ios/pwa-shellUITests/GateWalkUITests.swift, run by ship/ios/gate-walk.sh).
/// Unlike -saUITest it sets NO storage flag and mints nobody — the page runs the REAL first-run path, the
/// onboarding and the three tips included — and it only WATCHES: a script at document start reports what the
/// page put on screen (the phrases the test names in -saGateWatch), every [load] line (current → first moving
/// frame, per clip), the route and the navigation stack, page errors and each new document; the shell adds its
/// own moments (the launch, its offline page, "Still connecting…", a dead content process). Everything lands in
/// a folder on the HOST (-saGateDir, default /tmp/sa-gate — a Simulator app writes host paths): events.jsonl,
/// every event with the shell's clock, and state.json, what the test polls instead of slow accessibility queries.
/// The user-agent says " SAUITest SAGate" (worker/src/domain/ops.ts files it under Test suite).
/// SINCE 2026-12-16 THE WALK IS A PERSON ON THE NEW INTERFACE: the watcher sets `zerem.nu.person` before the page's own
/// code runs (gateScript), so the page draws app/src/nu/ as it does for everybody; `-saGateOldUi` keeps the old one.
extension UITestHooks {
    static var gate: Bool { ProcessInfo.processInfo.arguments.contains("-saGate") }

    private static let gateQueue = DispatchQueue(label: "com.scrollanytime.gate")
    private static var gateState: [String: Any] = ["seen": [String: Double](), "loads": 0, "docs": 0, "errors": 0, "wall": 0, "died": 0, "playing": 0]

    private static var gateDir: URL? {
        guard gate else { return nil }
        let url = URL(fileURLWithPath: value("-saGateDir") ?? "/tmp/sa-gate", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// THE PIN REACHES THE PAGE (2026-11-04). The Simulator's WebKit does not take the Mac's system proxy for its own
    /// requests: in the 11-03 walk all 1,802 of the app's web connections were HTTP/3 straight to Cloudflare and none
    /// went to the proxy, so the page and its API ran on the LIVE build while curl's check through the proxy said
    /// "pinned". `-saGateProxy host:port` sends everything this data store loads through that proxy (HTTP CONNECT: TCP).
    static func gateProxy(_ store: WKWebsiteDataStore) {
        guard gate, let hp = value("-saGateProxy"), let i = hp.lastIndex(of: ":"),
              let n = UInt16(hp[hp.index(after: i)...]), let port = NWEndpoint.Port(rawValue: n) else { return }
        let to = NWEndpoint.hostPort(host: NWEndpoint.Host(String(hp[..<i])), port: port)
        store.proxyConfigurations = [ProxyConfiguration(httpCONNECTProxy: to, tlsOptions: nil)]
        gateNote("proxy", ["to": hp])
    }

    /// the shell's own moment, for the record (no-op without -saGate)
    static func gateNote(_ kind: String, _ extra: [String: Any] = [:]) {
        guard gate else { return }
        var e = extra
        e["ev"] = kind
        record(e)
    }

    /// what the page's watcher posted ("gate:<json>")
    static func gateEvent(_ json: String) {
        guard gate, let data = json.data(using: .utf8), let e = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        record(e)
    }

    private static func record(_ event: [String: Any]) {
        let t = (Date().timeIntervalSince1970 * 1000).rounded()
        gateQueue.async {
            guard let dir = gateDir else { return }
            var e = event
            e["t"] = t
            let count = { (k: String) in gateState[k] = (gateState[k] as? Int ?? 0) + 1 }
            switch e["ev"] as? String ?? "" {
            case "saw":
                if let k = e["k"] as? String {
                    var seen = gateState["seen"] as? [String: Double] ?? [:]
                    if seen[k] == nil { seen[k] = t }
                    gateState["seen"] = seen
                }
            case "load":
                count("loads")
                gateState["lastLoad"] = e["line"]
                if let l = e["line"] as? String, !l.contains(" left "), gateState["firstLoadAt"] == nil { gateState["firstLoadAt"] = t }
            case "route": gateState["route"] = e["r"]; gateState["nav"] = e["nav"]
            case "playing":
                gateState["playing"] = e["on"]
                if (e["on"] as? Int) == 1, gateState["firstPlayingAt"] == nil { gateState["firstPlayingAt"] = t }
            case "streak": gateState["streak"] = e["text"]
            // THE FEED'S INDEX (incident 2026-11-08: the walk asserts that a swipe from where a thumb starts moves the feed)
            case "index": gateState["index"] = e["i"]
            case "doc": count("docs"); gateState["href"] = e["href"]
            case "build": gateState["build"] = e["sha"]
            case "error": count("errors")
            case "wall-shell", "wall-web": gateState["wall"] = 1
            case "webcontent-died": count("died")
            case "launch": gateState["launchAt"] = t
            // THE GHOST, timed by the watcher (2026-11-07): each clip start's ms to the rail under 40 %, each touch's to above 95 %
            case "ghostplay", "ghosttouch":
                let k = (e["ev"] as? String) == "ghostplay" ? "ghostPlays" : "ghostTouches"
                var list = gateState[k] as? [[String: Any]] ?? []
                if list.count < 60 { list.append(e) }
                gateState[k] = list
            case "ghostprobe": gateState["ghostProbe"] = e
            // THE TIPS AND THE MOMENTS as the app records them (the release gate, 2026-11-08): why the tips ended
            // (app/src/feed/tips/tips.ts noteTips), and every decision of the one scheduler (lib/moments.ts momentLog)
            case "tips": gateState["tips"] = e
            case "moment":
                var moments = gateState["moments"] as? [[String: Any]] ?? []
                if moments.count < 200 { moments.append(e) }
                gateState["moments"] = moments
            // THE SHABBAT LOCK: the app's own state as it changes, and the simulator test's thirty results
            case "lock": gateState["lock"] = e
            case "lockcases": gateState["lockCases"] = e["results"]
            // THE WALK IS A PERSON SINCE 2026-12-16: which interface the page drew (html[data-nu]), and the sign-in sheet
            // at the third clip as it rises and goes (html[data-wall]) — "signinWall", never "wall" (that is the offline page)
            case "nu": gateState["nu"] = e["on"]
            case "signin-wall":
                gateState["signinWall"] = e["up"]
                if (e["up"] as? Int) == 1, gateState["signinWallAt"] == nil { gateState["signinWallAt"] = t }
                if (e["up"] as? Int) == 0, gateState["signinWallAt"] != nil { gateState["signinWallPassedAt"] = t }
            // the new interface's handles (gateScript): where each control can be pressed, whether the clip in view is
            // saved, the island on show, the onboarding, My Torah's saved rows, and the controls 3 s into a playing clip
            case "rects": gateState["rects"] = e["r"]; gateState["saved"] = e["saved"]
            case "island":
                gateState["island"] = e["kind"]
                if let k = e["kind"] as? String, !k.isEmpty {
                    var list = gateState["islands"] as? [[String: Any]] ?? []
                    if list.count < 40 { list.append(["kind": k, "t": t]) }
                    gateState["islands"] = list
                }
            case "islandwait": gateState["islandWait"] = e
            case "ob":
                gateState["ob"] = e["up"]
                if (e["up"] as? Int) == 1 { gateState["obSeen"] = 1 }
            case "mytorah": gateState["myTorah"] = e["text"]
            case "title": gateState["title"] = e["text"]
            // who the page says it is: "account" or "guest" (its stored session's kind, read, never written)
            case "who": gateState["who"] = e["kind"]
            // the sign-in sheet's own step (methods, email, code), how many characters its email field holds, its one line of error
            case "wallstep":
                gateState["wallStep"] = e["step"]; gateState["wallBusy"] = e["busy"]; gateState["wallTyped"] = e["typed"]; gateState["wallError"] = e["err"]
            case "nuchrome":
                var list = gateState["nuChrome"] as? [[String: Any]] ?? []
                if list.count < 40 { list.append(e) }
                gateState["nuChrome"] = list
            default: break
            }
            gateState["t"] = t
            if let line = try? JSONSerialization.data(withJSONObject: e, options: [.sortedKeys]) {
                let file = dir.appendingPathComponent("events.jsonl")
                if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
                if let h = try? FileHandle(forWritingTo: file) {
                    h.seekToEndOfFile()
                    h.write(line)
                    h.write("\n".data(using: .utf8)!)
                    try? h.close()
                }
            }
            if let state = try? JSONSerialization.data(withJSONObject: gateState, options: [.sortedKeys]) {
                try? state.write(to: dir.appendingPathComponent("state.json"), options: .atomic)
            }
        }
    }

    /// the watcher: posts on change only, and never touches the page's own state — but for the one key that says the
    /// run is a person (below), so the page draws the interface people get
    static func gateScript() -> String? {
        guard gate else { return nil }
        // [[key, phrase], …] from the test: the words whose first appearance it waits for
        let watch = value("-saGateWatch") ?? "[]"
        // the ghost probe (testSignedInTour): three clip starts with no touch, timed from outside the app's code
        let ghostProbe = ProcessInfo.processInfo.arguments.contains("-saGateGhostProbe") ? "1" : "0"
        // THE WALK IS A PERSON (2026-12-16). The gate's user agent (" SAUITest SAGate") keeps one of our runs on the OLD
        // interface (app/src/lib/nu.ts automated()), and since 2026-12-08 nobody else is on it: the walk judged an app
        // no person gets. A run is a person when `zerem.nu.person` is 1 before the page's own code runs — the one door
        // the app already has for it (scripts/newui/everyone.mjs uses the same). This is the watcher's ONLY write, and
        // it is to that one key. `-saGateOldUi` leaves it unset: the old interface (what the kill switch brings back).
        let person = ProcessInfo.processInfo.arguments.contains("-saGateOldUi") ? "" : "try{localStorage.setItem('zerem.nu.person','1')}catch(e){}"
        return """
        (function(){if(window.__saGate)return;window.__saGate=1;\(person)
        var W=\(watch);var seen={};
        function post(o){try{window.webkit.messageHandlers.sa.postMessage('gate:'+JSON.stringify(o))}catch(e){}}
        post({ev:'doc',href:location.href,at:Date.now()});
        fetch('/version',{cache:'no-store'}).then(function(r){return r.json()}).then(function(j){post({ev:'build',sha:String(j.sha||''),at:Date.now()})}).catch(function(e){post({ev:'build',sha:'',err:String(e&&e.message||e).slice(0,120),at:Date.now()})});
        function look(n){var t=n&&n.textContent;if(!t)return;for(var i=0;i<W.length;i++){var k=W[i][0];var x=seen[k]?-1:t.indexOf(W[i][1]);if(x!==-1){seen[k]=1;post({ev:'saw',k:k,text:t.slice(x,x+90),at:Date.now()})}}}
        new MutationObserver(function(ms){for(var i=0;i<ms.length;i++){var m=ms[i];if(m.type==='characterData'){look(m.target);continue}for(var j=0;j<m.addedNodes.length;j++)look(m.addedNodes[j])}}).observe(document,{childList:true,subtree:true,characterData:true});
        var L=window.__saLoad=window.__saLoad||[];var push=L.push;L.push=function(l){post({ev:'load',line:String(l),at:Date.now()});return push.apply(this,arguments)};
        window.addEventListener('error',function(e){post({ev:'error',msg:String(e.message||'').slice(0,200),at:Date.now()})});
        window.addEventListener('unhandledrejection',function(e){post({ev:'error',msg:('rejection '+String(e.reason&&e.reason.message||e.reason||'')).slice(0,200),at:Date.now()})});
        var r0='',p0=-1,s0='',d0=0;
        setInterval(function(){try{var n=Date.now();if(n-d0<5000)return;d0=n;
          post({ev:'dom',nodes:document.getElementsByTagName('*').length,videos:document.getElementsByTagName('video').length,srcs:[].filter.call(document.getElementsByTagName('video'),function(v){return !!(v.currentSrc||v.src)}).length,imgs:document.images.length,canvases:document.getElementsByTagName('canvas').length,at:n})}catch(e){}},1000);
        setInterval(function(){try{
          var r=location.pathname+location.search,nav='';try{nav=window.__saNav?JSON.stringify(window.__saNav()):''}catch(e){}
          if(r+nav!==r0){r0=r+nav;post({ev:'route',r:r,nav:nav,at:Date.now()})}
          var vs=document.getElementsByTagName('video'),p=0;for(var i=0;i<vs.length;i++){var v=vs[i];if(!v.paused&&v.readyState>=3&&v.currentTime>0.05)p=1}
          if(p!==p0){p0=p;post({ev:'playing',on:p,at:Date.now()})}
          var sc=document.querySelector('.feed-scroll');var ix=sc?Math.round(sc.scrollTop/Math.max(1,sc.clientHeight)):-1;if(ix!==i0){i0=ix;post({ev:'index',i:ix,at:Date.now()})}
          var sp=document.querySelector('[data-gate-streak],.streak-pill,[class*=StreakPill],.nu-flame,[aria-label*=streak i]');var s=sp?(sp.getAttribute('aria-label')||sp.textContent||'').trim():'';
          if(s!==s0){s0=s;post({ev:'streak',text:s,at:Date.now()})}
          var de=document.documentElement;var nu=de.hasAttribute('data-nu')?1:0;if(nu!==nu0){nu0=nu;post({ev:'nu',on:nu,at:Date.now()})}
          var wl=de.getAttribute('data-wall')==='1'?1:0;if(wl!==wl0){wl0=wl;post({ev:'signin-wall',up:wl,at:Date.now()})}
          if(nu===1){
            var R=rects();var sv=nuSave();var sp2=sv&&sv.getAttribute('aria-pressed')==='true'?1:0;var rs=JSON.stringify(R)+sp2;if(rs!==rs0){rs0=rs;post({ev:'rects',r:R,saved:sp2,w:innerWidth,h:innerHeight,at:Date.now()})}
            var isl=document.querySelector('section[data-nu="island"]');var ik=isl?String(isl.getAttribute('data-kind')||'')+':'+String(isl.getAttribute('data-face')||''):'';if(ik!==ik0){ik0=ik;post({ev:'island',kind:ik.split(':')[0],face:ik.split(':')[1]||'',label:isl?String(isl.getAttribute('aria-label')||'').slice(0,120):'',at:Date.now()})}
            var iw=window.__nuIsland;var iws=iw?String(iw.waits||'')+' | '+String(iw.heldBy||''):'';if(iws!==iw0){iw0=iws;post({ev:'islandwait',waits:iw?iw.waits:null,heldBy:iw?String(iw.heldBy||'').slice(0,160):null,at:Date.now()})}
            var ob=document.querySelector('[aria-label="Set up your feed"]')?1:0;if(ob!==ob0){ob0=ob;post({ev:'ob',up:ob,at:Date.now()})}
            var mt='';if(r.indexOf('/saves')===0){mt=[].map.call(document.querySelectorAll('[data-nu="saved-stack"],[data-nu="saved-clip"]'),tx).slice(0,14).join(' | ')}
            if(mt&&mt!==mt0){mt0=mt;post({ev:'mytorah',text:mt,at:Date.now()})}
            var tt='';var tl=document.querySelectorAll('[data-nu="clip-title"]');for(var ti=0;ti<tl.length;ti++){var tq=tl[ti].getBoundingClientRect();var tcy=tq.top+tq.height/2;if(tq.width>0&&tcy>0&&tcy<innerHeight){tt=tx(tl[ti]);break}}
            if(tt!==tt0){tt0=tt;post({ev:'title',text:tt,at:Date.now()})}
          }
          var wr=document.querySelector('.wall-root');var wf=wr?wr.querySelector('input.input'):null;var we=wr?wr.querySelector('.wall-error'):null;var ws=wr?String(wr.getAttribute('data-step')||'')+'|'+(wr.getAttribute('data-busy')?1:0)+'|'+(wf?String(wf.value||'').length:0)+'|'+(we?tx(we):''):'';
          if(ws!==ws0){ws0=ws;var wp=ws.split('|');post({ev:'wallstep',step:wp[0]||'',busy:Number(wp[1]||0),typed:Number(wp[2]||0),err:wp.slice(3).join('|'),at:Date.now()})}
          var wk='';try{wk=String((JSON.parse(localStorage.getItem('zerem.user')||'null')||{}).kind||'')}catch(e){}
          if(wk!==wk0){wk0=wk;post({ev:'who',kind:wk,at:Date.now()})}
          var lk=window.__saLock;if(lk){var ls=(lk.locked?1:0)+':'+(lk.checkedAt||0)+':'+(lk.answer&&lk.answer.killed?1:0);if(ls!==k0){k0=ls;post({ev:'lock',locked:lk.locked?1:0,checked:lk.checkedAt||0,reason:lk.reason||'',exempt:lk.answer&&lk.answer.exempt?1:0,place:lk.answer&&lk.answer.place?lk.answer.place.slug:null,at:Date.now()})}}
          var lc=window.__saLockCases;if(lc&&lc.done&&!lcSent){lcSent=1;post({ev:'lockcases',results:lc.results,at:Date.now()})}
          var tp=window.__saTips;if(tp){var ts=JSON.stringify(tp);if(ts!==tp0){tp0=ts;post({ev:'tips',step:tp.step,ended:tp.ended||null,started:tp.started?1:0,skipped:tp.skipped||null,gaveUp:tp.gaveUp||null,detached:tp.detached?1:0,at:Date.now()})}}
          var ml=window.__saMomentLog;if(ml){for(var q=0;q<ml.length;q++){var dc=ml[q];if(dc&&!dc.__saPosted){dc.__saPosted=1;post({ev:'moment',surface:dc.surface,fired:dc.fired?1:0,reason:String(dc.reason||'').slice(0,160),at:dc.at})}}}
        }catch(e){}},400);
        var k0='',lcSent=0,tp0='',i0=-2,nu0=-1,wl0=-1,rs0='',ik0='',iw0='',ob0=-1,mt0='',tt0='',wk0='?',ws0='?';
        // THE NEW INTERFACE'S OWN HANDLES (2026-12-16): where each control can be pressed right now (its `data-nu` name →
        // [x, y, w, h] in the page's points, only while a finger at its centre would land on it), whether the clip in
        // view is saved, the island, the onboarding, My Torah's saved rows. The walk presses by these and reads these:
        // the feed's accessibility tree is slow, and several of these controls are named only by the text inside them.
        // A handle is given only once it has stood still for two looks (a sheet on its way up is not pressed), with the
        // point to press: its centre, or the first of four others when something else takes the centre (the Follow
        // badge's own touch area lies over the middle of the rabbi's photo) — as the screen has it (less the visual
        // viewport's own offset: a keyboard pans the page under the finger).
        var HP=[[0.5,0.5],[0.5,0.25],[0.25,0.5],[0.75,0.5],[0.5,0.75]],PR={};
        var WANT={save:1,share:1,like:1,'rabbi-photo':1,follow:1,'share-whatsapp':1,'share-keep':1,'share-copy':1,'island-yes':1,'ob-skip':1,'ob-continue':1,'ob-topic':1,'saved-stack':1,'saved-clip':1,'rabbi-row':1,'rabbi-card':1,'see-all':1,watch:1,'rabbi-clip':1,back:1};
        function tx(e){return String(e.textContent||'').split(String.fromCharCode(10)).join(' ').trim().slice(0,120)}
        function hit(el){var q=el.getBoundingClientRect();if(q.width<=0||q.height<=0)return null;var vv=window.visualViewport,ox=vv?vv.offsetLeft:0,oy=vv?vv.offsetTop:0;for(var i=0;i<HP.length;i++){var px=q.left+q.width*HP[i][0],py=q.top+q.height*HP[i][1];if(px<0||py<0||px>innerWidth||py>innerHeight)continue;var h=document.elementFromPoint(px,py);if(h&&(h===el||el.contains(h)))return [Math.round(q.left),Math.round(q.top),Math.round(q.width),Math.round(q.height),Math.round(px-ox),Math.round(py-oy)]}return null}
        function rects(){var R={},NR={},els=document.querySelectorAll('[data-nu],[data-nu-tab],.nu-back,.nu-flame,.nu-tab,.nu-x,.wall-root .btn-google,.wall-root .btn-apple,.wall-root .btn-outline,.wall-root .btn-gold,.wall-root input.input,.wall-root .otp');for(var i=0;i<els.length;i++){var el=els[i],k=el.getAttribute('data-nu');if(k&&!WANT[k])k=null;if(!k){var tb=el.getAttribute('data-nu-tab'),c=el.classList;if(tb)k='tab-'+tb;else if(c.contains('nu-back'))k='pill-back';else if(c.contains('nu-flame'))k='flame';else if(c.contains('nu-tab'))k='top-'+tx(el).toLowerCase().split(' ').join('');else if(c.contains('nu-x'))k='sheet-close';else if(c.contains('btn-google'))k='wall-google';else if(c.contains('btn-apple'))k='wall-apple';else if(c.contains('btn-outline'))k='wall-email';else if(c.contains('btn-gold'))k='wall-send';else if(c.contains('otp'))k='wall-code';else if(el.tagName==='INPUT')k='wall-field'}if(!k||NR[k])continue;var h=hit(el);if(!h)continue;NR[k]=h.join(',');if(PR[k]===NR[k])R[k]=h}PR=NR;return R}
        function nuSave(){var bs=document.querySelectorAll('[data-nu="save"]');for(var i=0;i<bs.length;i++){var q=bs[i].getBoundingClientRect();var cy=q.top+q.height/2;if(q.width>0&&cy>0&&cy<innerHeight)return bs[i]}return null}
        var GP=\(ghostProbe);
        function eff(el){var o=1;for(var n=el;n&&n.nodeType===1;n=n.parentElement){var v=parseFloat(getComputedStyle(n).opacity);if(!isNaN(v))o*=v}return o}
        function railNow(){var bs=document.querySelectorAll('.feed-root .rail-save');var mid=innerHeight/2;for(var i=0;i<bs.length;i++){var r=bs[i].closest('.ui')||bs[i];var q=r.getBoundingClientRect();if(q.top<=mid&&q.bottom>=mid&&q.width>0)return bs[i]}return null}
        function until(ok,max,cb){var t0=performance.now();(function f(){var b=railNow();var o=b?eff(b):-1;if(b&&ok(o)){cb(Math.round(performance.now()-t0),o);return}if(performance.now()-t0>max){cb(-1,o);return}requestAnimationFrame(f)})()}
        var plays=0,lastV=null,lastT=0;
        var fr=[],fl=performance.now();(function tick(){var n=performance.now();fr.push(n-fl);if(fr.length>30)fr.shift();fl=n;requestAnimationFrame(tick)})();
        function frameMs(){var a=fr.slice().sort(function(x,y){return x-y});return a.length?Math.round(a[a.length>>1]):-1}
        document.addEventListener('playing',function(e){try{var v=e.target;if(!v||v.tagName!=='VIDEO')return;var q=v.getBoundingClientRect();var mid=innerHeight/2;if(!(q.top<=mid&&q.bottom>=mid))return;var now=performance.now();if(v===lastV&&now-lastT<3000)return;lastV=v;lastT=now;
          // THE NEW INTERFACE DOES NOT GHOST (app/src/feed/Feed.tsx: useGhostChrome is off under it): its reading is the
          // clip's own Save, 3 s into a clip that is still the one playing — it must still be there at full strength
          if(document.documentElement.hasAttribute('data-nu')){plays++;var pn=plays;if(pn>40)return;var s1=nuSave();var a0=s1?eff(s1):-1;setTimeout(function(){try{var s2=nuSave();var still=lastV===v&&!v.paused;post({ev:'nuchrome',n:pn,o0:Math.round(a0*100)/100,o:s2?Math.round(eff(s2)*100)/100:-1,still:still?1:0,at:Date.now()})}catch(x){}},3000);return}
          var b=railNow();var o0=b?eff(b):-1;var g=window.__saGhost;var held=g?(g.blocked||'')+(g.touchHeld?' touch':'')+(g.shellVoiceOver?' vo':'')+(g.assistive?' as':''):'';plays++;var n=plays;
          until(function(o){return o<0.4},1500,function(ms,o){post({ev:'ghostplay',n:n,ms:ms,frame:frameMs(),o0:Math.round(o0*100)/100,o:Math.round(o*100)/100,held:held,at:Date.now()})})}catch(x){}},true);
        window.addEventListener('pointerdown',function(){try{var b=railNow();if(!b)return;var o0=eff(b);if(o0>=0.4)return;until(function(o){return o>0.95},1000,function(ms,o){post({ev:'ghosttouch',ms:ms,frame:frameMs(),o0:Math.round(o0*100)/100,o:Math.round(o*100)/100,at:Date.now()})})}catch(x){}},true);
        if(GP===1){var gpStarted=0;var gpTimer=setInterval(function(){try{if(gpStarted||plays<1||!window.__saGateAdvance||!railNow())return;gpStarted=1;clearInterval(gpTimer);
          var step=0;function next(){step++;if(step>3){setTimeout(function(){post({ev:'ghostprobe',done:1,plays:plays,at:Date.now()})},2500);return}var before=plays;window.__saGateAdvance();var w=0;var iv=setInterval(function(){w++;if(plays>before||w>240){clearInterval(iv);setTimeout(next,2500)}},250)}
          setTimeout(next,2500)}catch(x){}},500)}
        })();
        """
    }
}
