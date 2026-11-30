import Combine
import Foundation

/// User settings, persisted in UserDefaults. A missing or garbled value falls back to
/// its default instead of failing (N07).
final class Preferences: ObservableObject {
    static let shared = Preferences()

    enum OpenMode: String, CaseIterable { case hover, click }
    enum EQColor: String, CaseIterable { case album, white }

    /// Seconds the music pill stays after pausing. -1 = stay until the player stops.
    static let lingerChoices: [(Double, String)] = [(5, "5 seconds"), (20, "20 seconds"), (60, "1 minute"), (-1, "Always")]

    private let d = UserDefaults.standard

    @Published var openMode: OpenMode { didSet { d.set(openMode.rawValue, forKey: "openMode") } }
    @Published var haptics: Bool { didSet { d.set(haptics, forKey: "haptics") } }
    @Published var showMusic: Bool { didSet { d.set(showMusic, forKey: "showMusic") } }
    @Published var eqColor: EQColor { didSet { d.set(eqColor.rawValue, forKey: "eqColor") } }
    @Published var linger: Double { didSet { d.set(linger, forKey: "linger") } }
    @Published var showCamera: Bool { didSet { d.set(showCamera, forKey: "showCamera") } }
    @Published var mirrorCamera: Bool { didSet { d.set(mirrorCamera, forKey: "mirrorCamera") } }

    private init() {
        openMode = OpenMode(rawValue: d.string(forKey: "openMode") ?? "") ?? .hover
        haptics = d.object(forKey: "haptics") as? Bool ?? true
        showMusic = d.object(forKey: "showMusic") as? Bool ?? true
        eqColor = EQColor(rawValue: d.string(forKey: "eqColor") ?? "") ?? .album
        let l = d.object(forKey: "linger") as? Double ?? 20
        linger = Self.lingerChoices.contains { $0.0 == l } ? l : 20
        showCamera = d.object(forKey: "showCamera") as? Bool ?? true
        mirrorCamera = d.object(forKey: "mirrorCamera") as? Bool ?? true
    }
}
