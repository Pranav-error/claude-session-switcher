import AppKit
import ApplicationServices

// Jumping for hosts other than Warp. Terminal and iTerm2 expose each tab's tty to AppleScript, so the
// exact tab can be selected; VS Code and anything else get the app raised, plus the window whose title
// names the project when Accessibility can see it.
enum Hosts {
    // Blocking (AppleScript); call off the main thread.
    static func jump(host: String, tty: String?, cwd: String) -> JumpResult {
        guard let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleURL?.deletingPathExtension().lastPathComponent == host
        }) else { return .failed("\(host) is not running") }

        if let tty, let script = tabScript(app.bundleIdentifier, tty: "/dev/" + tty) {
            var err: NSDictionary?
            let r = NSAppleScript(source: script)?.executeAndReturnError(&err)
            if let err {
                app.activate()
                let code = err[NSAppleScript.errorNumber] as? Int ?? 0
                return .windowOnly(code == -1743
                    ? "\(host) raised only: allow Automation for \(host) in System Settings > Privacy & Security > Automation"
                    : "\(host) raised only: \(err[NSAppleScript.errorMessage] as? String ?? "AppleScript failed")")
            }
            return r?.booleanValue == true ? .focused(nil) : .windowOnly("\(host) raised, but no tab has \(tty)")
        }

        app.activate()
        guard AXIsProcessTrusted() else { return .focused(nil) }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &v) == .success,
              let wins = v as? [AXUIElement] else { return .focused(nil) }
        // Deepest folder first, so a session in repo/sub still finds the window opened on repo.
        let names = URL(fileURLWithPath: cwd).pathComponents.reversed().filter { $0 != "/" }.prefix(3)
        for name in names {
            for w in wins {
                var t: CFTypeRef?
                AXUIElementCopyAttributeValue(w, kAXTitleAttribute as CFString, &t)
                if let title = t as? String, title.contains(name) {
                    AXUIElementPerformAction(w, kAXRaiseAction as CFString)
                    AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
                    return .focused(nil)
                }
            }
        }
        return .focused(nil)
    }

    private static func tabScript(_ bundleID: String?, tty: String) -> String? {
        switch bundleID {
        case "com.apple.Terminal":
            return """
            tell application "Terminal"
                repeat with w in windows
                    repeat with t in tabs of w
                        if tty of t is "\(tty)" then
                            set selected of t to true
                            set index of w to 1
                            activate
                            return true
                        end if
                    end repeat
                end repeat
            end tell
            return false
            """
        case "com.googlecode.iterm2":
            return """
            tell application "iTerm2"
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            if tty of s is "\(tty)" then
                                select w
                                select t
                                select s
                                activate
                                return true
                            end if
                        end repeat
                    end repeat
                end repeat
            end tell
            return false
            """
        default:
            return nil
        }
    }
}
