import SwiftUI

/// The card a link is edited in, over the document beside it: its address, and its text when the link is new with no
/// text selected to take it. Return applies, Esc cancels, while one of its fields has the keyboard; an existing link
/// can also be opened or taken off.
package struct LinkCard: View {
    package enum Field {
        case text
        case destination
    }

    @State var text: String
    @State var destination: String
    /// Whether the text is the card's to set: a new link with nothing selected, or an existing link's.
    package let editsText: Bool
    /// Whether the link exists, so it can be opened or taken off.
    package let exists: Bool
    /// Whether taking it off leaves plain text: Markdown links a bare web or email address by itself
    /// (`InlineContent.canRemoveLink(in:)`).
    package let removable: Bool
    /// `BlockListEngine.allowsWritingTools`.
    package let allowsWritingTools: Bool
    package let onApply: (_ text: String, _ destination: String) -> Void
    package let onRemove: () -> Void
    package let onOpen: () -> Void
    package let onCancel: () -> Void
    /// One of its fields took the keyboard.
    package let onFocus: () -> Void

    @FocusState private var focus: Field?

    package init(
        text: String,
        destination: String,
        editsText: Bool,
        exists: Bool,
        removable: Bool,
        allowsWritingTools: Bool,
        onApply: @escaping (_ text: String, _ destination: String) -> Void,
        onRemove: @escaping () -> Void,
        onOpen: @escaping () -> Void,
        onCancel: @escaping () -> Void,
        onFocus: @escaping () -> Void
    ) {
        _text = State(initialValue: text)
        _destination = State(initialValue: destination)
        self.editsText = editsText
        self.exists = exists
        self.removable = removable
        self.allowsWritingTools = allowsWritingTools
        self.onApply = onApply
        self.onRemove = onRemove
        self.onOpen = onOpen
        self.onCancel = onCancel
        self.onFocus = onFocus
    }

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

    package var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if editsText {
                TextField("Text", text: $text)
                    .focused($focus, equals: .text)
            }
            TextField("Address", text: $destination, prompt: Text("https://"))
                .addressField()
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
                // Return and Esc are the text's. (Esc in a field goes to its own `cancelOperation:`, past `onEscape`.)
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(focus == nil ? nil : .cancelAction)
                Button(exists ? "Done" : "Add", action: apply)
                    .keyboardShortcut(focus == nil ? nil : .defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canApply)
            }
        }
        .textFieldStyle(.roundedBorder)
        .writingToolsBehavior(allowsWritingTools ? .automatic : .disabled)
        .padding(12)
        .frame(width: 340)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        .onEscape(perform: onCancel)
        // iOS's field takes Return ahead of the default button, ending its editing: with no address to apply, the
        // keyboard goes to the address once that's done, the address's own field included. On the Mac the button's
        // Return goes first, closing the card.
        .onSubmit {
            if canApply {
                apply()
            } else {
                DispatchQueue.main.async {
                    focus = .destination
                }
            }
        }
        .onChange(of: focus) { _, field in
            if field != nil {
                onFocus()
            }
        }
    }
}
