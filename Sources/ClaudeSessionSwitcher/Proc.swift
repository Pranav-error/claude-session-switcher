import Darwin
import Foundation

struct ProcSnapshot {
    let pid: pid_t
    let ppid: pid_t
    let tty: String?
    let path: String
    let argv0: String
}

enum Proc {
    static func kinfo(_ pid: pid_t) -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
    }

    static func path(_ pid: pid_t) -> String {
        var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let n = proc_pidpath(pid, &buf, UInt32(buf.count))
        return n > 0 ? String(cString: buf) : ""
    }

    // KERN_PROCARGS2 layout is argc, exec path, nul padding, then argv.
    static func argv0(_ pid: pid_t) -> String {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return "" }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > 4 else { return "" }
        var i = 4
        while i < size && buf[i] != 0 { i += 1 }
        while i < size && buf[i] == 0 { i += 1 }
        var j = i
        while j < size && buf[j] != 0 { j += 1 }
        return String(decoding: buf[i..<j], as: UTF8.self)
    }

    static func snapshot(_ pid: pid_t) -> ProcSnapshot? {
        guard let k = kinfo(pid), k.kp_proc.p_pid == pid else { return nil }
        let dev = k.kp_eproc.e_tdev
        var tty: String?
        if dev != -1, let name = devname(dev, S_IFCHR) {
            let s = String(cString: name)
            if s != "??" { tty = s }
        }
        return ProcSnapshot(pid: pid, ppid: k.kp_eproc.e_ppid, tty: tty, path: path(pid), argv0: argv0(pid))
    }

    // The native installer runs from ~/.local/share/claude/versions/<ver>, so the comm name is a version number.
    static func isClaude(_ p: ProcSnapshot) -> Bool {
        if p.path.contains("/claude/versions/") || p.path.hasSuffix("/claude") { return true }
        return (p.argv0 as NSString).lastPathComponent == "claude"
    }

    // Walks the parent chain and returns the hosting app bundle name, such as Warp or IntelliJ IDEA.
    static func hostApp(of pid: pid_t) -> String? {
        var cur = pid
        for _ in 0..<40 {
            guard let k = kinfo(cur) else { return nil }
            let parent = k.kp_eproc.e_ppid
            if parent <= 1 { return nil }
            let p = path(parent)
            if let r = p.range(of: ".app/") {
                let bundle = String(p[..<r.lowerBound])
                return (bundle as NSString).lastPathComponent
            }
            cur = parent
        }
        return nil
    }
}
