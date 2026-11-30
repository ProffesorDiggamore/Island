import AppKit
import SwiftUI

// MARK: - Shape

/// The notch silhouette: flat top, concave flared top corners, rounded bottom.
struct NotchShape: Shape {
    var top: CGFloat
    var bottom: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(top, bottom) }
        set { top = newValue.first; bottom = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        let t = min(top, r.width / 4)
        let b = max(0, min(bottom, r.height - t, (r.width - 2 * t) / 2))
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + t, y: r.minY + t), control: CGPoint(x: r.minX + t, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + t, y: r.maxY - b))
        p.addQuadCurve(to: CGPoint(x: r.minX + t + b, y: r.maxY), control: CGPoint(x: r.minX + t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t - b, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - t, y: r.maxY - b), control: CGPoint(x: r.maxX - t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t, y: r.minY + t))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - t, y: r.minY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Motion
//
// History of what made the island feel off, and the rule that replaced it:
//  1. Content was laid out at the *animating* size, so text re-truncated every frame.
//     → Content is laid out once at its final size; the growing shape reveals it (clip).
//  2. Closing used an under-damped spring, so the island shrank smaller than the
//     hardware notch for a few frames and exposed its edges.
//     → Shrinking is always critically damped and settles exactly on the notch.
//  3. matchedGeometryEffect + blurReplace + clipping fought each other (double images).
//     → No matched geometry across the clip.
//  4. v1.0 faded content in on a fixed 70 ms timer. The timer didn't know where the
//     spring was, so content showed up before the box had grown around it.
//     → Content reveal is driven by the box's *live* size (IslandSurface publishes it
//       every frame): invisible until the box is ~60% of the way, fully in only as it
//       arrives. It can never get ahead of the box, at any animation speed.
//  5. Shadow radius animated 0 → 22, re-blurring every frame.
//     → Fixed radius; opacity follows the live height.
enum IslandMotion {
    static func grow(_ m: Preferences.Motion) -> Animation {
        switch m {
        case .bouncy: return .spring(response: 0.48, dampingFraction: 0.72)
        case .smooth: return .spring(response: 0.44, dampingFraction: 0.88)
        case .snappy: return .spring(response: 0.3, dampingFraction: 0.86)
        }
    }

    static func shrink(_ m: Preferences.Motion) -> Animation {
        .spring(response: m == .snappy ? 0.26 : 0.34, dampingFraction: 1.0)
    }

    /// Leaving content gets out of the way before the box closes on it.
    static let contentOut = Animation.easeIn(duration: 0.08)
}

private struct LiveSizeKey: EnvironmentKey { static let defaultValue = CGSize.zero }

extension EnvironmentValues {
    /// The island's on-screen size this frame (mid-animation, not the target).
    var islandLiveSize: CGSize {
        get { self[LiveSizeKey.self] }
        set { self[LiveSizeKey.self] = newValue }
    }
}

/// Fades content in as the box grows from `base` toward `need`, using the live size.
private struct Reveal: ViewModifier {
    let need: CGSize
    let base: CGSize
    @Environment(\.islandLiveSize) private var live

    func body(content: Content) -> some View {
        var p: CGFloat = 1
        if need.width - base.width > 1 { p = min(p, (live.width - base.width) / (need.width - base.width)) }
        if need.height - base.height > 1 { p = min(p, (live.height - base.height) / (need.height - base.height)) }
        let t = min(max((p - 0.6) / 0.36, 0), 1)
        let o = t * t * (3 - 2 * t)
        return content
            .opacity(o)
            .blur(radius: o < 1 ? (1 - o) * 4 : 0)
            .scaleEffect(0.97 + 0.03 * o, anchor: .top)
    }
}

extension View {
    func reveal(need: CGSize, from base: CGSize) -> some View { modifier(Reveal(need: need, base: base)) }
}

extension AnyTransition {
    /// Entry is handled by `reveal`; exit is quick so content never outlives its box.
    static var island: AnyTransition {
        .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.16)),
                    removal: .opacity.animation(IslandMotion.contentOut))
    }
}

