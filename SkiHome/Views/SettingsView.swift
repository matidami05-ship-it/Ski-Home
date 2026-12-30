import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var hub: DeviceHub

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    VStack(spacing: 12) {
                        SectionTitle(text: "Services")
                        ServiceList()
                    }
                    if let homeKit = hub.homeKit, homeKit.homes.count > 1 { homePicker(homeKit) }
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Face ID to unlock and open doors", isOn: $hub.prefs.faceIDForDoors)
                            .tint(Theme.mint)
                            .padding(18)
                            .panel(20)
                        Text("Asks before unlocking a door, opening the garage or changing an alarm.")
                            .font(.footnote)
                            .foregroundStyle(Theme.quiet)
                            .padding(.horizontal, 6)
                    }
                    hidden
                    Text("Passwords and keys stay in this iPhone's Keychain and are only sent to the service they belong to. VeSync has no official way for other apps to connect, so a VeSync update could break that part.")
                        .font(.footnote)
                        .foregroundStyle(Theme.quiet)
                        .padding(.horizontal, 6)
                }
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
                .padding(18)
            }
            .background { AmbientBackground(colors: []) }
            .navigationTitle("Settings")
        }
    }

    private func homePicker(_ homeKit: HomeKitProvider) -> some View {
        HStack {
            Text("Apple Home").foregroundStyle(.white)
            Spacer()
            Menu(homeKit.current?.name ?? "Choose") {
                ForEach(homeKit.homes, id: \.uniqueIdentifier) { home in
                    Button(home.name) { homeKit.selectedHomeID = home.uniqueIdentifier.uuidString }
                }
            }
        }
        .padding(18)
        .panel(20)
    }

    @ViewBuilder private var hidden: some View {
        let list = hub.devices.filter { hub.prefs.hidden.contains($0.id) }
        if !list.isEmpty {
            VStack(spacing: 12) {
                SectionTitle(text: "Hidden devices")
                VStack(spacing: 0) {
                    ForEach(list) { device in
                        HStack {
                            Text(device.name).foregroundStyle(.white)
                            Spacer()
                            Button("Show") { hub.setHidden(device.id, false) }
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                    }
                }
                .panel(20)
            }
        }
    }
}

// MARK: - Services

struct ServicesSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView { ServiceList().padding(18) }
                .background { AmbientBackground(colors: []) }
                .navigationTitle("Connect a service")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
    }
}

struct ServiceList: View {
    @EnvironmentObject private var hub: DeviceHub
    @State private var setup: Source?
    @State private var removing: Source?

    var body: some View {
        VStack(spacing: 10) {
            ForEach(Source.allCases) { source in
                Button { tap(source) } label: { row(source) }
                    .buttonStyle(PressStyle())
            }
        }
        .sheet(item: $setup) { ServiceSetupView(source: $0) }
        .confirmationDialog(
            "Disconnect \(removing?.title ?? "")?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible,
            presenting: removing
        ) { source in
            if source != .homekit && source != .demo {
                Button("Sign in again") { setup = source }
            }
            Button("Disconnect", role: .destructive) { hub.disconnect(source) }
        } message: { _ in
            Text("Its devices disappear from Ski Home. The devices themselves aren't changed.")
        }
    }

    private func tap(_ source: Source) {
        if hub.isConnected(source) {
            removing = source
        } else if source == .homekit || source == .demo {
            Task { await hub.connect(source) }
        } else {
            setup = source
        }
    }

    private func row(_ source: Source) -> some View {
        HStack(spacing: 14) {
            Image(systemName: source.icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(hub.isConnected(source) ? Theme.night : .white)
                .frame(width: 44, height: 44)
                .background(hub.isConnected(source) ? AnyShapeStyle(Theme.lamp) : AnyShapeStyle(Theme.panelStrong), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(source.title).font(.headline).foregroundStyle(.white)
                detail(source)
                    .font(.footnote)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 4)
            if !hub.isConnected(source) {
                Text("Connect").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.lamp)
            }
        }
        .padding(14)
        .panel(24)
        .accessibilityElement(children: .combine)
    }

