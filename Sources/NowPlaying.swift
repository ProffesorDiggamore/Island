import AppKit

/// Snapshot of the system-wide now-playing session (any app: Music, Spotify, browsers…).
struct NowPlaying: Equatable {
    var title = ""
    var artist = ""
    var album = ""
    var duration: Double = 0
    var elapsed: Double = 0
    var rate: Double = 0
    var timestamp = Date()
    var playing = false
    var pid: pid_t = 0
    var artKey = ""

    var hasContent: Bool { !title.isEmpty }

    /// Elapsed time interpolated from the last report, so progress moves without polling.
    func currentElapsed(at now: Date = Date()) -> Double {
        guard playing else { return elapsed }
        let r = rate == 0 ? 1 : rate
        let t = max(0, elapsed + r * now.timeIntervalSince(timestamp))
        return duration > 0 ? min(t, duration) : t
    }
}

enum MediaCommand: Int { case play = 0, pause = 1, toggle = 2, next = 4, previous = 5 }

/// Runs the MediaRemote adapter inside /usr/bin/perl (Apple-signed, so MediaRemote
/// trusts it on macOS 15.4+) and parses its JSON-line stream.
final class NowPlayingService {
    /// (info, artwork, accent). artwork/accent are non-nil only when new artwork arrived.
    var onUpdate: ((NowPlaying, NSImage?, NSColor?) -> Void)?

    private var process: Process?
    private var input: FileHandle?
    private let parseQueue = DispatchQueue(label: "island.nowplaying", qos: .userInitiated)
    private var stopped = false

    func start() {
        guard let script = Bundle.main.url(forResource: "island-adapter", withExtension: "pl"),
              let lib = Bundle.main.privateFrameworksURL?.appendingPathComponent("libIslandAdapter.dylib")
        else { NSLog("Island: adapter missing from bundle"); return }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [script.path, lib.path]
        let out = Pipe(), inp = Pipe()
        p.standardOutput = out
        p.standardInput = inp
        p.standardError = FileHandle.nullDevice

        var buffer = Data()
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let chunk = h.availableData
            if chunk.isEmpty { h.readabilityHandler = nil; return }
            buffer.append(chunk)
            while let nl = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[buffer.startIndex..<nl])
                buffer.removeSubrange(buffer.startIndex...nl)
                self?.parseQueue.async { self?.parse(line) }
            }
        }
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                guard let self, !self.stopped else { return }
                self.start()
            }
        }
        do {
            try p.run()
            process = p
            input = inp.fileHandleForWriting
        } catch {
            NSLog("Island: failed to launch adapter: \(error)")
        }
    }

    func stop() {
        stopped = true
        try? input?.close()
        process?.terminate()
    }

    func send(_ command: MediaCommand) { write("c \(command.rawValue)\n") }
    func seek(to seconds: Double) { write("s \(seconds)\n") }

    private func write(_ s: String) {
        guard let data = s.data(using: .utf8) else { return }
        try? input?.write(contentsOf: data)
    }

    private func parse(_ line: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        var n = NowPlaying()
        n.title = obj["title"] as? String ?? ""
        n.artist = obj["artist"] as? String ?? ""
        n.album = obj["album"] as? String ?? ""
        n.duration = (obj["duration"] as? NSNumber)?.doubleValue ?? 0
        n.elapsed = (obj["elapsed"] as? NSNumber)?.doubleValue ?? 0
        n.rate = (obj["rate"] as? NSNumber)?.doubleValue ?? 0
        n.playing = (obj["playing"] as? NSNumber)?.boolValue ?? false
        n.pid = (obj["pid"] as? NSNumber)?.int32Value ?? 0
        n.artKey = obj["artKey"] as? String ?? ""
        if let ts = (obj["timestamp"] as? NSNumber)?.doubleValue { n.timestamp = Date(timeIntervalSince1970: ts) }

        var image: NSImage?
        var accent: NSColor?
        if let b64 = obj["artwork"] as? String, let data = Data(base64Encoded: b64), let img = NSImage(data: data) {
            image = img
            accent = ArtworkColor.accent(of: img)
        }
        DispatchQueue.main.async { self.onUpdate?(n, image, accent) }
    }
}

enum ArtworkColor {
    /// Dominant vivid hue of the artwork, lifted so it reads on black (like iOS's waveform tint).
    static func accent(of image: NSImage) -> NSColor {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return .white }
        let w = 16, h = 16
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .white }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        let bins = 12
        var weight = [CGFloat](repeating: 0, count: bins)
        var sum = [(CGFloat, CGFloat, CGFloat)](repeating: (0, 0, 0), count: bins)
        for i in stride(from: 0, to: px.count, by: 4) {
            let r = CGFloat(px[i]) / 255, g = CGFloat(px[i + 1]) / 255, b = CGFloat(px[i + 2]) / 255
            var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0
            NSColor(srgbRed: r, green: g, blue: b, alpha: 1).getHue(&hue, saturation: &sat, brightness: &bri, alpha: nil)
            let wgt = sat * sat * bri
            guard wgt > 0.02 else { continue }
            let k = min(bins - 1, Int(hue * CGFloat(bins)))
            weight[k] += wgt
            sum[k].0 += r * wgt; sum[k].1 += g * wgt; sum[k].2 += b * wgt
        }
        guard let best = weight.indices.max(by: { weight[$0] < weight[$1] }), weight[best] > 0.3 else {
            return NSColor(white: 0.92, alpha: 1) // monochrome artwork
        }
        let c = NSColor(srgbRed: sum[best].0 / weight[best], green: sum[best].1 / weight[best],
                        blue: sum[best].2 / weight[best], alpha: 1)
        var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0
        c.getHue(&hue, saturation: &sat, brightness: &bri, alpha: nil)
        return NSColor(hue: hue, saturation: min(max(sat, 0.45), 0.8), brightness: max(bri, 0.88), alpha: 1)
    }
}
