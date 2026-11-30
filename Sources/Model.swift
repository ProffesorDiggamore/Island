import AppKit
import Combine

enum IslandMode: Equatable { case idle, activity, expanded, mirror }

struct IslandActions {
    var toggleMirror: () -> Void = {}
    var expand: () -> Void = {}
    var openSettings: () -> Void = {}
    var command: (MediaCommand) -> Void = { _ in }
    var seek: (Double) -> Void = { _ in }
    var openSource: () -> Void = {}
    var setLaunchAtLogin: (Bool) -> Void = { _ in }
    var quit: () -> Void = {}
}


final class IslandModel: ObservableObject {
    @Published var notch = CGSize(width: 185, height: 32)
    @Published var hasNotch = true
    @Published var expanded = false
    @Published var mirror = false
    @Published var cameraDenied = false
    @Published var showActivity = false
    @Published var media = NowPlaying()
    @Published var artwork: NSImage?
    @Published var accent: NSColor = .white
    @Published var sourceIcon: NSImage?
    @Published var launchAtLogin = false

    var actions = IslandActions()
    let spectrum: AudioSpectrum
    let camera: CameraMirror

    init(spectrum: AudioSpectrum, camera: CameraMirror) {
        self.spectrum = spectrum
        self.camera = camera
    }

    var mode: IslandMode {
        if expanded { return mirror ? .mirror : .expanded }
        return showActivity ? .activity : .idle
    }

    /// Total size including the flared top corners.
    func size(for mode: IslandMode) -> CGSize {
        let r = radii(for: mode)
        switch mode {
        case .idle:
            return CGSize(width: notch.width + 2 * r.top, height: notch.height)
        case .activity:
            return CGSize(width: notch.width + 2 * activitySlot + 2 * r.top, height: notch.height)
        case .expanded:
            return CGSize(width: expandedWidth, height: notch.height + (media.hasContent ? 78 : 66))
        case .mirror:
            return CGSize(width: expandedWidth, height: notch.height + 4 + mirrorHeight + 14)
        }
    }

    func radii(for mode: IslandMode) -> (top: CGFloat, bottom: CGFloat) {
        switch mode {
        case .idle: return (6, 10)
        case .activity: return (6, 12)
        case .expanded, .mirror: return (10, 26)
        }
    }

    var activitySlot: CGFloat { notch.height + 8 }
    var expandedWidth: CGFloat {
        switch Preferences.shared.islandSize {
        case .compact: return max(notch.width + 300, 520)
        case .regular: return max(notch.width + 400, 620)
        case .wide: return max(notch.width + 520, 740)
        }
    }

    /// Equalizer tint chosen in Settings.
    var eqColor: NSColor {
        switch Preferences.shared.eqColor {
        case .album: return accent
        case .white: return .white
        case .custom: return Preferences.shared.customColor
        }
    }
    var mirrorHeight: CGFloat { 210 }
}
