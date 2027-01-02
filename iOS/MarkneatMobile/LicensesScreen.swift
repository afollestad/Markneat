import MarkneatAppCore
import SwiftUI

/// Settings ▸ Licenses: those of the code Markneat is built with.
struct LicensesScreen: View {
    var body: some View {
        List(SoftwareLicense.all) { license in
            Section(license.name) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(license.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                        Text(paragraph)
                    }
                }
                .font(.footnote)
            }
        }
        .navigationTitle("Licenses")
        .navigationBarTitleDisplayMode(.inline)
    }
}
