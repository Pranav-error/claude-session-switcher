import AppKit

// The cat strip: one or more cats in a pose, with a speech bubble, hearts or sleeping "z"s above them.
// Fully transparent pixels let clicks through to whatever is underneath.
final class OverlayView: NSView {
    enum Pose { case sit, walk, eat, sleep }

    // Sitting sprite at half a point per source pixel (one sprite pixel per screen pixel on Retina);
    // wide enough for the side-view walk frames too.
    static var catSize: NSSize {
        NSSize(width: max(Cat.sourceSize.width / 2, Cat.walkSize.width).rounded(.up),
               height: max(Cat.sourceSize.height / 2, Cat.walkSize.height).rounded(.up))
    }
    static let gap: CGFloat = 8
    static let labelWidth: CGFloat = 64
    static let fxHeight: CGFloat = 38
    static let bubbleMinWidth: CGFloat = 132

    var count = 1
    var label: String?
    var pose = Pose.sit
    var frameIndex = 0
    var facingRight = true
    var speech: String?
    // Rising hearts: progress 0...1 and a sideways offset from the cat's centre.
    var hearts: [(p: CGFloat, dx: CGFloat)] = []
    var zPhase = 0
    // A quick eyes-closed frame on the sitting cat, to show it's alive when it isn't roaming.
    var blink = false
    var onPet: (() -> Void)?
    var onOpenList: (() -> Void)?
    var onHide: (() -> Void)?

    override var isFlipped: Bool { true }
    // The first click counts even while another app (his terminal) is frontmost.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    // One click opens the session list straight away; the second click of a double-click pets the cat.
    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 { onPet?() } else { onOpenList?() }
    }

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        for (title, action) in [("Show sessions", #selector(openList)), ("Hide cat overlay", #selector(hide))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func hide() { onHide?() }
    @objc private func openList() { onOpenList?() }

    var hasFX: Bool { speech != nil || !hearts.isEmpty || pose == .sleep }

    static func size(count: Int, label: String?, fx: Bool, speech: Bool) -> NSSize {
        var w = CGFloat(count) * catSize.width + CGFloat(max(count - 1, 0)) * gap
        if label != nil { w += gap + labelWidth }
        var h = catSize.height
        if fx { h += fxHeight }
        if speech { w = max(w, bubbleMinWidth) }
        return NSSize(width: w, height: h)
    }

    var logical: NSSize { OverlayView.size(count: count, label: label, fx: hasFX, speech: speech != nil) }

    private func drawBubble(_ text: String, in rect: CGRect, ctx: CGContext) {
        let ink = Cat.ink
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14, weight: .heavy), .foregroundColor: ink]
        let str = NSString(string: text)
        let ts = str.size(withAttributes: attrs)
        let w = min(ts.width + 22, rect.width - 6), h = rect.height - 8
        let box = CGRect(x: rect.minX + 2, y: rect.minY + 2, width: w, height: h)
        // Tail points down at the cat's head.
        let tailX = min(box.minX + 36, box.maxX - 14)
        let path = CGMutablePath()
        path.addRoundedRect(in: box, cornerWidth: 8, cornerHeight: 8)
        path.move(to: CGPoint(x: tailX, y: box.maxY - 1))
        path.addLine(to: CGPoint(x: tailX + 7, y: box.maxY + 7))
        path.addLine(to: CGPoint(x: tailX + 14, y: box.maxY - 1))
        path.closeSubpath()
        ctx.setShouldAntialias(true)
        ctx.addPath(path)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.setStrokeColor(ink.cgColor)
        ctx.setLineWidth(2)
        ctx.drawPath(using: .fillStroke)
        str.draw(at: NSPoint(x: box.minX + (w - ts.width) / 2, y: box.minY + (h - ts.height) / 2), withAttributes: attrs)
        ctx.setShouldAntialias(false)
    }

    override func draw(_ dirty: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let l = logical
        // Always upright: only translation and mirroring, never rotation.
        ctx.saveGState()
        ctx.setShouldAntialias(false)
        let extra: CGFloat = hasFX ? OverlayView.fxHeight : 0
        if let speech { drawBubble(speech, in: CGRect(x: 0, y: 0, width: l.width, height: extra), ctx: ctx) }
        let cs = OverlayView.catSize
        for i in 0..<count {
            let rect = NSRect(x: CGFloat(i) * (cs.width + OverlayView.gap), y: extra, width: cs.width, height: cs.height)
            switch pose {
            case .sit: if blink { Cat.drawSleeping(in: rect) } else { Cat.draw(Cat.sprite, in: rect, flipped: true) }
            case .sleep: Cat.drawSleeping(in: rect)
            case .walk: Cat.drawFrame((frameIndex + i) % Cat.walkFrameCount, in: rect, mirrored: !facingRight)
            case .eat: Cat.drawFrame(Cat.walkFrameCount + frameIndex % 2, in: rect, mirrored: !facingRight)
            }
        }
        // Hearts rise from the cat's head and fade near the top.
        let mid = cs.width / 2
        for h in hearts {
            let size = Cat.propSize(Cat.heart)
            let y = extra - 4 - h.p * (extra - 6)
            Cat.drawProp(Cat.heart, bottomLeft: NSPoint(x: mid + h.dx - size.width / 2, y: y + size.height),
                         fraction: h.p < 0.6 ? 1 : max(0, 1 - (h.p - 0.6) / 0.4))
        }
        // Sleeping: up to three "z"s drift up and to the right of the head, one more each phase.
        if pose == .sleep {
            for k in 0..<(zPhase % 4) {
                let kk = CGFloat(k)
                Cat.drawProp(Cat.zee, bottomLeft: NSPoint(x: mid + 10 + kk * 10, y: extra - 2 - kk * 11))
            }
        }
        if let label {
            let cats = CGFloat(count) * cs.width + CGFloat(max(count - 1, 0)) * OverlayView.gap
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 22, weight: .heavy),
                .foregroundColor: Cat.ink,
                .strokeColor: NSColor.white,
                .strokeWidth: -4,
            ]
            ctx.setShouldAntialias(true)
            NSString(string: label).draw(at: NSPoint(x: cats + OverlayView.gap, y: l.height - 40), withAttributes: attrs)
        }
        ctx.restoreGState()
    }
}

