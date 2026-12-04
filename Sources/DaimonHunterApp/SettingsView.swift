import SwiftUI
import UniformTypeIdentifiers
import DaimonCore

enum SettingsPage: String, CaseIterable, Identifiable {
    case schedule, websites, apps, key
    var id: String { rawValue }

    var title: String {
        switch self {
        case .schedule: return "Schedule"
        case .websites: return "Websites"
        case .apps: return "Apps"
        case .key: return "Key"
        }
    }

    var icon: String {
        switch self {
        case .schedule: return "calendar"
        case .websites: return "globe"
        case .apps: return "square.grid.2x2"
        case .key: return "key"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var page: SettingsPage = .schedule

    private var pageContent: some View {
        Group {
            switch page {
            case .schedule: SchedulePage(model: model)
            case .websites: WebsitesPage(model: model)
            case .apps: AppsPage(model: model)
            case .key: KeyPage(model: model)
            }
        }
        .padding(.horizontal, 32).padding(.top, 28).padding(.bottom, 20)
    }

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model, page: $page)
            VStack(spacing: 0) {
                if Snapshot.dir != nil {
                    // The snapshot capture can't see inside a scroll view.
                    pageContent.frame(maxHeight: .infinity, alignment: .top).clipped()
                } else {
                    ScrollView { pageContent }
                }
                SaveBar(model: model)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 900, height: 760)
        .background(Theme.bg)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
        .onAppear {
            model.loadConfig()
            if let dir = Snapshot.dir { Snapshot.run(dir: dir) { page = $0 } }
        }
    }
}

/// Test aid: with DAIMONHUNTER_SNAPSHOT_DIR set, the app saves a PNG of each settings page
/// (rendered by the app itself, so no screen-recording permission is needed) and quits.
enum Snapshot {
    static let dir = ProcessInfo.processInfo.environment["DAIMONHUNTER_SNAPSHOT_DIR"]

    static func run(dir: String, show: @escaping (SettingsPage) -> Void) {
        let pages = SettingsPage.allCases
        func step(_ i: Int) {
            guard i < pages.count else { NSApp.terminate(nil); return }
            show(pages[i])
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if let view = NSApp.windows.first(where: { $0.title == "Daimon Hunter" })?.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?
                        .write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(pages[i].rawValue).png"))
                }
                step(i + 1)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { step(0) }
    }
}

// MARK: Sidebar

struct Sidebar: View {
    @ObservedObject var model: AppModel
    @Binding var page: SettingsPage

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 10) {
                if let icon = MenuIcon.image(blocking: true) {
                    Image(nsImage: icon).renderingMode(.template).resizable().frame(width: 22, height: 22)
                }
                Text("Daimon Hunter").font(.system(size: 14, weight: .semibold))
            }
            .padding(.horizontal, 6)
            .padding(.top, 30)  // room for the window buttons

            StatusCard(model: model)

            VStack(spacing: 2) {
                ForEach(SettingsPage.allCases) { p in
                    Button { page = p } label: {
                        HStack(spacing: 10) {
                            Image(systemName: p.icon).font(.system(size: 14)).frame(width: 18)
                            Text(p.title).font(.system(size: 13, weight: .medium))
                            Spacer()
                        }
                        .padding(.horizontal, 10).frame(height: 32)
                        .foregroundStyle(page == p ? Theme.text : Theme.secondary)
                        .background(page == p ? Theme.button : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(page == p ? .isSelected : [])
                }
            }

            Spacer()
            KeyPill(status: model.status)
        }
        .padding(.horizontal, 12).padding(.bottom, 16)
        .frame(width: 240)
        .frame(maxHeight: .infinity)
        .background(Theme.sidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(Theme.sidebarBorder).frame(width: 1) }
    }
}

