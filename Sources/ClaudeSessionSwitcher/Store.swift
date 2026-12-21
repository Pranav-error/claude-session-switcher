import AppKit
import ApplicationServices
import Combine
import ServiceManagement

enum SessionState: Int, Comparable {
    case waiting = 0, done, working, idle
    static func < (a: SessionState, b: SessionState) -> Bool { a.rawValue < b.rawValue }
    var label: String {
        switch self {
        case .waiting: return "waiting for you"
        case .done: return "done"
        case .working: return "working"
        case .idle: return "idle"
        }
    }
}

struct SessionFile: Decodable {
    let pid: Int32
    let sessionId: String
    let cwd: String
    let name: String?
    let status: String?
    let startedAt: Double?
    let statusUpdatedAt: Double?

    // Claude records when the status last changed; use it so the clock survives app restarts.
    func statusDate(or fallback: Date) -> Date {
        statusUpdatedAt.map { Date(timeIntervalSince1970: $0 / 1000) } ?? fallback
    }
}

struct Session: Identifiable, Equatable {
    var id: String { sessionId }
    let pid: Int32
    let sessionId: String
    let cwd: String
    let name: String
    let aiTitle: String?
    let tty: String?
    let host: String?
    let state: SessionState
    let since: Date
    let note: String?
    let message: String?
    let startedAt: Double
    let project: String
    let action: String?
    let long: Bool
    var inWarp: Bool { host == "Warp" }

    var shortCwd: String {
        let home = Paths.home.path
        return cwd.hasPrefix(home) ? "~" + cwd.dropFirst(home.count) : cwd
    }
}

private struct Track {
    var state: SessionState
    var since: Date
    var waitStatusStamp: Double?
    var waitTranscript: Date?
    var message: String?
}

