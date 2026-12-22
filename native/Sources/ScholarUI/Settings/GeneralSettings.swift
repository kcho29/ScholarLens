import ScholarCore
import SwiftUI

struct GeneralSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: Binding(get: { app.settings.appearance }, set: { value in app.updateSettings { $0.appearance = value } })) {
                    Text("Match system").tag(Appearance.system)
                    Text("Light").tag(Appearance.light)
                    Text("Dark").tag(Appearance.dark)
                }
            }
            Section {
                Toggle(isOn: Binding(get: { app.settings.spoilerGuardInProjectChat }, set: { value in app.updateSettings { $0.spoilerGuardInProjectChat = value } })) {
                    Text("Spoiler Guard in project chat")
                    Text("Answers leave out findings from pages you have not reached. Turn it off when you have finished reading and want to discuss the whole paper.").foregroundStyle(.secondary)
                }
            } footer: {
                Caption("Questions about a selected passage are always guarded. Document chat always uses the full text.")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
    }
}
