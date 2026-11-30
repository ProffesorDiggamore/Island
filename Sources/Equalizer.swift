import AppKit
import SwiftUI

/// Layer-backed bars driven by the view's own display link at 60 fps.
/// Per frame: read 6 floats, frame-rate-independent attack/release smoothing,
/// set 6 layer frames with implicit animations off. No SwiftUI invalidation, no drawing.
final class EqualizerNSView: NSView {
    var spectrum: AudioSpectrum?
    var active = false { didSet { if active { link?.isPaused = false } } }
    var color: NSColor = .white { didSet { applyColor() } }

    private let barWidth: CGFloat
    private let spacing: CGFloat
    private var bars: [CALayer] = []
    private var shown = [Float](repeating: 0, count: AudioSpectrum.bandCount)
    private var link: CADisplayLink?
    private var lastTime: CFTimeInterval = 0

    init(barWidth: CGFloat, spacing: CGFloat) {
        self.barWidth = barWidth
        self.spacing = spacing
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        for _ in 0..<AudioSpectrum.bandCount {
            let bar = CALayer()
            bar.cornerRadius = barWidth / 2
            bar.cornerCurve = .continuous
            bar.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "backgroundColor": NSNull()]
            layer?.addSublayer(bar)
            bars.append(bar)
        }
        applyColor()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { return }
        let l = displayLink(target: self, selector: #selector(tick(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
        l.add(to: .main, forMode: .common)
        link = l
        lastTime = 0
    }

    override func layout() {
        super.layout()
        render()
    }

    private func applyColor() {
        let cg = color.cgColor
        for bar in bars { bar.backgroundColor = cg }
    }

    @objc private func tick(_ l: CADisplayLink) {
        let now = l.targetTimestamp
        let dt = Float(lastTime == 0 ? 1.0 / 60 : min(max(now - lastTime, 0), 0.1))
        lastTime = now
        let attack = 1 - expf(-dt / 0.035)
        let release = 1 - expf(-dt / 0.16)
        var settled = true
        for i in 0..<shown.count {
            let target = active ? (spectrum?.levels[i] ?? 0) : 0
            let k = target > shown[i] ? attack : release
            shown[i] += (target - shown[i]) * k
            if shown[i] > 0.002 || target > 0 { settled = false }
        }
        render()
        if settled && !active { l.isPaused = true }
    }

    private func render() {
        let h = bounds.height
        let minH = barWidth
        let total = CGFloat(bars.count) * barWidth + CGFloat(bars.count - 1) * spacing
        var x = (bounds.width - total) / 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, bar) in bars.enumerated() {
            let v = CGFloat(shown[i])
            let bh = minH + (h - minH) * v
            bar.frame = CGRect(x: x, y: (h - bh) / 2, width: barWidth, height: bh)
            x += barWidth + spacing
        }
        CATransaction.commit()
    }
}

struct EqualizerBars: NSViewRepresentable {
    let spectrum: AudioSpectrum
    var active: Bool
    var color: NSColor
    var barWidth: CGFloat = 2.6
    var spacing: CGFloat = 1.9

    func makeNSView(context: Context) -> EqualizerNSView {
        let v = EqualizerNSView(barWidth: barWidth, spacing: spacing)
        v.spectrum = spectrum
        return v
    }

    func updateNSView(_ v: EqualizerNSView, context: Context) {
        v.active = active
        if v.color != color { v.color = color }
    }
}
