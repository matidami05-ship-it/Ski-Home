import AVKit
import HomeKit
import SwiftUI
import VLCKitSPM

// MARK: - Cameras tab

struct CamerasView: View {
    @EnvironmentObject private var hub: DeviceHub
    @EnvironmentObject private var router: Router

    private let columns = [GridItem(.adaptive(minimum: 300), spacing: 14)]

    private var cameras: [Device] { hub.visible.filter { $0.kind == .camera } }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(cameras) { camera in
                        Button { router.device = OpenDevice(id: camera.id) } label: { CameraTile(device: camera) }
                            .buttonStyle(PressStyle())
                    }
                }
                .padding(18)
            }
            .overlay {
                if cameras.isEmpty {
                    ContentUnavailableView {
                        Label("No cameras yet", systemImage: "video")
                    } description: {
                        Text("Aqara and other cameras show up from Apple Home. Connect UniFi Protect in Settings for your UniFi cameras.")
                    }
                }
            }
            .background { AmbientBackground(colors: []) }
            .navigationTitle("Cameras")
            .refreshable { await hub.refreshFromPull() }
        }
    }
}

/// A still picture of the camera that refreshes every few seconds while it's on screen.
struct CameraTile: View {
    let device: Device

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            CameraStill(device: device)
                .aspectRatio(16 / 9, contentMode: .fill)
                .frame(maxWidth: .infinity)
                .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
            HStack(spacing: 8) {
                Circle().fill(device.online ? Theme.mint : Theme.danger).frame(width: 8, height: 8)
                Text(device.name).font(.headline).foregroundStyle(.white)
                Spacer()
                Text(device.room ?? device.source.shortTitle).font(.footnote).foregroundStyle(.white.opacity(0.7))
            }
            .padding(14)
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(device.name) camera\(device.online ? "" : ", offline")")
        .accessibilityAddTraits(.isButton)
    }
}

struct CameraStill: View {
    let device: Device
    @EnvironmentObject private var hub: DeviceHub
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.black
            switch device.source {
            case .homekit:
                HomeKitSnapshot(profile: hub.homeKit?.camera(for: device))
            default:
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "video.fill").font(.largeTitle).foregroundStyle(.white.opacity(0.3))
                }
            }
        }
        .task(id: device.id) {
            guard device.source == .unifi else { return }
            let id = String(device.id.dropFirst(3))
            while !Task.isCancelled {
                if let data = try? await UniFiClient.shared.snapshot(id), let picture = UIImage(data: data) {
                    image = picture
                }
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
    }
}

/// HomeKit lets apps show a camera's latest picture but not keep it, so it's drawn by HomeKit itself.
private struct HomeKitSnapshot: UIViewRepresentable {
    let profile: HMCameraProfile?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> HMCameraView {
        let view = HMCameraView()
        view.contentMode = .scaleAspectFill
        context.coordinator.attach(profile, to: view)
        return view
    }

    func updateUIView(_ view: HMCameraView, context: Context) {}

    static func dismantleUIView(_ view: HMCameraView, coordinator: Coordinator) {
        coordinator.timer?.invalidate()
    }

    final class Coordinator: NSObject, HMCameraSnapshotControlDelegate {
        weak var view: HMCameraView?
        var timer: Timer?
        private var control: HMCameraSnapshotControl?

        func attach(_ profile: HMCameraProfile?, to view: HMCameraView) {
            self.view = view
            guard let control = profile?.snapshotControl else { return }
            self.control = control
            control.delegate = self
            view.cameraSource = control.mostRecentSnapshot
            control.takeSnapshot()
            timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.control?.takeSnapshot() }
        }

        func cameraSnapshotControl(_ cameraSnapshotControl: HMCameraSnapshotControl, didTake snapshot: HMCameraSnapshot?, error: Error?) {
            if let snapshot { DispatchQueue.main.async { self.view?.cameraSource = snapshot } }
        }
    }
}

// MARK: - Live view

/// Picks the right live player for where the camera comes from.
struct LiveCameraView: View {
    let device: Device
    var muted = true

    var body: some View {
        switch device.source {
        case .unifi: UniFiLiveView(cameraID: String(device.id.dropFirst(3)), muted: muted)
        default: CameraView(device: device, muted: muted)
        }
    }
}

struct UniFiLiveView: View {
    let cameraID: String
    var muted = true
    @State private var urls: [URL] = []
    @State private var problem: String?
    @State private var attempt = 0