// A red yarn ball with a highlight; the second frame is mirrored so it looks like it spins.
enum Ball {
    static let width = 9
    static let rows: [String] = [
        "..OOOOO..",
        ".OrhhrrO.",
        "OrhhrrdrO",
        "OrhrrdrrO",
        "OrrrdrrrO",
        "OrrdrrrdO",
        "OrdrrrdrO",
        ".OrrrdrO.",
        "..OOOOO..",
    ]
    static let palette: [Character: NSColor] = [
        "O": NSColor(srgbRed: 0.353, green: 0.188, blue: 0.251, alpha: 1),
        "r": NSColor(srgbRed: 0.847, green: 0.137, blue: 0.165, alpha: 1),
        "d": NSColor(srgbRed: 0.627, green: 0.086, blue: 0.110, alpha: 1),
        "h": NSColor(srgbRed: 0.969, green: 0.639, blue: 0.627, alpha: 1),
    ]
}

// The yarn ball; he can drag it anywhere and drop it, and the cat chases it along the floor.
final class BallView: NSView {
    static let scale: CGFloat = 3
    static let size = CGFloat(Ball.width) * scale
    var frameIndex = 0
    var onDragStart: (() -> Void)?
    var onDragEnd: (() -> Void)?
    private var grab = NSPoint.zero

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let w = window else { return }
        let m = NSEvent.mouseLocation
        grab = NSPoint(x: m.x - w.frame.minX, y: m.y - w.frame.minY)
        onDragStart?()
    }

    override func mouseDragged(with event: NSEvent) {
        let m = NSEvent.mouseLocation
        window?.setFrameOrigin(NSPoint(x: m.x - grab.x, y: m.y - grab.y))
    }

    override func mouseUp(with event: NSEvent) { onDragEnd?() }

    override func draw(_ dirty: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setShouldAntialias(false)
        let s = BallView.scale
        func px(_ x: Int) -> CGFloat { CGFloat(frameIndex % 2 == 0 ? x : Ball.width - 1 - x) * s }
        NSColor.white.setFill()
        for (y, row) in Ball.rows.enumerated() {
            for (x, ch) in row.enumerated() where ch != "." {
                for (hx, hy) in [(-2.0, 0.0), (2.0, 0.0), (0.0, -2.0), (0.0, 2.0)] {
                    NSRect(x: px(x) + hx, y: CGFloat(y) * s + hy, width: s, height: s).fill()
                }
            }
        }
        for (y, row) in Ball.rows.enumerated() {
            for (x, ch) in row.enumerated() {
                guard let c = Ball.palette[ch] else { continue }
                c.setFill()
                NSRect(x: px(x), y: CGFloat(y) * s, width: s, height: s).fill()
            }
        }
    }
}

// Food bowl that appears when a session finishes; the number shows how many are waiting to be eaten.
final class BowlView: NSView {
    static var size: NSSize {
        let b = Cat.propSize(Cat.bowl)
        return NSSize(width: b.width + 20, height: b.height + 18)
    }
    var count = 1 { didSet { needsDisplay = true } }
    var onClick: (() -> Void)?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?() }

    override func draw(_ dirty: NSRect) {
        let b = Cat.propSize(Cat.bowl)
        Cat.drawProp(Cat.bowl, bottomLeft: NSPoint(x: 0, y: bounds.height))
        guard count > 1 else { return }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .heavy), .foregroundColor: Cat.ink,
            .strokeColor: NSColor.white, .strokeWidth: -5,
        ]
        NSString(string: "×\(count)").draw(at: NSPoint(x: b.width - 8, y: 0), withAttributes: attrs)
    }
}

