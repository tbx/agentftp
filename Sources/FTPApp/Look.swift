import AppKit
import FTPCore
import SwiftUI
import UniformTypeIdentifiers

// The look: warm paper in light, warm grey in dark. Bold narrow titles (Archivo), thin lines, much room, one green for what you press.

enum Ink {
    static let back = pair(0xFAF9F5, 0x262624)
    static let sidebar = pair(0xF3F1EA, 0x1F1E1D)
    static let card = pair(0xFFFFFF, 0x30302E)
    static let line = pair(0x1F1E1D, 0xEAE7DC, alpha: 0.13)
    static let hover = pair(0x1F1E1D, 0xEAE7DC, alpha: 0.055)
    static let chosen = pair(0x1F1E1D, 0xEAE7DC, alpha: 0.10)
    static let dim = pair(0x6B6A63, 0xA8A69C)
    static let text = pair(0x1F1E1D, 0xF5F4ED)
    /// The green of leingruberconsulting.com, #12923A.
    static let green = Color(red: 0.071, green: 0.573, blue: 0.227)
    /// The same green for small text and symbols, readable on both grounds.
    static let greenText = pair(0x0E7A30, 0x5CC27C)
    static let alarm = pair(0xB3312C, 0xF08A80)

    private static func pair(_ light: Int, _ dark: Int, alpha: CGFloat = 1) -> Color {
        func color(_ hex: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
        }
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? color(dark) : color(light) })
    }
}

extension ServerColor {
    var main: Color {
        switch self {
        case .green: Ink.green
        case .teal: Color(red: 0.10, green: 0.49, blue: 0.55)
        case .pink: Color(red: 0.69, green: 0.25, blue: 0.40)
        case .violet: Color(red: 0.42, green: 0.35, blue: 0.70)
        case .orange: Color(red: 0.72, green: 0.42, blue: 0.14)
        case .blue: Color(red: 0.18, green: 0.42, blue: 0.72)
        }
    }

    var title: String {
        switch self {
        case .green: L("Green", "Grün"); case .blue: L("Blue", "Blau"); case .orange: "Orange"
        case .pink: L("Berry", "Beere"); case .teal: L("Teal", "Petrol"); case .violet: L("Violet", "Violett")
        }
    }
}

extension Server {
    /// The address. Debug builds can show an example address instead, for pictures: FTPTOOL_HOSTS="Name=host;Name=host".
    var shownHost: String {
        #if DEBUG
        for pair in (ProcessInfo.processInfo.environment["FTPTOOL_HOSTS"] ?? "").split(separator: ";") {
            let parts = pair.split(separator: "=")
            if parts.count == 2, parts[0] == name { return String(parts[1]) }
        }
        #endif
        return host
    }
}

enum Display {
    static let name = "ArchivoAgentFTP-ExtraBold"
    /// Loads the font from the app itself, so nothing gets installed on the Mac.
    static let isLoaded: Bool = {
        guard let url = Bundle.main.url(forResource: "Archivo-AgentFTP", withExtension: "ttf") else { return false }
        return CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }()
}

extension View {
    /// White or lighter grey surface with a thin line around it.
    func card(_ radius: CGFloat = 12) -> some View {
        background(Ink.card).clipShape(.rect(cornerRadius: radius)).overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(Ink.line, lineWidth: 1) }
    }

    func sheetLook() -> some View { background(Ink.back.ignoresSafeArea()).foregroundStyle(Ink.text).tint(Ink.greenText) }

    /// Titles: Archivo ExtraBold, 78 percent wide, like leingruberconsulting.com.
    func display(_ size: CGFloat) -> some View { font(Display.isLoaded ? .custom(Display.name, size: size) : .system(size: size, weight: .heavy)).tracking(-0.01 * size) }
}

/// Our sign: a folder drawn by hand with a thin pen, with the dot of Leingruber Consulting inside. Drawn in icons/draw.py.
struct Mark: Shape {
    func path(in r: CGRect) -> Path {
        let k = r.width / 584
        var path = Path()
        for line in r.width < 48 ? MarkDrawing.small : MarkDrawing.fine {
            let points = line.map { CGPoint(x: r.midX + ($0.0 - 512) * k, y: r.midY + ($0.1 - 513) * k) }
            func middle(_ i: Int) -> CGPoint {
                let a = points[i], b = points[(i + 1) % points.count]
                return CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            }
            path.move(to: middle(points.count - 1))
            for i in points.indices { path.addQuadCurve(to: middle(i), control: points[i]) }
            path.closeSubpath()
        }
        return path
    }
}

