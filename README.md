# Orchid

A native Mac calendar app. Needs macOS 26 or later, and Xcode 26 or later to build.

Two apps come out of this project:

- **Orchid Beta** (scheme "Orchid Beta"): new features go here first. Own icon, own data.
- **Orchid** (scheme "Orchid"): the final app.

Each keeps its data in `~/Library/Application Support/<bundle id>/orchid.json`, so they never share any.

## Layout

- `Orchid/App`: the window, the shared state (`AppModel`), saved data and settings
- `Orchid/Calendar`: the week, day and month views, and where events come from (`CalendarSource`)
- `Orchid/Panels`: tasks and event details on the right
- `Orchid/Present`: the full-screen "what's on now" view

The font is Hanken Grotesk (SIL Open Font License). The forest film is Pexels clip 19831281 by Joshua Woroniecki.
