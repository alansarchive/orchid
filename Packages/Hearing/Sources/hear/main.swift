import AVFoundation
import Hearing

let folder = URL(fileURLWithPath: CommandLine.arguments[1]), sound = URL(fileURLWithPath: CommandLine.arguments[2])
let clock = ContinuousClock(), ears = Ears(folder: folder)
print("load", try await clock.measure { try await ears.load() })
let f = try AVAudioFile(forReading: sound, commonFormat: .pcmFormatFloat32, interleaved: false)
let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
try f.read(into: b)
guard f.processingFormat.sampleRate == Double(Ears.rate), let c = b.floatChannelData else { fatalError("needs 16 kHz") }
let all = Array(UnsafeBufferPointer(start: c[0], count: Int(b.frameLength)))
for seconds in [2, 5, 14, all.count / Ears.rate + 1] {
    var text = ""
    let took = try await clock.measure { text = try await ears.hear(Array(all.prefix(seconds * Ears.rate))) }
    print("\(seconds) s in \(took): \(text)")
}