/// The small coloured square of a server, with its first letter.
struct ServerTile: View {
    let server: Server
    var size: CGFloat = 22

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27).fill(server.shownColor.main).frame(width: size, height: size)
            .overlay { Text(server.displayName.prefix(1).uppercased()).font(.system(size: size * 0.52, weight: .semibold)).foregroundStyle(.white) }
            .accessibilityHidden(true)
    }
}

/// Text button. The green one is the main action of a page.
struct FlatButton: ButtonStyle {
    var isMain = false
    var isSmall = false

    func makeBody(configuration: Configuration) -> some View { Face(style: self, configuration: configuration) }

    private struct Face: View {
        let style: FlatButton
        let configuration: Configuration
        @UIState private var hovers = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: style.isSmall ? 7 : 9)
            configuration.label
                .font(.system(size: style.isSmall ? 12 : 13, weight: .medium))
                .foregroundStyle(style.isMain ? .white : Ink.text).lineLimit(1).fixedSize()
                .padding(.horizontal, style.isSmall ? 10 : 14).frame(height: style.isSmall ? 26 : 32)
                .background { if style.isMain { shape.fill(Ink.green.mix(with: .black, by: hovers ? 0.10 : 0)) } else { shape.fill(Ink.card); shape.fill(hovers ? Ink.hover : .clear) } }
                .overlay { if !style.isMain { shape.strokeBorder(Ink.line, lineWidth: 1) } }
                .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
                .contentShape(shape)
                .onHover { hovers = $0 }
        }
    }
}

/// Button with only a symbol.
struct IconButton: ButtonStyle {
    var size: CGFloat = 32

    func makeBody(configuration: Configuration) -> some View { Face(style: self, configuration: configuration) }

    private struct Face: View {
        let style: IconButton
        let configuration: Configuration
        @UIState private var hovers = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label.labelStyle(.iconOnly)
                .font(.system(size: style.size * 0.44))
                .foregroundStyle(hovers && isEnabled ? Ink.text : Ink.dim)
                .frame(width: style.size, height: style.size)
                .background(hovers && isEnabled ? Ink.chosen : .clear, in: .rect(cornerRadius: 8))
                .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.35)
                .contentShape(.rect)
                .onHover { hovers = $0 }
        }
    }
}

struct ProgressLine: View {
    let value: Double

    var body: some View {
        GeometryReader { space in
            Capsule().fill(Ink.chosen)
            Capsule().fill(Ink.green).frame(width: max(4, space.size.width * min(1, value)))
        }
        .frame(height: 4)
        .accessibilityElement().accessibilityLabel(L("Progress", "Fortschritt")).accessibilityValue(Text(value, format: .percent.precision(.fractionLength(0))))
    }
}

/// Message in the middle: connecting, failed, empty.
struct Notice<Actions: View>: View {
    let symbol: String
    let title: String, text: String
    var isBusy = false
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: 12) {
            Group {
                if isBusy { ProgressView().controlSize(.large) } else { Image(systemName: symbol).font(.system(size: 30, weight: .light)).foregroundStyle(Ink.dim) }
            }
            .frame(height: 48)
            Text(title).display(24)
            Text(text).font(.system(size: 13)).foregroundStyle(Ink.dim).multilineTextAlignment(.center).frame(maxWidth: 420)
            HStack(spacing: 10) { actions }.padding(.top, 10)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DropFrame: View {
    var title = L("Drop to upload", "Loslassen zum Hochladen")
    let folder: String

    var body: some View {
        VStack(spacing: 10) {
            Mark().fill(Ink.green).frame(width: 54, height: 48).padding(.bottom, 6)
            Text(title).display(26)
            Text(L("to “\(folder)”", "nach „\(folder)“")).font(.system(size: 13)).foregroundStyle(Ink.dim)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Ink.back.opacity(0.96))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.green, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])).padding(.horizontal, 14).padding(.bottom, 14) }
        .allowsHitTesting(false)
    }
}

enum FileKind {
    static func symbol(_ item: RemoteItem) -> String {
        if item.opensAsFolder { return "folder.fill" }
        guard let type = UTType(filenameExtension: (item.name as NSString).pathExtension) else { return "doc" }
        if type.conforms(to: .image) { return "photo" }
        if type.conforms(to: .audio) { return "music.note" }
        if type.conforms(to: .audiovisualContent) { return "film" }
        if type.conforms(to: .archive) { return "archivebox" }
        if type.conforms(to: .sourceCode) || type.conforms(to: .html) || type.conforms(to: .json) || type.conforms(to: .xml) { return "chevron.left.forwardslash.chevron.right" }
        if type.conforms(to: .text) || type.conforms(to: .pdf) { return "doc.text" }
        return "doc"
    }
}
