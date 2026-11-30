import AppKit

/// Windows that merely "join all Spaces" still slide away while a three-finger Space swipe
/// or Mission Control animates. Putting the panel in its own WindowServer space with the
/// highest absolute level keeps it fixed over the notch through every transition
/// (the same technique other notch apps use). Uses private SkyLight calls resolved at
/// runtime; if they're missing, the app just keeps the normal all-Spaces behaviour.
final class PinnedSpace {
    private typealias ConnFn = @convention(c) () -> Int32
    private typealias CreateFn = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
    private typealias LevelFn = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias ShowFn = @convention(c) (Int32, CFArray) -> Int32
    private typealias AddFn = @convention(c) (Int32, CFArray, CFArray) -> Int32

    private let conn: Int32
    private let space: UInt64
    private let add: AddFn

    init?() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY) else { return nil }
        func sym<T>(_ names: String...) -> T? {
            for n in names { if let p = dlsym(h, n) { return unsafeBitCast(p, to: T.self) } }
            return nil
        }
        guard let main: ConnFn = sym("SLSMainConnectionID", "_CGSDefaultConnection"),
              let create: CreateFn = sym("SLSSpaceCreate", "CGSSpaceCreate"),
              let level: LevelFn = sym("SLSSpaceSetAbsoluteLevel", "CGSSpaceSetAbsoluteLevel"),
              let show: ShowFn = sym("SLSShowSpaces", "CGSShowSpaces"),
              let add: AddFn = sym("SLSAddWindowsToSpaces", "CGSAddWindowsToSpaces")
        else { return nil }
        conn = main()
        space = create(conn, 1, nil)
        guard space != 0 else { return nil }
        _ = level(conn, space, Int32.max)
        _ = show(conn, [NSNumber(value: space)] as CFArray)
        self.add = add
    }

    func pin(_ window: NSWindow) {
        _ = add(conn, [NSNumber(value: window.windowNumber)] as CFArray, [NSNumber(value: space)] as CFArray)
    }
}
