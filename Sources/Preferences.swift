import AppKit
import Combine
import Foundation

/// User settings, persisted in UserDefaults. A missing or garbled value falls back to
/// its default instead of failing (N07).
final class Preferences: ObservableObject {
    static let shared = Preferences()

    enum OpenMode: String, CaseIterable { case hover, click }
    enum EQColor: String, CaseIterable { case album, white, custom }
    enum Motion: String, CaseIterable { case bouncy, smooth, snappy }
    enum IslandSize: String, CaseIterable { case compact, regular, wide }
    enum Display: String, CaseIterable { case builtIn, main }
    enum HapticStrength: String, CaseIterable {
        case light, medium, strong
        /// Force Touch actuation waveforms, lightest to firmest.
        var actuationID: Int32 {
            switch self { case .light: return 3; case .medium: return 4; case .strong: return 6 }
        }
    }

    /// Seconds the music pill stays after pausing. -1 = stay until the player stops.
    static let lingerChoices: [(Double, String)] = [(5, "5 seconds"), (20, "20 seconds"), (60, "1 minute"), (-1, "Always")]

    private let d = UserDefaults.standard

    // Opening
    @Published var openMode: OpenMode { didSet { d.set(openMode.rawValue, forKey: "openMode") } }
    @Published var openDelay: Double { didSet { d.set(openDelay, forKey: "openDelay") } }
    @Published var closeDelay: Double { didSet { d.set(closeDelay, forKey: "closeDelay") } }
    @Published var openWhenIdle: Bool { didSet { d.set(openWhenIdle, forKey: "openWhenIdle") } }
    // Haptics
    @Published var haptics: Bool { didSet { d.set(haptics, forKey: "haptics") } }
    @Published var hapticStrength: HapticStrength { didSet { d.set(hapticStrength.rawValue, forKey: "hapticStrength") } }
    @Published var hapticOnOpen: Bool { didSet { d.set(hapticOnOpen, forKey: "hapticOnOpen") } }
    @Published var hapticOnClose: Bool { didSet { d.set(hapticOnClose, forKey: "hapticOnClose") } }
    @Published var hapticOnButtons: Bool { didSet { d.set(hapticOnButtons, forKey: "hapticOnButtons") } }
    // Look
    @Published var motion: Motion { didSet { d.set(motion.rawValue, forKey: "motion") } }
    @Published var islandSize: IslandSize { didSet { d.set(islandSize.rawValue, forKey: "islandSize") } }
    @Published var showSourceIcon: Bool { didSet { d.set(showSourceIcon, forKey: "showSourceIcon") } }
    // Placement
    @Published var display: Display { didSet { d.set(display.rawValue, forKey: "display") } }
    @Published var hideInFullScreen: Bool { didSet { d.set(hideInFullScreen, forKey: "hideInFullScreen") } }
    // Now playing
    @Published var showMusic: Bool { didSet { d.set(showMusic, forKey: "showMusic") } }
    @Published var eqColor: EQColor { didSet { d.set(eqColor.rawValue, forKey: "eqColor") } }
    @Published var customColor: NSColor { didSet { d.set(customColor.hexString, forKey: "customColor") } }
    @Published var linger: Double { didSet { d.set(linger, forKey: "linger") } }
    // Camera
    @Published var showCamera: Bool { didSet { d.set(showCamera, forKey: "showCamera") } }
    @Published var mirrorCamera: Bool { didSet { d.set(mirrorCamera, forKey: "mirrorCamera") } }

    private init() {
        openMode = .hover; openDelay = 0.1; closeDelay = 0.35; openWhenIdle = true; haptics = true
        hapticStrength = .medium; hapticOnOpen = true; hapticOnClose = false; hapticOnButtons = true
        motion = .smooth; islandSize = .regular; showSourceIcon = true
        display = .builtIn; hideInFullScreen = false
        showMusic = true; eqColor = .album; customColor = NSColor(srgbRed: 0.4, green: 0.8, blue: 1, alpha: 1); linger = 20
        showCamera = true; mirrorCamera = true
        load()
    }

    private func load() {
        func e<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
            T(rawValue: d.string(forKey: key) ?? "") ?? fallback
        }
        func b(_ key: String, _ fallback: Bool) -> Bool { d.object(forKey: key) as? Bool ?? fallback }
        func n(_ key: String, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
            guard let v = d.object(forKey: key) as? Double, range.contains(v) else { return fallback }
            return v
        }
        openMode = e("openMode", openMode)
        openDelay = n("openDelay", openDelay, 0...1)
        closeDelay = n("closeDelay", closeDelay, 0...2)
        openWhenIdle = b("openWhenIdle", openWhenIdle)
        haptics = b("haptics", haptics)
        hapticStrength = e("hapticStrength", hapticStrength)
        hapticOnOpen = b("hapticOnOpen", hapticOnOpen)
        hapticOnClose = b("hapticOnClose", hapticOnClose)
        hapticOnButtons = b("hapticOnButtons", hapticOnButtons)
        motion = e("motion", motion)
        islandSize = e("islandSize", islandSize)
        showSourceIcon = b("showSourceIcon", showSourceIcon)
        display = e("display", display)
        hideInFullScreen = b("hideInFullScreen", hideInFullScreen)
        showMusic = b("showMusic", showMusic)
        eqColor = e("eqColor", eqColor)
        if let hex = d.string(forKey: "customColor"), let c = NSColor(hex: hex) { customColor = c }
        let l = d.object(forKey: "linger") as? Double ?? linger
        linger = Self.lingerChoices.contains { $0.0 == l } ? l : 20
        showCamera = b("showCamera", showCamera)
        mirrorCamera = b("mirrorCamera", mirrorCamera)
    }

    func restoreDefaults() {
        for key in ["openMode", "openDelay", "closeDelay", "openWhenIdle", "haptics", "hapticStrength", "hapticOnOpen", "hapticOnClose", "hapticOnButtons", "motion", "islandSize",
                    "showSourceIcon", "display", "hideInFullScreen", "showMusic", "eqColor", "customColor",
                    "linger", "showCamera", "mirrorCamera"] { d.removeObject(forKey: key) }
        openMode = .hover; openDelay = 0.1; closeDelay = 0.35; openWhenIdle = true; haptics = true
        hapticStrength = .medium; hapticOnOpen = true; hapticOnClose = false; hapticOnButtons = true
        motion = .smooth; islandSize = .regular; showSourceIcon = true
        display = .builtIn; hideInFullScreen = false
        showMusic = true; eqColor = .album; customColor = NSColor(srgbRed: 0.4, green: 0.8, blue: 1, alpha: 1); linger = 20
        showCamera = true; mirrorCamera = true
    }
}

extension NSColor {
    var hexString: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }

    convenience init?(hex: String) {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}
