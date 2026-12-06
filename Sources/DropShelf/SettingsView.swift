import AppKit
import ServiceManagement
import SwiftUI

/// Settings window in the same grouped-form style as VolumeMixer.
final class SettingsWindowController {
    private var window: NSWindow?

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView())
            let window = NSWindow(contentViewController: hosting)
            window.title = "Настройки DropShelf"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    // Keys match `Settings`; AppDelegate listens for changes and updates the shake detector.
    @AppStorage("shakeEnabled") private var shakeEnabled = true
    @AppStorage("shakeSensitivity") private var sensitivity = ShakeDetector.Sensitivity.normal.rawValue
    @AppStorage("closeWhenEmptied") private var closeWhenEmptied = true
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section("Общие") {
                Toggle("Запускать при входе в систему", isOn: Binding(
                    get: { launchAtLogin },
                    set: { setLaunchAtLogin($0) }
                ))
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
                LabeledContent("Новая полка") {
                    Text("⌃⌥D").font(.system(.body, design: .rounded).weight(.medium))
                }
                Text("Полку также открывает перетаскивание файлов на иконку в строке меню.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Встряхивание") {
                Toggle("Открывать полку встряхиванием", isOn: $shakeEnabled)
                Picker("Чувствительность", selection: $sensitivity) {
                    ForEach(ShakeDetector.Sensitivity.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .disabled(!shakeEnabled)
                Text("Начните перетаскивать файлы и потрясите курсором — полка появится прямо под ним. Пустая полка закроется сама, если в неё ничего не бросить.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Полка") {
                Toggle("Закрывать опустевшую полку", isOn: $closeWhenEmptied)
                Text("Когда все файлы перетащили с полки наружу.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { launchAtLogin = SMAppService.mainApp.status == .enabled }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
