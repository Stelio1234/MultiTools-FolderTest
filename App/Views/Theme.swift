import SwiftUI

/// Colors and shapes from themultitools.xyz.
enum Theme {
    static let background = Color(hex: 0x121212)
    static let surface = Color(hex: 0x1e1e1e)
    static let raised = Color(hex: 0x2c2c2c)
    static let border = Color(hex: 0x2c3137)
    static let borderStrong = Color(hex: 0x505963)
    static let secondary = Color(hex: 0xa6adb5)
    static let accent = Color(hex: 0x4caf50)
    static let accentDim = Color(hex: 0x20331d)
    static let warning = Color(hex: 0xedc35b)
    static let error = Color(hex: 0xff4c4c)
    static let radius: CGFloat = 8
    static let cardRadius: CGFloat = 16
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xff) / 255, green: Double(hex >> 8 & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }
}

struct PrimaryButton: ButtonStyle {
    var height: CGFloat = 50
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).frame(maxWidth: .infinity, minHeight: height)
            .foregroundStyle(Theme.background)
            .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.radius))
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.8 : 1)
    }
}

struct SecondaryButton: ButtonStyle {
    var fills = true
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).padding(.horizontal, fills ? 0 : 16)
            .frame(maxWidth: fills ? .infinity : nil, minHeight: 48)
            .foregroundStyle(.white)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.radius))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.border))
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.8 : 1)
    }
}

extension View {
    func card(border: Color = Theme.border) -> some View {
        background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).stroke(border))
    }
}

struct RemoteImage: View {
    let url: String?
    var body: some View {
        // The clear base keeps wide pictures from stretching the layout.
        Color.clear.overlay {
            AsyncImage(url: url.flatMap(URL.init), transaction: .init(animation: .easeOut(duration: 0.2))) { phase in
                if let image = phase.image { image.resizable().scaledToFill() } else { Theme.raised }
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

struct ProjectIcon: View {
    let url: String?
    var size: CGFloat = 64
    var body: some View {
        RemoteImage(url: url).frame(width: size, height: size).background(Theme.raised)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.2))
    }
}

/// Fades a cover picture into the page so text over it stays readable.
struct CoverFade: View {
    var color = Theme.background
    var body: some View {
        LinearGradient(stops: [
            .init(color: color.opacity(0.35), location: 0), .init(color: color.opacity(0.1), location: 0.35),
            .init(color: color.opacity(0.85), location: 0.7), .init(color: color, location: 1)
        ], startPoint: .top, endPoint: .bottom)
    }
}

struct InstallButton: View {
    let done: Bool
    let progress: Double?
    var doneLabel = "Added"
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Group {
                if let progress { Text(progress > 0 ? "\(Int(progress * 100))%" : "...").monospacedDigit() }
                else { Text(done ? doneLabel : "Get") }
            }
            .font(.subheadline.bold()).frame(width: 74, height: 44)
            .foregroundStyle(done || progress != nil ? Color.white : Theme.background)
            .background(done || progress != nil ? Theme.accentDim : Theme.accent, in: RoundedRectangle(cornerRadius: Theme.radius))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.accent))
        }
        .buttonStyle(.plain)
        .disabled(done || progress != nil)
        .accessibilityLabel(done ? "\(title), \(doneLabel)" : progress != nil ? "\(title), installing" : "Get \(title)")
    }
}

extension Int {
    var short: String { formatted(.number.notation(.compactName).precision(.significantDigits(1...3))) }
}

extension String {
    /// Turns Modrinth's timestamps into a date.
    var modrinthDate: Date? {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format.date(from: self) ?? ISO8601DateFormatter().date(from: self)
    }
    var tagTitle: String { replacingOccurrences(of: "-", with: " ").capitalized }
}
