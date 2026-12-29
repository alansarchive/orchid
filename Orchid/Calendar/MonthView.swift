import SwiftUI

struct MonthView: View {
    let model: AppModel

    private var first: Int {
        let c = Day.calendar.dateComponents([.year, .month], from: Day.date(model.month))
        return Day.index(calendarDay: Day.calendar.date(from: c)!)
    }
    private var length: Int { Day.calendar.range(of: .day, in: .month, for: Day.date(first))!.count }

    var body: some View {
        let start = Day.monday(first), weeks = (first + length - start + 6) / 7
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                ForEach(0..<7, id: \.self) { i in
                    Text(Day.date(start + i), format: .dateTime.weekday(.abbreviated)).font(Theme.text(12)).foregroundStyle(Color.mute).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 7)
                }
            }
            ForEach(0..<weeks, id: \.self) { w in
                HStack(spacing: 4) { ForEach(0..<7, id: \.self) { d in cell(start + w * 7 + d) } }.frame(maxHeight: .infinity)
            }
        }
        .padding(EdgeInsets(top: 58, leading: 16, bottom: 14, trailing: 16))
        .background(Color(nsColor: Theme.window))
        .onChange(of: first, initial: true) { model.need(start...(start + weeks * 7)) }
    }

    @ViewBuilder private func cell(_ day: Int) -> some View {
        let inside = (first..<(first + length)).contains(day)
        // Repeating events would drown out what's different about each day.
        let list = model.allDay(day) + model.timed(day).filter { !$0.repeats }.sorted { $0.start < $1.start }
        Button { model.view = .week; model.openDay(day) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Day.calendar.component(.day, from: Day.date(day)))").font(Theme.text(14, .semibold))
                ForEach(list.prefix(5)) { e in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 1.5).fill(Color(hex: e.color)).frame(width: 3, height: 11)
                        Text(e.title).font(Theme.text(11.5)).lineLimit(1)
                    }
                }
                if list.count > 5 { Text("+\(list.count - 5) more").font(Theme.text(11)).foregroundStyle(Color.mute) }
                Spacer(minLength: 0)
            }
            .padding(7)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: Theme.raised), in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(day == model.today ? Color.pink : Color.line, lineWidth: day == model.today ? 2 : 1))
            .contentShape(.rect)
        }
        .buttonStyle(.plain).focusable(false)
        .opacity(inside ? 1 : 0.35)
    }
}
