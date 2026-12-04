import SwiftUI
import DaimonCore

@main
struct DaimonHunterApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            MenuLabel(status: model.status)
        }
        .menuBarExtraStyle(.menu)

        Window("Daimon Hunter", id: "settings") {
            SettingsView(model: model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
    }
}

struct MenuLabel: View {
    let status: Status?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        icon.onAppear {
            // `--settings` opens the settings window at launch (handy after installing).
            if CommandLine.arguments.contains("--settings") || Snapshot.dir != nil { openWindow(id: "settings") }
        }
    }

    @ViewBuilder private var icon: some View {
        if status == nil {
            Image(systemName: "exclamationmark.triangle")
        } else if let icon = MenuIcon.image(blocking: status?.blocking == true) {
            Image(nsImage: icon)
        } else {
            Image(systemName: status?.blocking == true ? "lock.fill" : "lock.open")
        }
    }
}

/// The daimon: eyes shut when idle, eyes open while blocking. Template images, so macOS
/// tints them for light and dark menu bars.
enum MenuIcon {
    private static let idle = load("daimon-idle")
    private static let blocking = load("daimon-blocking")

    static func image(blocking isBlocking: Bool) -> NSImage? { isBlocking ? blocking : idle }

    private static func load(_ name: String) -> NSImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "svg"),
              let img = NSImage(contentsOf: url) else { return nil }
        img.size = NSSize(width: 18, height: 18)
        img.isTemplate = true
        return img
    }
}

struct MenuContent: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            Text(headline)
            if let s = model.status, s.hasKey {
                if let k = s.keys.first(where: \.present) {
                    Text("Key plugged in: \(k.name)")
                } else {
                    Text(s.keys.count == 1 ? "Key not plugged in" : "No key plugged in")
                }
            }
            Divider()

            if let s = model.status {
                if s.blocking {
                    if s.keyPresent {
                        Button("End block (key)…") { model.endBlockWithKey() }
                    }
                    Menu("Extend block") {
                        ForEach([15, 30, 60], id: \.self) { m in
                            Button("+\(label(m))") { model.extend(minutes: m) }
                        }
                    }
                } else {
                    Menu("Block now") {
                        ForEach([25, 50, 60, 120, 240], id: \.self) { m in
                            Button(label(m)) { model.startBlock(minutes: m) }
                        }
                        Divider()
                        Button("Custom…") { customBlock() }
                    }
                }
                Divider()
            }

            Button("Settings…") {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "settings")
            }
            .keyboardShortcut(",")
            Button("Quit menu bar app") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .onAppear { model.refresh() }
    }

    private var headline: String {
        guard let s = model.status else { return "Blocker service not running" }
        if s.blocking, let until = s.blockingUntil { return "Blocking until \(Fmt.time(until))" }
        if let next = s.nextStart { return "Next block \(Fmt.time(next))" }
        return "Nothing scheduled"
    }

    private func label(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

    private func customBlock() {
        guard let text = Prompts.text(title: "Block now", message: "How many minutes? (up to 1440)",
                                      placeholder: "45", button: "Start"),
              let m = Int(text.trimmingCharacters(in: .whitespaces)) else { return }
        model.startBlock(minutes: m)
    }
}
