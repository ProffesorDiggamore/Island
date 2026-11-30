import Accelerate
import AudioToolbox
import CoreAudio
import Foundation

/// Real-time spectrum of everything the Mac is playing, via a Core Audio process tap
/// (macOS 14.2+, "System Audio Recording Only" permission — no screen recording).
/// The IO thread writes `levels`; the display link reads them. Aligned Float stores are
/// atomic on arm64, and a frame mixing two adjacent analyses is visually irrelevant,
/// so the hot path is lock-free and allocation-free.
final class AudioSpectrum {
    static let bandCount = 6
    let levels: UnsafeMutablePointer<Float> = {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: AudioSpectrum.bandCount)
        p.initialize(repeating: 0, count: AudioSpectrum.bandCount)
        return p
    }()

    private let control = DispatchQueue(label: "island.audio.control")
    private let io = DispatchQueue(label: "island.audio.io", qos: .userInteractive)
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var running = false
    private var listening = false

    func start() {
        control.async {
            guard !self.running else { return }
            self.installOutputListener()
            do { try self.build(); self.running = true } catch {
                NSLog("Island: audio tap failed (\(error)). Check System Settings ▸ Privacy ▸ Audio Recording.")
                self.teardown()
            }
        }
    }

    func stop() {
        control.async {
            guard self.running else { return }
            self.teardown()
            self.running = false
        }
    }

    // MARK: Core Audio plumbing

    private func build() throws {
        let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        desc.uuid = UUID()
        desc.name = "Island Spectrum"
        desc.isPrivate = true
        desc.muteBehavior = .unmuted
        var tap = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateProcessTap(desc, &tap), "create tap")
        tapID = tap

        let tapUID = try string(tap, kAudioTapPropertyUID)
        let output: AudioDeviceID = try value(AudioObjectID(kAudioObjectSystemObject),
                                             kAudioHardwarePropertyDefaultOutputDevice, AudioDeviceID(0))
        let outputUID = try string(output, kAudioDevicePropertyDeviceUID)

        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Island Spectrum",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: tapUID]],
        ]
        var agg = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateAggregateDevice(config as CFDictionary, &agg), "create aggregate")
        aggID = agg

        let rate: Float64 = (try? value(agg, kAudioDevicePropertyNominalSampleRate, Float64(0))) ?? 48_000
        let analyzer = SpectrumAnalyzer(sampleRate: Float(rate > 0 ? rate : 48_000), out: levels)
        var proc: AudioDeviceIOProcID?
        try check(AudioDeviceCreateIOProcIDWithBlock(&proc, agg, io) { _, input, _, _, _ in
            analyzer.process(input)
        }, "create io proc")
        procID = proc
        try check(AudioDeviceStart(agg, proc), "start device")
    }

    private func teardown() {
        if aggID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggID, procID)
                AudioDeviceDestroyIOProcID(aggID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil
        aggID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
        for i in 0..<Self.bandCount { levels[i] = 0 }
    }

    /// Headphones plugged in / AirPods connected → rebuild against the new output.
    private func installOutputListener() {
        guard !listening else { return }
        listening = true
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, control) { [weak self] _, _ in
            guard let self, self.running else { return }
            self.teardown()
            do { try self.build() } catch { self.teardown(); self.running = false }
        }
    }

    private struct CAError: Error { let status: OSStatus; let what: String }
    private func check(_ s: OSStatus, _ what: String) throws { if s != noErr { throw CAError(status: s, what: what) } }

    private func address(_ sel: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private func value<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ initial: T) throws -> T {
        var addr = address(sel)
        var v = initial
        var size = UInt32(MemoryLayout<T>.size)
        try check(AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &v), "get \(sel)")
        return v
    }

    private func string(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) throws -> String {
        var addr = address(sel)
        var ref: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        try check(AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &ref), "get string \(sel)")
        guard let s = ref?.takeRetainedValue() else { throw CAError(status: -1, what: "nil string") }
        return s as String
    }
}

/// 1024-point FFT, 50% overlap (~94 analyses/s at 48 kHz), log-spaced bands with
/// per-band auto-gain. Everything is preallocated; `process` never allocates.
final class SpectrumAnalyzer {
    private let n = 1024
    private let log2n: vDSP_Length = 10
    private let hop = 512
    private let maxFrames = 8192
    private let setup: FFTSetup
    private let ring, frame, window, mono, real, imag, power: UnsafeMutablePointer<Float>
    private var split: DSPSplitComplex
    private var ringPos = 0
    private var sinceLast = 0
    private let bands: [(lo: Int, hi: Int, tilt: Float)]
    private let bandRef: UnsafeMutablePointer<Float>
    private var globalRef: Float = -40
    private let dt: Float
    private let out: UnsafeMutablePointer<Float>
    static let debug = ProcessInfo.processInfo.environment["ISLAND_DEBUG"] != nil
    private var debugCount = 0

