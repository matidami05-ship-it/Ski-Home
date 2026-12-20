import SwiftUI

enum Theme {
    static let night = Color(red: 0.043, green: 0.055, blue: 0.086)
    static let dusk = Color(red: 0.098, green: 0.118, blue: 0.172)

    static let lamp = Color(red: 1.0, green: 0.77, blue: 0.40)
    static let mint = Color(red: 0.49, green: 0.91, blue: 0.69)
    static let air = Color(red: 0.55, green: 0.84, blue: 1.0)
    static let water = Color(red: 0.43, green: 0.66, blue: 1.0)
    static let heat = Color(red: 1.0, green: 0.58, blue: 0.38)
    static let warning = Color(red: 1.0, green: 0.69, blue: 0.30)
    static let danger = Color(red: 0.94, green: 0.33, blue: 0.36)
    static let violet = Color(red: 0.72, green: 0.60, blue: 1.0)
    static let rose = Color(red: 1.0, green: 0.56, blue: 0.68)

    static let panel = Color.white.opacity(0.07)
    static let panelStrong = Color.white.opacity(0.12)
    static let quiet = Color.white.opacity(0.62)

    /// Colors to pick from for scenes.
    static let sceneTints: [Color] = [lamp, heat, water, violet, rose, mint, air]

    static func sceneTint(_ index: Int) -> Color { sceneTints[((index % sceneTints.count) + sceneTints.count) % sceneTints.count] }
}

extension Color {
    /// The color of white light at a given warmth.
    static func kelvin(_ value: Int) -> Color {
        let points: [(Double, Double, Double, Double)] = [
            (2000, 1.0, 0.63, 0.28), (2700, 1.0, 0.75, 0.42), (3500, 1.0, 0.84, 0.62),
            (4500, 1.0, 0.93, 0.83), (5500, 0.96, 0.97, 1.0), (6500, 0.84, 0.91, 1.0), (9000, 0.74, 0.85, 1.0)
        ]
        let k = min(max(Double(value), 2000), 9000)
        for index in 1..<points.count where k <= points[index].0 {
            let a = points[index - 1], b = points[index]
            let t = (k - a.0) / (b.0 - a.0)
            return Color(red: a.1 + (b.1 - a.1) * t, green: a.2 + (b.2 - a.2) * t, blue: a.3 + (b.3 - a.3) * t)
        }
        return Color(red: 0.74, green: 0.85, blue: 1.0)
    }
}

/// The background picks up the colors of whatever lights are on, the way a room does at night.
struct AmbientBackground: View {
    var colors: [Color]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let spots: [(x: CGFloat, y: CGFloat, size: CGFloat)] = [
        (0.12, 0.02, 0.95), (0.92, 0.12, 0.80), (0.45, 0.30, 0.70), (0.05, 0.55, 0.60), (0.95, 0.70, 0.60)
    ]

    var body: some View {
        GeometryReader { space in
            let side = min(space.size.width, 620)
            ZStack {
                LinearGradient(colors: [Theme.dusk, Theme.night, Theme.night], startPoint: .top, endPoint: .bottom)
                ForEach(0..<spots.count, id: \.self) { index in
                    let spot = spots[index]
                    let lit = index < colors.count
                    Circle()
                        .fill(lit ? colors[index] : Color.clear)
                        .frame(width: side * spot.size, height: side * spot.size)
                        .blur(radius: side * 0.22)
                        .opacity(lit ? 0.24 : 0)
                        .position(x: space.size.width * spot.x, y: space.size.height * spot.y)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.9), value: colors)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.title3.weight(.semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Squeezes a little when pressed.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

extension View {
    func panel(_ radius: CGFloat = 24) -> some View {
        background(Theme.panel, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

let tileColumns = [GridItem(.adaptive(minimum: 156, maximum: 260), spacing: 12)]
