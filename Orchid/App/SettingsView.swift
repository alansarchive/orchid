import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    @AppStorage("uses24") private var uses24 = true

    var body: some View {
        TabView {
            Tab("Accounts", systemImage: "person.crop.circle") { AccountsView(accounts: model.accounts, people: model.people) }
            Tab("Calendars", systemImage: "calendar") {
                Form {
                    Section {
                        Picker("New events go to", selection: $model.defaultCalendar) {
                            ForEach(model.calendars.filter(\.editable)) { Text("\($0.title) (\($0.account))").tag(Optional($0.id)) }
                        }
                    } footer: {
                        Text("These are your Google calendars and the ones on this Mac. Add Google accounts under Accounts.")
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

struct AccountsView: View {
    @Bindable var accounts: GoogleAccounts
    let people: People
    @State private var choosing = false
    @State private var mapsKey = ""
    @State private var hasMaps = Places.key != nil
    private func saveMaps() { Places.use(mapsKey); mapsKey = ""; hasMaps = Places.key != nil }

    var body: some View {
        Form {
            Section {
                ForEach(accounts.emails, id: \.self) { email in
                    HStack { Text(email); Spacer(); Button("Sign out") { accounts.remove(email) } }
                }
                if accounts.ready {
                    if accounts.signingIn {
                        HStack { ProgressView().controlSize(.small); Text("Finish signing in in your browser"); Spacer(); Button("Cancel") { accounts.cancel() } }
                    } else {
                        Button(accounts.emails.isEmpty ? "Sign in with Google" : "Add another Google account") { accounts.add() }
                    }
                } else {
                    Button("Choose the Google client file") { choosing = true }
                }
            } header: { Text("Google") } footer: {
                if let p = accounts.problem { Text(p).foregroundStyle(.red) }
                else if people.reading { Text("Reading your contacts and who has emailed you, for guest suggestions. This stays on your Mac.") }
                else if !accounts.ready { Text("It's the Desktop app client file you downloaded from Google Cloud.") }
            }
            Section {
                if hasMaps {
                    HStack { Text("Place search is on"); Spacer(); Button("Remove key") { Places.use(""); hasMaps = false } }
                } else {
                    SecureField("API key", text: $mapsKey).onSubmit(saveMaps)
                    Button("Use this key", action: saveMaps).disabled(mapsKey.isEmpty)
                }
            } header: { Text("Google Maps") } footer: {
                Text(hasMaps ? "\(Places.used) of \(Places.most) searches this month. Orchid stops there, before the free ones run out." : "For suggestions while you type a location. The key stays on this Mac.")
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.json]) { if case .success(let url) = $0 { accounts.useClientFile(url) } }
    }
}
