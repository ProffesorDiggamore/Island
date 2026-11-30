import AppKit
import Combine
import ServiceManagement
import SwiftUI

final class IslandPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        isMovable = false
        hidesOnDeactivate = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = true
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Clicks land on the first try even though the panel never activates the app.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let spectrum = AudioSpectrum()
    private let camera = CameraMirror()
    private let nowPlaying = NowPlayingService()
    private let prefs = Preferences.shared
    private lazy var model = IslandModel(spectrum: spectrum, camera: camera)
    private lazy var settings = SettingsController(model: model)
    private var panel: IslandPanel!
    private var pinnedSpace: PinnedSpace?
    private var screen: NSScreen?
    private var monitors: [Any] = []
    private var bag: Set<AnyCancellable> = []
    private var hovering = false
    private var holdOpen = false
    private var expandWork: DispatchWorkItem?
    private var collapseWork: DispatchWorkItem?
    private var hideActivityWork: DispatchWorkItem?
    private var spectrumStopWork: DispatchWorkItem?
    private var lastPID: pid_t = -1
    private let panelSize = CGSize(width: 900, height: 360)

    func applicationDidFinishLaunching(_ note: Notification) {
        model.actions = IslandActions(
            toggleMirror: { [weak self] in self?.toggleMirror() },
            expand: { [weak self] in self?.expand() },
            openSettings: { [weak self] in self?.settings.show() },
            command: { [weak self] in self?.send($0) },
            seek: { [weak self] in self?.seek($0) },
            openSource: { [weak self] in self?.openSource() },
            setLaunchAtLogin: { [weak self] in self?.setLaunchAtLogin($0) },
            quit: { NSApp.terminate(nil) }
        )
        model.launchAtLogin = SMAppService.mainApp.status == .enabled

        panel = IslandPanel()
        let host = FirstMouseHostingView(rootView: IslandRoot(model: model))
        host.sizingOptions = []
        panel.contentView = host
        layoutPanel()
        panel.orderFrontRegardless()
        // Own WindowServer space above everything: three-finger swipes and Mission Control can't move it.
        pinnedSpace = PinnedSpace()
        pinnedSpace?.pin(panel)

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.layoutPanel() }

        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in self?.trackMouse() }) {
            monitors.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.trackMouse(); return e }) {
            monitors.append(l)
        }

        // Any settings change re-evaluates what the island should show.
        prefs.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.refreshActivity()
                if self.screenChoice() !== self.screen { self.layoutPanel() }
                self.checkFullScreen()
            }
            .store(in: &bag)

        // Full-screen detection runs only on Space / app switches — no polling.
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self?.checkFullScreen() }
            }
        }

        nowPlaying.onUpdate = { [weak self] info, art, accent in self?.apply(info, art, accent) }
        nowPlaying.start()
        _ = Haptics.shared // open the trackpad actuator now, not on the first hover

        // Dev hook for screenshots: opens the island 1.5 s after launch and holds it open.
        if ProcessInfo.processInfo.environment["ISLAND_PREVIEW"] == "expanded" {
            holdOpen = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.expand() }
        }
    }

    /// Double-clicking Island in /Applications while it's running opens Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        settings.show()
        return false
    }

    func applicationWillTerminate(_ note: Notification) {
        nowPlaying.stop()
        spectrum.stop()
        camera.stop()
    }

    // MARK: Geometry

    /// Built-in (notched) display, or the primary display with the menu bar.
    private func screenChoice() -> NSScreen? {
        let primary = NSScreen.screens.first
        if prefs.display == .main { return primary }
        return NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? primary
    }

    private func layoutPanel() {
        guard let s = screenChoice() else { return }
        screen = s
        if s.safeAreaInsets.top > 0, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
            model.notch = CGSize(width: s.frame.width - l.width - r.width, height: s.safeAreaInsets.top)
            model.hasNotch = true
        } else {
            let bar = s.frame.maxY - s.visibleFrame.maxY
            model.notch = CGSize(width: 190, height: max(bar, 24))
            model.hasNotch = false
        }
        panel.setFrame(NSRect(x: s.frame.midX - panelSize.width / 2, y: s.frame.maxY - panelSize.height,
                              width: panelSize.width, height: panelSize.height), display: true)
    }

    private func hitRect() -> NSRect {
        guard let s = screen else { return .zero }
        let size = model.size(for: model.mode)
        let open = model.expanded
        let padX: CGFloat = open ? 8 : 14
        let padY: CGFloat = open ? 8 : 4
        return NSRect(x: s.frame.midX - size.width / 2 - padX, y: s.frame.maxY - size.height - padY,
                      width: size.width + 2 * padX, height: size.height + padY + 2)
    }

    // MARK: Hover / click → expand, leave → collapse

    // MARK: Full screen

    private var hiddenForFullScreen = false

    /// A layer-0 window from the frontmost app covering the whole island screen = full screen.
    private func checkFullScreen() {
        var hide = false
        if prefs.hideInFullScreen, let s = screen, let app = NSWorkspace.shared.frontmostApplication,
           app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            let primaryHeight = NSScreen.screens.first?.frame.height ?? s.frame.height
            let target = CGRect(x: s.frame.minX, y: primaryHeight - s.frame.maxY, width: s.frame.width, height: s.frame.height)
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] ?? []
            hide = windows.contains { w in
                guard (w[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier,
                      (w[kCGWindowLayer as String] as? Int) == 0,
                      let b = w[kCGWindowBounds as String] as! CFDictionary?,
                      let r = CGRect(dictionaryRepresentation: b) else { return false }
                return r == target
            }
        }
        guard hide != hiddenForFullScreen else { return }
        hiddenForFullScreen = hide
        if hide { model.expanded = false; panel.ignoresMouseEvents = true }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            panel.animator().alphaValue = hide ? 0 : 1
        }
    }

    private func trackMouse() {
        guard !hiddenForFullScreen else { return }
        let inside = hitRect().contains(NSEvent.mouseLocation)
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        guard inside != hovering else { return }
        hovering = inside
        if inside {
            collapseWork?.cancel()
            guard !model.expanded, prefs.openMode == .hover else { return }
            let w = DispatchWorkItem { [weak self] in
                guard let self, self.hovering else { return }
                self.expand()
            }
            expandWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + prefs.openDelay, execute: w)
        } else {
            expandWork?.cancel()
            let w = DispatchWorkItem { [weak self] in
                guard let self, !self.hovering, !self.holdOpen, self.model.expanded else { return }
                self.model.expanded = false
                Haptics.shared.play(.close)
                if self.model.mirror { self.model.mirror = false; self.camera.stop() }
                self.updateSpectrum()
            }
            collapseWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + prefs.closeDelay, execute: w)
        }
    }

    private func expand() {
        guard !model.expanded, !hiddenForFullScreen else { return }
        if !prefs.openWhenIdle && !model.media.hasContent { return }
        model.expanded = true
        Haptics.shared.play(.open)
        updateSpectrum()
    }

    // MARK: Now playing

    private func apply(_ info: NowPlaying, _ art: NSImage?, _ accent: NSColor?) {
        if info.artKey.isEmpty || !info.hasContent {
            if model.artwork != nil { model.artwork = nil; model.accent = .white }
        } else if let art {
            model.artwork = art
            model.accent = accent ?? .white
        }
        if info != model.media { model.media = info }
        if info.pid != lastPID {
            lastPID = info.pid
            model.sourceIcon = sourceApp(info.pid)?.icon
        }
        refreshActivity()
    }

    /// Decides whether the compact music pill shows, honoring Settings.
    private func refreshActivity() {
        let info = model.media
        if !prefs.showMusic || !info.hasContent {
            cancelHide()
            if model.showActivity { model.showActivity = false }
        } else if info.playing {
            cancelHide()
            if !model.showActivity { model.showActivity = true }
        } else if model.showActivity, hideActivityWork == nil, prefs.linger >= 0 {
            let w = DispatchWorkItem { [weak self] in
                self?.hideActivityWork = nil
                if self?.model.media.playing == false { self?.model.showActivity = false }
                self?.updateSpectrum()
            }
            hideActivityWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + prefs.linger, execute: w)
        }
        updateSpectrum()
    }

    private func cancelHide() {
        hideActivityWork?.cancel()
        hideActivityWork = nil
    }

    /// The tap only exists while playing music is on screen — zero audio cost otherwise.
    private func updateSpectrum() {
        let visible = model.showActivity || model.expanded
        if model.media.hasContent && model.media.playing && visible {
            spectrumStopWork?.cancel()
            spectrumStopWork = nil
            spectrum.start()
        } else if spectrumStopWork == nil {
            let w = DispatchWorkItem { [weak self] in self?.spectrum.stop(); self?.spectrumStopWork = nil }
            spectrumStopWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: w)
        }
    }

    private func send(_ cmd: MediaCommand) {
        Haptics.shared.play(.button)
        if cmd == .toggle {
            // Respond instantly; the next MediaRemote report confirms.
            var m = model.media
            m.elapsed = m.currentElapsed()
            m.timestamp = Date()
            m.playing.toggle()
            model.media = m
            refreshActivity()
        }
        nowPlaying.send(cmd)
    }

    private func seek(_ t: Double) {
        var m = model.media
        m.elapsed = t
        m.timestamp = Date()
        model.media = m
        nowPlaying.seek(to: t)
    }

    private func sourceApp(_ pid: pid_t) -> NSRunningApplication? {
        guard pid > 0, let app = NSRunningApplication(processIdentifier: pid) else { return nil }
        if app.activationPolicy == .regular { return app }
        // Helper process (e.g. a browser's media helper): resolve to the app that contains it.
        if let path = app.bundleURL?.path,
           let parent = NSWorkspace.shared.runningApplications.first(where: {
               $0.activationPolicy == .regular && ($0.bundleURL.map { path.hasPrefix($0.path + "/") } ?? false)
           }) { return parent }
        return app
    }

    private func openSource() {
        sourceApp(model.media.pid)?.activate()
    }

    // MARK: Mirror

    private func toggleMirror() {
        Haptics.shared.play(.button)
        if model.mirror {
            model.mirror = false
            camera.stop()
            return
        }
        holdOpen = true
        camera.requestAccess { [weak self] granted in
            guard let self else { return }
            self.holdOpen = false
            self.model.cameraDenied = !granted
            self.model.expanded = true
            self.model.mirror = true
            if granted { self.camera.start() }
            self.trackMouse()
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Island: launch at login failed: \(error)")
        }
        model.launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
