import AppKit
import UserNotifications
import DaimonCore

/// The app is only a remote control: every action is a request the daemon may refuse.
@MainActor
final class AppModel: ObservableObject {
    @Published var status: Status?
    @Published var draft = Config()
    @Published var saved: Config?
    @Published var error: String?
    @Published var notice: String?

    /// DAIMONHUNTER_SOCKET points the app at a test daemon.
    private let client = DaemonClient(socketPath: ProcessInfo.processInfo.environment["DAIMONHUNTER_SOCKET"] ?? Paths.system.socket)
    private var timer: Timer?
    /// The newest daemon notice already shown (nil until the first status arrives, so
    /// launching the app doesn't replay an old one).
    private var lastNoticeID: Int?

    static weak var shared: AppModel?

    init() {
        AppModel.shared = self
        Notifier.setUp()
        refresh()
        // A cheap local request every 15 s keeps the menu bar label current.
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        // The daemon pings this name when it has something to tell the user.
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            Task { @MainActor in AppModel.shared?.refresh() }
        }, Notice.darwinName as CFString, nil, .deliverImmediately)
    }

    private func showNewNotice(_ s: Status?) {
        guard let n = s?.notice else {
            if s != nil, lastNoticeID == nil { lastNoticeID = 0 }
            return
        }
        defer { lastNoticeID = max(lastNoticeID ?? 0, n.id) }
        guard let seen = lastNoticeID, n.id > seen else { return }
        Notifier.show(n.text)
    }

    private func send(_ request: Request) async -> Response {
        let client = self.client
        return await Task.detached { client.send(request) }.value
    }

    /// While a block runs, or while a paired key is unplugged, only additions are accepted.
    var locked: Bool {
        guard let s = status else { return false }
        return s.blocking || (s.hasKey && !s.keyPresent)
    }

    var hasChanges: Bool { saved != nil && draft != saved }

    func refresh() {
        Task {
            let r = await send(.status)
            status = r.status
            if !r.ok { status = nil }
            showNewNotice(r.status)
        }
    }

    func loadConfig() {
        Task {
            let r = await send(.getConfig)
            if let c = r.config {
                saved = c
                draft = c
                status = r.status
                error = nil
            } else {
                error = r.error
            }
        }
    }

    func save() {
        Task {
            let r = await send(.setConfig(draft))
            if let c = r.config {
                saved = c
                draft = c
                status = r.status
                error = nil
                notice = "Saved."
            } else {
                error = r.error
            }
        }
    }

    func revert() {
        if let saved { draft = saved }
        error = nil
    }

    func startBlock(minutes: Int) { act(.startBlock(minutes: minutes)) }
    func extend(minutes: Int) { act(.extendBlock(minutes: minutes)) }

    func emergencyUnblock() {
        guard let s = status, s.blocking else { return }
        guard s.emergencyLeft > 0 else {
            Prompts.info("No emergency unblocks left", "You've used all \(EmergencyBudget.perMonth) for this month. They refill on the 1st.")
            return
        }
        let typed = Prompts.text(
            title: "Emergency unblock",
            message: "This ends the current block now. You have \(s.emergencyLeft) of \(EmergencyBudget.perMonth) left this month.\n\nType UNBLOCK to confirm.",
            placeholder: "UNBLOCK", button: "Unblock")
        guard typed?.trimmingCharacters(in: .whitespaces) == "UNBLOCK" else { return }
        act(.emergencyUnblock)
    }

    func endBlockWithKey() {
        guard Prompts.confirm(title: "End the block?", message: "Your key is plugged in, so you can end this block now.",
                              button: "End block") else { return }
        act(.endBlockWithKey)
    }

    private func act(_ request: Request) {
        Task {
            let r = await send(request)
            if let s = r.status { status = s }
            if !r.ok { Prompts.info("Daimon Hunter", r.error ?? "Something went wrong.") }
        }
    }

    // MARK: key

    func devices() async -> [USBKey] { await send(.listUSBDevices).devices ?? [] }

    func pair(_ key: USBKey) {
        Task {
            let r = await send(.pairKey(key))
            if let s = r.status { status = s }
            if let code = r.recoveryCode {
                Prompts.info("Key paired: \(key.name)",
                             "Write down this recovery code and keep it away from the key. It's the only way to unpair a lost key, and it won't be shown again.\n\n\(code)")
            } else if r.ok {
                Prompts.info("Key added: \(key.name)", "Any of your keys now works. Your recovery code hasn't changed.")
            } else {
                Prompts.info("Couldn't pair", r.error ?? "Unknown error.")
            }
        }
    }

    func newRecoveryCode() {
        guard Prompts.confirm(title: "Make a new recovery code?",
                              message: "Your current recovery code will stop working.", button: "Make new code") else { return }
        Task {
            let r = await send(.newRecoveryCode)
            if let s = r.status { status = s }
            if let code = r.recoveryCode {
                Prompts.info("New recovery code",
                             "Write this down and keep it away from the key. Your old code no longer works, and this one won't be shown again.\n\n\(code)")
            } else {
                Prompts.info("Couldn't make a new code", r.error ?? "Unknown error.")
            }
        }
    }

    /// Remove one key (by id), or every key when id is nil.
    func unpair(id: String?, name: String) {
        Task {
            var code: String? = nil
            if status?.keyPresent != true {
                code = Prompts.text(title: "Remove \(name)", message: "None of your keys is plugged in. Enter the recovery code to remove it.",
                                    placeholder: "XXXX-XXXX-XXXX-XXXX", button: "Remove")
                if code == nil { return }
            } else if !Prompts.confirm(title: "Remove \(name)?", message: "It will no longer unlock Daimon Hunter.", button: "Remove") {
                return
            }
            let r = await send(.unpairKey(id: id, recoveryCode: code))
            if let s = r.status { status = s }
            if !r.ok { Prompts.info("Couldn't unpair", r.error ?? "Unknown error.") }
        }
    }
}

/// Posts notifications as Daimon Hunter, so they carry the app's own icon.
enum Notifier {
    final class Delegate: NSObject, UNUserNotificationCenterDelegate {
        // Show banners even while the settings window is in front.
        func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                    withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
            done([.banner, .sound])
        }
    }
    static let delegate = Delegate()

    static func setUp() {
        let center = UNUserNotificationCenter.current()
        center.delegate = delegate
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func show(_ text: String) {
        let content = UNMutableNotificationContent()
        content.title = "Daimon Hunter"
        content.body = text
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

enum Prompts {
    static func info(_ title: String, _ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        a.runModal()
    }

    static func confirm(title: String, message: String, button: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        a.addButton(withTitle: button)
        a.addButton(withTitle: "Cancel")
        return a.runModal() == .alertFirstButtonReturn
    }

    /// A small dialog with one text field. Returns nil if cancelled.
    static func text(title: String, message: String, placeholder: String, button: String) -> String? {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        a.addButton(withTitle: button)
        a.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = placeholder
        a.accessoryView = field
        a.window.initialFirstResponder = field
        return a.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }
}

enum Fmt {
    static func time(_ d: Date) -> String {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        let sameDay = Calendar.current.isDateInToday(d)
        if sameDay { return f.string(from: d) }
        f.setLocalizedDateFormatFromTemplate("EEE jj:mm")
        return f.string(from: d)
    }
}
