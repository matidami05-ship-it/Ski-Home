import HomeKit
import SwiftUI

/// Live picture from an Apple Home camera.
struct CameraView: View {
    let device: Device
    var muted = true
    @EnvironmentObject private var hub: DeviceHub
    @StateObject private var player = CameraPlayer()

    var body: some View {
        ZStack {
            Color.black
            if let source = player.source { CameraSurface(source: source) }
            if player.loading { ProgressView().tint(.white) }
            if let problem = player.problem {
                VStack(spacing: 12) {
                    Text(problem).foregroundStyle(Theme.quiet).multilineTextAlignment(.center)
                    Button("Try again") { start() }.buttonStyle(.bordered)
                }
                .padding()
            }
        }
        .onAppear { start() }
        .onDisappear { player.stop() }
        .onChange(of: muted) { player.setMuted(muted) }
        .accessibilityLabel("Live view from \(device.name)")
    }

    private func start() {
        player.muted = muted
        player.start(hub.homeKit?.camera(for: device))
    }
}

@MainActor
final class CameraPlayer: NSObject, ObservableObject {
    @Published private(set) var source: HMCameraSource?
    @Published private(set) var loading = false
    @Published private(set) var problem: String?
    private var control: HMCameraStreamControl?
    var muted = true

    /// Sound from the camera's microphone, if it has one.
    func setMuted(_ value: Bool) {
        muted = value
        control?.cameraStream?.updateAudioStreamSetting(value ? .muted : .incomingAudioAllowed) { _ in }
    }

    func start(_ profile: HMCameraProfile?) {
        problem = nil
        guard let stream = profile?.streamControl else {
            problem = "This camera doesn't offer a live view through Apple Home."
            return
        }
        loading = true
        control = stream
        stream.delegate = self
        stream.startStream()
    }

    func stop() {
        control?.stopStream()
        control = nil
        source = nil
        loading = false
    }

    private func began() {
        source = control?.cameraStream
        loading = false
        setMuted(muted)
    }

    private func ended(_ message: String?) {
        source = nil
        loading = false
        if let message, control != nil { problem = message }
    }
}

extension CameraPlayer: HMCameraStreamControlDelegate {
    nonisolated func cameraStreamControlDidStartStream(_ cameraStreamControl: HMCameraStreamControl) {
        Task { @MainActor in self.began() }
    }

    nonisolated func cameraStreamControl(_ cameraStreamControl: HMCameraStreamControl, didStopStreamWithError error: Error?) {
        let message = error?.localizedDescription
        Task { @MainActor in self.ended(message) }
    }
}

private struct CameraSurface: UIViewRepresentable {
    let source: HMCameraSource

    func makeUIView(context: Context) -> HMCameraView {
        let view = HMCameraView()
        view.contentMode = .scaleAspectFit
        view.cameraSource = source
        return view
    }

    func updateUIView(_ view: HMCameraView, context: Context) {
        if view.cameraSource !== source { view.cameraSource = source }
    }
}
