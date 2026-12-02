import SwiftUI

enum Theme {
    static let paper = Color(rgb: 0xF9F7F2)
    static let sidebar = Color(rgb: 0xF1EEE7)
    static let card = Color(rgb: 0xFFFDF9)
    static let ink = Color(rgb: 0x282234)
    static let subtle = Color(rgb: 0x6C6574)
    static let line = Color(rgb: 0xE5DFD8)
    static let night = Color(rgb: 0x241A35)
    static let lilac = Color(rgb: 0xE9E0FA)
    static let violet = Color(rgb: 0x5D418C)
    static let orange = Color(rgb: 0xF68C60)
    static let peach = Color(rgb: 0xF6E5D9)
    static let green = Color(rgb: 0xDCEBDD)
    static let greenInk = Color(rgb: 0x285541)
    static let redInk = Color(rgb: 0x8B3627)
}

extension Color {
    init(rgb: UInt32) {
        self.init(
            red: Double((rgb >> 16) & 255) / 255,
            green: Double((rgb >> 8) & 255) / 255,
            blue: Double(rgb & 255) / 255
        )
    }
}

extension View {
    func panel(radius: CGFloat = 18, color: Color = Theme.card) -> some View {
        background(color, in: .rect(cornerRadius: radius))
            .overlay {
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(Theme.line, lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}

struct LoomButton: View {
    @Environment(\.isEnabled) private var isEnabled
    let title: String
    let icon: String?
    var style: Style = .primary
    let action: () -> Void

    enum Style {
        case primary, light, outline

        var fill: Color {
            switch self {
            case .primary: Theme.night
            case .light: Theme.orange
            case .outline: Theme.card
            }
        }

        var foreground: Color { self == .primary ? .white : Theme.ink }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(title)
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                        .accessibilityHidden(true)
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 15)
            .padding(.vertical, 11)
            .foregroundStyle(isEnabled ? style.foreground : Theme.subtle)
            .background(isEnabled ? style.fill : Theme.line, in: .rect(cornerRadius: 9))
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(style == .outline ? Theme.line : .clear)
            }
        }
        .buttonStyle(.plain)
        .modifier(PressFeedback())
    }
}

struct RuntimeWarning: View {
    let runtimes: [String]
    @Environment(\.openSettings) private var openSettings

    static func message(for runtimes: [String]) -> String {
        let names = runtimes.joined(separator: ", ")
        return runtimes.count == 1 ? "Среда \(names) не подключена" : "Не подключены среды \(names)"
    }

    var body: some View {
        HStack(spacing: 10) {
            Label(Self.message(for: runtimes), systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.redInk)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Настройки") { openSettings() }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.violet)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.peach, in: .rect(cornerRadius: 9))
    }
}

struct PressFeedback: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .brightness(hovering && isEnabled ? -0.035 : 0)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

struct LoomMark: View {
    var size: CGFloat = 32

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28).fill(Theme.orange)
            Ellipse()
                .strokeBorder(Theme.night, lineWidth: size * 0.055)
                .frame(width: size * 0.62, height: size * 0.34)
                .rotationEffect(.degrees(-49))
            Ellipse()
                .strokeBorder(Theme.night, lineWidth: size * 0.055)
                .frame(width: size * 0.62, height: size * 0.34)
                .rotationEffect(.degrees(49))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct OrbitArtwork: View {
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 420, size.height / 297)
            let origin = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            var art = context
            art.translateBy(x: origin.x, y: origin.y)
            art.scaleBy(x: scale, y: scale)

            for index in 1...4 {
                let radius = CGFloat(index) * 37
                let circle = Path(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
                art.stroke(circle, with: .color(.white.opacity(0.12)), style: StrokeStyle(lineWidth: 0.7, dash: [2, 4]))
            }

            var axes = Path()
            axes.move(to: CGPoint(x: -188, y: 0))
            axes.addLine(to: CGPoint(x: 194, y: 0))
            axes.move(to: CGPoint(x: 0, y: -134))
            axes.addLine(to: CGPoint(x: 0, y: 134))
            art.stroke(axes, with: .color(.white.opacity(0.16)), style: StrokeStyle(lineWidth: 0.7, dash: [4, 5]))

            drawBand(in: art, angle: -0.62, width: 128, height: 47, color: Color(rgb: 0xB79AEB), light: Color(rgb: 0xEEE0FF), shadow: Color(rgb: 0x694B9A))
            drawBand(in: art, angle: 0.61, width: 111, height: 47, color: Color(rgb: 0xF77C4D), light: Color(rgb: 0xFFBD91), shadow: Color(rgb: 0x943D4C))
            drawBand(in: art, angle: -0.66, width: 128, height: 47, color: Color(rgb: 0xB79AEB), light: Color(rgb: 0xEAD6FF), shadow: Color(rgb: 0x694B9A), start: .pi * 0.98, end: .pi * 1.47)

            for (x, y, radius) in [(-149.0, -70.0, 3.5), (142, 52, 3), (108, -106, 2), (-59, 105, 2)] {
                art.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)),
                         with: .color(x > 0 ? Color(rgb: 0xFFD0AA) : Color(rgb: 0xDCC7FA)))
            }

            for point in [CGPoint(x: 146, y: -75), CGPoint(x: -135, y: 71), CGPoint(x: -96, y: -109)] {
                var star = Path()
                star.move(to: CGPoint(x: point.x - 5, y: point.y))
                star.addLine(to: CGPoint(x: point.x + 5, y: point.y))
                star.move(to: CGPoint(x: point.x, y: point.y - 5))
                star.addLine(to: CGPoint(x: point.x, y: point.y + 5))
                art.stroke(star, with: .color(Theme.lilac.opacity(0.65)), lineWidth: 1)
            }
        }
        .accessibilityHidden(true)
    }

    private func drawBand(
        in context: GraphicsContext, angle: CGFloat, width: CGFloat, height: CGFloat,
        color: Color, light: Color, shadow: Color,
        start: CGFloat = 0, end: CGFloat = .pi * 2
    ) {
        var band = context
        band.rotate(by: .radians(angle))
        for offset in stride(from: 10, through: -6, by: -1) {
            let shift = CGFloat(offset)
            var line = Path()
            let segments = 112
            for step in 0...segments {
                let phase = start + (end - start) * CGFloat(step) / CGFloat(segments)
                let point = CGPoint(x: cos(phase) * (width + shift * 0.5), y: sin(phase) * (height + shift * 1.06) + shift * 0.45)
                if step == 0 { line.move(to: point) } else { line.addLine(to: point) }
            }

            band.stroke(
                line,
                with: .linearGradient(
                    Gradient(colors: [light.opacity(offset.isMultiple(of: 2) ? 0.86 : 0.64), color, shadow]),
                    startPoint: CGPoint(x: -width * 0.9, y: -height),
                    endPoint: CGPoint(x: width, y: height)
                ),
                style: StrokeStyle(lineWidth: 1.8, lineCap: .round)
            )
        }
    }
}