struct StatusCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let s = model.status
        VStack(alignment: .leading, spacing: 8) {
            if let s, s.blocking {
                HStack {
                    HStack(spacing: 6) {
                        Circle().fill(Theme.accent).frame(width: 8, height: 8)
                        Text("Blocking").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(hex: 0xD6E5FF))
                    }
                    Spacer()
                    if let until = s.blockingUntil {
                        Text("until \(Fmt.time(until))").font(.system(size: 12)).foregroundStyle(Color(hex: 0xB4CCF5))
                    }
                }
                if !s.activeNames.isEmpty {
                    Text(s.activeNames.joined(separator: ", ")).font(.system(size: 12)).foregroundStyle(Color(hex: 0xC3C9D4))
                }
                if let p = s.progress {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.12))
                            Capsule().fill(Theme.accent).frame(width: g.size.width * p)
                        }
                    }
                    .frame(height: 4)
                    .accessibilityHidden(true)
                }
                if let until = s.blockingUntil {
                    Text("\(Durations.text(until.timeIntervalSinceNow)) left").font(.system(size: 11)).foregroundStyle(Color(hex: 0xB0B5BF))
                }
                if s.keyPresent {
                    Button("End block") { model.endBlockWithKey() }.buttonStyle(GreyButtonStyle())
                } else {
                    Button("Emergency unblock (\(s.emergencyLeft) left)…") { model.emergencyUnblock() }
                        .buttonStyle(LinkButtonStyle()).font(.system(size: 12))
                        .disabled(s.emergencyLeft == 0)
                }
            } else {
                HStack(spacing: 6) {
                    Circle().fill(s == nil ? Theme.red : Theme.tertiary).frame(width: 8, height: 8)
                    Text(s == nil ? "Service not running" : "Not blocking").font(.system(size: 13, weight: .semibold))
                }
                if let s {
                    if let next = s.nextStart {
                        Text("Next: \(s.nextName ?? "block"), \(Fmt.time(next))").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    } else {
                        Text("Nothing scheduled").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    }
                    Menu("Block now") {
                        ForEach([25, 50, 60, 120, 240], id: \.self) { m in
                            Button(Durations.minutes(m)) { model.startBlock(minutes: m) }
                        }
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                    .foregroundStyle(Theme.link)
                } else {
                    Text("Run install.sh to install it.").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(s?.blocking == true ? Theme.accent.opacity(0.14) : Theme.chipOff, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(s?.blocking == true ? Theme.accent.opacity(0.32) : .clear, lineWidth: 1))
    }
}

struct KeyPill: View {
    let status: Status?

    var body: some View {
        if let s = status, s.hasKey {
            if s.keyPresent {
                HStack(spacing: 8) {
                    Circle().fill(Theme.green).frame(width: 8, height: 8)
                    Text(s.blocking ? "Key plugged in. End the block to make changes." : "Key plugged in. Changes unlocked.")
                        .font(.system(size: 12)).foregroundStyle(Theme.greenText)
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "lock").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    Text(lockedText(s)).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.chipOff, in: RoundedRectangle(cornerRadius: 8))
            }
        } else if let s = status, s.blocking {
            HStack(spacing: 8) {
                Image(systemName: "lock").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                Text("Locked until \(s.blockingUntil.map(Fmt.time) ?? "the block ends")").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.chipOff, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func lockedText(_ s: Status) -> String {
        if s.blocking, let until = s.blockingUntil { return "Locked until \(Fmt.time(until)) or key" }
        return "Plug in your key to remove things"
    }
}

struct SaveBar: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if model.hasChanges || model.error != nil {
            HStack(spacing: 12) {
                if let e = model.error {
                    Text(e).font(.system(size: 12)).foregroundStyle(Theme.red).lineLimit(3)
                } else {
                    Text("Unsaved changes").font(.system(size: 13)).foregroundStyle(Theme.soft)
                }
                Spacer()
                Button("Revert") { model.revert() }.buttonStyle(GreyButtonStyle()).disabled(!model.hasChanges)
                Button("Save") { model.save() }.buttonStyle(AccentButtonStyle())
                    .keyboardShortcut(.defaultAction).disabled(!model.hasChanges)
            }
            .padding(.leading, 16).padding(.trailing, 10).padding(.vertical, 10)
            .background(Color(hex: 0x2A2A2D), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.sidebarBorder, lineWidth: 1))
            .padding(.horizontal, 32).padding(.bottom, 20)
        }
    }
}

