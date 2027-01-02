import MarkneatAppCore
import SwiftUI

/// Settings ▸ Licenses: those of the code Markneat is built with.
struct LicensesScreen: View {
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(SoftwareLicense.all) { license in
                    Text(license.name)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(Array(license.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                        Text(paragraph)
                            .font(.footnote)
                    }
                }
            }
            .scenePadding(.horizontal)
        }
        .navigationTitle("Licenses")
    }
}
