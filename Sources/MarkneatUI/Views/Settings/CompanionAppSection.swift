import MarkneatAppCore
import SwiftUI

/// Settings ▸ General's offer of the other platform's app, until this device hides it.
package struct CompanionAppSection: View {
    let model: SettingsModel

    package init(model: SettingsModel) {
        self.model = model
    }

    package var body: some View {
        if let app = model.companionApp {
            SettingsFormSection(app.name) {
                SettingsFormRow(showsDivider: false) {
                    HStack(alignment: .firstTextBaseline, spacing: SettingsScreenLayout.settingsResponsiveRowSpacing) {
                        VStack(alignment: .leading, spacing: SettingsScreenLayout.settingsResponsiveStackedSpacing) {
                            Text(app.pitch)
                                .fixedSize(horizontal: false, vertical: true)
                            Link(app.actionTitle, destination: app.url)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button { model.hideCompanionApp() } label: {
                            Image(systemName: "xmark")
                                // A larger target around a small glyph, without growing the row.
                                .padding(15)
                                .contentShape(Rectangle())
                        }
                        .padding(-15)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .tooltipOnly("Hide")
                        .accessibilityLabel("Hide \(app.name)")
                    }
                }
            }
        }
    }
}