private func makePanel(_ view: NSView, size: NSSize) -> NSPanel {
    let p = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    p.isFloatingPanel = true
    p.level = .statusBar
    p.backgroundColor = .clear
    p.isOpaque = false
    p.hasShadow = false
    p.hidesOnDeactivate = false
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    p.contentView = view
    return p
}

// The cat lives on the bottom edge of the screen. What it does, most important first:
//   eats from the bowl when asked, walks to the mouse and meows while a session waits on him,
//   chases the yarn ball he dropped, roams with the ball while sessions work, and otherwise walks
//   to its corner, sits, and naps after a few idle minutes. A click opens the session list, a double-click
//   pets it, and clicking the bowl feeds it.
// Timers run only while something moves; a still or sleeping cat costs one slow timer at most.
final class CatOverlay {
    static func randomMeowGap() -> TimeInterval { TimeInterval.random(in: 15...45) }

    private let panel: NSPanel
    private let view = OverlayView()
    private let ballPanel: NSPanel
    private let ballView = BallView()
    private let bowlPanel: NSPanel
    private let bowlView = BowlView()

    // Activity switches, set from the popover.
    var feedOn = true { didSet { if !feedOn { bowlCount = 0; feedRequested = false }; decide() } }
    var wakeOn = true { didSet { decide() } }
    var napOn = true { didSet { if !napOn { wake() }; decide() } }
    var playOn = true { didSet { if !playOn { chasing = false }; decide() } }
    // Off: the cat stays where it sits and only blinks, hops, meows, eats and naps in place.
    var roamOn = true { didSet { if !roamOn { chasing = false; goal = nil }; decide() } }
    private var aliveTimer: Timer?
    var napMinutes = 3 { didSet { napTimer?.invalidate(); napTimer = nil; decide() } }

    var enabled = true { didSet { decide() } }
    // True while the list is open from the cat: it stops and sits.
    var holdOpen = false { didSet { decide() } }
    var onOpenList: (() -> Void)? { didSet { view.onOpenList = onOpenList } }
    var onHide: (() -> Void)? { didSet { view.onHide = onHide } }
    var anchor: NSView { view }
    var popoverEdge: NSRectEdge { .maxY }

    // Where the cat is: distance of the panel's left edge from the screen's left edge.
    private var s: CGFloat = 0
    private var dir: CGFloat = 1
    private var goal: CGFloat?
    private var arrival: (() -> Void)?
    private var arrivedKey: String?
    // Which activity the current goal belongs to.
    private var goalKey = ""
    private var roaming = false
    private var workingCount = 0
    private var waitingCount = 0
    private var lastActive = Date()

    private var bowlCount = 0 { didSet { syncBowl() } }
    private var bowlX: CGFloat = 0
    private var feedRequested = false
    private var eatingUntil: Date?
    // Portions in the bowl when eating started; sessions that finish meanwhile stay in the bowl.
    private var eaten = 0
    private var pauseUntil: Date?
    private var sleeping = false
    private var chasing = false

    private var ballX: CGFloat = 110
    private var ballY: CGFloat = 0
    private var ballVY: CGFloat = 0
    private var ballDragging = false
    private var ballT: TimeInterval = 0

    private var heartBirths: [(born: Date, dx: CGFloat)] = []
    private var jumpT: TimeInterval = -1
    private var jumpDuration: TimeInterval = 0.55
    private var jumpHeight: CGFloat = 42
    private var nextJump = Date().addingTimeInterval(2)

    private var timer: Timer?
    private var meowTimer: Timer?
    private var waitTimer: Timer?
    private var napTimer: Timer?
    private var zTimer: Timer?
    private var pauseTimer: Timer?
    private var lastTick = Date()
    private var sinceFrame: TimeInterval = 0
    private var nextMeow = Date().addingTimeInterval(CatOverlay.randomMeowGap())
    private var speakingUntil: Date?