/// The black notch surface. Animatable, so SwiftUI hands it every intermediate size;
/// it draws the shape at that size and publishes it to the content for `reveal`.
struct IslandSurface<Content: View>: View, Animatable {
    var size: CGSize
    var top: CGFloat
    var bottom: CGFloat
    let restHeight: CGFloat
    let content: Content

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(AnimatablePair(size.width, size.height), AnimatablePair(top, bottom)) }
        set {
            size = CGSize(width: newValue.first.first, height: newValue.first.second)
            top = newValue.second.first
            bottom = newValue.second.second
        }
    }

    var body: some View {
        let shape = NotchShape(top: top, bottom: bottom)
        let depth = min(max((size.height - restHeight) / 50, 0), 1)
        ZStack(alignment: .top) {
            shape
                .fill(Color.black)
                .shadow(color: .black.opacity(0.4 * depth), radius: 14, y: 6)
            content
                .frame(width: size.width, height: size.height, alignment: .top)
                .clipShape(shape)
        }
        .frame(width: max(size.width, 0), height: max(size.height, 0))
        .contentShape(shape)
        .environment(\.islandLiveSize, size)
    }
}

// MARK: - Root

struct IslandRoot: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var prefs = Preferences.shared
    @State private var previousMode: IslandMode = .idle

    var body: some View {
        let mode = model.mode
        let size = model.size(for: mode)
        let before = model.size(for: previousMode)
        let growing = size.width * size.height >= before.width * before.height
        let r = model.radii(for: mode)
        let open = mode == .expanded || mode == .mirror

        IslandSurface(size: size, top: r.top, bottom: r.bottom, restHeight: model.notch.height,
                      content: content(mode))
            .gesture(TapGesture().onEnded { model.actions.expand() }, including: open ? .subviews : .all)
            .contextMenu {
                Button("Settings…") { model.actions.openSettings() }
                Toggle("Launch at Login", isOn: Binding(get: { model.launchAtLogin },
                                                         set: { model.actions.setLaunchAtLogin($0) }))
                Divider()
                Button("Quit Island") { model.actions.quit() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .animation(growing ? IslandMotion.grow(prefs.motion) : IslandMotion.shrink(prefs.motion), value: mode)
            .animation(IslandMotion.shrink(prefs.motion), value: model.media.hasContent)
            .animation(IslandMotion.grow(prefs.motion), value: prefs.islandSize)
            .onChange(of: mode) { _, new in previousMode = new }
            .environment(\.colorScheme, .dark)
    }

    /// Each layer has a fixed, final-size frame so nothing reflows while the shape animates.
    @ViewBuilder
    private func content(_ mode: IslandMode) -> some View {
        let idle = model.size(for: .idle)
        switch mode {
        case .idle:
            Color.clear
        case .activity:
            CompactActivity(model: model)
                .frame(width: model.size(for: .activity).width)
                .reveal(need: model.size(for: .activity), from: idle)
                .transition(.island)
        case .expanded, .mirror:
            ExpandedIsland(model: model)
                .frame(width: model.expandedWidth, alignment: .top)
                .reveal(need: model.size(for: .expanded), from: idle)
                .transition(.island)
        }
    }
}

// MARK: - Compact (music playing, collapsed)

struct CompactActivity: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var prefs = Preferences.shared

    var body: some View {
        let h = model.notch.height
        let slot = model.activitySlot
        let inset = model.radii(for: .activity).top
        HStack(spacing: 0) {
            Artwork(image: model.artwork, size: h - 12, radius: 5)
                .frame(width: slot)
            Spacer(minLength: model.notch.width)
            EqualizerBars(spectrum: model.spectrum, active: model.media.playing, color: model.eqColor)
                .frame(width: 22, height: h * 0.42)
                .frame(width: slot)
        }
        .padding(.horizontal, inset)
        .frame(height: h)
    }
}

// MARK: - Expanded

struct ExpandedIsland: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        let inset = model.radii(for: .expanded).top
        VStack(spacing: 0) {
            TopBand(model: model)
                .frame(height: model.notch.height)
                .padding(.horizontal, inset + 14)
            ZStack(alignment: .top) {
                if model.mirror {
                    MirrorPane(model: model)
                        .reveal(need: model.size(for: .mirror), from: model.size(for: .expanded))
                        .transition(.island)
                } else if model.media.hasContent {
                    MediaPane(model: model).transition(.island)
                } else {
                    IdlePane().transition(.island)
                }
            }
            .padding(.horizontal, inset + 14)
            .padding(.top, 4)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
    }
}

struct TopBand: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var prefs = Preferences.shared

    var body: some View {
        HStack(spacing: 6) {
            if model.mirror {
                Text("Mirror")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
            } else if prefs.showSourceIcon, let icon = model.sourceIcon, model.media.hasContent {
                Image(nsImage: icon).resizable().frame(width: 17, height: 17)
            }
            Spacer(minLength: model.notch.width + 16)
            if prefs.showCamera {
                IconButton(symbol: model.mirror ? "xmark" : "camera.fill", font: 13) {
                    model.actions.toggleMirror()
                }
                .help(model.mirror ? "Close Mirror" : "Mirror")
            }
        }
    }
}

