import OatcakeCore
import SwiftUI

/// Settings › People: whether photos are fetched for the people Oatcake recognises. The people
/// themselves are on the People page in the main window (PeopleView).
struct PeopleSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { model.config.gravatarPhotos }, set: { on in model.saveConfig(with(model.config) { $0.gravatarPhotos = on }) })) {
                Text("Show photos from Gravatar")
                Text("For each person Oatcake recognises by voice who has an email address, Oatcake asks gravatar.com for a photo, sending a scrambled form (SHA-256) of the address. Gravatar also sees this Mac’s internet address and when it asked. Turned off, nothing is sent and the photos already fetched are deleted.")
            }
        } footer: {
            Text("Oatcake keeps someone’s email address when you confirm their voice on a call whose calendar invite lists them under that name. It stays on this Mac and is shown under their name on the People page; the ⋯ menu beside them there removes it.")
                .settingsHint()
        }
        Section {
            LabeledContent {
                // In the main window, which comes forward.
                Button("Show People") {
                    model.showWindow()
                    model.selection = .people
                }
            } label: {
                Text("People")
                Text("Everyone in your saved meetings, and the voices Oatcake recognises, are on the People page in the main window. Rename, merge or forget a voice, or choose someone’s colour, from the ⋯ menu beside them there.")
            }
        }
    }
}
