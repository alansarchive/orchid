import Foundation

/// What Orion may use. Only tools on this list work. Your apps' tools were each picked because they read and change nothing;
/// Orchid's own can draft, and only your yes makes a draft real.
enum OrionTools {
    /// Claude's own. No files, no commands, and no opening of web pages, so nothing it read can be sent anywhere that way.
    static let own = ["WebSearch", "ToolSearch"]

    private static let apps: [(app: String, prefix: String, tools: [String])] = [
        ("Gmail", "Gmail", ["search_threads", "get_thread", "get_message", "list_labels", "list_drafts", "get_draft"]),
        ("Google Drive", "Google_Drive", ["search_files", "read_file_content", "get_file_metadata", "list_recent_files", "list_shared_drives"]),
        ("Granola", "Granola", ["search_meetings", "get_meetings", "search_transcripts", "get_meeting_transcript", "list_meeting_folders", "get_agent_brief"]),
        ("Dex", "Dex", ["search_contacts", "filter_contacts", "list_contacts", "get_contact", "list_companies", "get_company", "get_company_activity", "list_notes", "get_note", "list_reminders", "get_reminder",
                        "list_upcoming_reminders_and_birthdays", "list_groups", "list_group_contacts", "list_tags", "list_calendar_events", "get_calendar_event", "list_attention_items", "get_attention_item_thread", "search_emails"].map { "dex_" + $0 }),
        ("Craft", "Craft", ["craft_read"]),
    ]
    static let allowed: [String] = own + OrionHands.names.map { "mcp__\(OrionHands.server)__\($0)" } + apps.flatMap { a in a.tools.map { "mcp__claude_ai_\(a.prefix)__\($0)" } }

    /// Every other tool Claude has shown so far. Those are taken away by name as well, so it doesn't even see them.
    static var blocked: [String] { DemoCalendarSource.isOn ? [] : UserDefaults.standard.stringArray(forKey: "orionBlocked") ?? [] }
    /// The apps it can read right now, for the Context page.
    static let appNames = apps.map(\.app)
    static func connected(_ tools: [String]) -> [String] { apps.filter { a in tools.contains { $0.hasPrefix("mcp__claude_ai_\(a.prefix)__") } }.map(\.app) }
    /// True when there was one it hadn't seen before.
    static func saw(_ tools: [String]) -> Bool {
        guard !DemoCalendarSource.isOn else { return false }
        let known = Set(blocked), more = Set(tools).subtracting(allowed).subtracting(known)
        if !more.isEmpty { UserDefaults.standard.set(known.union(more).sorted(), forKey: "orionBlocked") }
        return !more.isEmpty
    }

    /// What it's doing, in words.
    static func words(_ tool: String) -> String {
        if tool.hasPrefix("mcp__\(OrionHands.server)__beeper") { return "Reading Beeper" }
        if tool.hasPrefix("mcp__\(OrionHands.server)__") { return tool.hasSuffix("calendar") ? "Looking at your calendar" : tool.hasSuffix("tasks") ? "Looking at your tasks" : tool.hasSuffix("changes") ? "Drafting" : tool.hasSuffix("read_memory") || tool.hasSuffix("search_memory") ? "Looking in its notes" : tool.hasSuffix("memory") ? "Writing it down" : tool.hasSuffix("save_file") ? "Writing a file" : tool.contains("file") ? "Looking in its files" : tool.hasSuffix("chats") ? "Looking through earlier chats" : "Ticking it" }
        if tool == "WebSearch" || tool == "web_search" { return "Searching the web" }
        if let a = apps.first(where: { tool.hasPrefix("mcp__claude_ai_\($0.prefix)__") }) { return "Reading \(a.app)" }
        return "Looking things up"
    }
}