final class SessionStore: ObservableObject {
    @Published private(set) var sessions: [Session] = []
    @Published private(set) var axTrusted = AXIsProcessTrusted()
    @Published private(set) var jumpingId: String?
    @Published private(set) var learning = false
    @Published var overlayEnabled = UserDefaults.standard.object(forKey: "overlayEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(overlayEnabled, forKey: "overlayEnabled") }
    }
    @Published var soundEnabled = UserDefaults.standard.object(forKey: "soundEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(soundEnabled, forKey: "soundEnabled") }
    }
    @Published var badgeEnabled = UserDefaults.standard.object(forKey: "badgeEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(badgeEnabled, forKey: "badgeEnabled") }
    }
    @Published var longMinutes = UserDefaults.standard.object(forKey: "longMinutes") as? Int ?? 20 {
        didSet { UserDefaults.standard.set(longMinutes, forKey: "longMinutes") }
    }
    // True when the list was opened with Option held: shows the debug buttons.
    @Published var showDebug = false
    // Cat activities, each on by default: food bowl when a session finishes, walk to the mouse and meow
    // while one waits, nap after napMinutes idle, petting and the yarn ball.
    @Published var feedEnabled = UserDefaults.standard.object(forKey: "feedEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(feedEnabled, forKey: "feedEnabled") }
    }
    @Published var wakeEnabled = UserDefaults.standard.object(forKey: "wakeEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(wakeEnabled, forKey: "wakeEnabled") }
    }
    @Published var napEnabled = UserDefaults.standard.object(forKey: "napEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(napEnabled, forKey: "napEnabled") }
    }
    @Published var playEnabled = UserDefaults.standard.object(forKey: "playEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(playEnabled, forKey: "playEnabled") }
    }
    // Off: the cat stays put and only acts in place.
    @Published var roamEnabled = UserDefaults.standard.object(forKey: "roamEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(roamEnabled, forKey: "roamEnabled") }
    }
    @Published var napMinutes = UserDefaults.standard.object(forKey: "napMinutes") as? Int ?? 3 {
        didSet { UserDefaults.standard.set(napMinutes, forKey: "napMinutes") }
    }
    // Which of the 24 sticker cats he picked, 0-based in row order.
    @Published var catIndex = UserDefaults.standard.object(forKey: "catIndex") as? Int ?? Cat.defaultIndex {
        didSet {
            UserDefaults.standard.set(catIndex, forKey: "catIndex")
            Cat.index = catIndex
        }
    }
    // Defaults on; registers the bundle that is running, so only the installed copy turns it on by itself.
    @Published var startAtLogin = SMAppService.mainApp.status == .enabled {
        didSet {
            guard startAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            UserDefaults.standard.set(startAtLogin, forKey: "startAtLogin")
            do {
                if startAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch { NSLog("login item: %@", "\(error)") }
            startAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    let notifier = Notifier()
    private let tail = EventTail()
    private let titles = TitleReader()
    private var tracks: [String: Track] = [:]
    private var notes: [String: (text: String, at: Date)] = [:]
    private var hosts: [Int32: (tty: String?, host: String?)] = [:]
    private var files: [String: SessionFile] = [:]
    private var aiTitles: [String: String] = [:]
    private var actions: [String: String] = [:]
    private var projects: [String: String] = [:]
    // The working stretch (by its start time) each long-job alert was sent for, so each one alerts once.
    private var longAlerted: [String: Date] = [:]
    private var transcriptTimes: [String: Date] = [:]
    private var tabNames: [String: String]
    private var lastStamps: [String: Warp.Stamp] = [:]
    private var lastFocusSid: String?
    // When he last had each session in front; replayed Stop events older than this are not new news.
    private var seenAt: [String: Double]
    private var focusTimer: Timer?
    private var slots: [String: TabSlot]
    // Never cleared: a slot once learned stays known even if the tab cache is reset.
    private var lastSlots: [String: TabSlot]
    private var snapshotSignature: Set<String>?
    @Published private(set) var snapshotNote: String?
    private var timer: Timer?
    private let defaults = UserDefaults.standard

    init() {
        tabNames = defaults.dictionary(forKey: "tabNames") as? [String: String] ?? [:]
        seenAt = defaults.dictionary(forKey: "seenAt") as? [String: Double] ?? [:]
        lastSlots = defaults.data(forKey: "lastSlots").flatMap { try? JSONDecoder().decode([String: TabSlot].self, from: $0) } ?? [:]
        slots = defaults.data(forKey: "tabSlots").flatMap { try? JSONDecoder().decode([String: TabSlot].self, from: $0) } ?? [:]
        Cat.index = catIndex
    }

    func start() {
        let installed = Bundle.main.bundlePath.hasPrefix(Paths.home.appendingPathComponent("Applications").path)
        if installed && defaults.object(forKey: "startAtLogin") as? Bool ?? true { startAtLogin = true }
        tail.prepare()
        refresh()
        // Replay recent history silently so a relaunch keeps waiting and done marks without re-notifying.
        let cutoff = Date().timeIntervalSince1970 - 1800
        for e in tail.readNew() where e.ts >= cutoff { apply(e, live: false) }
        tail.watch { [weak self] in self?.pump() }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        focusTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in self?.trackFocus() }
        tick()
    }

    private func pump() {
        for e in tail.readNew() { apply(e, live: true) }
        publish()
    }

    private func tick() {
        axTrusted = AXIsProcessTrusted()
        for e in tail.readNew() { apply(e, live: true) }
        refresh()
        reconcile()
        clearFocusedDone()
        watchLongJobs()
        publish()
        writeStatus()
        snapshotIfChanged()
    }

    // Plain status snapshot for debugging without screenshots; lives in the app's own folder.
    private var statusTick = 0
    private func writeStatus() {
        statusTick += 1
        if statusTick % 5 == 1 { notifier.refreshAuthorization() }
        let rows: [[String: Any]] = sessions.map {
            ["pid": $0.pid, "name": $0.name, "aiTitle": $0.aiTitle ?? "", "state": $0.state.label,
             "since": $0.since.timeIntervalSince1970, "host": $0.host ?? "", "tty": $0.tty ?? "",
             "note": $0.note ?? "", "tabName": tabNames[$0.sessionId] ?? "",
             "slot": slots[$0.sessionId].map { "w\($0.window)t\($0.tab)" } ?? "",
             "project": $0.project, "action": $0.action ?? "", "long": $0.long]
        }
        let obj: [String: Any] = ["at": Date().timeIntervalSince1970, "accessibility": axTrusted,
                                  "loginItem": "\(SMAppService.mainApp.status.rawValue)", "bundle": Bundle.main.bundlePath,
                                  "notifications": notifier.authorization, "posted": notifier.posted,
                                  "warpFront": Warp.isFrontmost, "frontTitle": Warp.focusedTitle() ?? "",
                                  "sessions": rows]
        if let d = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: Paths.support.appendingPathComponent("status.json"), options: .atomic)
        }
    }

