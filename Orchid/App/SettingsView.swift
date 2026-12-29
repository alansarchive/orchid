import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    @AppStorage("uses24") private var uses24 = true

    var body: some View {
        TabView {
            Tab("Calendars", systemImage: "calendar") {
                Form {
                    Section {
                        Picker("New events go to", selection: $model.defaultCalendar) {
                            ForEach(model.calendars.filter(\.editable)) { Text("\($0.title) (\($0.account))").tag(Optional($0.id)) }
                        }
                    } footer: {
                        Text("These are the calendars on this Mac. To add an account, open System Settings, then Internet Accounts.")
                    }
                    ForEach(Dictionary(grouping: model.calendars, by: \.account).sorted { $0.key < $1.key }, id: \.key) { account, list in
                        Section(account) {
                            ForEach(list) { c in
                                Toggle(isOn: Binding(get: { !model.hidden.contains(c.id) }, set: { if $0 { model.hidden.remove(c.id) } else { model.hidden.insert(c.id) } })) {
                                    HStack { Circle().fill(Color(hex: c.color)).frame(width: 10, height: 10); Text(c.title) }
                                }
                            }
                        }
                    }
                }.formStyle(.grouped)
            }
            Tab("General", systemImage: "gearshape") {
                Form { Toggle("24-hour time", isOn: $uses24) }.formStyle(.grouped)
            }
        }
        .frame(width: 480, height: 460)
    }
}
