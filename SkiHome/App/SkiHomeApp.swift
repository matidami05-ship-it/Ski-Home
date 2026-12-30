import SwiftUI

@main
struct SkiHomeApp: App {
    @StateObject private var hub = DeviceHub.shared
    @StateObject private var router = Router()
    @Environment(\.scenePhase) private var phase

    init() {
        DeviceHub.connectWidgets()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(hub)
                .environmentObject(router)
                .preferredColorScheme(.dark)
                .tint(Theme.lamp)
                .fontDesign(.rounded)
        }
        .onChange(of: phase, initial: true) { _, now in
            if now == .active {
                hub.startPolling()
            } else if now == .background {
                hub.stopPolling()
            }
        }
    }
}

enum AppTab: String, Hashable {
    case home, rooms, cameras, scenes, settings
}

struct OpenDevice: Identifiable {
    let id: String
}

/// Which tab and which device are on screen.
@MainActor
final class Router: ObservableObject {
    @Published var tab: AppTab = .home
    @Published var device: OpenDevice?

    init() {
        // Lets the automatic screenshots jump straight to a screen: -tab scenes, -device demo:sofa
        let defaults = UserDefaults.standard
        if let name = defaults.string(forKey: "tab"), let start = AppTab(rawValue: name) { tab = start }
        if let id = defaults.string(forKey: "device") { device = OpenDevice(id: id) }
    }
}

struct RootView: View {
    @EnvironmentObject private var hub: DeviceHub
    @EnvironmentObject private var router: Router

    var body: some View {
        TabView(selection: $router.tab) {
            Tab("Home", systemImage: "house.fill", value: AppTab.home) { HomeView() }
            Tab("Rooms", systemImage: "square.split.bottomrightquarter.fill", value: AppTab.rooms) { RoomsView() }
            Tab("Cameras", systemImage: "video.fill", value: AppTab.cameras) { CamerasView() }
            Tab("Scenes", systemImage: "wand.and.stars", value: AppTab.scenes) { ScenesView() }
            Tab("Settings", systemImage: "gearshape.fill", value: AppTab.settings) { SettingsView() }
        }
        // Tabs along the bottom when the phone is closed, a sidebar when it's open.
        .tabViewStyle(.sidebarAdaptable)
        .sidebarOnWideScreens()
        .sheet(item: $router.device) { open in
            DeviceDetailView(deviceID: open.id)
                // A big sheet on the open iPhone Duo instead of a small card in the middle.
                .presentationSizing(.page)
        }
        .overlay(alignment: .top) { ToastView() }
        // Widgets open a device with skihome://device?id=…
        .onOpenURL { url in
            guard url.scheme == "skihome", url.host == "device",
                  let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "id" })?.value else { return }
            router.tab = .home
            router.device = OpenDevice(id: id)
        }
    }
}

extension View {
    /// Shows the tabs as a sidebar when iPhone Duo is open. Closed, they stay along the bottom.
    @ViewBuilder func sidebarOnWideScreens() -> some View {
        if #available(iOS 27, *) {
            defaultTabBarPlacement(.sidebar)
        } else {
            self
        }
    }
}

/// A short message at the top when something didn't work.
struct ToastView: View {
    @EnvironmentObject private var hub: DeviceHub

    var body: some View {
        ZStack {
            if let text = hub.toast {
                Label(text, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(Theme.danger.opacity(0.92), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .padding(.horizontal, 20)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { hub.toast = nil }
                    .task(id: text) {
                        try? await Task.sleep(nanoseconds: 4_500_000_000)
                        if !Task.isCancelled { hub.toast = nil }
                    }
                    .accessibilityAddTraits(.isStaticText)
            }
        }
        .animation(.spring(duration: 0.35), value: hub.toast)
        .sensoryFeedback(.error, trigger: hub.toast) { _, new in new != nil }
    }
}
