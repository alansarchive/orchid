import FluidAudio
import Foundation

/// Words from sound, on this Mac. Nothing you say leaves it.
public actor Ears {
    private let folder: URL
    private var model: UnifiedAsrManager?
    /// 16,000 of these a second, one channel.
    public static let rate = 16_000

    public init(folder: URL) { self.folder = folder }

    /// Written once everything is here and has worked.
    private static func mark(_ folder: URL) -> URL { folder.appendingPathComponent("ready-1") }
    public static func isKept(in folder: URL) -> Bool { FileManager.default.fileExists(atPath: mark(folder).path) }

    /// Fetches the model the first time, and gets it ready. `tell` hears how far along the download is, from 0 to 1.
    public func load(_ tell: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        guard model == nil else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let m = UnifiedAsrManager()
        try await m.loadModels(to: folder, progressHandler: { tell($0.fractionCompleted) })
        // The first words are slow until it has run once.
        _ = try await m.transcribe([Float](repeating: 0, count: Self.rate))
        if model == nil { model = m }
        try Data().write(to: Self.mark(folder))
    }
    /// One piece at a time.
    public func hear(_ samples: [Float]) async throws -> String {
        guard let model, samples.count > Self.rate / 5 else { return "" }
        return try await model.transcribe(samples).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// Gives its memory back.
    public func rest() { model = nil }
}