struct MediaPane: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var prefs = Preferences.shared

    var body: some View {
        let m = model.media
        // One wide row: artwork · title + progress · transport.
        HStack(spacing: 14) {
            Button { model.actions.openSource() } label: {
                Artwork(image: model.artwork, size: 54, radius: 12)
            }
            .buttonStyle(PressStyle(scale: 0.94))
            .help("Open source app")

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(m.title)
                            .font(.system(size: 14, weight: .semibold))
                            .tracking(-0.2)
                        Text(m.artist.isEmpty ? m.album : m.artist)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                    EqualizerBars(spectrum: model.spectrum, active: m.playing,
                                  color: model.eqColor,
                                  barWidth: 3, spacing: 2.2)
                        .frame(width: 30, height: 20)
                }
                ProgressRow(model: model)
            }

            HStack(spacing: 4) {
                CircleButton(symbol: "backward.fill", size: 34, font: 14) { model.actions.command(.previous) }
                CircleButton(symbol: m.playing ? "pause.fill" : "play.fill", size: 40, font: 20) {
                    model.actions.command(.toggle)
                }
                CircleButton(symbol: "forward.fill", size: 34, font: 14) { model.actions.command(.next) }
            }
        }
    }
}

struct ProgressRow: View {
    @ObservedObject var model: IslandModel
    @State private var scrub: Double?
    @State private var hovering = false

    var body: some View {
        let m = model.media
        TimelineView(.periodic(from: .now, by: m.playing && scrub == nil ? 0.25 : 3600)) { ctx in
            let duration = max(m.duration, 0)
            let elapsed = scrub ?? m.currentElapsed(at: ctx.date)
            let fraction = duration > 0 ? min(max(elapsed / duration, 0), 1) : 0
            HStack(spacing: 8) {
                Text(Self.format(elapsed))
                    .frame(width: 36, alignment: .trailing)
                GeometryReader { geo in
                    let active = hovering || scrub != nil
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.18))
                        Capsule().fill(.white.opacity(active ? 1 : 0.85))
                            .frame(width: max(0, geo.size.width * fraction))
                    }
                    .frame(height: active ? 7 : 4)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                        guard duration > 0 else { return }
                        scrub = min(max(v.location.x / geo.size.width, 0), 1) * duration
                    }.onEnded { _ in
                        if let s = scrub { model.actions.seek(s) }
                        scrub = nil
                    })
                    .animation(.spring(response: 0.25, dampingFraction: 1), value: active)
                }
                .frame(height: 14)
                .onHover { hovering = $0 }
                Text("-" + Self.format(max(0, duration - elapsed)))
                    .frame(width: 40, alignment: .leading)
            }
            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.5))
            .opacity(duration > 0 ? 1 : 0)
        }
    }

    static func format(_ t: Double) -> String {
        guard t.isFinite else { return "0:00" }
        let s = Int(t.rounded(.down))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}

struct IdlePane: View {
    var body: some View {
        TimelineView(.everyMinute) { ctx in
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(ctx.date.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                    Text(ctx.date.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                        .tracking(-0.6)
                }
                Spacer()
                Label("Nothing Playing", systemImage: "music.note")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
    }
}

struct MirrorPane: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var prefs = Preferences.shared

    var body: some View {
        ZStack {
            if model.cameraDenied {
                VStack(spacing: 6) {
                    Image(systemName: "video.slash.fill").font(.system(size: 22))
                    Text("Camera access is off").font(.system(size: 13, weight: .semibold))
                    Text("System Settings ▸ Privacy & Security ▸ Camera")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white.opacity(0.06))
            } else {
                CameraPreview(session: model.camera.session, mirrored: prefs.mirrorCamera)
            }
        }
        .frame(height: model.mirrorHeight)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

// MARK: - Pieces

struct Artwork: View {
    let image: NSImage?
    let size: CGFloat
    let radius: CGFloat

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Color.white.opacity(0.1)
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.42, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

struct CircleButton: View {
    let symbol: String
    var size: CGFloat = 32
    var font: CGFloat = 14
    var tint: Color = .clear
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: font, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .background(Circle().fill(hover ? Color.white.opacity(0.16) : tint))
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
    }
}

/// Feedback on press-down (not release), springy and interruptible.
struct PressStyle: ButtonStyle {
    var scale: CGFloat = 0.86
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.9), value: configuration.isPressed)
    }
}

/// Glyph-only button: no plate behind it. Brightens on hover, dips on press.
struct IconButton: View {
    let symbol: String
    var font: CGFloat = 13
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: font, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(.white.opacity(hover ? 1 : 0.7))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.82))
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
    }
}
