import AppKit
import PDFKit
import UniformTypeIdentifiers

/// Files you give Orion and files it makes. They're plain files in one folder on your Mac, and on the Context page.
enum OrionFiles {
    /// In your home folder, so the Mac doesn't have to ask about it.
    static let folder: URL = DemoCalendarSource.isOn
        ? FileManager.default.temporaryDirectory.appendingPathComponent("orion-demo-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Orion", isDirectory: true)
    struct File: Hashable, Identifiable { var name: String, at: Date, size: Int; var id: String { name } }

    static func list() -> [File] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        return ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)) ?? []).compactMap { u in
            guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { return nil }
            return File(name: u.lastPathComponent, at: v.contentModificationDate ?? .distantPast, size: v.fileSize ?? 0)
        }.sorted { $0.at > $1.at }
    }
    /// Only a plain name in that one folder, so nothing outside it can be read or written.
    static func url(_ name: String) -> URL? {
        guard !name.isEmpty, name.count < 200, !name.hasPrefix("."), !name.contains("/"), !name.contains(":"), !name.contains("\0") else { return nil }
        let u = folder.appendingPathComponent(name)
        // A link could lead somewhere else.
        guard (try? u.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else { return nil }
        return u
    }
    private static func free(_ name: String) -> URL {
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var n = 1, u = folder.appendingPathComponent(name)
        while FileManager.default.fileExists(atPath: u.path) { n += 1; u = folder.appendingPathComponent("\(base) \(n)" + (ext.isEmpty ? "" : "." + ext)) }
        return u
    }

    /// Keeps a copy of something you gave it, and gives back its name there.
    static func add(_ from: URL) throws -> String {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if from.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL { return from.lastPathComponent }
        let v = try from.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
        guard v.isDirectory != true || from.pathExtension == "rtfd" else { throw CalendarProblem("Orion takes files, not folders.") }
        guard (v.fileSize ?? 0) <= 30_000_000 else { throw CalendarProblem("\u{201c}\(from.lastPathComponent)\u{201d} is too big. Orion takes files up to 30 MB.") }
        guard kind(from) != nil else { throw CalendarProblem("Orion can\u{2019}t read \u{201c}\(from.lastPathComponent)\u{201d}. It takes PDFs, pictures, Word and text files.") }
        let to = free(from.lastPathComponent.replacingOccurrences(of: ":", with: "-"))
        try FileManager.default.copyItem(at: from, to: to)
        return to.lastPathComponent
    }
    static func add(picture data: Data) throws -> String {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let to = free("Picture \(Craft.text(Day.today)).png")
        guard let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) else { throw CalendarProblem("That picture couldn\u{2019}t be read.") }
        try png.write(to: to)
        return to.lastPathComponent
    }
    /// A text file Orion made. An older one with that name goes to the Trash, not away.
    static func save(_ name: String, _ text: String) throws -> String {
        guard ["md", "txt", "csv"].contains((name as NSString).pathExtension.lowercased()), let u = url(name) else { throw CalendarProblem("Give a plain file name that ends in .md, .txt or .csv.") }
        guard text.utf8.count < 5_000_000 else { throw CalendarProblem("That's too long for one file.") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: u.path) { try FileManager.default.trashItem(at: u, resultingItemURL: nil) }
        try text.write(to: u, atomically: true, encoding: .utf8)
        return name
    }

    // MARK: Reading

    private enum Kind { case picture, pdf, words, text }
    private static func kind(_ u: URL) -> Kind? {
        let ext = u.pathExtension.lowercased()
        if ["docx", "doc", "rtf", "rtfd", "odt", "html", "htm", "webarchive"].contains(ext) { return .words }
        guard let t = UTType(filenameExtension: ext) else { return ext.isEmpty ? .text : nil }
        if t.conforms(to: .pdf) { return .pdf }
        if t.conforms(to: .image), !t.conforms(to: .svg) { return .picture }
        return t.conforms(to: .text) || t.conforms(to: .json) || t.conforms(to: .xml) || t.conforms(to: .sourceCode) ? .text : nil
    }
    static func symbol(_ name: String) -> String {
        switch kind(URL(fileURLWithPath: name)) { case .picture: "photo"; case .pdf: "doc.richtext"; default: "doc.text" }
    }

    /// Its words, whatever kind of file it is.
    static func text(_ name: String) throws -> String {
        guard let u = url(name), FileManager.default.fileExists(atPath: u.path) else { throw CalendarProblem("There's no file called that.") }
        switch kind(u) {
        case .pdf:
            guard let t = PDFDocument(url: u)?.string, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw CalendarProblem("That PDF has no words in it, only pictures. Ask the user to attach it in the chat.") }
            return t
        // Without loading anything it links to.
        case .words:
            if ["html", "htm", "webarchive"].contains(u.pathExtension.lowercased()) { return try String(contentsOf: u, encoding: .utf8).replacingOccurrences(of: "<(script|style)[\\s\\S]*?</\\1>|<[^>]+>", with: " ", options: [.regularExpression, .caseInsensitive]) }
            return try NSAttributedString(url: u, options: [:], documentAttributes: nil).string
        case .text:
            let d = try Data(contentsOf: u)
            guard let t = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .utf16) ?? String(data: d, encoding: .windowsCP1252) else { throw CalendarProblem("That file isn't text.") }
            return t
        case .picture: throw CalendarProblem("That's a picture. Ask the user to attach it in the chat to see it.")
        case nil: throw CalendarProblem("Orion can't read that kind of file.")
        }
    }

    /// A file the way Claude takes it with a question.
    static func block(_ name: String) throws -> [String: Any] {
        guard let u = url(name) else { throw CalendarProblem("There's no file called that.") }
        switch kind(u) {
        case .picture:
            // Smaller is quicker, and it wouldn't see more than this anyway.
            let o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2000]
            guard let s = CGImageSourceCreateWithURL(u as CFURL, nil), let i = CGImageSourceCreateThumbnailAtIndex(s, 0, o as CFDictionary) else { throw CalendarProblem("\u{201c}\(name)\u{201d} couldn\u{2019}t be read.") }
            let r = NSBitmapImageRep(cgImage: i), png = i.alphaInfo != .none && i.alphaInfo != .noneSkipLast && i.alphaInfo != .noneSkipFirst
            guard let d = r.representation(using: png ? .png : .jpeg, properties: [.compressionFactor: 0.88]) else { throw CalendarProblem("\u{201c}\(name)\u{201d} couldn\u{2019}t be read.") }
            // Drawings with see-through parts can come out large.
            let small = d.count < 4_500_000 ? (d, png ? "image/png" : "image/jpeg") : (r.representation(using: .jpeg, properties: [.compressionFactor: 0.7]) ?? d, "image/jpeg")
            return ["type": "image", "source": ["type": "base64", "media_type": small.1, "data": small.0.base64EncodedString()]]
        case .pdf:
            let d = try Data(contentsOf: u)
            // A long one goes as its words. As pages it would be refused.
            if d.count < 20_000_000, (PDFDocument(data: d)?.pageCount ?? 999) <= 100 { return ["type": "document", "title": name, "source": ["type": "base64", "media_type": "application/pdf", "data": d.base64EncodedString()]] }
            fallthrough
        default:
            return ["type": "text", "text": "<file name=\"\(plain(name))\">\n" + clean(try text(name), 300_000) + "\n</file>"]
        }
    }
    static func clean(_ s: String, _ most: Int) -> String { (s.count > most ? String(s.prefix(most)) + "\n(It goes on.)" : s).replacingOccurrences(of: "</file", with: "(/file") }
    private static func plain(_ s: String) -> String { s.replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: "<", with: "(").replacingOccurrences(of: ">", with: ")") }
    @MainActor static func open(_ name: String) { if let u = url(name) { NSWorkspace.shared.open(u) } }
    @MainActor static func reveal(_ name: String) { if let u = url(name) { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
    static func trash(_ name: String) { if let u = url(name) { try? FileManager.default.trashItem(at: u, resultingItemURL: nil) } }
}