    private func refresh() {
        var next: [String: SessionFile] = [:]
        let urls = (try? FileManager.default.contentsOfDirectory(at: Paths.sessions, includingPropertiesForKeys: nil)) ?? []
        for u in urls where u.pathExtension == "json" {
            guard let d = try? Data(contentsOf: u),
                  let f = try? JSONDecoder().decode(SessionFile.self, from: d),
                  let snap = Proc.snapshot(f.pid), Proc.isClaude(snap) else { continue }
            if hosts[f.pid] == nil { hosts[f.pid] = (snap.tty, Proc.hostApp(of: f.pid)) }
            next[f.sessionId] = f
            let (t, m) = titles.title(for: f.sessionId)
            aiTitles[f.sessionId] = t
            transcriptTimes[f.sessionId] = m
        }
        let live = Set(next.values.map(\.pid))
        hosts = hosts.filter { live.contains($0.key) }
        files = next
    }

    private func reconcile() {
        let now = Date()
        for (sid, f) in files {
            let busy = f.status == "busy"
            var t = tracks[sid] ?? Track(state: busy ? .working : .idle, since: f.statusDate(or: now))
            let age = now.timeIntervalSince(t.since)
            switch t.state {
            case .idle:
                if busy { t = Track(state: .working, since: f.statusDate(or: now)) }
            case .working:
                if !busy && age > 3 { t = Track(state: .idle, since: f.statusDate(or: now)) }
            case .done:
                if busy && age > 3 { t = Track(state: .working, since: f.statusDate(or: now)) }
            case .waiting:
                // No hook fires when a prompt is answered, so a later status write or transcript write ends waiting.
                let statusMoved = f.statusUpdatedAt != nil && f.statusUpdatedAt != t.waitStatusStamp
                let transcriptMoved = (transcriptTimes[sid] ?? .distantPast) > (t.waitTranscript ?? .distantFuture)
                if age > 2 && (statusMoved || transcriptMoved) {
                    t = Track(state: busy ? .working : .idle, since: f.statusDate(or: now))
                }
            }
            tracks[sid] = t
        }
        tracks = tracks.filter { files[$0.key] != nil || now.timeIntervalSince($0.value.since) < 120 }
        notes = notes.filter { now.timeIntervalSince($0.value.at) < 30 }
    }

    private func apply(_ e: HookEvent, live: Bool) {
        let sid = e.session_id
        let at = Date(timeIntervalSince1970: e.ts)
        let f = files[sid]
        if let a = e.action { actions[sid] = a }
        switch e.event {
        case "UserPromptSubmit":
            tracks[sid] = Track(state: .working, since: at)
        case "Notification":
            // The 60s idle reminder is not a question; Stop already covered that turn.
            let idleReminder = e.kind == "idle_prompt" || (e.message ?? "").contains("waiting for your input")
            if idleReminder { return }
            tracks[sid] = Track(state: .waiting, since: at, waitStatusStamp: f?.statusUpdatedAt,
                                waitTranscript: transcriptTimes[sid] ?? Date(), message: e.message)
            if live && !isFocused(sid) {
                notifier.post(sessionId: sid, title: "Claude needs you: \(displayName(sid, cwd: e.cwd))",
                              body: e.message ?? "Asked a question or needs permission", sound: false)
                play("Glass", volume: 1)
            }
        case "Stop":
            if !live && e.ts <= (seenAt[sid] ?? 0) {
                tracks[sid] = Track(state: .idle, since: at)
            } else if live && isFocused(sid) {
                tracks[sid] = Track(state: .idle, since: at)
                markSeen(sid)
            } else {
                tracks[sid] = Track(state: .done, since: at)
                if live {
                    notifier.post(sessionId: sid, title: "Claude finished: \(displayName(sid, cwd: e.cwd))",
                                  body: aiTitles[sid] ?? "Turn complete", sound: false)
                    play("Tink", volume: 0.35)
                }
            }
        default:
            break
        }
    }

