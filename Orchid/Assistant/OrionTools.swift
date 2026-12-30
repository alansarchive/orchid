import Foundation

/// What Orion may use. Only tools on this list work: each one was picked because it reads and changes nothing.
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
    static let allowed: [String] = own + apps.flatMap { a in a.tools.map { "mcp__claude_ai_\(a.prefix)__\($0)" } }

    /// Every other tool Claude has shown so far. Those are taken away by name as well, so it doesn't even see them.
    static var blocked: [String] { DemoCalendarSource.isOn ? [] : UserDefaults.standard.stringArray(forKey: "orionBlocked") ?? [] }
    static func saw(_ tools: [String]) {
        guard !DemoCalendarSource.isOn else { return }
        let known = Set(blocked), more = Set(tools).subtracting(allowed).subtracting(known)
        if !more.isEmpty { UserDefaults.standard.set(known.union(more).sorted(), forKey: "orionBlocked") }
    }

    /// What it's doing, in words.
    static func words(_ tool: String) -> String {
        if tool == "WebSearch" || tool == "web_search" { return "Searching the web" }
        if let a = apps.first(where: { tool.hasPrefix("mcp__claude_ai_\($0.prefix)__") }) { return "Reading \(a.app)" }
        return "Looking things up"
    }
}
