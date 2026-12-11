import SwiftUI

/// Something under way the person can stop waiting for, as a share link's note on its way.
struct WaitSheet: View {
    let message: String
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(message)
                .font(.headline)
            ProgressView()
                .progressViewStyle(.linear)
            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 320)
    }
}
