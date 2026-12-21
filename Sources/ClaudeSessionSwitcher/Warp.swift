import AppKit
import ApplicationServices
import Carbon.HIToolbox

struct TabSlot: Codable, Equatable {
    let window: Int
    let tab: Int
}

enum JumpResult {
    case focused(TabSlot?)
    case windowOnly(String)
    case failed(String)
}

// Warp exposes no tabs to Accessibility. Its window title is the active tab's title, so jumping
// means stepping tabs with Warp's own shortcuts and reading that title after each step.
enum Warp {
    static let bundleID = "dev.warp.Warp-Stable"
    static let genericTitles: Set<String> = ["", "claude", "claude code", "zsh", "-zsh", "bash", "fish", "sh"]

    // Debug trail of each jump, in the app's own folder.
    static func log(_ s: String) {
        let line = String(format: "%.2f ", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1000)) + s + "\n"
        let url = Paths.support.appendingPathComponent("jump.log")
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? line.write(to: url, atomically: true, encoding: .utf8) }
    }

    static var app: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }

    static var isFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID
    }

    // Drops the spinner or status glyph Claude Code puts in front of its title.
    static func normalize(_ title: String) -> String {
        var s = Substring(title.trimmingCharacters(in: .whitespaces))
        while let c = s.first, !(c.isLetter || c.isNumber || c == "#" || c == "-") {
            s = s.dropFirst()
        }
        return s.trimmingCharacters(in: .whitespaces).lowercased()
    }

    static func isGeneric(_ title: String) -> Bool { genericTitles.contains(normalize(title)) }

    static func matches(_ title: String?, _ targets: [String]) -> Bool {
        guard let title else { return false }
        let t = normalize(title)
        if genericTitles.contains(t) { return false }
        for raw in targets {
            let target = normalize(raw)
            if target.isEmpty || genericTitles.contains(target) { continue }
            if t == target { return true }
            if target.count >= 12 && (t.hasPrefix(target) || target.hasPrefix(t) && t.count >= 12) { return true }
        }
        return false
    }

    private static func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    private static func element(_ v: CFTypeRef?) -> AXUIElement? {
        guard let v, CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    static func windows() -> [AXUIElement] {
        guard let app else { return [] }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        return (attr(ax, kAXWindowsAttribute) as? [AXUIElement]) ?? []
    }

    static func focusedTitle() -> String? {
        guard let app else { return nil }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        guard let w = element(attr(ax, kAXFocusedWindowAttribute)) else { return nil }
        return attr(w, kAXTitleAttribute) as? String
    }

    private static func press(_ key: Int, shift: Bool = false) {
        let src = CGEventSource(stateID: .hidSystemState)
        var flags: CGEventFlags = .maskCommand
        if shift { flags.insert(.maskShift) }
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(key), keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
        }
    }

    private static func waitForTitle(changedFrom old: String?, timeout: TimeInterval = 0.45) -> String? {
        let end = Date().addingTimeInterval(timeout)
        let before = old.map(normalize)
        while Date() < end {
            usleep(30_000)
            let t = focusedTitle()
            if let t, normalize(t) != before { usleep(40_000); return focusedTitle() ?? t }
        }
        return focusedTitle()
    }

    static func activate() -> Bool {
        guard let app else { return false }
        if isFrontmost { return true }
        app.activate(options: [.activateAllWindows])
        for _ in 0..<40 {
            if isFrontmost { return true }
            usleep(50_000)
        }
        if let url = app.bundleURL {
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: cfg)
            for _ in 0..<30 {
                if isFrontmost { return true }
                usleep(50_000)
            }
        }
        return isFrontmost
    }

    private static let numberKeys = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4,
                                     kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8]

    // Which Claude ttys live in Warp, and which of them are busy (busy ttys redraw constantly).
    struct Probe {
        var ttys: [String: String] = [:]
        var busy: Set<String> = []
    }

    typealias Stamp = (a: Int64, m: Int64)

    static func stamps(_ probe: Probe) -> [String: Stamp] {
        var out: [String: Stamp] = [:]
        for (sid, tty) in probe.ttys {
            var st = stat()
            if stat("/dev/\(tty)", &st) == 0 {
                out[sid] = (Int64(st.st_atimespec.tv_sec) * 1_000_000_000 + Int64(st.st_atimespec.tv_nsec),
                            Int64(st.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(st.st_mtimespec.tv_nsec))
            }
        }
        return out
    }

    // Claude Code asks the terminal for focus events, so the tab that just got focus has its tty read
    // (atime) and redrawn (mtime), while the tab that lost focus shows an atime change only.
    static func focusedSession(before: [String: Stamp], after: [String: Stamp], last: String?) -> String? {
        var changed = Set(after.keys.filter { k in before[k].map { $0.a != after[k]!.a } ?? false })
        if let last { changed.remove(last) }
        if changed.count == 1 { return changed.first }
        if changed.count == 2 {
            let redrew = changed.filter { before[$0]!.m != after[$0]!.m }
            if redrew.count == 1 { return redrew.first }
        }
        return nil
    }

    static func display(_ title: String) -> String {
        var s = Substring(title.trimmingCharacters(in: .whitespaces))
        while let c = s.first, !(c.isLetter || c.isNumber || c == "#" || c == "-") { s = s.dropFirst() }
        return s.trimmingCharacters(in: .whitespaces)
    }

    // Blocking; call off the main thread. Gives up if the user moves focus away from Warp mid-scan.
    static func jump(targets: [String], targetSid: String, cached: TabSlot?, probe: Probe,
                     onTab: @escaping (String, String) -> Void) -> JumpResult {
        guard app != nil else { return .failed("Warp is not running") }
        log("jump start front=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?") title=\(focusedTitle() ?? "nil")")
        guard activate() else { return .failed("could not bring Warp forward") }
        log("activated front=\(isFrontmost) title=\(focusedTitle() ?? "nil") trusted=\(AXIsProcessTrusted())")
        if matches(focusedTitle(), targets) { log("already on tab"); return .focused(nil) }
        guard AXIsProcessTrusted() else {
            return .windowOnly("Warp raised only: Accessibility permission is missing")
        }

        // Right after Warp is activated from another app its window list can be empty for a moment.
        var wins = windows()
        for _ in 0..<30 where wins.isEmpty || focusedTitle() == nil {
            usleep(100_000)
            wins = windows()
        }
        log("windows=\(wins.count) title=\(focusedTitle() ?? "nil")")
        usleep(250_000)
        let winCount = max(wins.count, 1)
        if let c = cached, c.window < winCount, c.tab < numberKeys.count {
            raise(wins, c.window)
            let before = stamps(probe)
            let title = focusedTitle()
            press(numberKeys[c.tab])
            let t = waitForTitle(changedFrom: title)
            log("cached slot \(c.tab) -> \(t ?? "nil")")
            usleep(350_000)
            let landed = focusedSession(before: before, after: stamps(probe), last: nil)
            if landed == targetSid || matches(t, targets) { return .focused(c) }
        }

        for panes in [false, true] {
            for w in 0..<winCount {
                if !isFrontmost { return .windowOnly("stopped: focus left Warp during the tab scan") }
                raise(wins, w)
                if let slot = scanTabs(window: w, targets: targets, targetSid: targetSid, probe: probe,
                                       panes: panes, onTab: onTab) { return .focused(slot) }
            }
        }
        return .windowOnly("Warp raised, but this session's tab was not found (tab may be in another window)")
    }

    // One full pass over the tabs that records every tab's title and session, then returns to the start tab.
    static func learnAll(probe: Probe, onTab: @escaping (String, String) -> Void) {
        guard activate(), AXIsProcessTrusted() else { return }
        let start = focusedTitle()
        _ = scanTabs(window: 0, targets: [], targetSid: nil, probe: probe, panes: false, onTab: onTab)
        guard let start else { return }
        for _ in 0..<40 {
            if normalize(focusedTitle() ?? "") == normalize(start) { return }
            press(kVK_ANSI_RightBracket, shift: true)
            _ = waitForTitle(changedFrom: focusedTitle())
        }
    }

    private static func raise(_ wins: [AXUIElement], _ i: Int) {
        guard wins.count > 1, i < wins.count else { return }
        AXUIElementPerformAction(wins[i], kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(wins[i], kAXMainAttribute as CFString, kCFBooleanTrue)
        usleep(150_000)
    }

    // Stops on a repeated session or when the last two titles repeat the first two, so duplicate titles do not end it early.
    private static func scanTabs(window: Int, targets: [String], targetSid: String?, probe: Probe,
                                 panes: Bool, onTab: @escaping (String, String) -> Void) -> TabSlot? {
        var before = stamps(probe)
        var title = focusedTitle()
        press(kVK_ANSI_1)
        title = waitForTitle(changedFrom: title)
        usleep(350_000)
        var seen: [String] = []
        var seenSids = Set<String>()
        var last: String?
        for i in 0..<40 {
            let t = title ?? ""
            let after = stamps(probe)
            let sid = focusedSession(before: before, after: after, last: last)
            log("scan i=\(i) title=\(t) sid=\(sid ?? "nil")")
            before = after
            if let sid {
                if seenSids.contains(sid) { return nil }
                seenSids.insert(sid)
                last = sid
                if !isGeneric(t) { onTab(sid, t) }
            }
            if (sid != nil && sid == targetSid) || matches(t, targets) { return TabSlot(window: window, tab: i) }
            if panes, !targets.isEmpty, scanPanes(start: t, targets: targets) { return TabSlot(window: window, tab: i) }
            seen.append(normalize(t))
            let n = seen.count
            if n >= 4 && seen[n - 1] == seen[1] && seen[n - 2] == seen[0] { break }
            if !isFrontmost { return nil }
            press(kVK_ANSI_RightBracket, shift: true)
            title = waitForTitle(changedFrom: t)
            usleep(350_000)
        }
        return nil
    }

    private static func scanPanes(start: String, targets: [String]) -> Bool {
        var t: String? = start
        for _ in 0..<6 {
            press(kVK_ANSI_RightBracket)
            let next = waitForTitle(changedFrom: t, timeout: 0.3)
            if normalize(next ?? "") == normalize(t ?? "") { return false }
            if matches(next, targets) { return true }
            if normalize(next ?? "") == normalize(start) { return false }
            t = next
        }
        return false
    }
}
