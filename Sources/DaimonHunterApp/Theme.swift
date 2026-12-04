import SwiftUI

/// Colours and small building blocks shared by the settings window (dark design).
enum Theme {
    static let bg = Color(hex: 0x1C1C1E)
    static let sidebar = Color(hex: 0x262628)
    static let sidebarBorder = Color(hex: 0x38383B)
    static let card = Color(hex: 0x242426)
    static let cardBorder = Color(hex: 0x333336)
    static let field = Color(hex: 0x2C2C2F)
    static let fieldBorder = Color(hex: 0x3A3A3D)
    static let chipOff = Color(hex: 0x2E2E31)
    static let button = Color(hex: 0x3A3A3D)
    static let avatar = Color(hex: 0x36363A)
    static let dashed = Color(hex: 0x48484B)

    static let text = Color(hex: 0xF2F2F4)
    static let secondary = Color(hex: 0xAEAEB2)
    static let tertiary = Color(hex: 0x98989D)
    static let soft = Color(hex: 0xD1D1D6)

    static let accent = Color(hex: 0x3D8BFF)
    static let link = Color(hex: 0x6AA6FF)
    static let green = Color(hex: 0x30D158)
    static let greenText = Color(hex: 0xBFEFCB)
    static let red = Color(hex: 0xFF7B73)
    static let redBorder = Color(hex: 0x5A3333)

    /// One colour per period, in order.
    static let periodColors: [Color] = [0x3D8BFF, 0xBF5AF2, 0xFF9F0A, 0x30D158, 0xFF6482, 0x64D2FF].map { Color(hex: $0) }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}

/// A rounded dark card with a hairline border.
struct Card<Content: View>: View {
    var padding: CGFloat = 0
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.cardBorder, lineWidth: 1))
    }
}

/// Small uppercase header row inside a card, with an optional count.
struct CardHeader: View {
    let title: String
    var count: Int? = nil

    var body: some View {
        HStack {
            Text(title.uppercased()).font(.system(size: 12, weight: .semibold)).kerning(0.5).foregroundStyle(Theme.tertiary)
            Spacer()
            if let count { Text("\(count)").font(.system(size: 12)).foregroundStyle(Theme.tertiary) }
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
    }
}

struct RowDivider: View {
    var body: some View { Rectangle().fill(Theme.cardBorder).frame(height: 1) }
}

struct PageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.text)
                Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }
            Spacer()
            trailing.padding(.top, 4)
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// Grey filled button (Add, Revert, Make new code…).
struct GreyButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration)
    }

    private struct Styled: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 14).frame(height: 30)
            .background(Theme.button.opacity(configuration.isPressed ? 0.7 : 1), in: RoundedRectangle(cornerRadius: 7))
            .opacity(isEnabled ? 1 : 0.4)
        }
    }
}

/// Blue filled button (Save).
struct AccentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration)
    }

    private struct Styled: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16).frame(height: 30)
            .background(Theme.accent.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 7))
            .opacity(isEnabled ? 1 : 0.4)
        }
    }
}

/// Text-only blue link button (Add break, Add app…).
struct LinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration)
    }

    private struct Styled: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.link.opacity(configuration.isPressed ? 0.7 : 1))
            .opacity(isEnabled ? 1 : 0.4)
        }
    }
}

/// Minus-in-a-circle remove button, or a lock when the item can't be removed right now.
struct RemoveButton: View {
    let label: String
    let locked: Bool
    let action: () -> Void

    var body: some View {
        if locked {
            Image(systemName: "lock.fill").font(.system(size: 13)).foregroundStyle(Theme.tertiary)
                .frame(width: 28, height: 28)
                .help("Locked. Plug in your key, or wait for the block to end.")
                .accessibilityLabel("\(label) is locked")
        } else {
            Button(action: action) {
                Image(systemName: "minus.circle").font(.system(size: 17)).foregroundStyle(Theme.tertiary)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
        }
    }
}

enum Durations {
    /// "1 h 52 m", "45 m".
    static func text(_ seconds: TimeInterval) -> String {
        let m = max(0, Int(seconds / 60))
        return m >= 60 ? "\(m / 60) h \(m % 60) m" : "\(m) m"
    }

    static func minutes(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }
}
