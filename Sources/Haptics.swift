import AppKit
import IOKit

/// Trackpad haptics that work while Island is in the background.
///
/// Why not NSHapticFeedbackManager: macOS only plays it for the frontmost app, and Island
/// never comes to the front (it's an accessory app with a non-activating panel), so every
/// v1.x haptic was silently dropped. It also has no intensity control.
/// So we drive the Force Touch actuator directly through MultitouchSupport (private,
/// resolved at runtime — the same approach HapticKey uses). If anything is missing we fall
/// back to NSHapticFeedbackManager and never bother the user (N07).
final class Haptics {
    static let shared = Haptics()

    enum Event { case open, close, button }

    private typealias CreateFn = @convention(c) (UInt64) -> OpaquePointer?
    private typealias OpenFn = @convention(c) (OpaquePointer) -> Int32
    private typealias ActuateFn = @convention(c) (OpaquePointer, Int32, UInt32, Float, Float) -> Int32

    private let queue = DispatchQueue(label: "island.haptics", qos: .userInteractive)
    private var actuator: OpaquePointer?
    private var actuate: ActuateFn?

    private init() { queue.async { self.connect() } }

    /// Plays the haptic for an event, honoring the user's Settings.
    func play(_ event: Event) {
        let p = Preferences.shared
        guard p.haptics else { return }
        switch event {
        case .open: guard p.hapticOnOpen else { return }
        case .close: guard p.hapticOnClose else { return }
        case .button: guard p.hapticOnButtons else { return }
        }
        fire(p.hapticStrength)
    }

    /// Plays at a given strength regardless of event toggles (Settings' "Test" button).
    func fire(_ strength: Preferences.HapticStrength) {
        queue.async {
            if let actuator = self.actuator, let actuate = self.actuate {
                let result = actuate(actuator, strength.actuationID, 0, 1.0, 2.0)
                self.log("actuate \(strength.rawValue) → \(result)")
                if result == 0 { return }
            }
            DispatchQueue.main.async {
                NSHapticFeedbackManager.defaultPerformer.perform(strength == .strong ? .levelChange : .alignment,
                                                                 performanceTime: .now)
            }
        }
    }

    private func connect() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY),
              let c = dlsym(h, "MTActuatorCreateFromDeviceID"),
              let o = dlsym(h, "MTActuatorOpen"),
              let a = dlsym(h, "MTActuatorActuate") else { log("MultitouchSupport unavailable, using fallback"); return }
        let create = unsafeBitCast(c, to: CreateFn.self)
        let open = unsafeBitCast(o, to: OpenFn.self)
        for id in multitouchIDs() {
            guard let act = create(id), open(act) == 0 else { continue }
            actuator = act
            actuate = unsafeBitCast(a, to: ActuateFn.self)
            log("actuator ready")
            return
        }
        log("no actuator found, using fallback")
    }

    /// Every multitouch device's ID (built-in trackpad, Magic Trackpad).
    private func multitouchIDs() -> [UInt64] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleMultitouchDevice"), &iterator) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iterator) }
        var ids: [UInt64] = []
        var service = IOIteratorNext(iterator)
        while service != 0 {
            if let v = IORegistryEntryCreateCFProperty(service, "Multitouch ID" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? NSNumber {
                ids.append(v.uint64Value)
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        return ids
    }

    private func log(_ s: String) {
        guard ProcessInfo.processInfo.environment["ISLAND_DEBUG"] != nil else { return }
        FileHandle.standardError.write(("haptics: " + s + "\n").data(using: .utf8)!)
    }
}