// MARK: Schedule

struct SchedulePage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageHeader(title: "Schedule", subtitle: "Blocks start on their own, even when this window is closed.") {
                HStack(spacing: 10) {
                    Text("Schedule on").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    Toggle("Schedule on", isOn: $model.draft.scheduleEnabled).toggleStyle(.switch).labelsHidden().tint(Theme.accent)
                }
            }
            WeekCard(config: model.draft)
            ForEach(Array(model.draft.periods.enumerated()), id: \.element.id) { i, p in
                if let idx = model.draft.periods.firstIndex(where: { $0.id == p.id }) {
                    PeriodCard(period: $model.draft.periods[idx], color: Theme.periodColors[i % Theme.periodColors.count],
                               model: model)
                }
            }
            Button {
                model.draft.periods.append(Period(name: "Focus", weekdays: [2, 3, 4, 5, 6], start: 9 * 60, end: 12 * 60))
            } label: {
                HStack(spacing: 8) { Image(systemName: "plus"); Text("Add period") }
                    .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.dashed, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// A bar per day showing which hours the schedule blocks.
struct WeekCard: View {
    let config: Config
    private let days = [(2, "Mon"), (3, "Tue"), (4, "Wed"), (5, "Thu"), (6, "Fri"), (7, "Sat"), (1, "Sun")]

    var body: some View {
        let byColor = config.periods.enumerated().map { (i, p) in
            (Theme.periodColors[i % Theme.periodColors.count], LockRules.weeklyMinutes(p))
        }
        let total = byColor.reduce(into: Set<Int>()) { $0.formUnion($1.1) }.count
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("This week").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text(config.scheduleEnabled ? "\(Durations.text(TimeInterval(total * 60))) blocked" : "Schedule off")
                        .font(.system(size: 12)).foregroundStyle(Theme.tertiary)
                }
                VStack(spacing: 5) {
                    ForEach(days, id: \.0) { (weekday, name) in
                        HStack(spacing: 8) {
                            Text(name).font(.system(size: 12)).foregroundStyle(Theme.tertiary).frame(width: 36, alignment: .leading)
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 4).fill(Theme.chipOff)
                                    ForEach(Array(byColor.enumerated()), id: \.offset) { _, pair in
                                        ForEach(ranges(pair.1, weekday: weekday), id: \.lowerBound) { r in
                                            RoundedRectangle(cornerRadius: 3).fill(pair.0)
                                                .frame(width: max(2, g.size.width * CGFloat(r.count) / 1440))
                                                .offset(x: g.size.width * CGFloat(r.lowerBound) / 1440)
                                        }
                                    }
                                }
                            }
                            .frame(height: 12)
                            .opacity(config.scheduleEnabled ? 1 : 0.35)
                        }
                    }
                }
                HStack(spacing: 8) {
                    Color.clear.frame(width: 36, height: 1)
                    HStack {
                        ForEach(["0:00", "6:00", "12:00", "18:00", "24:00"], id: \.self) { t in
                            Text(t).font(.system(size: 11)).foregroundStyle(Theme.tertiary)
                            if t != "24:00" { Spacer() }
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("This week: \(Durations.text(TimeInterval(total * 60))) blocked")
    }

    /// Contiguous minute ranges (0..<1440) blocked on one weekday.
    private func ranges(_ minutes: Set<Int>, weekday: Int) -> [Range<Int>] {
        let base = (weekday - 1) * 1440
        var out: [Range<Int>] = []
        var start: Int? = nil
        for m in 0...1440 {
            let on = m < 1440 && minutes.contains(base + m)
            if on, start == nil { start = m }
            if !on, let s = start { out.append(s..<m); start = nil }
        }
        return out
    }
}

struct PeriodCard: View {
    @Binding var period: Period
    let color: Color
    @ObservedObject var model: AppModel

    private var isSaved: Bool { model.saved?.periods.contains { $0.id == period.id } ?? false }
    private var canDelete: Bool { !model.locked || !isSaved }

    var body: some View {
        Card {
            HStack(spacing: 10) {
                Circle().fill(color).frame(width: 10, height: 10)
                TextField("Name", text: $period.name)
                    .textFieldStyle(.plain).font(.system(size: 15, weight: .semibold))
                    .fixedSize()
                Text(summary).font(.system(size: 12)).foregroundStyle(Theme.tertiary)
                Spacer()
                Menu {
                    Button("Delete period", role: .destructive) { model.draft.periods.removeAll { $0.id == period.id } }
                        .disabled(!canDelete)
                } label: {
                    Image(systemName: "ellipsis").foregroundStyle(Theme.secondary)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("More options for \(period.name)")
            }
            .padding(.leading, 18).padding(.trailing, 14).padding(.vertical, 12)

            row("Days") {
                HStack(spacing: 6) {
                    ForEach(Weekdays.ordered, id: \.self) { d in
                        let on = period.weekdays.contains(d)
                        Button {
                            if on { period.weekdays.remove(d) } else { period.weekdays.insert(d) }
                        } label: {
                            Text(Weekdays.letter(d)).font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(on ? .white : Theme.tertiary)
                                .frame(width: 28, height: 28)
                                .background(on ? Theme.accent : Theme.chipOff, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Weekdays.name(d))
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            row("Time") {
                HStack(spacing: 8) {
                    TimeField(minutes: $period.start, label: "Start time")
                    Text("to").font(.system(size: 13)).foregroundStyle(Theme.tertiary)
                    TimeField(minutes: $period.end, label: "End time")
                    if period.end <= period.start {
                        Text("ends the next day").font(.system(size: 12)).foregroundStyle(Theme.tertiary)
                    }
                }
            }
            row("Breaks") {
                HStack(spacing: 8) {
                    ForEach($period.breaks) { $b in
                        HStack(spacing: 4) {
                            TimeField(minutes: $b.start, label: "Break start", compact: true)
                            Text("to").font(.system(size: 12)).foregroundStyle(Theme.tertiary)
                            TimeField(minutes: $b.end, label: "Break end", compact: true)
                            Button { period.breaks.removeAll { $0.id == b.id } } label: {
                                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.tertiary)
                            }
                            .buttonStyle(.plain).accessibilityLabel("Remove break")
                        }
                        .padding(.horizontal, 8).frame(height: 28)
                        .background(Theme.chipOff, in: Capsule())
                    }
                    Button("Add break") {
                        let mid = (period.start + period.durationMinutes / 2) % 1440
                        period.breaks.append(BreakTime(start: mid, end: (mid + 15) % 1440))
                    }
                    .buttonStyle(LinkButtonStyle())
                }
            }
            row("Blocks") {
                Picker("Blocks", selection: $period.useDefaultLists) {
                    Text("Default websites and apps").tag(true)
                    Text("Its own list").tag(false)
                }
                .labelsHidden().fixedSize()
            }
            if !period.useDefaultLists {
                RowDivider()
                VStack(alignment: .leading, spacing: 12) {
                    SiteAdder(sites: $period.lists.websites)
                    SiteList(sites: $period.lists.websites, locked: lockedSites)
                    AppList(apps: $period.lists.apps, locked: lockedApps)
                }
                .padding(14)
            }
        }
    }

    private func row<C: View>(_ label: String, @ViewBuilder content: () -> C) -> some View {
        VStack(spacing: 0) {
            RowDivider()
            HStack(spacing: 12) {
                Text(label).font(.system(size: 13)).foregroundStyle(Theme.secondary).frame(width: 88, alignment: .leading)
                content()
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18).padding(.vertical, 8).frame(minHeight: 44)
        }
    }

    private var summary: String {
        "\(Weekdays.short(period.weekdays)), \(Clock.string(period.start)) to \(Clock.string(period.end))"
    }

    private var savedPeriod: Period? { model.saved?.periods.first { $0.id == period.id } }
    private var lockedSites: Set<String> { model.locked ? Set(savedPeriod?.lists.websites ?? []) : [] }
    private var lockedApps: Set<String> { model.locked ? Set(savedPeriod?.lists.apps.map(\.bundleID) ?? []) : [] }
}

/// A compact hour:minute field.
struct TimeField: View {
    @Binding var minutes: Int
    let label: String
    var compact = false

    var body: some View {
        DatePicker(label, selection: Clock.binding($minutes), displayedComponents: .hourAndMinute)
            .labelsHidden()
            .datePickerStyle(.field)
            .font(.system(size: compact ? 12 : 13).monospacedDigit())
            .accessibilityLabel(label)
    }
}

// MARK: Websites

struct WebsitesPage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageHeader(title: "Websites", subtitle: "Blocked whenever a period uses the default list.")
            SiteAdder(sites: $model.draft.defaultLists.websites, showPresets: true)
            SiteList(sites: $model.draft.defaultLists.websites,
                     locked: model.locked ? Set(model.saved?.defaultLists.websites ?? []) : [])
            Text("To block only part of a site, add that subdomain on its own, like mail.google.com.")
                .font(.system(size: 12)).foregroundStyle(Theme.tertiary)
        }
    }
}

struct SiteAdder: View {
    @Binding var sites: [String]
    var showPresets = false
    @State private var entry = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "globe").font(.system(size: 13)).foregroundStyle(Theme.tertiary)
                    TextField("Add a site, like youtube.com", text: $entry)
                        .textFieldStyle(.plain).font(.system(size: 13)).onSubmit(add)
                }
                .padding(.horizontal, 12).frame(height: 34)
                .background(Theme.field, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.fieldBorder, lineWidth: 1))
                Button("Add", action: add).buttonStyle(GreyButtonStyle()).disabled(entry.isEmpty)
            }
            if showPresets {
                HStack(spacing: 8) {
                    Text("Quick add").font(.system(size: 12)).foregroundStyle(Theme.tertiary)
                    ForEach(Presets.all, id: \.name) { preset in
                        Button {
                            for s in preset.sites where !sites.contains(s) { sites.append(s) }
                        } label: {
                            Text("+ \(preset.name)")
                                .font(.system(size: 12)).foregroundStyle(Theme.soft)
                                .padding(.horizontal, 12).frame(height: 28)
                                .overlay(Capsule().strokeBorder(Theme.fieldBorder, lineWidth: 1))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func add() {
        for part in entry.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" }) {
            if let d = Domains.normalize(String(part)), !sites.contains(d) { sites.append(d) }
        }
        entry = ""
    }
}

struct SiteList: View {
    @Binding var sites: [String]
    let locked: Set<String>

    var body: some View {
        Card {
            CardHeader(title: "Blocked sites", count: sites.count)
            if sites.isEmpty {
                RowDivider()
                Text("No sites yet.").font(.system(size: 13)).foregroundStyle(Theme.tertiary).padding(18)
            }
            ForEach(sites, id: \.self) { s in
                RowDivider()
                HStack(spacing: 12) {
                    Text(String(s.prefix(1)).uppercased()).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.soft)
                        .frame(width: 28, height: 28).background(Theme.avatar, in: RoundedRectangle(cornerRadius: 7))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: s).font(.system(size: 13))
                        Text(verbatim: "Also blocks www. and m.").font(.system(size: 12)).foregroundStyle(Theme.tertiary)
                    }
                    Spacer()
                    RemoveButton(label: "Remove \(s)", locked: locked.contains(s)) { sites.removeAll { $0 == s } }
                }
                .padding(.leading, 18).padding(.trailing, 14).padding(.vertical, 10).frame(minHeight: 52)
            }
        }
    }
}

