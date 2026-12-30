import SwiftUI

/// The camera player on a camera's page: zoomable live view with a full-screen button.
struct CameraPlayerShell: View {
    let device: Device
    @State private var muted = true
    @State private var fullScreen = false
    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var showControls = true

    var body: some View {
        ZStack {
            Color.black
            if fullScreen {
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.largeTitle).foregroundStyle(.white.opacity(0.3))
            } else {
                ZoomableVideo(scale: $scale, offset: $offset, showControls: $showControls) {
                    LiveCameraView(device: device, muted: muted)
                }
            }
            if !fullScreen {
                PlayerControls(name: nil, scale: $scale, offset: $offset, muted: $muted, visible: showControls,
                               canMute: true, fullScreenAction: { fullScreen = true }, closeAction: nil)
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .fullScreenCover(isPresented: $fullScreen) {
            FullScreenCamera(device: device, muted: $muted)
        }
    }
}

/// Edge to edge, works turned sideways too.
private struct FullScreenCamera: View {
    let device: Device
    @Binding var muted: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var showControls = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ZoomableVideo(scale: $scale, offset: $offset, showControls: $showControls) {
                LiveCameraView(device: device, muted: muted)
                    .aspectRatio(16 / 9, contentMode: .fit)
            }
            .ignoresSafeArea()
            PlayerControls(name: device.name, scale: $scale, offset: $offset, muted: $muted, visible: showControls,
                           canMute: true, fullScreenAction: nil, closeAction: { dismiss() })
        }
        .statusBarHidden(!showControls)
        .persistentSystemOverlays(.hidden)
    }
}

/// Pinch to zoom, drag to look around, double-tap to zoom in or back out, tap to show or hide the buttons.
struct ZoomableVideo<Content: View>: View {
    @Binding var scale: CGFloat
    @Binding var offset: CGSize
    @Binding var showControls: Bool
    @ViewBuilder let content: () -> Content

    @State private var startScale: CGFloat = 1
    @State private var startOffset: CGSize = .zero
    @State private var hideTask: Task<Void, Never>?

    private let maxScale: CGFloat = 6

    var body: some View {
        GeometryReader { space in
            ZStack {
                content()
                    .frame(width: space.size.width, height: space.size.height)
                    .scaleEffect(scale)
                    .offset(offset)
                    .allowsHitTesting(false)
                // A clear layer on top takes the touches, so the video view underneath can't swallow them.
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        MagnifyGesture()
                            .onChanged { value in
                                scale = min(max(startScale * value.magnification, 1), maxScale)
                                offset = clamp(offset, in: space.size)
                            }
                            .onEnded { _ in
                                if scale < 1.05 { withAnimation(.spring(duration: 0.3)) { scale = 1; offset = .zero } }
                                startScale = scale
                                startOffset = offset
                            }
                    )
                    .simultaneousGesture(
                        scale > 1.01 ? DragGesture(minimumDistance: 2)
                            .onChanged { value in
                                offset = clamp(CGSize(width: startOffset.width + value.translation.width,
                                                      height: startOffset.height + value.translation.height), in: space.size)
                            }
                            .onEnded { _ in startOffset = offset } : nil
                    )
                    .onTapGesture(count: 2) { location in
                        withAnimation(.spring(duration: 0.35)) {
                            if scale > 1.01 {
                                scale = 1
                                offset = .zero
                            } else {
                                // Zoom toward where you tapped.
                                scale = 2.5
                                let dx = (space.size.width / 2 - location.x) * (scale - 1)
                                let dy = (space.size.height / 2 - location.y) * (scale - 1)
                                offset = clamp(CGSize(width: dx, height: dy), in: space.size)
                            }
                        }
                        startScale = scale
                        startOffset = offset
                    }
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.2)) { showControls.toggle() }
                        scheduleHide()
                    }
            }
            .clipped()
        }
        .onAppear { scheduleHide() }
        .onChange(of: scale) {
            if scale == 1 { startScale = 1; startOffset = .zero }
        }
        .accessibilityElement(children: .contain)
        .accessibilityZoomAction { action in
            withAnimation {
                scale = action.direction == .zoomIn ? min(scale + 1, maxScale) : max(scale - 1, 1)
                if scale == 1 { offset = .zero }
            }
            startScale = scale
        }
    }

    private func clamp(_ proposed: CGSize, in size: CGSize) -> CGSize {
        let maxX = (scale - 1) * size.width / 2
        let maxY = (scale - 1) * size.height / 2
        return CGSize(width: min(max(proposed.width, -maxX), maxX), height: min(max(proposed.height, -maxY), maxY))
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.3)) { showControls = false }
        }
    }
}

/// LIVE badge, zoom level, sound and full-screen buttons.
private struct PlayerControls: View {
    let name: String?
    @Binding var scale: CGFloat
    @Binding var offset: CGSize
    @Binding var muted: Bool
    let visible: Bool
    let canMute: Bool
    let fullScreenAction: (() -> Void)?
    let closeAction: (() -> Void)?

    @State private var pulse = false

    var body: some View {
        VStack {
            HStack(spacing: 10) {
                if let closeAction {
                    round("xmark", "Close", action: closeAction)
                }
                HStack(spacing: 6) {
                    Circle().fill(Theme.danger).frame(width: 8, height: 8)
                        .opacity(pulse ? 0.35 : 1)
                        .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
                    Text("LIVE").font(.caption.weight(.bold))
                    if let name { Text("· \(name)").font(.caption.weight(.semibold)).lineLimit(1) }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(.black.opacity(0.45), in: Capsule())
                Spacer()
                if scale > 1.01 {
                    Button {
                        withAnimation(.spring(duration: 0.3)) { scale = 1; offset = .zero }
                    } label: {
                        Text(String(format: "%.1f×", scale))
                            .font(.caption.weight(.bold)).monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(.black.opacity(0.45), in: Capsule())
                    }
                    .accessibilityLabel("Zoom \(String(format: "%.1f", scale)) times. Reset zoom")
                }
            }
            Spacer()
            HStack(spacing: 10) {
                Spacer()
                if canMute {
                    round(muted ? "speaker.slash.fill" : "speaker.wave.2.fill", muted ? "Turn sound on" : "Mute") { muted.toggle() }
                }
                if let fullScreenAction {
                    round("arrow.up.left.and.arrow.down.right", "Full screen", action: fullScreenAction)
                }
            }
        }
        .padding(12)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .onAppear { pulse = true }
    }

    private func round(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(.black.opacity(0.45), in: Circle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }
}
