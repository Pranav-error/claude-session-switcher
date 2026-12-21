import SwiftUI

struct StateIcon: View {
    let state: SessionState
    let cat: Int

    var body: some View {
        switch state {
        case .working:
            TimelineView(.periodic(from: .now, by: 0.12)) { ctx in
                let i = Int(ctx.date.timeIntervalSinceReferenceDate / 0.12) % Cat.bob.count
                CatThumb(index: cat).offset(y: -Cat.bob[i])
            }
        case .waiting:
            Image(systemName: "questionmark.bubble.fill").font(.system(size: 17)).foregroundStyle(.orange)
        case .done:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 17)).foregroundStyle(.green)
        case .idle:
            CatThumb(index: cat).opacity(0.85)
        }
    }
}

struct SessionRow: View {
    let session: Session
    let cat: Int
    let jumping: Bool
    let onJump: () -> Void
    let onCopy: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: onJump) {
            HStack(alignment: .top, spacing: 10) {
                StateIcon(state: session.state, cat: cat).frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(session.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Spacer()
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            Text("\(session.long ? "⏱ " : "")\(session.state.label) · \(elapsed(since: session.since, now: ctx.date))")
                                .font(.system(size: 11)).foregroundStyle(stateColor).monospacedDigit()
                        }
                    }
                    if let t = session.aiTitle, Warp.normalize(t) != Warp.normalize(session.name) {
                        Text(t).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.8)).lineLimit(1)
                    }
                    Text(([session.project, session.action].compactMap { $0 } + (session.inWarp ? [] : [session.host ?? "no terminal app"]))
                            .joined(separator: " · "))
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                        .help(session.shortCwd)
                    if session.state == .waiting, let m = session.message {
                        Text(m).font(.system(size: 11)).foregroundStyle(.orange).lineLimit(2)
                    }
                    if jumping {
                        Text("Finding the tab…").font(.system(size: 11)).foregroundStyle(.secondary)
                    } else if let n = session.note {
                        Text(n).font(.system(size: 11)).foregroundStyle(.red).lineLimit(2)
                    }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 6).fill(hover ? Color.primary.opacity(0.08) : .clear))
            .opacity(session.host == nil ? 0.55 : 1)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .contextMenu {
            Button("Copy claude --resume \(String(session.sessionId.prefix(8)))…", action: onCopy)
            if session.host != nil { Button("Jump to tab", action: onJump) }
        }
    }

    private var stateColor: Color {
        switch session.state {
        case .waiting: return .orange
        case .done: return .green
        case .working: return session.long ? .red : .blue
        case .idle: return .secondary
        }
    }
}

// The chosen cat comes from the cache; other cats (picker only) load their small PNG on demand.
struct CatThumb: View {
    let index: Int

    var body: some View {
        Image(nsImage: index == Cat.index ? Cat.sprite : Cat.loadSitting(index))
            .interpolation(.none).resizable().scaledToFit()
    }
}

// The 24 sticker cats in two rows of twelve, as on his sheet; click one to choose it.
struct CatPicker: View {
    @Binding var selection: Int

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 4), count: 12), spacing: 4) {
            ForEach(0..<Cat.count, id: \.self) { i in
                CatThumb(index: i).frame(width: 24, height: 30).padding(1)
                    .background(RoundedRectangle(cornerRadius: 4)
                        .fill(i == selection ? Color.accentColor.opacity(0.25) : .clear))
                    .overlay(RoundedRectangle(cornerRadius: 4)
                        .stroke(i == selection ? Color.accentColor : .clear, lineWidth: 1.5))
                    .contentShape(Rectangle())
                    .onTapGesture { selection = i }
            }
        }
    }
}

func elapsed(since: Date, now: Date) -> String {
    let s = max(0, Int(now.timeIntervalSince(since)))
    if s < 60 { return "\(s)s" }
    if s < 3600 { return "\(s / 60)m \(s % 60)s" }
    if s < 86400 { return "\(s / 3600)h \(s % 3600 / 60)m" }
    return "\(s / 86400)d"
}