// MARK: Apps

struct AppsPage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageHeader(title: "Apps", subtitle: "A blocked app is quit within 2 seconds of opening during a block.")
            AppList(apps: $model.draft.defaultLists.apps,
                    locked: model.locked ? Set(model.saved?.defaultLists.apps.map(\.bundleID) ?? []) : [])
            Text("Apps that are already open when a block starts are quit too. Terminal, System Settings, Activity Monitor and Finder can't be blocked.")
                .font(.system(size: 12)).foregroundStyle(Theme.tertiary)
        }
    }
}

struct AppList: View {
    @Binding var apps: [AppRef]
    let locked: Set<String>

    var body: some View {
        Card {
            CardHeader(title: "Blocked apps", count: apps.count)
            ForEach(apps) { a in
                RowDivider()
                HStack(spacing: 12) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: a.path)).resizable().frame(width: 32, height: 32)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.name).font(.system(size: 13))
                        Text(a.path).font(.system(size: 12)).foregroundStyle(Theme.tertiary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    RemoveButton(label: "Remove \(a.name)", locked: locked.contains(a.bundleID)) {
                        apps.removeAll { $0.bundleID == a.bundleID }
                    }
                }
                .padding(.leading, 18).padding(.trailing, 14).padding(.vertical, 10).frame(minHeight: 56)
            }
            RowDivider()
            Button(action: pick) {
                HStack(spacing: 12) {
                    Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.link)
                        .frame(width: 32, height: 32)
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.dashed, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                    Text("Add app…").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.link)
                    Spacer()
                }
                .padding(.horizontal, 18).frame(height: 52).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.prompt = "Block"
        guard panel.runModal() == .OK else { return }
        var refused: [String] = []
        for url in panel.urls {
            guard let id = Bundle(url: url)?.bundleIdentifier, !apps.contains(where: { $0.bundleID == id }) else { continue }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            if ProtectedApps.contains(id) || id == Bundle.main.bundleIdentifier {
                refused.append(name)
                continue
            }
            apps.append(AppRef(bundleID: id, path: url.path, name: name))
        }
        if !refused.isEmpty {
            Prompts.info("Can't block \(refused.joined(separator: ", "))",
                         "Terminal apps, System Settings, Activity Monitor and Finder always stay open, so there's always a way back in.")
        }
    }
}

