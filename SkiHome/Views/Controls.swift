import SwiftUI

/// A tall bar you drag, like pouring light into a glass.
struct LevelBar: View {
    let value: Double
    let tint: Color
    let icon: String
    let label: String
    var steps = 0
    let commit: (Double) -> Void

    @State private var dragging: Double?
    @State private var startValue: Double?

    private var shown: Double { min(max(dragging ?? value, 0), 1) }

    private func snap(_ raw: Double) -> Double {
        let clamped = min(max(raw, 0), 1)
        guard steps > 1 else { return clamped }
        return (clamped * Double(steps)).rounded() / Double(steps)
    }

    private var caption: String {
        steps > 1 ? (shown == 0 ? "Off" : "\(Int((shown * Double(steps)).rounded()))") : "\(Int((shown * 100).rounded()))%"
    }

    var body: some View {
        GeometryReader { space in
            let height = space.size.height
            ZStack(alignment: .bottom) {
                Rectangle().fill(Theme.panelStrong)
                Rectangle()
                    .fill(LinearGradient(colors: [tint, tint.opacity(0.72)], startPoint: .top, endPoint: .bottom))
                    .frame(height: height * CGFloat(shown))
                VStack(spacing: 8) {
                    Text(caption)
                        .font(.system(.title2, design: .rounded, weight: .bold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Image(systemName: icon).font(.title2)
                }
                .foregroundStyle(shown > 0.22 ? Theme.night : .white)
                .padding(.bottom, 22)
            }
            .clipShape(RoundedRectangle(cornerRadius: 40, style: .continuous))
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { drag in
                        let start = startValue ?? min(max(value, 0), 1)
                        if startValue == nil { startValue = value }
                        dragging = snap(start - Double(drag.translation.height / height))
                    }
                    .onEnded { _ in
                        if let dragging { commit(dragging) }
                        startValue = nil
                        dragging = nil
                    }
            )
        }
        .frame(width: 136, height: 300)
        .shadow(color: tint.opacity(shown * 0.45), radius: 36)
        .animation(dragging == nil ? .spring(duration: 0.4) : nil, value: shown)
        .onChange(of: value) { dragging = nil }
        .sensoryFeedback(.selection, trigger: Int(shown * (steps > 1 ? Double(steps) : 20)))
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(caption)
        .accessibilityAdjustableAction { direction in
            let step = steps > 1 ? 1 / Double(steps) : 0.1
            commit(snap(value + (direction == .increment ? step : -step)))
        }
    }
}

/// A slider drawn on top of the colors it picks from.
struct GradientSlider: View {
    let value: Double
    let colors: [Color]
    let label: String
    let commit: (Double) -> Void

    @State private var dragging: Double?

    var body: some View {
        GeometryReader { space in
            let width = space.size.width
            let knob: CGFloat = 34
            let shown = min(max(dragging ?? value, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                Circle()
                    .strokeBorder(.white, lineWidth: 4)
                    .background(Circle().fill(Color.black.opacity(0.12)))
                    .frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.35), radius: 4)
                    .offset(x: 5 + (width - knob - 10) * CGFloat(shown))
            }
            .contentShape(Capsule())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in dragging = Double(min(max((drag.location.x - 22) / max(width - 44, 1), 0), 1)) }
                    .onEnded { _ in
                        if let dragging { commit(dragging) }
                        dragging = nil
                    }
            )
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("\(Int(value * 100)) percent")
        .accessibilityAdjustableAction { direction in
            commit(min(max(value + (direction == .increment ? 0.05 : -0.05), 0), 1))
        }
    }
}

struct ModePicker: View {
    let modes: [ModeOption]
    let selected: String?
    let tint: Color
    let pick: (String) -> Void