struct SessionListView: View {
    @ObservedObject var store: SessionStore
    let onJump: (String) -> Void
    let onQuit: () -> Void
    let onLearn: () -> Void
    let onDebug: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Claude sessions").font(.system(size: 13, weight: .bold))
                Text("\(store.sessions.count)").font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                Text("⌃⌥Space").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 6)

            if !store.axTrusted {
                Text("Accessibility is off, so rows can only raise Warp. Enable ClaudeSessionSwitcher in System Settings > Privacy & Security > Accessibility.")
                    .font(.system(size: 11)).foregroundStyle(.red).padding(.horizontal, 14).padding(.bottom, 6)
            }

            if store.sessions.isEmpty {
                Text("No live Claude Code sessions").font(.system(size: 12)).foregroundStyle(.secondary)
                    .padding(14)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(store.sessions) { s in
                            SessionRow(session: s, cat: store.catIndex, jumping: store.jumpingId == s.sessionId,
                                       onJump: { onJump(s.sessionId) },
                                       onCopy: { store.copyResume(s.sessionId) })
                        }
                    }
                    .padding(.horizontal, 4)
                }
                .frame(maxHeight: 520)
            }

            Divider().padding(.top, 4)
            HStack {
                Toggle("Overlay", isOn: $store.overlayEnabled).toggleStyle(.checkbox).font(.system(size: 11))
                    .help("Show a bigger running cat along the bottom of the screen while sessions work")
                Button(store.learning ? "Learning tab names…" : "Learn tab names", action: onLearn)
                    .buttonStyle(.borderless).font(.system(size: 11)).disabled(store.learning)
                    .help("Steps through your Warp tabs once to read every tab name")
                Spacer()
                Button("Quit", action: onQuit).buttonStyle(.borderless).font(.system(size: 11))
            }
            .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 4)
            HStack(spacing: 10) {
                Toggle("Sounds", isOn: $store.soundEnabled).toggleStyle(.checkbox)
                    .help("Alert sound when a session waits for you, a soft one when it finishes")
                Toggle("Badge", isOn: $store.badgeEnabled).toggleStyle(.checkbox)
                    .help("Show the number of sessions waiting for you in the menu bar")
                Toggle("Start at login", isOn: $store.startAtLogin).toggleStyle(.checkbox)
                Spacer()
            }
            .font(.system(size: 11)).padding(.horizontal, 14).padding(.bottom, 4)
            HStack(spacing: 6) {
                Stepper("Long job after \(store.longMinutes) min", value: $store.longMinutes, in: 1...240, step: 5)
                    .help("Flag and alert once when a session has been working longer than this")
                Spacer()
            }
            .font(.system(size: 11)).padding(.horizontal, 14).padding(.bottom, 4)
            CatPicker(selection: $store.catIndex)
                .help("Pick your cat")
                .padding(.horizontal, 14).padding(.vertical, 4)
            HStack(spacing: 10) {
                Toggle("Feed", isOn: $store.feedEnabled).toggleStyle(.checkbox)
                    .help("A food bowl appears when a session finishes; click it or the cat to feed")
                Toggle("Wake me", isOn: $store.wakeEnabled).toggleStyle(.checkbox)
                    .help("While a session waits on you, the cat walks to the mouse and meows")
                Toggle("Pet & play", isOn: $store.playEnabled).toggleStyle(.checkbox)
                    .help("Double-click the cat to pet it; drag the yarn ball and it chases it")
                Spacer()
            }
            .font(.system(size: 11)).padding(.horizontal, 14).padding(.bottom, 2)
            HStack(spacing: 10) {
                Toggle("Roam", isOn: $store.roamEnabled).toggleStyle(.checkbox)
                    .help("Off: the cat stays in its spot and only blinks, hops, meows, eats and naps in place")
                Toggle("Nap", isOn: $store.napEnabled).toggleStyle(.checkbox)
                    .help("The cat naps in its corner when nothing has worked for a while")
                Stepper("after \(store.napMinutes) min", value: $store.napMinutes, in: 1...60)
                    .disabled(!store.napEnabled)
                Spacer()
            }
            .font(.system(size: 11)).padding(.horizontal, 14).padding(.bottom, 4)
            if store.showDebug {
                HStack(spacing: 8) {
                    Text("Debug:").foregroundStyle(.secondary)
                    ForEach(["done", "waiting:20", "idle:120", "nap", "pet", "ball:600"], id: \.self) { a in
                        Button(a) { onDebug(a) }.buttonStyle(.borderless)
                    }
                    Spacer()
                }
                .font(.system(size: 11)).padding(.horizontal, 14).padding(.bottom, 4)
            }
            HStack {
                Button(store.snapshotNote ?? "Copy resume commands from last snapshot", action: store.copyResumeCommands)
                    .buttonStyle(.borderless).font(.system(size: 11))
                    .help("One cd and claude --resume line per closed tab, in tab order")
                Spacer()
            }
            .padding(.horizontal, 14).padding(.bottom, 8)
        }
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}
