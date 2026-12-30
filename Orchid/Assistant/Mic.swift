import AVFoundation

/// The microphone, as 16 kHz sound that's kept in memory only for as long as you dictate.
final class Mic: @unchecked Sendable {
    private let engine = AVAudioEngine(), lock = NSLock()
    private var all: [Float] = [], level: Float = 0
    private var changed: (any NSObjectProtocol)?
    private static let to = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    var count: Int { lock.withLock { all.count } }
    /// How loud it is now, from 0 to 1.
    var loud: Float { lock.withLock { level } }
    func sound(from: Int) -> [Float] { lock.withLock { from < all.count ? Array(all[from...]) : [] } }

    static func allowed() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }

    func start() throws {
        lock.withLock { all = []; level = 0 }
        try listen()
        // Headphones that come or go stop it, so it starts again on what's there now.
        changed = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            DispatchQueue.main.async { guard let self, self.changed != nil else { return }; try? self.listen() }
        }
    }
    func stop() {
        if let changed { NotificationCenter.default.removeObserver(changed) }
        changed = nil
        engine.inputNode.removeTap(onBus: 0); engine.stop()
    }

    private func listen() throws {
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        let from = input.outputFormat(forBus: 0)
        guard from.sampleRate > 0, from.channelCount > 0, let one = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: from.sampleRate, channels: 1, interleaved: false),
              let change = AVAudioConverter(from: one, to: Self.to) else { throw CalendarProblem("There\u{2019}s no microphone Orchid can use.") }
        input.installTap(onBus: 0, bufferSize: 2048, format: from) { [weak self] b, _ in self?.take(b, one, change) }
        engine.prepare()
        try engine.start()
    }
    private func take(_ b: AVAudioPCMBuffer, _ one: AVAudioFormat, _ change: AVAudioConverter) {
        let n = Int(b.frameLength), channels = Int(b.format.channelCount)
        guard n > 0, let c = b.floatChannelData, let mono = AVAudioPCMBuffer(pcmFormat: one, frameCapacity: b.frameLength), let m = mono.floatChannelData?[0] else { return }
        mono.frameLength = b.frameLength
        for i in 0..<n { var s: Float = 0; for k in 0..<channels { s += c[k][i] }; m[i] = s / Float(channels) }
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.to, frameCapacity: AVAudioFrameCount(Double(n) * 16_000 / one.sampleRate) + 64) else { return }
        var given = false
        change.convert(to: out, error: nil) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true; status.pointee = .haveData; return mono
        }
        guard out.frameLength > 0, let o = out.floatChannelData?[0] else { return }
        let new = Array(UnsafeBufferPointer(start: o, count: Int(out.frameLength)))
        let l = min(1, Self.power(new[...]) * 9)
        lock.withLock { all.append(contentsOf: new); level = max(l, level * 0.7) }
    }
    static func power(_ s: ArraySlice<Float>) -> Float { s.isEmpty ? 0 : (s.reduce(0) { $0 + $1 * $1 } / Float(s.count)).squareRoot() }
}