    private func detail(_ source: Source) -> Text {
        switch hub.links[source] {
        case .connecting?: return Text("Connecting…").foregroundStyle(Theme.quiet)
        case .failed(let message)?: return Text(message).foregroundStyle(Theme.warning)
        case .ready?:
            let count = hub.devices.filter { $0.source == source }.count
            return Text("Connected · \(count) \(count == 1 ? "device" : "devices")").foregroundStyle(Theme.mint)
        case nil: return Text(source.blurb).foregroundStyle(Theme.quiet)
        }
    }
}

struct ServiceSetupView: View {
    let source: Source
    @EnvironmentObject private var hub: DeviceHub
    @Environment(\.dismiss) private var dismiss
    @State private var first = ""
    @State private var second = ""
    @State private var third = ""
    @State private var fourth = ""
    @State private var busy = false
    @State private var problem: String?

    private var needsTwo: Bool { source == .vesync || source == .homeassistant || source == .unifi }
    private var ready: Bool { !first.isEmpty && (!needsTwo || !second.isEmpty) && !busy }

    private var help: String {
        switch source {
        case .vesync: return "Use the same email and password as the VeSync app. If you signed up with Google or Apple, set a password in the VeSync app first."
        case .govee: return "In the Govee Home app: Profile › Settings › Apply for API Key. Govee emails you the key."
        case .lifx: return "Sign in at cloud.lifx.com/settings and create a personal access token."
        case .unifi: return "Address: your UniFi console's IP, like 192.168.1.1. API key: in your console, Settings › Control Plane › Integrations › Create API Key. For events and recordings, also add a local user: Admins & Users › Add, choose \"Restrict to local access only\" and give it Protect access. Ski Home reaches the console on your home Wi-Fi or a VPN."
        case .homeassistant: return "Enter the address you open Home Assistant with, like homeassistant.local:8123. For the token: your profile › Security › Long-lived access tokens."
        default: return ""
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    switch source {
                    case .vesync:
                        TextField("Email", text: $first)
                            .textContentType(.username)
                            .keyboardType(.emailAddress)
                        SecureField("Password", text: $second)
                            .textContentType(.password)
                    case .govee:
                        SecureField("Govee API key", text: $first)
                    case .lifx:
                        SecureField("LIFX access token", text: $first)
                    case .unifi:
                        TextField("Console address", text: $first).keyboardType(.URL)
                        SecureField("API key", text: $second)
                        TextField("Local username (for recordings)", text: $third).textContentType(.username)
                        SecureField("Local password", text: $fourth).textContentType(.password)
                    case .homeassistant:
                        TextField("Address", text: $first).keyboardType(.URL)
                        SecureField("Long-lived access token", text: $second)
                    default:
                        EmptyView()
                    }
                } footer: {
                    Text(help)
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                }

                Button(action: connect) {
                    HStack {
                        Text(busy ? "Connecting…" : "Connect").fontWeight(.semibold)
                        Spacer()
                        if busy { ProgressView() }
                    }
                }
                .disabled(!ready)
            }
            .scrollContentBackground(.hidden)
            .background { AmbientBackground(colors: []) }
            .navigationTitle(source.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private func connect() {
        problem = nil
        busy = true
        let a = first.trimmingCharacters(in: .whitespacesAndNewlines)
        let wasConnected = hub.isConnected(source)
        switch source {
        case .vesync: VeSyncProvider.save(email: a, password: second)
        case .govee: Keychain.set(a, for: "govee.key")
        case .lifx: Keychain.set(a, for: "lifx.token")
        case .unifi:
            UniFiClient.save(host: a, apiKey: second.trimmingCharacters(in: .whitespacesAndNewlines),
                             username: third.trimmingCharacters(in: .whitespacesAndNewlines), password: fourth)
        case .homeassistant:
            Keychain.set(HomeAssistantProvider.clean(a), for: "ha.url")
            Keychain.set(second.trimmingCharacters(in: .whitespacesAndNewlines), for: "ha.token")
        default: break
        }
        Task {
            await hub.connect(source)
            busy = false
            if case .failed(let message)? = hub.links[source] {
                problem = message
                if !wasConnected { hub.disconnect(source) }
            } else {
                dismiss()
            }
        }
    }
}
