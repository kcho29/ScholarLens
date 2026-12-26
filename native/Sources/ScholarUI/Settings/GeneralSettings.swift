import ScholarCore
import SwiftUI

struct GeneralSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Form {
            Section {
                LabeledContent("Appearance") {
                    PaneTabs(
                        label: "Appearance", items: [.init("System", Appearance.system), .init("Light", .light), .init("Dark", .dark)],
                        selection: Binding(get: { app.settings.appearance }, set: { value in app.updateSettings { $0.appearance = value } })
                    )
                    .frame(width: 240)
                }
            }
            Section {
                Toggle(isOn: Binding(get: { app.settings.spoilerGuardInProjectChat }, set: { value in app.updateSettings { $0.spoilerGuardInProjectChat = value } })) {
                    Text("Spoiler Guard in project chat").font(.documentTitle)
                    Text("Documents you are partway through are searched only up to your page. Turn it off when you have finished reading and want to discuss the whole paper.").foregroundStyle(.secondary)
                }
            } footer: {
                Caption("Questions about a selected passage are always guarded. Document chat always uses the full text.")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.cards)
    }
}
