import SwiftUI

/// A line of dates that belong together, such as deadlines. They're read from months.json beside Orchid's own data, which Orchid never changes.
struct Lane: Codable, Equatable {
    struct Item: Codable, Equatable { var text: String, day: Int, end: Int?, approx: Bool? }
    var name: String, color: String, items: [Item]

    static var demo: [Lane] {
        let t = Day.today
        func item(_ text: String, _ day: Int, _ end: Int? = nil, approx: Bool? = nil) -> Item { Item(text: text, day: t + day, end: end.map { t + $0 }, approx: approx) }
        let terms: [Item] = [item("Break", -11, 5), item("Winter session", 6, 47), item("Spring semester", 50, 166)]
        let drafts: [Item] = [item("First draft", -8), item("Second draft with the notes in it", -1), item("Third draft", 5), item("Final", 27)]
        let due: [Item] = [item("Send the application", 34), item("Second application", 48)]
        let answers: [Item] = [item("First answers", 62, 123), item("Late answers", 90, 183, approx: true)]
        return [Lane(name: "Terms", color: "#8fd3ff", items: terms), Lane(name: "Drafts", color: "#b9f27c", items: drafts), Lane(name: "Deadlines", color: "#ff5c8a", items: due), Lane(name: "Answers", color: "#ffd479", items: answers)]
    }
}

/// The months ahead on one long page: bars are windows, dots are single dates.
struct MonthsAhead: View {
    let model: AppModel
    @State private var at = ScrollPosition()
    @State private var seen = CGRect.zero
    private var zoom: CGFloat { model.ahead.zoom }

    private struct Placed: Identifiable { let id: Int, item: Lane.Item, x: CGFloat, width: CGFloat, row: Int }