    var body: some View {
        ZStack {
            Color.black
            if !urls.isEmpty && attempt < urls.count {
                VLCSurface(url: urls[attempt], muted: muted) { failed in
                    if failed { attempt += 1 }
                }
                .id(attempt)
            }
            if urls.isEmpty && problem == nil { ProgressView().tint(.white) }
            if let message = problem ?? (attempt >= urls.count && !urls.isEmpty ? "The live view didn't start. Make sure you're on your home Wi-Fi." : nil) {
                VStack(spacing: 12) {
                    Text(message).foregroundStyle(Theme.quiet).multilineTextAlignment(.center)
                    Button("Try again") { Task { await load() } }.buttonStyle(.bordered)
                }
                .padding()
            }
        }
        .task { await load() }
        .accessibilityLabel("Live view")
    }

    private func load() async {
        problem = nil
        attempt = 0
        do {
            urls = try await UniFiClient.shared.streamURLs(cameraID)
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// VLC plays the RTSP streams UniFi cameras send, which Apple's own player can't.
private struct VLCSurface: UIViewRepresentable {
    let url: URL
    let muted: Bool
    let finished: (_ failed: Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finished: finished) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        context.coordinator.start(url, in: view, muted: muted)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.player.audio?.isMuted = muted
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) { coordinator.stop() }

    final class Coordinator: NSObject {
        let player = VLCMediaPlayer()
        let finished: (Bool) -> Void
        private var watchdog: Timer?

        init(finished: @escaping (Bool) -> Void) { self.finished = finished }

        func start(_ url: URL, in view: UIView, muted: Bool) {
            let media = VLCMedia(url: url)
            media.addOptions(["network-caching": 400, "rtsp-tcp": true, "clock-jitter": 0, "clock-synchro": 0])
            player.media = media
            player.drawable = view
            player.audio?.isMuted = muted
            player.play()
            // If no picture arrives in 8 seconds, try the other stream address.
            watchdog = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in
                guard let self else { return }
                if !self.player.isPlaying || self.player.hasVideoOut == false { self.finished(true) }
            }
        }

        func stop() {
            watchdog?.invalidate()
            player.stop()
        }
    }
}

// MARK: - Events and recordings

/// The timeline under a UniFi camera: motion, people, cars, animals and packages, each with its clip.
struct ProtectEventsView: View {
    let device: Device

    @State private var events: [ProtectEvent] = []
    @State private var filter = "all"
    @State private var loading = true
    @State private var problem: String?
    @State private var playing: ClipRequest?
    @State private var pickTime = false

    private var cameraID: String { String(device.id.dropFirst(3)) }

    private var filters: [(String, String)] {
        var list = [("all", "All")]
        for type in ["person", "vehicle", "animal", "package", "motion", "ring"] where events.contains(where: { Self.kindOf($0) == type }) {
            list.append((type, ModeOption.pretty(type == "ring" ? "doorbell" : type)))
        }
        return list
    }

    private static func kindOf(_ event: ProtectEvent) -> String {
        if let first = event.smartTypes.first { return first == "licensePlate" ? "vehicle" : first }
        return event.type == "ring" ? "ring" : "motion"
    }

    private var shown: [ProtectEvent] { filter == "all" ? events : events.filter { Self.kindOf($0) == filter } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionTitle(text: "Recordings")
                Button { pickTime = true } label: {
                    Label("Go to time", systemImage: "clock.arrow.circlepath")
                        .font(.subheadline.weight(.semibold))
                }
            }
            if !UniFiClient.shared.hasRecordingsLogin {
                Text("Add a local UniFi user in Settings › UniFi Protect to see events and play recordings.")
                    .font(.footnote).foregroundStyle(Theme.quiet)
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).panel(20)
            } else if loading {
                ProgressView().frame(maxWidth: .infinity).padding(30)
            } else if let problem {
                Text(problem).font(.footnote).foregroundStyle(Theme.warning).padding(16).panel(20)
            } else {
                if filters.count > 2 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(filters, id: \.0) { item in
                                Button { filter = item.0 } label: {
                                    Text(item.1).font(.subheadline.weight(.semibold))
                                        .foregroundStyle(filter == item.0 ? Theme.night : .white)
                                        .padding(.horizontal, 14).padding(.vertical, 8)
                                        .background(filter == item.0 ? AnyShapeStyle(Theme.lamp) : AnyShapeStyle(Theme.panel), in: Capsule())
                                }
                                .buttonStyle(PressStyle())
                            }
                        }
                    }
                }
                if shown.isEmpty {
                    Text("Nothing in the last 24 hours.").foregroundStyle(Theme.quiet).padding(16).frame(maxWidth: .infinity).panel(20)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(shown) { event in
                            Button { playing = ClipRequest(cameraID: cameraID, title: "\(event.title) · \(event.start.formatted(date: .omitted, time: .shortened))", range: event.clipRange) } label: {
                                EventRow(event: event)
                            }
                            .buttonStyle(PressStyle())
                        }
                    }
                }
            }
        }
        .task(id: device.id) { await load() }
        .sheet(item: $playing) { ClipPlayerView(request: $0) }
        .sheet(isPresented: $pickTime) {
            GoToTimeSheet(cameraName: device.name) { start in
                pickTime = false
                playing = ClipRequest(cameraID: cameraID, title: start.formatted(date: .abbreviated, time: .shortened), range: (start, start.addingTimeInterval(120)))
            }
            .presentationDetents([.medium])
        }
    }

    private func load() async {
        guard UniFiClient.shared.hasRecordingsLogin else {
            loading = false
            return
        }
        loading = true
        problem = nil
        do {
            events = try await UniFiClient.shared.events(camera: cameraID)
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
        loading = false
    }
}