// MARK: Key

struct KeyPage: View {
    @ObservedObject var model: AppModel
    @State private var devices: [USBKey] = []
    @State private var choice: String?

    var body: some View {
        let s = model.status
        let paired = s?.keys ?? []
        VStack(alignment: .leading, spacing: 20) {
            PageHeader(title: "Key", subtitle: "A paired USB stick ends a running block and unlocks changes. Keep it somewhere inconvenient.")

            if !paired.isEmpty {
                Card {
                    ForEach(Array(paired.enumerated()), id: \.element.id) { i, k in
                        if i > 0 { RowDivider() }
                        HStack(spacing: 16) {
                            Image(systemName: "key").font(.system(size: 20)).foregroundStyle(k.present ? Theme.green : Theme.tertiary)
                                .frame(width: 52, height: 52)
                                .background((k.present ? Theme.green.opacity(0.14) : Theme.chipOff), in: Circle())
                            VStack(alignment: .leading, spacing: 4) {
                                Text(k.name).font(.system(size: 15, weight: .semibold))
                                HStack(spacing: 6) {
                                    Circle().fill(k.present ? Theme.green : Theme.tertiary).frame(width: 8, height: 8)
                                    Text(k.present ? "Plugged in" : "Not plugged in").font(.system(size: 12))
                                        .foregroundStyle(k.present ? Theme.greenText : Theme.tertiary)
                                }
                            }
                            Spacer()
                            Button("Unpair…") { model.unpair(id: k.id, name: k.name) }
                                .buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(Theme.red)
                                .padding(.horizontal, 14).frame(height: 30)
                                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.redBorder, lineWidth: 1))
                        }
                        .padding(18)
                    }
                }

                Card {
                    CardHeader(title: "While a key is plugged in you can")
                    ForEach(["End a running block", "Remove sites, apps or periods", "Uninstall Daimon Hunter"], id: \.self) { t in
                        RowDivider()
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.green)
                            Text(t).font(.system(size: 13))
                        }
                        .padding(.horizontal, 18).frame(height: 44)
                    }
                }

                Card {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Recovery code").font(.system(size: 13, weight: .medium))
                            Text("Unpairs a lost key or allows uninstalling without one. Store it away from your keys. For a block, use an emergency unblock instead.")
                                .font(.system(size: 12)).foregroundStyle(Theme.tertiary)
                        }
                        Spacer()
                        Button("Make new code…") { model.newRecoveryCode() }.buttonStyle(GreyButtonStyle())
                            .disabled(s?.keyPresent != true)
                    }
                    .padding(.leading, 18).padding(.trailing, 14).padding(.vertical, 14)
                }
            }

            Card {
                CardHeader(title: paired.isEmpty ? "Pair a key" : "Add another key")
                RowDivider()
                let candidates = devices.filter { d in !paired.contains { $0.id == d.id } }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Picker("Device", selection: $choice) {
                            Text("Choose a plugged-in device").tag(String?.none)
                            ForEach(candidates) { d in Text(d.name.trimmingCharacters(in: .whitespaces)).tag(String?.some(d.id)) }
                        }
                        .labelsHidden()
                        Button("Refresh", action: load).buttonStyle(GreyButtonStyle())
                        Button(paired.isEmpty ? "Pair" : "Add key") {
                            if let d = candidates.first(where: { $0.id == choice }) { model.pair(d) }
                            choice = nil
                        }
                        .buttonStyle(AccentButtonStyle())
                        .disabled(choice == nil || (!paired.isEmpty && s?.keyPresent != true))
                    }
                    if !paired.isEmpty && s?.keyPresent != true {
                        Text("To add a key, plug in one you've already paired as well as the new one.")
                            .font(.system(size: 12)).foregroundStyle(Theme.tertiary)
                    } else if candidates.isEmpty {
                        Text("No other USB devices with a serial number found. Plug in the stick and press Refresh.")
                            .font(.system(size: 12)).foregroundStyle(Theme.tertiary)
                    }
                }
                .padding(18)
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        Task { devices = await model.devices() }
    }
}

// MARK: helpers

enum Weekdays {
    /// Monday first.
    static let ordered = [2, 3, 4, 5, 6, 7, 1]
    static func letter(_ d: Int) -> String { ["S", "M", "T", "W", "T", "F", "S"][d - 1] }
    static func name(_ d: Int) -> String {
        ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][d - 1]
    }
    static func short(_ days: Set<Int>) -> String {
        if days == [2, 3, 4, 5, 6] { return "Weekdays" }
        if days == [1, 7] { return "Weekends" }
        if days.count == 7 { return "Every day" }
        let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        return ordered.filter(days.contains).map { names[$0 - 1] }.joined(separator: " ")
    }
}

enum Clock {
    static func string(_ minutes: Int) -> String { String(format: "%d:%02d", minutes / 60, minutes % 60) }

    /// Minutes after midnight <-> a Date today, for DatePicker.
    static func binding(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(
            get: {
                let start = Calendar.current.startOfDay(for: Date())
                return Calendar.current.date(byAdding: .minute, value: minutes.wrappedValue, to: start) ?? start
            },
            set: { d in
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                minutes.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            })
    }
}
