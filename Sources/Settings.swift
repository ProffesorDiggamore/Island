import AppKit
import SwiftUI

final class SettingsWindow: NSWindow {
    /// No menu bar in an accessory app, so ⌘W has to be handled here.
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if e.modifierFlags.contains(.command), e.charactersIgnoringModifiers == "w" { close(); return true }
        return super.performKeyEquivalent(with: e)
    }
}

final class SettingsController {
    private var window: NSWindow?
    private let model: IslandModel

    init(model: IslandModel) { self.model = model }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(model: model))
            let w = SettingsWindow(contentViewController: host)
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.title = "Island Settings"
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var prefs = Preferences.shared

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 56, height: 56)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Island").font(.system(size: 20, weight: .semibold)).tracking(-0.3)
                        Text("Your notch, alive.").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("Version \(version)").font(.caption).foregroundStyle(.tertiary)
                }
                .padding(.vertical, 4)
            }

            Section("General") {
                Toggle("Launch at login", isOn: Binding(get: { model.launchAtLogin },
                                                         set: { model.actions.setLaunchAtLogin($0) }))
                Picker("Open the island", selection: $prefs.openMode) {
                    Text("On hover").tag(Preferences.OpenMode.hover)
                    Text("On click").tag(Preferences.OpenMode.click)
                }
                Toggle("Haptic feedback", isOn: $prefs.haptics)
            }

            Section {
                Toggle("Show music in the notch", isOn: $prefs.showMusic)
                Picker("Equalizer color", selection: $prefs.eqColor) {
                    Text("Album").tag(Preferences.EQColor.album)
                    Text("White").tag(Preferences.EQColor.white)
                }
                .pickerStyle(.segmented)
                Picker("After pausing, keep showing", selection: $prefs.linger) {
                    ForEach(Preferences.lingerChoices, id: \.0) { Text($0.1).tag($0.0) }
                }
                .disabled(!prefs.showMusic)
            } header: {
                Text("Now Playing")
            } footer: {
                Text("The equalizer analyzes your Mac's audio live, on this Mac. Nothing is recorded, stored, or sent anywhere.")
                    .foregroundStyle(.secondary)
            }

            Section("Camera") {
                Toggle("Show camera button", isOn: $prefs.showCamera)
                Toggle("Mirror image", isOn: $prefs.mirrorCamera)
                    .disabled(!prefs.showCamera)
            }

            Section {
                HStack {
                    Text("Right-click the island for quick options.").foregroundStyle(.secondary)
                    Spacer()
                    Button("Quit Island") { model.actions.quit() }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}