private struct EventRow: View {
    let event: ProtectEvent
    @State private var thumb: UIImage?

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Color.black
                if let thumb { Image(uiImage: thumb).resizable().scaledToFill() }
                Image(systemName: "play.fill").font(.caption).foregroundStyle(.white)
                    .padding(6).background(.black.opacity(0.45), in: Circle())
            }
            .frame(width: 112, height: 63)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Label(event.title, systemImage: event.icon).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                Text(event.start.formatted(date: .omitted, time: .shortened) + (Calendar.current.isDateInToday(event.start) ? "" : " · Yesterday"))
                    .font(.footnote).foregroundStyle(Theme.quiet)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .panel(20)
        .task(id: event.id) {
            if let data = try? await UniFiClient.shared.thumbnail(event) { thumb = UIImage(data: data) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Plays the recording")
    }
}

struct ClipRequest: Identifiable {
    let id = UUID()
    let cameraID: String
    let title: String
    let range: (Date, Date)
}

/// Downloads the bit of recording from the console, then plays it with Apple's player.
private struct ClipPlayerView: View {
    let request: ClipRequest
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var file: URL?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let player {
                    VideoPlayer(player: player).onAppear { player.play() }
                } else if let problem {
                    Text(problem).foregroundStyle(Theme.quiet).multilineTextAlignment(.center).padding()
                } else {
                    VStack(spacing: 12) {
                        ProgressView().tint(.white)
                        Text("Getting the recording…").foregroundStyle(Theme.quiet)
                    }
                }
            }
            .navigationTitle(request.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                if let file {
                    ToolbarItem(placement: .primaryAction) { ShareLink(item: file) }
                }
            }
        }
        .task {
            do {
                let saved = try await UniFiClient.shared.clip(camera: request.cameraID, from: request.range.0, to: request.range.1)
                file = saved
                player = AVPlayer(url: saved)
            } catch is CancellationError {
            } catch {
                problem = error.localizedDescription
            }
        }
        .onDisappear {
            player?.pause()
            if let file { try? FileManager.default.removeItem(at: file) }
        }
    }
}

private struct GoToTimeSheet: View {
    let cameraName: String
    let go: (Date) -> Void
    @State private var time = Date().addingTimeInterval(-3600)

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Start at", selection: $time, in: Date().addingTimeInterval(-30 * 86400)...Date(), displayedComponents: [.date, .hourAndMinute])
                Button("Play 2 minutes from here") { go(time) }.fontWeight(.semibold)
            }
            .navigationTitle(cameraName)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// HomeKit Secure Video clips can only be played in Apple's Home app, so this opens it.
struct OpenHomeAppButton: View {
    @EnvironmentObject private var hub: DeviceHub

    var body: some View {
        Button {
            guard let url = URL(string: "com.apple.home://") else { return }
            UIApplication.shared.open(url) { opened in
                if !opened { hub.toast = "Open Apple's Home app to watch this camera's recordings." }
            }
        } label: {
            Label("iCloud recordings (opens Apple Home)", systemImage: "play.rectangle.on.rectangle")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .panel(20)
        }
        .buttonStyle(PressStyle())
        .accessibilityHint("Apple only lets its Home app play HomeKit Secure Video recordings")
    }
}
