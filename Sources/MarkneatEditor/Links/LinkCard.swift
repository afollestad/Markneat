import SwiftUI

/// The card a link is edited in, over the document beside it: its address, and its text when the link is new with no
/// text selected to take it. Return applies, Esc cancels, while one of its fields has the keyboard; an existing link
/// can also be opened or taken off.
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
    /// Whether taking it off leaves plain text: Markdown links a bare web or email address by itself
    /// (`InlineContent.canRemoveLink(in:)`).
    let removable: Bool
    let onApply: (_ text: String, _ destination: String) -> Void
    let onRemove: () -> Void
    let onOpen: () -> Void
    let onCancel: () -> Void
    /// One of its fields took the keyboard.
    let onFocus: () -> Void
    @FocusState private var focus: Field?

    private var canApply: Bool {
        !destination.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func apply() {
        if canApply {
            onApply(text, destination)
        }
    }

    private var removeHelp: String {
        removable ? "Take the link off this text" : "Markdown links web and email addresses by itself, so this one can't be removed"
    }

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
                        .disabled(!removable)
                        .help(removeHelp)
                    Button("Open", action: onOpen)
                        .disabled(destination.isEmpty)
                }
                Spacer()
                // Key equivalents reach the card from the text too, where a click on the link leaves the keyboard: there,
                // Return and Esc are the text's. (Esc in a field goes to its own `cancelOperation:`, past `onExitCommand`.)
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(focus == nil ? nil : .cancelAction)
                Button(exists ? "Done" : "Add", action: apply)
                    .keyboardShortcut(focus == nil ? nil : .defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canApply)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(12)
        .frame(width: 340)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        .onExitCommand(perform: onCancel)
        .onChange(of: focus) { _, field in
            if field != nil {
                onFocus()
            }
        }
    }
}
