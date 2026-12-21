import Foundation

enum Paths {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let sessions = home.appendingPathComponent(".claude/sessions")
    static let projects = home.appendingPathComponent(".claude/projects")
    static let support = home.appendingPathComponent("Library/Application Support/ClaudeSessionSwitcher")
    static let events = support.appendingPathComponent("events.jsonl")
}

struct HookEvent: Decodable {
    let session_id: String
    let cwd: String?
    let event: String
    let kind: String?
    let message: String?
    let action: String?
    let ts: Double
}

// Reads new lines appended by hook.sh. The app owns this file, so it may truncate it when large.
final class EventTail {
    private var offset: UInt64 = 0
    private var pending = Data()
    private var source: DispatchSourceFileSystemObject?

    func prepare() {
        let fm = FileManager.default
        try? fm.createDirectory(at: Paths.support, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: Paths.events.path) {
            fm.createFile(atPath: Paths.events.path, contents: nil)
        }
        let size = (try? fm.attributesOfItem(atPath: Paths.events.path)[.size] as? UInt64) ?? 0
        if size > 2_000_000 {
            try? Data().write(to: Paths.events)
        }
    }

    func readNew() -> [HookEvent] {
        guard let h = try? FileHandle(forReadingFrom: Paths.events) else { return [] }
        defer { try? h.close() }
        let end = (try? h.seekToEnd()) ?? 0
        if end < offset { offset = 0; pending.removeAll() }
        guard end > offset else { return [] }
        try? h.seek(toOffset: offset)
        let data = (try? h.readToEnd()) ?? Data()
        offset += UInt64(data.count)
        pending.append(data)
        var out: [HookEvent] = []
        while let nl = pending.firstIndex(of: 0x0A) {
            let line = pending[pending.startIndex..<nl]
            pending.removeSubrange(pending.startIndex...nl)
            if let e = try? JSONDecoder().decode(HookEvent.self, from: line) { out.append(e) }
        }
        // PreToolUse events make the file grow all day; start over once it is all read and large.
        // ponytail: an event appended between the read and the truncate is lost; fine for a status line.
        if pending.isEmpty && offset > 4_000_000 {
            try? Data().write(to: Paths.events)
            offset = 0
        }
        return out
    }

    func watch(_ onChange: @escaping () -> Void) {
        let fd = open(Paths.events.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend], queue: .main)
        src.setEventHandler(handler: onChange)
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
    }
}

// Claude Code stores the tab title it shows as ai-title lines in the transcript; the newest one wins.
final class TitleReader {
    private struct Entry { var path: URL?; var mtime: Date?; var title: String?; var fullScanned = false }
    private var cache: [String: Entry] = [:]

    func title(for sessionId: String) -> (String?, Date?) {
        var e = cache[sessionId] ?? Entry()
        if e.path == nil { e.path = locate(sessionId) }
        guard let path = e.path else { cache[sessionId] = e; return (nil, nil) }
        let mtime = (try? FileManager.default.attributesOfItem(atPath: path.path)[.modificationDate]) as? Date
        if mtime != e.mtime {
            e.mtime = mtime
            if let t = readTitle(path, full: !e.fullScanned) { e.title = t }
            e.fullScanned = true
        }
        cache[sessionId] = e
        return (e.title, e.mtime)
    }

    private func locate(_ sid: String) -> URL? {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: Paths.projects, includingPropertiesForKeys: nil) else { return nil }
        for d in dirs {
            let f = d.appendingPathComponent("\(sid).jsonl")
            if fm.fileExists(atPath: f.path) { return f }
        }
        return nil
    }

    private func readTitle(_ url: URL, full: Bool) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        let tail: UInt64 = 512 * 1024
        let start: UInt64 = (!full && size > tail) ? size - tail : (size > 64 * 1024 * 1024 ? size - 64 * 1024 * 1024 : 0)
        try? h.seek(toOffset: start)
        guard let data = try? h.readToEnd() else { return nil }
        let marker = Data("\"type\":\"ai-title\"".utf8)
        var found: String?
        var searchEnd = data.endIndex
        while let r = data.range(of: marker, options: .backwards, in: data.startIndex..<searchEnd) {
            let lineStart = data[..<r.lowerBound].lastIndex(of: 0x0A).map { $0 + 1 } ?? data.startIndex
            let lineEnd = data[r.upperBound...].firstIndex(of: 0x0A) ?? data.endIndex
            if let obj = try? JSONSerialization.jsonObject(with: data[lineStart..<lineEnd]) as? [String: Any],
               let t = obj["aiTitle"] as? String {
                found = t
                break
            }
            searchEnd = r.lowerBound
        }
        return found
    }
}