    init(sampleRate: Float, out: UnsafeMutablePointer<Float>) {
        self.out = out
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        func buf(_ c: Int) -> UnsafeMutablePointer<Float> {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: c); p.initialize(repeating: 0, count: c); return p
        }
        ring = buf(n); frame = buf(n); window = buf(n); mono = buf(maxFrames)
        real = buf(n / 2); imag = buf(n / 2); power = buf(n / 2)
        split = DSPSplitComplex(realp: real, imagp: imag)
        vDSP_hann_window(window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        dt = Float(hop) / sampleRate

        let count = AudioSpectrum.bandCount
        let fLo: Float = 55, fHi: Float = min(14_000, sampleRate * 0.45)
        let binHz = sampleRate / Float(n)
        var b: [(Int, Int, Float)] = []
        var prevHi = 1
        for i in 0..<count {
            let f0 = fLo * powf(fHi / fLo, Float(i) / Float(count))
            let f1 = fLo * powf(fHi / fLo, Float(i + 1) / Float(count))
            let lo = max(prevHi, Int(f0 / binHz))
            let hi = max(lo + 1, min(n / 2, Int(f1 / binHz)))
            prevHi = hi
            // Music falls ~3-5 dB/octave; lift highs so every bar has a life of its own.
            b.append((lo, hi, 3.5 * log2f(sqrtf(f0 * f1) / fLo)))
        }
        bands = b
        bandRef = buf(count)
        bandRef.initialize(repeating: -40, count: count)
    }

    func process(_ input: UnsafePointer<AudioBufferList>) {
        let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        var frames = 0
        var first = true
        for buffer in list {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let ch = Int(max(1, buffer.mNumberChannels))
            let f = min(Int(buffer.mDataByteSize) / (4 * ch), maxFrames)
            if first { frames = f; vDSP_vclr(mono, 1, vDSP_Length(f)); first = false }
            let len = vDSP_Length(min(f, frames))
            for c in 0..<ch { vDSP_vadd(data + c, vDSP_Stride(ch), mono, 1, mono, 1, len) }
        }
        guard frames > 0 else { return }

        var i = 0
        while i < frames {
            let chunk = min(frames - i, n - ringPos)
            (ring + ringPos).update(from: mono + i, count: chunk)
            ringPos = (ringPos + chunk) % n
            i += chunk
            sinceLast += chunk
            if sinceLast >= hop { sinceLast = 0; analyze() }
        }
    }

    private func analyze() {
        let tail = n - ringPos
        frame.update(from: ring + ringPos, count: tail)
        (frame + tail).update(from: ring, count: ringPos)
        vDSP_vmul(frame, 1, window, 1, frame, 1, vDSP_Length(n))
        frame.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) {
            vDSP_ctoz($0, 2, &split, 1, vDSP_Length(n / 2))
        }
        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
        imag[0] = 0 // packed Nyquist
        vDSP_zvmags(&split, 1, power, 1, vDSP_Length(n / 2))

        // Normalise so a 0 dBFS sine reads ≈ 0 dB.
        let norm: Float = 4 / Float(n * n)
        var dbs = (Float(0), Float(0), Float(0), Float(0), Float(0), Float(0))
        var peak: Float = -200
        withUnsafeMutableBytes(of: &dbs) { raw in
            let db = raw.baseAddress!.assumingMemoryBound(to: Float.self)
            for (k, band) in bands.enumerated() {
                var mean: Float = 0
                vDSP_meanv(power + band.lo, 1, &mean, vDSP_Length(band.hi - band.lo))
                db[k] = 10 * log10f(mean * norm + 1e-14) + band.tilt
                peak = max(peak, db[k])
            }

            // Global ref: instant attack, ~6 dB/s release, never below -52 dB so silence stays flat.
            globalRef = max(peak, max(globalRef - 6 * dt, -52))
            let silent = peak < -88
            // Measured on real music: bands swing ~±10 dB around their recent peak, so an
            // 18 dB window maps that swing onto most of the bar's travel.
            let range: Float = 18
            for k in 0..<bands.count {
                bandRef[k] = max(db[k], bandRef[k] - 10 * dt)
                // A band normalises against its own recent peak, but never more than 12 dB
                // above the mix, so a quiet band stays visibly lower instead of being blown up.
                let ref = max(bandRef[k], globalRef - 12)
                let level = min(max((db[k] - (ref - range)) / range, 0), 1)
                out[k] = silent ? 0 : powf(level, 1.25)
            }
            if Self.debug {
                debugCount += 1
                if debugCount % 9 == 0 {
                    var s = "ref \(Int(globalRef)) |"
                    for k in 0..<bands.count { s += String(format: " %6.1f/%.2f", db[k], out[k]) }
                    FileHandle.standardError.write((s + "\n").data(using: .utf8)!)
                }
            }
        }
    }
}
