import SwiftUI

/// The card a link is edited in, over the document beside it: its address, and its text when the link is new with no
/// text selected to take it. Return applies, Esc cancels; an existing link can also be opened or taken off.
struct LinkCard: View {
    enum Field {
        case text
        case destination
    }

    @State var text: String
    @State var destination: String
    /// Whether the text is the card's to set: a new link with nothing selected, or an existing link's.
    let editsText: Bool
    /// Whether the link exists, so it can be opened or taken off.
    let exists: Bool
    let onApply: (_ text: String, _ destination: String) -> Void
    let onRemove: () -> Void
    let onOpen: () -> Void
    let onCancel: () -> Void
    @FocusState private var focus: Field?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if editsText {
                TextField("Text", text: $text)
                    .focused($focus, equals: .text)
            }
            TextField("Address", text: $destination, prompt: Text("https://"))
                .focused($focus, equals: .destination)
            HStack {
                if exists {
                    Button("Remove Link", action: onRemove)
                    Button("Open", action: onOpen)
                        .disabled(destination.isEmpty)
                }
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(exists ? "Done" : "Add") {
                    onApply(text, destination)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(destination.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(12)
        .frame(width: 340)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        .onAppear {
            focus = editsText && text.isEmpty ? .text : .destination
        }
        .onExitCommand(perform: onCancel)
    }
}
