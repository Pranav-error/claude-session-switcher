import AppKit
import ApplicationServices
import Combine
import SwiftUI

// AppKit status item instead of SwiftUI MenuBarExtra: MenuBarExtra cannot be opened from code,
// which the global hotkey and the animated icon both need.
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let store = SessionStore()
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var hotKey: HotKey?
    private var animTimer: Timer?
    private var frame = 0
    private var workingCount = 0
    private let overlay = CatOverlay()
    private var lastClose = Date.distantPast
    private var lastDebug: Data?
    // Last state of each session, to spot the ones that just finished; nil until the first snapshot.
    private var lastStates: [String: SessionState]?
    private var waitingCount = 0
    // Debug overrides (Option-click menu or a distributed notification) so each activity can be tried on demand.
    private var fakeWaitingUntil: Date?
    private var fakeIdleUntil: Date?
    private var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ note: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.target = self
        statusItem.button?.action = #selector(toggle)

        let view = SessionListView(store: store, onJump: { [weak self] sid in self?.jump(sid) },
                                   onQuit: { NSApp.terminate(nil) },
                                   onLearn: { [weak self] in self?.popover.performClose(nil); self?.store.learnTabNames() },
                                   onDebug: { [weak self] a in self?.debugAction(a) })
        let host = NSHostingController(rootView: view)
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient
        popover.delegate = self

        overlay.onOpenList = { [weak self] in self?.toggleFromOverlay() }
        overlay.onHide = { [weak self] in self?.store.overlayEnabled = false }
        store.$overlayEnabled.receive(on: RunLoop.main).sink { [weak self] on in self?.overlay.enabled = on }.store(in: &bag)
        store.$feedEnabled.receive(on: RunLoop.main).sink { [weak self] on in self?.overlay.feedOn = on }.store(in: &bag)
        store.$wakeEnabled.receive(on: RunLoop.main).sink { [weak self] on in self?.overlay.wakeOn = on }.store(in: &bag)
        store.$napEnabled.receive(on: RunLoop.main).sink { [weak self] on in self?.overlay.napOn = on }.store(in: &bag)
        store.$playEnabled.receive(on: RunLoop.main).sink { [weak self] on in self?.overlay.playOn = on }.store(in: &bag)
        store.$roamEnabled.receive(on: RunLoop.main).sink { [weak self] on in self?.overlay.roamOn = on }.store(in: &bag)
        store.$napMinutes.receive(on: RunLoop.main).sink { [weak self] m in self?.overlay.napMinutes = m }.store(in: &bag)
        // Deliver immediately: a background app's distributed notifications are otherwise held or coalesced.
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(debugNote(_:)),
                                                            name: Notification.Name("ClaudeSessionSwitcher.debug"),
                                                            object: nil, suspensionBehavior: .deliverImmediately)
        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.writeOverlayDebug() }

        store.notifier.onClick = { [weak self] sid in self?.jump(sid) }
        store.notifier.setup()
        store.$sessions.receive(on: RunLoop.main).sink { [weak self] s in self?.updateIcon(s) }.store(in: &bag)
        // Settings that change the icon redraw it with the current sessions.
        store.$badgeEnabled.combineLatest(store.$catIndex).receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self else { return }
            self.updateIcon(self.store.sessions)
        }.store(in: &bag)
        store.start()

        hotKey = HotKey { [weak self] in self?.toggle() }

        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    @objc private func debugNote(_ note: Notification) {
        let action = note.object as? String ?? ""
        DispatchQueue.main.async { [weak self] in self?.debugAction(action) }
    }

    // Debug actions: done, waiting[:secs], idle[:secs], nap, pet, feed, ball[:x]. Fine to leave in: they only
    // move the cat around.
    func debugAction(_ action: String) {
        let parts = action.split(separator: ":").map(String.init)
        let arg = parts.count > 1 ? Double(parts[1]) : nil
        switch parts.first ?? "" {
        case "done": overlay.sessionsFinished(1)
        case "waiting": fakeWaitingUntil = Date().addingTimeInterval(arg ?? 20); scheduleDebugExpiry(arg ?? 20)
        case "idle": fakeIdleUntil = Date().addingTimeInterval(arg ?? 120); scheduleDebugExpiry(arg ?? 120)
        case "nap": overlay.napNow()
        case "clear": fakeIdleUntil = nil; fakeWaitingUntil = nil; overlay.floorOverride = nil
        // floor:87 pretends a Dock of that height appeared; floor:off goes back to the real floor.
        case "floor": overlay.floorOverride = arg.map { CGFloat($0) }
        case "roam": overlay.roamOn = (arg ?? 1) != 0     // roam:0 tries roaming off without saving it
        case "pet": overlay.pet()
        case "click": overlay.debugClick(count: Int(arg ?? 1))
        case "feed": overlay.feedNow()
        case "ball": overlay.dropBall(atX: CGFloat(arg ?? 600))
        // Turns pet & play on for a while without changing the saved setting, for testing.
        case "forceplay":
            overlay.playOn = true
            Timer.scheduledTimer(withTimeInterval: arg ?? 60, repeats: false) { [weak self] _ in
                guard let self else { return }
                self.overlay.playOn = self.store.playEnabled
            }
        default: return
        }
        updateIcon(store.sessions)
    }

    private func scheduleDebugExpiry(_ secs: Double) {
        Timer.scheduledTimer(withTimeInterval: secs + 0.05, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.updateIcon(self.store.sessions)
        }
    }

    private func jump(_ sid: String) {
        popover.performClose(nil)
        store.jump(sid)
    }

    @objc private func toggle() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            store.showDebug = NSEvent.modifierFlags.contains(.option)
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    private func toggleFromOverlay() {
        // A transient popover closes on the mouse-down before this click handler runs; that click was the close.
        if Date().timeIntervalSince(lastClose) < 0.4 { return }
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        overlay.holdOpen = true
        store.showDebug = NSEvent.modifierFlags.contains(.option)
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: overlay.anchor.bounds, of: overlay.anchor, preferredEdge: overlay.popoverEdge)
    }

    func popoverDidClose(_ notification: Notification) {
        lastClose = Date()
        overlay.holdOpen = false
    }

    private func writeOverlayDebug() {
        var d = overlay.debug()
        d["popoverShown"] = popover.isShown
        // Only touch the disk when something changed, so a still cat costs no writes.
        if let data = try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys]), data != lastDebug {
            lastDebug = data
            try? data.write(to: Paths.support.appendingPathComponent("overlay.json"), options: .atomic)
        }
    }

    private func updateIcon(_ sessions: [Session]) {
        let wasWorking = workingCount
        workingCount = sessions.filter { $0.state == .working }.count
        // Real work starting always beats a leftover debug "idle" override.
        if workingCount > wasWorking { fakeIdleUntil = nil }
        waitingCount = sessions.filter { $0.state == .waiting }.count
        // Sessions that just turned "done" put food in the bowl; the first snapshot only sets the baseline.
        var now: [String: SessionState] = [:]
        for s in sessions { now[s.sessionId] = s.state }
        if let last = lastStates {
            let finished = sessions.filter { $0.state == .done && last[$0.sessionId] != .done }.count
            overlay.sessionsFinished(finished)
        }
        lastStates = now
        let idleOverride = (fakeIdleUntil ?? .distantPast) > Date()
        let waitOverride = (fakeWaitingUntil ?? .distantPast) > Date()
        overlay.update(working: idleOverride ? 0 : workingCount,
                       waiting: waitOverride ? max(waitingCount, 1) : (idleOverride ? 0 : waitingCount))
        let working = workingCount > 0
        let waiting = sessions.filter { $0.state == .waiting }.count
        let done = sessions.filter { $0.state == .done }.count
        // Five or fewer running: one cat each. More: a single cat and the number.
        let long = sessions.filter(\.long).count
        var title = working ? (workingCount > 5 ? " ×\(workingCount)" : "") : " \(sessions.count)"
        if done > 0 { title += " ✓\(done)" }
        if long > 0 { title += " ⏱\(long)" }
        let attr = NSMutableAttributedString(string: title, attributes: [.font: NSFont.menuBarFont(ofSize: 0)])
        // Waiting count as a bold orange badge, so a question stands out from the cats.
        if waiting > 0 && store.badgeEnabled {
            attr.append(NSAttributedString(string: " ● \(waiting)", attributes: [
                .font: NSFont.boldSystemFont(ofSize: NSFont.systemFontSize), .foregroundColor: NSColor.systemOrange]))
        }
        statusItem.button?.attributedTitle = attr

        if working {
            if animTimer == nil {
                animTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
                    guard let self else { return }
                    self.frame = (self.frame + 1) % Cat.runFrames.count
                    self.statusItem.button?.image = Cat.pack(count: self.workingCount > 5 ? 1 : self.workingCount, frame: self.frame)
                }
            }
            statusItem.button?.image = Cat.pack(count: workingCount > 5 ? 1 : workingCount, frame: frame)
        } else {
            animTimer?.invalidate()
            animTimer = nil
            statusItem.button?.image = Cat.sittingImage
        }
    }
}

@main
enum Main {
    static let delegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        app.run()
    }
}