    var body: some View {
        let lanes = model.ahead.lanes
        if lanes.isEmpty {
            Text("There are no dates to show here yet.").font(Theme.text(15)).foregroundStyle(Color.mute).padding(EdgeInsets(top: 74, leading: 30, bottom: 0, trailing: 0)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            let days = Self.days(lanes, model.today), months = Self.months(from: days.lowerBound, to: days.upperBound + 10), first = months[0]
            let width: CGFloat = CGFloat(days.upperBound + 45 - first) * zoom
            ScrollView([.horizontal, .vertical]) {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 32)
                    ForEach(lanes, id: \.name) { lane($0, from: first, width: width) }
                    Spacer(minLength: 20)
                }
                .frame(width: width, alignment: .topLeading).frame(minHeight: max(0, seen.height), alignment: .topLeading)
                .background(alignment: .topLeading) {
                    lines(months)
                }
                .overlay(alignment: .topLeading) {
                    now(CGFloat(model.today - first) * zoom)
                }
            }
            .scrollIndicators(.never)
            .scrollPosition($at)
            .onScrollGeometryChange(for: CGRect.self) { CGRect(origin: $0.contentOffset, size: $0.containerSize) } action: { seen = $1 }
            .padding(.top, 62)
            .onAppear { toToday(first) }
            .onChange(of: model.ahead.back) { withAnimation(Still.on ? nil : .smooth(duration: 0.35)) { toToday(first) } }
            // What's in the middle stays there.
            .onChange(of: zoom) { old, new in at.scrollTo(x: max(0, (seen.midX / old) * new - seen.width / 2)) }
            .accessibilityElement(children: .contain).accessibilityLabel("Months")
        }
    }
    private static func days(_ lanes: [Lane], _ today: Int) -> ClosedRange<Int> {
        var low = today, high = today
        for l in lanes { for i in l.items { low = min(low, i.day); high = max(high, i.day, i.end ?? i.day) } }
        return low...high
    }
    private func lines(_ months: [Int]) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(months, id: \.self) { m in
                HStack(alignment: .top, spacing: 6) {
                    Rectangle().fill(Color.line).frame(width: 1)
                    Text(Self.name(m, first: m == months[0])).font(Theme.text(13)).foregroundStyle(Color.mute).fixedSize().padding(.top, 8)
                }
                .offset(x: CGFloat(m - months[0]) * zoom)
            }
        }
    }
    private func now(_ x: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Rectangle().fill(Color(nsColor: Theme.pink)).frame(width: 2)
            Text("Today").font(Theme.text(12, .semibold)).foregroundStyle(Color(nsColor: Theme.pink)).fixedSize().padding(.top, 32)
        }
        .offset(x: x).allowsHitTesting(false)
    }
    private func toToday(_ first: Int) { at.scrollTo(x: max(0, CGFloat(model.today - first) * zoom - 120)) }

    private func lane(_ l: Lane, from first: Int, width: CGFloat) -> some View {
        let all = place(l, first), rows = (all.map(\.row).max() ?? 0) + 1, color = Color(hex: l.color)
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.line).frame(height: 1)
            ForEach(all) { p in
                mark(p, color)
                .fixedSize().help(Self.when(p.item))
                .accessibilityElement(children: .ignore).accessibilityLabel(p.item.text + ", " + Self.when(p.item))
                .offset(x: p.x, y: 30 + CGFloat(p.row) * 30)
            }
            // The name stays at the left while the months go by.
            Text(l.name).font(Theme.text(12, .semibold)).foregroundStyle(Color.sky).padding(.horizontal, 10).padding(.vertical, 4)
                .background(Color(nsColor: Theme.window), in: .rect(bottomTrailingRadius: 8)).fixedSize()
                .visualEffect { v, g in v.offset(x: max(0, -g.frame(in: .scrollView).minX)) }
        }
        .frame(width: width, height: 36 + CGFloat(rows) * 30, alignment: .topLeading)
    }
    @ViewBuilder private func mark(_ p: Placed, _ color: Color) -> some View {
        if p.item.end != nil {
            words(p.item).padding(.horizontal, 8).frame(minWidth: p.width, minHeight: 24, alignment: .leading)
                .background(color.opacity(0.3), in: .rect(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(color))
        } else {
            HStack(spacing: 6) { Circle().fill(color).frame(width: 10, height: 10); words(p.item) }.frame(height: 24).offset(x: -5)
        }
    }
    private func words(_ i: Lane.Item) -> some View {
        HStack(spacing: 4) { Text(i.text).foregroundStyle(.white); if i.approx == true { Text("(approx.)").foregroundStyle(Color.mute) } }.font(Theme.text(12.5)).lineLimit(1).fixedSize()
    }
    /// Each one goes in the first row that's free by then.
    private func place(_ l: Lane, _ first: Int) -> [Placed] {
        var rows: [CGFloat] = []
        return l.items.sorted { $0.day < $1.day }.enumerated().map { n, i in
            let x: CGFloat = CGFloat(i.day - first) * zoom
            var bar: CGFloat = 0
            if let end = i.end { bar = max(10, CGFloat(end - i.day) * zoom) }
            let text: CGFloat = CGFloat(i.text.count) * 7.2 + (i.approx == true ? 90 : 26)
            let long: CGFloat = max(bar, text), r = rows.firstIndex { $0 <= x - 4 } ?? rows.count
            if r == rows.count { rows.append(0) }
            rows[r] = x + long
            return Placed(id: n, item: i, x: x, width: bar, row: r)
        }
    }

    private static func months(from a: Int, to b: Int) -> [Int] {
        let c = Calendar.current
        guard var d = c.dateInterval(of: .month, for: Day.date(a))?.start else { return [a] }
        var all: [Int] = []
        while Day.index(calendarDay: d) <= b, all.count < 60 {
            all.append(Day.index(calendarDay: d))
            guard let n = c.date(byAdding: .month, value: 1, to: d) else { break }
            d = n
        }
        return all
    }
    private static func name(_ m: Int, first: Bool) -> String {
        let d = Day.date(m)
        return first || Calendar.current.component(.month, from: d) == 1 ? d.formatted(.dateTime.month(.abbreviated).year()) : d.formatted(.dateTime.month(.abbreviated))
    }
    private static func when(_ i: Lane.Item) -> String {
        func t(_ d: Int) -> String { Day.date(d).formatted(.dateTime.month(.abbreviated).day()) }
        return t(i.day) + (i.end.map { " \u{2013} " + t($0) } ?? "")
    }
}