    private func play(_ name: String, volume: Float) {
        guard soundEnabled, let snd = NSSound(named: name)?.copy() as? NSSound else { return }
        snd.volume = volume
        snd.play()
    }

    private func isLong(_ t: Track, _ now: Date) -> Bool {
        t.state == .working && now.timeIntervalSince(t.since) > Double(longMinutes) * 60
    }

    private func watchLongJobs() {
        let now = Date()
        for (sid, t) in tracks where files[sid] != nil && isLong(t, now) && longAlerted[sid] != t.since {
            longAlerted[sid] = t.since
            notifier.post(sessionId: sid, title: "Long job: \(displayName(sid, cwd: nil))",
                          body: "Working for over \(longMinutes) min" + (actions[sid].map { " · \($0)" } ?? ""),
                          sound: false)
            play("Hero", volume: 0.8)
        }
        longAlerted = longAlerted.filter { tracks[$0.key] != nil }
    }

    // Repo folder name for a cwd: the nearest parent with .git, or the cwd's own name.
    private func project(_ cwd: String) -> String {
        if let p = projects[cwd] { return p }
        var u = URL(fileURLWithPath: cwd)
        var name = u.lastPathComponent
        while u.path != "/" && u.path != Paths.home.path {
            if FileManager.default.fileExists(atPath: u.appendingPathComponent(".git").path) { name = u.lastPathComponent; break }
            u.deleteLastPathComponent()
        }
        projects[cwd] = name
        return name
    }

    private func probe() -> Warp.Probe {
        var p = Warp.Probe()
        for s in sessions where s.inWarp {
            guard let tty = s.tty else { continue }
            p.ttys[s.sessionId] = tty
            if s.state == .working { p.busy.insert(s.sessionId) }
        }
        return p
    }

    // A tab that just got focus shows up as an atime change on its session's tty, so the front title is that tab's name.
    private func trackFocus() {
        let now = Warp.stamps(probe())
        defer { lastStamps = now }
        guard jumpingId == nil, !learning, Warp.isFrontmost, !lastStamps.isEmpty else { return }
        var changed = Set(now.keys.filter { k in lastStamps[k].map { $0.a != now[k]!.a } ?? false })
        if let l = lastFocusSid { changed.remove(l) }
        guard changed.count == 1, let sid = changed.first, let title = Warp.focusedTitle() else { return }
        lastFocusSid = sid
        recordTab(sid, title)
        markSeen(sid)
        publish()
    }

    // Claude's own title means no custom name; anything else on the tab is the name he gave it.
    private func recordTab(_ sid: String, _ title: String) {
        guard !Warp.isGeneric(title) else { return }
        if Warp.matches(title, [aiTitles[sid]].compactMap { $0 }) {
            tabNames[sid] = nil
        } else {
            tabNames[sid] = Warp.display(title)
        }
        defaults.set(tabNames, forKey: "tabNames")
    }

    private func targets(_ sid: String) -> [String] {
        [aiTitles[sid], tabNames[sid]].compactMap { $0 }
    }

    private func isFocused(_ sid: String) -> Bool {
        guard jumpingId == nil, Warp.isFrontmost else { return false }
        return Warp.matches(Warp.focusedTitle(), targets(sid))
    }

    // Seeing a session clears its done mark and remembers it, so a restart does not bring the mark back.
    private func markSeen(_ sid: String) {
        seenAt[sid] = Date().timeIntervalSince1970
        defaults.set(seenAt, forKey: "seenAt")
        if let t = tracks[sid], t.state == .done { tracks[sid] = Track(state: .idle, since: t.since) }
    }