    private let columns = [GridItem(.adaptive(minimum: 92), spacing: 10)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(modes) { mode in
                let on = mode.id == selected
                Button { pick(mode.id) } label: {
                    VStack(spacing: 6) {
                        Image(systemName: mode.icon).font(.system(size: 18, weight: .semibold))
                        Text(mode.label).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(on ? Theme.night : .white)
                    .frame(maxWidth: .infinity, minHeight: 62)
                    .background(on ? AnyShapeStyle(tint) : AnyShapeStyle(Theme.panel), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: selected)
    }
}

/// A round dial for heating and cooling. Drag around it, or use the buttons.
struct TemperatureDial: View {
    let device: Device
    let commit: (Double) -> Void

    @State private var dragging: Double?

    private let sweep = 0.75   // Three quarters of a circle, open at the bottom.

    private var target: Double { dragging ?? device.targetTemp ?? 20 }
    private var limits: ClosedRange<Double> { device.tempLimits }
    private var off: Bool { !device.isActive }

    private func fraction(_ celsius: Double) -> Double {
        min(max((celsius - limits.lowerBound) / (limits.upperBound - limits.lowerBound), 0), 1)
    }

    /// Whole degrees in Fahrenheit, half degrees in Celsius.
    private func tidy(_ celsius: Double) -> Double {
        let shown = Format.display(celsius)
        let rounded = Format.usesFahrenheit ? shown.rounded() : (shown * 2).rounded() / 2
        return min(max(Format.celsius(rounded), limits.lowerBound), limits.upperBound)
    }

    private func nudge(_ direction: Double) {
        let step = Format.usesFahrenheit ? 1.0 : 0.5
        commit(tidy(Format.celsius(Format.display(target) + direction * step)))
    }

    var body: some View {
        VStack(spacing: 18) {
            GeometryReader { space in
                let side = min(space.size.width, space.size.height)
                ZStack {
                    Circle()
                        .trim(from: 0, to: sweep)
                        .stroke(Theme.panelStrong, style: StrokeStyle(lineWidth: 26, lineCap: .round))
                        .rotationEffect(.degrees(135))
                    if !off {
                        Circle()
                            .trim(from: 0, to: max(sweep * fraction(target), 0.001))
                            .stroke(device.glow, style: StrokeStyle(lineWidth: 26, lineCap: .round))
                            .rotationEffect(.degrees(135))
                            .shadow(color: device.glow.opacity(0.5), radius: 18)
                    }
                    if let now = device.currentTemp {
                        Capsule()
                            .fill(.white)
                            .frame(width: 4, height: 26)
                            .offset(y: -(side - 26) / 2)
                            .rotationEffect(.degrees(-135 + 270 * fraction(now)))
                    }
                    VStack(spacing: 2) {
                        Text(off ? "Off" : Format.temp(target))
                            .font(.system(size: 64, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        if let now = device.currentTemp {
                            Text("Now \(Format.temp(now))").foregroundStyle(Theme.quiet)
                        }
                    }
                    .foregroundStyle(.white)
                }
                .padding(13)
                .frame(width: side, height: side)
                .contentShape(Circle())
                .highPriorityGesture(off ? nil : dial(side))
                .frame(maxWidth: .infinity)
            }
            .frame(height: 270)
            .accessibilityElement()
            .accessibilityLabel("Target temperature")
            .accessibilityValue(off ? "Off" : Format.temp(target))
            .accessibilityAdjustableAction { nudge($0 == .increment ? 1 : -1) }

            if !off {
                HStack(spacing: 28) {
                    stepButton("minus", "Cooler") { nudge(-1) }
                    stepButton("plus", "Warmer") { nudge(1) }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: Int(Format.display(target) * 2))
    }

    private func dial(_ side: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { drag in
                let x = drag.location.x - side / 2
                let y = drag.location.y - side / 2
                // Angle from the dial's start point at the lower left, going clockwise.
                var angle = atan2(y, x) * 180 / .pi - 135
                while angle < 0 { angle += 360 }
                if angle > 315 { angle = 0 }
                let part = min(Double(angle) / 270, 1)
                dragging = tidy(limits.lowerBound + part * (limits.upperBound - limits.lowerBound))
            }
            .onEnded { _ in
                if let dragging { commit(dragging) }
                dragging = nil
            }
    }

    private func stepButton(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .background(Theme.panelStrong, in: Circle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }
}

/// − value + in a row.
struct StepperRow: View {
    let title: String
    let value: String
    let minus: () -> Void
    let plus: () -> Void

    var body: some View {
        HStack {
            Text(title).foregroundStyle(.white)
            Spacer()
            button("minus", "Lower \(title)", minus)
            Text(value)
                .font(.headline)
                .monospacedDigit()
                .foregroundStyle(.white)
                .frame(minWidth: 56)
                .contentTransition(.numericText())
            button("plus", "Raise \(title)", plus)
        }
        .padding(.leading, 18)
        .padding(.trailing, 10)
        .padding(.vertical, 8)
        .panel(20)
    }

    private func button(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Theme.panelStrong, in: Circle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }
}