    init() {
        panel = makePanel(view, size: NSSize(width: 100, height: 70))
        ballPanel = makePanel(ballView, size: NSSize(width: BallView.size, height: BallView.size))
        bowlPanel = makePanel(bowlView, size: BowlView.size)
        view.onPet = { [weak self] in self?.pet() }
        bowlView.onClick = { [weak self] in self?.feedNow() }
        ballView.onDragStart = { [weak self] in self?.ballDragging = true; self?.wake() }
        ballView.onDragEnd = { [weak self] in self?.dropBall() }
        // Re-check the floor when screens change, the Space changes (full-screen apps hide the Dock) or apps switch.
        floorY = (NSScreen.screens.first ?? NSScreen.main!).frame.minY + 1
        floorTo = floorY
        // The Dock is mid-animation when these fire, so look once things have settled (debounced).
        let refresh: (Notification) -> Void = { [weak self] _ in self?.scheduleFloorCheck() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil,
                                               queue: .main, using: refresh)
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main, using: refresh)
        // A still cat runs no timer, so nothing re-orders it; bring the panels onto the new Space.
        ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.followSpace()
        }
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main, using: refresh)
        refreshFloor()
    }

    // MARK: inputs

    func update(working: Int, waiting: Int) {
        if working > 0 { lastActive = Date() }
        if working > 0 && workingCount == 0 { dir = 1 }
        workingCount = working
        waitingCount = waiting
        decide()
    }

    // A session finished: put food out, or add to what is already there.
    func sessionsFinished(_ n: Int) {
        guard feedOn, n > 0 else { return }
        if bowlCount == 0 { placeBowl() }
        bowlCount += n
        decide()
    }

    // Double-click on the cat (feeding is the bowl's job).
    func pet() {
        guard playOn else { return }
        // Petting: hearts float up and a little hop.
        wake()
        lastActive = Date()
        let now = Date()
        heartBirths += [(now, -10), (now.addingTimeInterval(0.15), 8), (now.addingTimeInterval(0.3), -2)]
        hop(height: 14, duration: 0.35)
        decide()
        // Petted in the corner: start the nap countdown again from now.
        if arrivedKey == "corner" && goal == nil { scheduleNap() }
    }

    func feedNow() {
        guard feedOn, bowlCount > 0 else { return }
        feedRequested = true
        decide()
    }

    func napNow() {
        lastActive = .distantPast
        napTimer?.invalidate()
        napTimer = nil
        decide()
        if arrivedKey == "corner" && goal == nil { scheduleNap() }
    }

    func dropBall(atX x: CGFloat? = nil) {
        ballDragging = false
        guard playOn else { ballY = 0; return }
        let f = screenFrame
        if let x { ballX = x; ballY = 120 } else {
            ballX = ballPanel.frame.minX - f.minX
            ballY = max(ballPanel.frame.minY - floorY, 0)
        }
        ballX = min(max(ballX, 0), f.width - BallView.size)
        ballVY = 0
        if playOn && roamOn { chasing = true }
        decide()
    }

    // MARK: decisions

    // Full frame of the screen the cat is on; horizontal limits come from here.
    private var screen: NSScreen { panel.screen ?? NSScreen.screens.first ?? NSScreen.main! }
    private var screenFrame: NSRect { screen.frame }
    // Where the feet, ball and bowl stand: on top of a visible bottom Dock, otherwise on the screen's real
    // bottom edge (Dock hidden, auto-hidden, on the side, or a full-screen Space where macOS hides it but
    // still reports the Dock's space in visibleFrame, which is what made the cat float before).
    private var floorY: CGFloat = 0
    // Floor changes ease out over about 0.35 s instead of jumping; the cat keeps walking meanwhile.
    private var floorFrom: CGFloat = 0
    private var floorTo: CGFloat = 0
    private var floorT: TimeInterval = -1
    private let floorEase: TimeInterval = 0.35
    // Debug: extra floor height to simulate the Dock appearing (points), nil for the real floor.
    var floorOverride: CGFloat? { didSet { refreshFloor() } }

    private var floorCheck: Timer?

    private func scheduleFloorCheck() {
        floorCheck?.invalidate()
        floorCheck = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in
            self?.floorCheck = nil
            self?.refreshFloor()
        }
    }

    // Stands on the Dock only when it really shows at the bottom: auto-hide off, orientation bottom (both read
    // from the Dock's own preferences), space reserved for it, and an opaque Dock window on screen touching the
    // bottom edge. Anything else (auto-hide, side Dock, full-screen Space) uses the real bottom edge.
    private func dockShowsAtBottom(_ scr: NSScreen) -> Bool {
        let autohide = (CFPreferencesCopyAppValue("autohide" as CFString, "com.apple.dock" as CFString) as? Bool) ?? false
        let orientation = (CFPreferencesCopyAppValue("orientation" as CFString, "com.apple.dock" as CFString) as? String) ?? "bottom"
        guard !autohide, orientation == "bottom", scr.visibleFrame.minY - scr.frame.minY > 10,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return false }
        let dockLevel = Int(CGWindowLevelForKey(.dockWindow))
        let primaryH = NSScreen.screens.first?.frame.height ?? scr.frame.height
        // Bottom strip of this screen in window-server coordinates (origin top-left of the primary screen).
        let strip = CGRect(x: scr.frame.minX, y: primaryH - scr.frame.minY - (scr.visibleFrame.minY - scr.frame.minY),
                           width: scr.frame.width, height: scr.visibleFrame.minY - scr.frame.minY)
        return list.contains { w in
            guard (w[kCGWindowOwnerName as String] as? String) == "Dock",
                  (w[kCGWindowLayer as String] as? Int) == dockLevel,
                  ((w[kCGWindowAlpha as String] as? Double) ?? 1) > 0.01,
                  let d = w[kCGWindowBounds as String] as? NSDictionary,
                  let b = CGRect(dictionaryRepresentation: d) else { return false }
            return b.intersects(strip)
        }
    }

    private func refreshFloor() {
        let scr = screen
        let dockLift = scr.visibleFrame.minY - scr.frame.minY
        let dockShown = dockShowsAtBottom(scr)
        let y = scr.frame.minY + (floorOverride ?? (dockShown ? dockLift : 1))
        guard y != floorTo else { return }
        floorFrom = floorY
        floorTo = y
        floorT = 0
        syncTimers()
    }

    private func tickFloor(_ dt: TimeInterval) {
        guard floorT >= 0 else { return }
        floorT += dt
        let t = min(floorT / floorEase, 1)
        let e = 1 - (1 - t) * (1 - t) * (1 - t)       // ease-out cubic
        floorY = floorFrom + (floorTo - floorFrom) * CGFloat(e)
        if t >= 1 { floorY = floorTo; floorT = -1 }
        syncBowl()
    }
    private var catW: CGFloat { OverlayView.catSize.width }
    private var routeLength: CGFloat { max(screenFrame.width - view.logical.width, 1) }
    private func clampS(_ x: CGFloat) -> CGFloat { min(max(x, 0), max(screenFrame.width - catW, 0)) }

    private func decide() {
        guard enabled else { stopAll(); return }
        // Work or a question always wakes it, whatever else is going on (bowl out, list open, pause).
        if workingCount > 0 || (wakeOn && waitingCount > 0) { wake() }
        var target: CGFloat?
        var key = ""
        var onArrive: (() -> Void)?
        roaming = false
        if holdOpen || eatingUntil != nil || (pauseUntil.map { $0 > Date() } ?? false) {
            target = nil
        } else if wakeOn && waitingCount > 0 {
            wake()
            let m = NSEvent.mouseLocation.x - screenFrame.minX - catW / 2
            // Only walk again if the mouse moved well away; small moves keep it sitting. Not roaming: meow in place.
            target = !roamOn ? s : clampS(goal != nil && goalKey == "wait" ? goal! : (abs(m - s) > 80 ? m : s))
            key = "wait"
            onArrive = { [weak self] in self?.startWaitMeow() }
        } else if feedOn && feedRequested && bowlCount > 0 {
            wake()
            let bowlMid = bowlX + Cat.propSize(Cat.bowl).width / 2
            // Stand so the dipped head is over the bowl, facing it.
            let fromLeft = s + catW / 2 < bowlMid
            target = clampS(fromLeft ? bowlMid - catW * 0.66 : bowlMid - catW * 0.34)
            key = "feed"
            onArrive = { [weak self] in self?.startEating(facingRight: fromLeft) }
        } else if playOn && chasing {
            wake()
            let fromLeft = s + catW / 2 < ballX + BallView.size / 2
            target = clampS(fromLeft ? ballX - catW + 6 : ballX + BallView.size - 6)
            key = "chase"
            onArrive = { [weak self] in
                guard let self else { return }
                self.chasing = false
                self.hop(height: 18, duration: 0.4)
                self.pause(1.6)
            }
        } else if workingCount > 0 && roamOn {
            wake()
            roaming = true
        } else if workingCount > 0 {
            wake()
            target = s
            key = "stay"
            onArrive = { [weak self] in self?.scheduleAlive() }
        } else {
            target = roamOn ? 0 : s
            key = "corner"
            onArrive = { [weak self] in self?.scheduleNap() }
        }
        if key != "wait" { stopWaitMeow() }
        if key != "stay" { aliveTimer?.invalidate(); aliveTimer = nil; view.blink = false }
        if let t = target, abs(t - s) >= 1 {
            goal = t
            goalKey = key
            arrival = onArrive
            arrivedKey = nil
            dir = t > s ? 1 : -1
        } else {
            goal = nil
            arrival = nil
            if target != nil && arrivedKey != key {
                arrivedKey = key
                onArrive?()
            }
        }
        if roaming { arrivedKey = nil }
        if key != "corner" || goal != nil { napTimer?.invalidate(); napTimer = nil; meowTimer?.invalidate(); meowTimer = nil }
        apply()
    }

    private func apply() {
        if !enabled { return }
        let walking = goal != nil || roaming
        let before = (view.pose, view.count, view.label, view.facingRight)
        view.pose = eatingUntil != nil ? .eat : sleeping ? .sleep : walking && !holdOpen ? .walk : .sit
        view.count = roaming ? (workingCount > 5 ? 1 : max(workingCount, 1)) : 1
        view.label = roaming && workingCount > 5 ? "×\(workingCount)" : nil
        if walking { view.facingRight = dir > 0 }
        if view.pose != .walk && view.pose != .eat { view.facingRight = true }
        if view.speech != nil && !(arrivedKey == "wait" || arrivedKey == "corner") { view.speech = nil; speakingUntil = nil }
        place()
        panel.orderFrontRegardless()
        if bowlPanel.isVisible { bowlPanel.order(.above, relativeTo: panel.windowNumber) }
        syncBall()
        if before != (view.pose, view.count, view.label, view.facingRight) { view.needsDisplay = true }
        syncTimers()
    }

    private func followSpace() {
        guard enabled else { return }
        for p in [panel, bowlPanel, ballPanel] where p.isVisible || p === panel {
            p.orderFrontRegardless()
        }
        if bowlPanel.isVisible { bowlPanel.order(.above, relativeTo: panel.windowNumber) }
    }

    private func stopAll() {
        for t in [timer, meowTimer, waitTimer, napTimer, zTimer, pauseTimer, aliveTimer] { t?.invalidate() }
        aliveTimer = nil
        timer = nil; meowTimer = nil; waitTimer = nil; napTimer = nil; zTimer = nil; pauseTimer = nil
        panel.orderOut(nil); ballPanel.orderOut(nil); bowlPanel.orderOut(nil)
    }

    // MARK: activities

    private func startEating(facingRight: Bool) {
        dir = facingRight ? 1 : -1
        view.facingRight = facingRight
        eatingUntil = Date().addingTimeInterval(2.6)
        eaten = bowlCount
        view.frameIndex = 0
        view.needsDisplay = true
        syncTimers()
    }

    private func finishEating() {
        eatingUntil = nil
        feedRequested = false
        bowlCount = max(bowlCount - eaten, 0)
        eaten = 0
        let now = Date()
        heartBirths += [(now, -6), (now.addingTimeInterval(0.25), 8)]
        pause(2.2)
    }

    private func pause(_ seconds: TimeInterval) {
        pauseUntil = Date().addingTimeInterval(seconds)
        pauseTimer?.invalidate()
        pauseTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            self?.pauseUntil = nil
            self?.pauseTimer = nil
            self?.decide()
        }
        decide()
    }

    private func hop(height: CGFloat, duration: TimeInterval) {
        jumpHeight = height
        jumpDuration = duration
        jumpT = 0
        syncTimers()
    }

    // Waiting on him: "meow!" for a moment every few seconds; re-checks where the mouse is each time.
    private func startWaitMeow() {
        guard waitTimer == nil else { return }
        showSpeech("meow!")
        waitTimer = Timer.scheduledTimer(withTimeInterval: 1.6, repeats: true) { [weak self] t in
            guard let self else { return }
            if self.view.speech != nil { self.showSpeech(nil) } else { self.showSpeech("meow!") }
            let m = NSEvent.mouseLocation.x - self.screenFrame.minX - self.catW / 2
            if self.roamOn && abs(m - self.s) > 80 { t.invalidate(); self.waitTimer = nil; self.arrivedKey = nil; self.showSpeech(nil); self.goal = nil
                self.decideWalkToMouse() }
        }
    }

    private func decideWalkToMouse() {
        let m = NSEvent.mouseLocation.x - screenFrame.minX - catW / 2
        goal = clampS(m)
        goalKey = "wait"
        arrival = { [weak self] in self?.startWaitMeow() }
        dir = (goal ?? s) > s ? 1 : -1
        apply()
    }

    private func stopWaitMeow() {
        waitTimer?.invalidate()
        waitTimer = nil
        if arrivedKey == "wait" { showSpeech(nil) }
    }

    private func showSpeech(_ text: String?) {
        guard view.speech != text else { return }
        view.speech = text
        place()
        view.needsDisplay = true
    }

    // Not roaming but sessions work: every few seconds a blink or a small hop, on one-shot timers.
    private func scheduleAlive() {
        aliveTimer?.invalidate()
        aliveTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval.random(in: 3...6), repeats: false) { [weak self] _ in
            guard let self else { return }
            self.aliveTimer = nil
            guard self.arrivedKey == "stay", self.goal == nil, !self.holdOpen, self.eatingUntil == nil else { return }
            if Bool.random() {
                self.hop(height: 10, duration: 0.3)
            } else {
                self.view.blink = true
                self.view.needsDisplay = true
                Timer.scheduledTimer(withTimeInterval: 0.16, repeats: false) { [weak self] _ in
                    self?.view.blink = false
                    self?.view.needsDisplay = true
                }
            }
            self.scheduleAlive()
        }
    }

    private func scheduleNap() {
        guard napOn, !sleeping, workingCount == 0, waitingCount == 0 else { scheduleIdleMeow(); return }
        napTimer?.invalidate()
        let at = lastActive.addingTimeInterval(TimeInterval(napMinutes * 60))
        napTimer = Timer.scheduledTimer(withTimeInterval: max(at.timeIntervalSinceNow, 0.1), repeats: false) { [weak self] _ in
            guard let self else { return }
            self.napTimer = nil
            guard self.arrivedKey == "corner", self.goal == nil, !self.holdOpen else { return }
            self.fallAsleep()
        }
        scheduleIdleMeow()
    }

    private func fallAsleep() {
        sleeping = true
        meowTimer?.invalidate(); meowTimer = nil
        showSpeech(nil)
        view.pose = .sleep
        view.zPhase = 0
        place()
        view.needsDisplay = true
        // Slow "z" animation, two frames a second.
        zTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.view.zPhase += 1
            self.view.needsDisplay = true
        }
    }

    private func wake() {
        guard sleeping else { return }
        sleeping = false
        zTimer?.invalidate()
        zTimer = nil
        view.needsDisplay = true
    }

    // Awake in the corner: an occasional "meow meow".
    private func scheduleIdleMeow() {
        guard meowTimer == nil, !sleeping else { return }
        let at = speakingUntil ?? nextMeow
        meowTimer = Timer.scheduledTimer(withTimeInterval: max(at.timeIntervalSinceNow, 0.05), repeats: false) { [weak self] _ in
            guard let self else { return }
            self.meowTimer = nil
            guard self.arrivedKey == "corner", self.goal == nil, !self.sleeping, !self.holdOpen else { return }
            if self.speakingUntil != nil {
                self.speakingUntil = nil
                self.nextMeow = Date().addingTimeInterval(CatOverlay.randomMeowGap())
                self.showSpeech(nil)
            } else {
                self.speakingUntil = Date().addingTimeInterval(2.6)
                self.showSpeech("meow meow")
            }
            self.scheduleIdleMeow()
        }
    }

    private func placeBowl() {
        if !roamOn {
            // Right under its head, so it eats without moving: in front if there is room, else behind.
            let bw = Cat.propSize(Cat.bowl).width
            let front = s + catW * 0.66 - bw / 2
            bowlX = front + BowlView.size.width < screenFrame.width ? front : max(s + catW * 0.34 - bw / 2, 0)
            return
        }
        // Put it a little in front of the cat, on whichever side has room.
        let b = BowlView.size.width
        let right = s + catW + 40
        bowlX = right + b < screenFrame.width ? right : max(s - 40 - b, 0)
    }

    private func syncBowl() {
        bowlView.count = bowlCount
        if bowlCount > 0 && enabled {
            let f = screenFrame
            bowlPanel.setFrame(NSRect(origin: NSPoint(x: f.minX + bowlX, y: floorY), size: BowlView.size), display: true)
            // In front of the cat, so the dipped head eats out of it.
            bowlPanel.orderFrontRegardless()
            if panel.isVisible { bowlPanel.order(.above, relativeTo: panel.windowNumber) }
        } else {
            bowlPanel.orderOut(nil)
        }
    }

    // MARK: motion

    private var needsTick: Bool {
        enabled && (goal != nil || roaming || jumpT >= 0 || floorT >= 0 || !heartBirths.isEmpty || eatingUntil != nil
                    || (ballPanel.isVisible && (ballY > 0.5 || ballDragging)))
    }

    private func syncTimers() {
        if needsTick {
            if timer == nil {
                lastTick = Date()
                timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tick() }
            }
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    private func tick() {
        let now = Date()
        let dt = min(now.timeIntervalSince(lastTick), 0.1)
        lastTick = now
        let before = (view.frameIndex, view.facingRight, view.hearts.count)
        tickFloor(dt)
        if jumpT >= 0 {
            jumpT += dt
            if jumpT >= jumpDuration { jumpT = -1; nextJump = now.addingTimeInterval(TimeInterval.random(in: 1.5...4)) }
        } else if roaming && now >= nextJump {
            hop(height: 42, duration: 0.55)
        }
        sinceFrame += dt
        if let e = eatingUntil {
            if sinceFrame >= 0.28 { sinceFrame = 0; view.frameIndex += 1 }
            if now >= e { finishEating() }
        } else if !holdOpen {
            let step = 110 * CGFloat(dt)
            if roaming {
                s += dir * step
                if s >= routeLength { s = routeLength; dir = -1 }
                if s <= 0 { s = 0; dir = 1 }
                view.facingRight = dir > 0
            } else if let g = goal {
                dir = g > s ? 1 : -1
                view.facingRight = dir > 0
                s += dir * min(step, abs(g - s))
                if abs(g - s) < 0.5 {
                    s = g
                    goal = nil
                    let a = arrival
                    arrival = nil
                    arrivedKey = goalKey
                    a?()
                    apply()
                }
            }
            if (goal != nil || roaming) && sinceFrame >= 0.12 {
                sinceFrame = 0
                view.frameIndex = (view.frameIndex + 1) % Cat.walkFrameCount
            }
        }
        heartBirths.removeAll { now.timeIntervalSince($0.born) > 1.4 }
        let hadFX = view.hasFX
        view.hearts = heartBirths.compactMap { h in
            let p = now.timeIntervalSince(h.born) / 1.4
            return p < 0 ? nil : (p: CGFloat(p), dx: h.dx)
        }
        tickBall(dt)
        place()
        if before != (view.frameIndex, view.facingRight, view.hearts.count) || !view.hearts.isEmpty || hadFX != view.hasFX {
            view.needsDisplay = true
        }
        if !needsTick { syncTimers() }
    }

    private func place() {
        let f = screenFrame
        let size = view.logical
        var o = NSPoint(x: f.minX + min(max(s, 0), max(f.width - size.width, 0)), y: floorY)
        if jumpT >= 0 { o.y += jumpHeight * CGFloat(sin(.pi * jumpT / jumpDuration)) }
        if panel.frame.size == size {
            panel.setFrameOrigin(o)
        } else {
            panel.setFrame(NSRect(origin: o, size: size), display: false)
            view.needsDisplay = true
        }
    }

    // While roaming the ball bounces ahead of the cat; otherwise it lies where it was left (or falls there).
    private func syncBall() {
        let show = enabled && (playOn || roaming)
        if show && !ballPanel.isVisible { ballPanel.orderFrontRegardless() }
        if !show && ballPanel.isVisible { ballPanel.orderOut(nil) }
        if !show { ballY = 0; ballDragging = false }
        if show && !ballDragging { positionBall(hop: 0) }
    }

    private func tickBall(_ dt: TimeInterval) {
        guard ballPanel.isVisible, !ballDragging else { return }
        ballT += dt
        var hop: CGFloat = 0
        if ballY > 0 {
            ballVY -= 1600 * CGFloat(dt)
            ballY = max(ballY + ballVY * CGFloat(dt), 0)
        } else if roaming && !chasing {
            let lead = catW / 2 + 34 + 46 * CGFloat(0.5 + 0.5 * sin(ballT * 1.3))
            let target = min(max(s + catW / 2 + dir * lead - BallView.size / 2, 0), screenFrame.width - BallView.size)
            let d = target - ballX
            ballX += d > 0 ? min(d, 420 * CGFloat(dt)) : max(d, -420 * CGFloat(dt))
            hop = 36 * abs(sin(.pi * CGFloat(ballT.truncatingRemainder(dividingBy: 0.6) / 0.6)))
            let frame = Int(ballT / 0.15) % 2
            if ballView.frameIndex != frame { ballView.frameIndex = frame; ballView.needsDisplay = true }
        }
        positionBall(hop: hop)
    }

    private func positionBall(hop: CGFloat) {
        let f = screenFrame
        ballPanel.setFrameOrigin(NSPoint(x: f.minX + ballX, y: floorY + ballY + hop))
    }

    // Debug: send a real mouse-down/up to the cat's window over the middle of the cat, through normal hit-testing.
    func debugClick(count: Int) {
        let cs = OverlayView.catSize
        let p = NSPoint(x: cs.width / 2, y: cs.height * 0.45)   // window coordinates, origin bottom-left
        for (i, type) in [NSEvent.EventType.leftMouseDown, .leftMouseUp].enumerated() {
            guard let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime + Double(i) * 0.01,
                                             windowNumber: panel.windowNumber, context: nil, eventNumber: 0,
                                             clickCount: count, pressure: 1) else { continue }
            panel.sendEvent(e)
        }
    }

    func debug() -> [String: Any] {
        let f = panel.frame
        return ["visible": panel.isVisible, "x": f.minX, "y": f.minY, "w": f.width, "h": f.height,
                "holdOpen": holdOpen, "pose": "\(view.pose)", "speech": view.speech ?? "", "working": workingCount,
                "waiting": waitingCount, "bowl": bowlCount, "bowlX": bowlX, "sleeping": sleeping, "chasing": chasing,
                "eating": eatingUntil != nil, "hearts": heartBirths.count, "ballX": ballX, "ballY": ballY,
                "count": view.count, "label": view.label ?? "", "s": s, "dir": dir, "goal": goal ?? -1,
                "arrived": arrivedKey ?? "", "timer": timer != nil, "zTimer": zTimer != nil,
                "route": routeLength, "floor": floorY, "screenH": (NSScreen.screens.first?.frame.height ?? 0)]
    }
}