    // The tab in front counts by title or by focus event, since a renamed tab may not match its title.
    private func clearFocusedDone() {
        guard jumpingId == nil, Warp.isFrontmost else { return }
        let title = Warp.focusedTitle()
        for (sid, t) in tracks where t.state == .done {
            if lastFocusSid == sid || Warp.matches(title, targets(sid)) { markSeen(sid) }
        }
    }

    private func displayName(_ sid: String, cwd: String?) -> String {
        if let n = tabNames[sid], !n.isEmpty { return n }
        if let n = aiTitles[sid], !n.isEmpty { return n }
        if let n = files[sid]?.name, !n.isEmpty { return n }
        let c = files[sid]?.cwd ?? cwd ?? "session"
        return (c as NSString).lastPathComponent
    }

    private func publish() {
        let now = Date()
        let list: [Session] = files.values.map { f in
            let t = tracks[f.sessionId] ?? Track(state: f.status == "busy" ? .working : .idle, since: f.statusDate(or: now))
            let h = hosts[f.pid]
            return Session(pid: f.pid, sessionId: f.sessionId, cwd: f.cwd,
                           name: displayName(f.sessionId, cwd: f.cwd), aiTitle: aiTitles[f.sessionId],
                           tty: h?.tty, host: h?.host, state: t.state, since: t.since,
                           note: notes[f.sessionId]?.text, message: t.message, startedAt: f.startedAt ?? 0,
                           project: project(f.cwd), action: actions[f.sessionId], long: isLong(t, now))
        }.sorted { ($0.since, $0.startedAt) > ($1.since, $1.startedAt) }
        if list != sessions { sessions = list }
    }

