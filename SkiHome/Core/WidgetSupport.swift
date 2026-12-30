import SwiftUI
import UIKit
import WidgetKit

extension Color {
    var rgb: [Double] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        return [Double(r), Double(g), Double(b)].map { min(max($0, 0), 1) }
    }
}

extension DeviceHub {
    /// Lets widget buttons reach the hub. Called when the app starts, including when iOS starts it in the background for a widget tap.
    static func connectWidgets() {
        WidgetBridge.handler = { @MainActor action in try await DeviceHub.shared.handleWidget(action) }
    }

    /// Writes what the widgets show, and refreshes them if anything changed.
    func writeWidgetSnapshot() {
        var snapshot = WidgetSnapshot()
        snapshot.devices = visible.prefix(80).map { device in
            let blocked = prefs.faceIDForDoors && (device.kind == .lock || device.kind == .garage) && device.toggleCommand.map {
                Device.needsConfirmation($0, kind: device.kind)
            } == true
            return WidgetDevice(
                id: device.id,
                name: device.name,
                room: device.room,
                icon: device.icon,
                status: device.statusText,
                active: device.isActive,
                canToggle: device.canToggle && !blocked,
                rgb: device.glow.rgb
            )
        }
        snapshot.favorites = favorites.map(\.id)
        snapshot.scenes = scenes.map { WidgetScene(id: $0.id.uuidString, name: $0.name, icon: $0.icon, rgb: Theme.sceneTint($0.tint).rgb) }
            + nativeScenes.map { WidgetScene(id: $0.id, name: $0.name, icon: $0.icon, rgb: Theme.air.rgb) }
        if WidgetStore.save(snapshot) {
            WidgetCenter.shared.reloadAllTimelines()
            ControlCenter.shared.reloadAllControls()
        }
    }

    func handleWidget(_ action: WidgetAction) async throws {
        switch action {
        case .set(let id, let on):
            if device(id) == nil { await refreshAll() }
            guard let device = device(id) else { throw WidgetError(message: "That device isn't in Ski Home anymore.") }
            let command: Command
            switch device.kind {
            case .lock: command = .lock(!on)
            case .garage: command = .door(on)
            case .shade: command = .position(on ? 1 : 0)
            default: command = .power(on)
            }
            if prefs.faceIDForDoors && Device.needsConfirmation(command, kind: device.kind) {
                throw WidgetError(message: "Open Ski Home to unlock \(device.name).")
            }
            guard await performNow(command, deviceID: id) else {
                // Put the switch back to how the device really is.
                ControlCenter.shared.reloadAllControls()
                WidgetCenter.shared.reloadAllTimelines()
                throw WidgetError(message: "\(device.name) didn't respond.", needsApp: inBackground && device.source == .homekit)
            }

        case .scene(let id):
            if let scene = scenes.first(where: { $0.id.uuidString == id }) {
                if devices.isEmpty { await refreshAll() }
                let failed = await runNow(scene)
                if !failed.isEmpty && inBackground {
                    throw WidgetError(message: "\(failed.joined(separator: ", ")) didn't respond.", needsApp: true)
                }
            } else {
                if !nativeScenes.contains(where: { $0.id == id }) { await refreshAll() }
                guard let scene = nativeScenes.first(where: { $0.id == id }) else {
                    throw WidgetError(message: "That scene isn't in Ski Home anymore.")
                }
                do {
                    try await runNow(scene)
                } catch {
                    throw WidgetError(message: error.localizedDescription, needsApp: inBackground && scene.source == .homekit)
                }
            }
        }
        writeWidgetSnapshot()
        ControlCenter.shared.reloadAllControls()
    }

    private var inBackground: Bool { UIApplication.shared.applicationState != .active }
}
