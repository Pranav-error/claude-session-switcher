import AppKit

// The 24 sticker cats cut from a sticker sheet (Resources/cats/cat01.png … cat24.png, in row order), drawn
// nearest-neighbour so they stay pixel-crisp. catNN_side.png holds that cat's walk cycle: its exact sitting
// head on a small side-view body, facing right: four walk frames then two eating frames (head dipped).
// catNN_sleep.png is the band of the sitting sprite around the eyes with the eyes closed.
// Only the chosen cat is kept in memory; the bowl, heart and "z" props are tiny and shared.
enum Cat {
    static let count = 24
    static let defaultIndex = 2 // Orange tabby, row 1 column 3.
    static let walkFrameCount = 4
    static let sheetFrameCount = 6
    // The sleep band starts this far down the sitting sprite (same rounding as the generator).
    static let sleepBandTop = 0.34
    // Props are stored at one pixel per art pixel; an art pixel is about 2.5 points on screen.
    static let propPoint: CGFloat = 2.5
    // Walk frames share the sitting sprite's pixel scale: half a point per source pixel.
    static let walkPoint: CGFloat = 0.5

    static func url(_ name: String) -> URL? { Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "cats") }

    // Sitting sprite for any cat, loaded from disk each call; the picker uses it, everyone else uses `sprite`.
    static func loadSitting(_ i: Int) -> NSImage {
        guard let u = url(String(format: "cat%02d", i + 1)), let img = NSImage(contentsOf: u) else {
            return NSImage(size: sourceSize)
        }
        // Points = source pixels, whatever DPI the PNG claims.
        if let rep = img.representations.first { img.size = NSSize(width: rep.pixelsWide, height: rep.pixelsHigh) }
        return img
    }

    private static func loadSheet(_ i: Int) -> [CGImage] {
        guard let u = url(String(format: "cat%02d_side", i + 1)),
              let src = CGImageSourceCreateWithURL(u as CFURL, nil),
              let sheet = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return [] }
        let w = sheet.width / sheetFrameCount
        return (0..<sheetFrameCount).compactMap { sheet.cropping(to: CGRect(x: $0 * w, y: 0, width: w, height: sheet.height)) }
    }

    private static func loadImage(_ name: String) -> NSImage? {
        guard let u = url(name), let img = NSImage(contentsOf: u) else { return nil }
        if let rep = img.representations.first { img.size = NSSize(width: rep.pixelsWide, height: rep.pixelsHigh) }
        return img
    }

    static let bowl = loadImage("bowl")
    static let heart = loadImage("heart")
    static let zee = loadImage("z")

    // Outline colour of the old cat, still used for the speech bubble and the ×N label.
    static let ink = NSColor(srgbRed: 0.3529, green: 0.1882, blue: 0.2510, alpha: 1)

    static var index = defaultIndex {
        didSet {
            index = min(max(index, 0), count - 1)
            guard index != oldValue else { return }
            reload()
        }
    }

    static private(set) var sprite = loadSitting(defaultIndex)
    static private(set) var frames = loadSheet(defaultIndex)
    static private(set) var sleepBand = loadImage(String(format: "cat%02d_sleep", defaultIndex + 1))
    static var walkSize: NSSize {
        guard let f = frames.first else { return .zero }
        return NSSize(width: CGFloat(f.width) * walkPoint, height: CGFloat(f.height) * walkPoint)
    }

    private static func reload() {
        sprite = loadSitting(index)
        frames = loadSheet(index)
        sleepBand = loadImage(String(format: "cat%02d_sleep", index + 1))
        runFrames = bob.map { render(yOffset: $0) }
        sittingImage = render(yOffset: 0)
        packs = [:]
    }

    // Hop in points for the small menu bar and row icons, one entry per frame.
    static let bob: [CGFloat] = [0, 1, 2, 1]

    // Largest source sprite is 110x144 px.
    static let sourceSize = NSSize(width: 110, height: 144)

    // Draws a sitting sprite bottom-centred in rect, nearest-neighbour, optionally mirrored.
    static func draw(_ img: NSImage, in rect: NSRect, mirrored: Bool = false, flipped: Bool) {
        guard let ctx = NSGraphicsContext.current else { return }
        let k = min(rect.width / sourceSize.width, rect.height / sourceSize.height)
        let w = img.size.width * k, h = img.size.height * k
        let x = rect.midX - w / 2
        let y = flipped ? rect.maxY - h : rect.minY
        ctx.saveGraphicsState()
        ctx.imageInterpolation = .none
        if mirrored { mirror(around: rect.midX) }
        img.draw(in: NSRect(x: x, y: y, width: w, height: h), from: .zero, operation: .sourceOver,
                 fraction: 1, respectFlipped: true, hints: [.interpolation: NSNumber(value: NSImageInterpolation.none.rawValue)])
        ctx.restoreGraphicsState()
    }

    // Sitting sprite with its eyes closed: the exact sprite, then the closed-eye band on top.
    static func drawSleeping(in rect: NSRect) {
        draw(sprite, in: rect, flipped: true)
        guard let band = sleepBand, let ctx = NSGraphicsContext.current else { return }
        let k = min(rect.width / sourceSize.width, rect.height / sourceSize.height)
        let w = sprite.size.width * k, h = sprite.size.height * k
        let top = CGFloat(Int(Double(sprite.size.height) * sleepBandTop)) * k
        ctx.saveGraphicsState()
        ctx.imageInterpolation = .none
        band.draw(in: NSRect(x: rect.midX - w / 2, y: rect.maxY - h + top, width: band.size.width * k, height: band.size.height * k),
                  from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                  hints: [.interpolation: NSNumber(value: NSImageInterpolation.none.rawValue)])
        ctx.restoreGraphicsState()
    }

    // Draws a prop at the art-pixel scale, nearest-neighbour, its bottom-left at point in a flipped view.
    static func drawProp(_ img: NSImage?, bottomLeft p: NSPoint, fraction: CGFloat = 1) {
        guard let img, let ctx = NSGraphicsContext.current else { return }
        let w = img.size.width * propPoint, h = img.size.height * propPoint
        ctx.saveGraphicsState()
        ctx.imageInterpolation = .none
        img.draw(in: NSRect(x: p.x, y: p.y - h, width: w, height: h), from: .zero, operation: .sourceOver,
                 fraction: fraction, respectFlipped: true, hints: [.interpolation: NSNumber(value: NSImageInterpolation.none.rawValue)])
        ctx.restoreGraphicsState()
    }

    static func propSize(_ img: NSImage?) -> NSSize {
        guard let img else { return .zero }
        return NSSize(width: img.size.width * propPoint, height: img.size.height * propPoint)
    }

    // Draws one sheet frame (0-3 walk, 4-5 eat) bottom-centred in rect of a flipped view, optionally mirrored.
    static func drawFrame(_ index: Int, in rect: NSRect, mirrored: Bool) {
        guard frames.count == sheetFrameCount, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let img = frames[min(max(index, 0), sheetFrameCount - 1)]
        let s = walkSize
        ctx.saveGState()
        ctx.interpolationQuality = .none
        // Undo the view's flip for CGImage drawing, then mirror if walking left.
        ctx.translateBy(x: rect.midX, y: rect.maxY)
        ctx.scaleBy(x: mirrored ? -1 : 1, y: -1)
        ctx.draw(img, in: CGRect(x: -s.width / 2, y: 0, width: s.width, height: s.height))
        ctx.restoreGState()
    }

    private static func mirror(around x: CGFloat) {
        let t = NSAffineTransform()
        t.translateX(by: x, yBy: 0)
        t.scaleX(by: -1, yBy: 1)
        t.translateX(by: -x, yBy: 0)
        t.concat()
    }

    // Menu bar size: 18 pt tall (exactly a quarter of the source on Retina) plus 2 pt hop room.
    static let iconHeight: CGFloat = 18
    static let iconSize = NSSize(width: (sourceSize.width * iconHeight / sourceSize.height).rounded(.up), height: iconHeight + 2)

    static func render(yOffset: CGFloat) -> NSImage {
        let img = NSImage(size: iconSize, flipped: false) { _ in
            draw(sprite, in: NSRect(x: 0, y: yOffset, width: iconSize.width, height: iconHeight), flipped: false)
            return true
        }
        img.isTemplate = false
        return img
    }

    static private(set) var runFrames: [NSImage] = bob.map { render(yOffset: $0) }

    static private(set) var sittingImage: NSImage = render(yOffset: 0)

    // Built once per cat count, so the menu bar animation creates no images per frame.
    private static var packs: [Int: [NSImage]] = [:]

    // Up to five cats side by side, each a frame behind the last so the pack does not hop in lockstep.
    static func pack(count: Int, frame: Int) -> NSImage {
        let n = max(1, min(count, 5))
        if packs[n] == nil {
            let gap: CGFloat = 3
            let one = runFrames[0].size
            let w = CGFloat(n) * one.width + CGFloat(n - 1) * gap
            packs[n] = runFrames.indices.map { f in
                NSImage(size: NSSize(width: w, height: one.height), flipped: false) { _ in
                    for i in 0..<n {
                        runFrames[(f + i) % runFrames.count]
                            .draw(in: NSRect(x: CGFloat(i) * (one.width + gap), y: 0, width: one.width, height: one.height))
                    }
                    return true
                }
            }
        }
        let p = packs[n]!
        return p[((frame % p.count) + p.count) % p.count]
    }
}