    func jump(_ sid: String) {
        guard jumpingId == nil, let s = sessions.first(where: { $0.sessionId == sid }) else { return }
        guard s.inWarp else {
            guard let host = s.host else {
                notes[sid] = ("No terminal app found for this session", Date())
                publish()
                return
            }
            jumpingId = sid
            DispatchQueue.global(qos: .userInitiated).async {
                let r = Hosts.jump(host: host, tty: s.tty, cwd: s.cwd)
                DispatchQueue.main.async { self.finishJump(sid, r) }
            }
            return
        }
        jumpingId = sid
        let targets = self.targets(sid)
        let cached = slots[sid]
        let probe = self.probe()
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Warp.jump(targets: targets, targetSid: sid, cached: cached, probe: probe) { s, title in
                DispatchQueue.main.async { self.recordTab(s, title) }
            }
            DispatchQueue.main.async { self.finishJump(sid, r) }
        }
    }

    // Cycles the Warp tabs once so every session's tab name is learned without waiting for him to visit each one.
    func learnTabNames() {
        guard jumpingId == nil, !learning else { return }
        learning = true
        let probe = self.probe()
        DispatchQueue.global(qos: .userInitiated).async {
            Warp.learnAll(probe: probe) { s, title in
                DispatchQueue.main.async { self.recordTab(s, title) }
            }
            DispatchQueue.main.async {
                self.learning = false
                self.lastFocusSid = nil
                self.publish()
            }
        }
    }

    private func finishJump(_ sid: String, _ r: JumpResult) {
        jumpingId = nil
        switch r {
        case .focused(let slot):
            lastFocusSid = sid
            if let slot {
                slots[sid] = slot
                lastSlots[sid] = slot
                if let d = try? JSONEncoder().encode(lastSlots) { defaults.set(d, forKey: "lastSlots") }
                if let d = try? JSONEncoder().encode(slots) { defaults.set(d, forKey: "tabSlots") }
            }
            markSeen(sid)
            notes[sid] = nil
        case .windowOnly(let m), .failed(let m):
            notes[sid] = (m, Date())
            NSLog("jump %@: %@", sid, m)
        }
        publish()
    }

    // Session-set snapshots: written when a pid appears or disappears, never when the list is empty,
    // so a mass close cannot overwrite the last good set.
    private static let snapshotKeep = 20
    private var snapshotDir: URL { Paths.support.appendingPathComponent("snapshots", isDirectory: true) }

    private func slotLabel(_ sid: String) -> String {
        (slots[sid] ?? lastSlots[sid]).map { "w\($0.window)t\($0.tab)" } ?? ""
    }

    private func snapshotIfChanged() {
        let sig = Set(sessions.map { "\($0.pid):\($0.sessionId)" })
        guard sig != snapshotSignature else { return }
        snapshotSignature = sig
        guard !sessions.isEmpty else { return }
        let rows: [[String: Any]] = sessions.map {
            ["pid": $0.pid, "sessionId": $0.sessionId, "cwd": $0.cwd, "name": $0.name,
             "aiTitle": $0.aiTitle ?? "", "slot": slotLabel($0.sessionId), "tabName": tabNames[$0.sessionId] ?? "",
             "tty": $0.tty ?? "", "since": $0.since.timeIntervalSince1970]
        }
        let obj: [String: Any] = ["at": Date().timeIntervalSince1970, "sessions": rows]
        guard let d = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: snapshotDir, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH-mm-ss"
        var url = snapshotDir.appendingPathComponent(f.string(from: Date()) + ".json")
        var n = 1
        while fm.fileExists(atPath: url.path) {
            url = snapshotDir.appendingPathComponent(f.string(from: Date()) + "-\(n).json")
            n += 1
        }
        try? d.write(to: url, options: .atomic)
        // A partial set (sessions reopened one by one after a restart) must not replace a bigger recent one.
        let lastURL = snapshotDir.appendingPathComponent("last-nonempty.json")
        var replace = true
        if let cd = try? Data(contentsOf: lastURL),
           let co = try? JSONSerialization.jsonObject(with: cd) as? [String: Any],
           let cur = co["sessions"] as? [[String: Any]], let at = co["at"] as? Double {
            replace = rows.count >= cur.count || Date().timeIntervalSince1970 - at > 12 * 3600
        }
        if replace { try? d.write(to: lastURL, options: .atomic) }
        let old = ((try? fm.contentsOfDirectory(at: snapshotDir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" && $0.lastPathComponent != "last-nonempty.json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        for u in old.dropFirst(SessionStore.snapshotKeep) { try? fm.removeItem(at: u) }
    }

    // One resume line per tab from the last non-empty snapshot, ordered by tab slot, skipping live sessions.
    func copyResumeCommands() {
        let url = snapshotDir.appendingPathComponent("last-nonempty.json")
        guard let d = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let rows = obj["sessions"] as? [[String: Any]] else {
            flashSnapshotNote("No snapshot yet")
            return
        }
        func key(_ r: [String: Any]) -> (Int, Int, Int, Double) {
            let s = r["slot"] as? String ?? ""
            let nums = s.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
            let since = r["since"] as? Double ?? 0
            return nums.count == 2 ? (0, nums[0] * 1000 + nums[1], 0, since) : (1, 0, 0, since)
        }
        let live = Set(files.keys)
        let todo = rows.filter { !live.contains($0["sessionId"] as? String ?? "") }
            .sorted { key($0) < key($1) }
        func quoted(_ p: String) -> String {
            p.allSatisfy { $0.isLetter || $0.isNumber || "/._-~".contains($0) } ? p : "'" + p.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        let lines = todo.map { r -> String in
            let name = (r["tabName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (r["name"] as? String ?? "")
            return "cd \(quoted(r["cwd"] as? String ?? "")) && claude --resume \(r["sessionId"] as? String ?? "")   # \(name)"
        }
        guard !lines.isEmpty else { flashSnapshotNote("All snapshot sessions are still alive"); return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
        flashSnapshotNote("Copied \(lines.count) resume lines")
    }

    private func flashSnapshotNote(_ text: String) {
        snapshotNote = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.snapshotNote = nil }
    }

    func copyResume(_ sid: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("claude --resume \(sid)", forType: .string)
    }
}
