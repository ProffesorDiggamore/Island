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

            Section("Opening") {
                Picker("Open the island", selection: $prefs.openMode) {
                    Text("On hover").tag(Preferences.OpenMode.hover)
                    Text("On click").tag(Preferences.OpenMode.click)
                }
                if prefs.openMode == .hover {
                    DelayRow(title: "Open delay", value: $prefs.openDelay, range: 0...1)
                }
                DelayRow(title: "Close delay", value: $prefs.closeDelay, range: 0...2)
                Toggle("Open when nothing is playing", isOn: $prefs.openWhenIdle)
            }

            Section {
                Toggle("Haptic feedback", isOn: $prefs.haptics)
                LabeledContent("Intensity") {
                    HStack(spacing: 10) {
                        Picker("Intensity", selection: $prefs.hapticStrength) {
                            Text("Light").tag(Preferences.HapticStrength.light)
                            Text("Medium").tag(Preferences.HapticStrength.medium)
                            Text("Strong").tag(Preferences.HapticStrength.strong)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 210)
                        Button("Test") { Haptics.shared.fire(prefs.hapticStrength) }
                    }
                }
                .disabled(!prefs.haptics)
                Toggle("When the island opens", isOn: $prefs.hapticOnOpen).disabled(!prefs.haptics)
                Toggle("When the island closes", isOn: $prefs.hapticOnClose).disabled(!prefs.haptics)
                Toggle("When you press a button", isOn: $prefs.hapticOnButtons).disabled(!prefs.haptics)
            } header: {
                Text("Haptics")
            } footer: {
                Text("Felt on the built-in trackpad or a Magic Trackpad. Needs “Force Click and haptic feedback” on in Trackpad settings.")
                    .foregroundStyle(.secondary)
            }

            Section("Look") {
                Picker("Animation", selection: $prefs.motion) {
                    Text("Bouncy").tag(Preferences.Motion.bouncy)
                    Text("Smooth").tag(Preferences.Motion.smooth)
                    Text("Snappy").tag(Preferences.Motion.snappy)
                }
                .pickerStyle(.segmented)
                Picker("Size when open", selection: $prefs.islandSize) {
                    Text("Compact").tag(Preferences.IslandSize.compact)
                    Text("Regular").tag(Preferences.IslandSize.regular)
                    Text("Wide").tag(Preferences.IslandSize.wide)
                }
                .pickerStyle(.segmented)
                Toggle("Show the playing app's icon", isOn: $prefs.showSourceIcon)
            }

            Section {
                Toggle("Show music in the notch", isOn: $prefs.showMusic)
                Picker("Equalizer color", selection: $prefs.eqColor) {
                    Text("Album").tag(Preferences.EQColor.album)
                    Text("White").tag(Preferences.EQColor.white)
                    Text("Custom").tag(Preferences.EQColor.custom)
                }
                .pickerStyle(.segmented)
                if prefs.eqColor == .custom {
                    ColorPicker("Custom color", selection: Binding(
                        get: { Color(nsColor: prefs.customColor) },
                        set: { prefs.customColor = NSColor($0) }), supportsOpacity: false)
                }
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

            Section("Placement") {
                Picker("Show on", selection: $prefs.display) {
                    Text("Built-in display").tag(Preferences.Display.builtIn)
                    Text("Main display").tag(Preferences.Display.main)
                }
                Toggle("Hide in full-screen apps", isOn: $prefs.hideInFullScreen)
                Toggle("Launch at login", isOn: Binding(get: { model.launchAtLogin },
                                                         set: { model.actions.setLaunchAtLogin($0) }))
            }

            Section {
                HStack {
                    Button("Restore Defaults") { prefs.restoreDefaults() }
                    Spacer()
                    Button("Quit Island") { model.actions.quit() }
                }
            } footer: {
                Text("Right-click the island any time to open Settings.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 720)
    }
}

/// Slider with a live readout, e.g. "0.35 s".
private struct DelayRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 10) {
                Slider(value: $value, in: range, step: 0.05).frame(width: 170)
                Text(String(format: "%.2f s", value))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 48, alignment: .trailing)
            }
        }
    }
}
