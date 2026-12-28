import SwiftUI

/// Something under way the person can stop waiting for, as a share link's note on its way.
package struct WaitSheet: View {
    let message: String
    package let cancel: () -> Void

    package init(message: String, cancel: @escaping () -> Void) {
        self.message = message
        self.cancel = cancel
    }

    package var body: some View {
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
