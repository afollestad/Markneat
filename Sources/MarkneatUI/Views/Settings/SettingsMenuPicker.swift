import SwiftUI

struct SettingsMenuPicker<Value: Hashable>: View {
    let title: String
    let options: [Value]
    let label: (Value) -> String

    @Binding private var selection: Value
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        _ title: String,
        selection: Binding<Value>,
        options: [Value],
        label: @escaping (Value) -> String
    ) {
        self.title = title
        _selection = selection
        self.options = options
        self.label = label
    }

    var body: some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button {
                    selection = option
                } label: {
                    if option == selection {
                        Label(label(option), systemImage: "checkmark")
                    } else {
                        Text(label(option))
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(label(selection))
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 8)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 13, weight: .semibold))
            }
            .padding(.horizontal, 10)
            // The most that leaves the largest standard text size within the minimum height.
            .padding(.vertical, 4)
            .frame(
                minWidth: SettingsScreenLayout.settingsPickerWidth,
                maxWidth: .infinity,
                minHeight: SettingsScreenLayout.settingsControlSurfaceMinimumHeight,
                alignment: .leading
            )
            .background(
                RoundedRectangle(cornerRadius: SettingsScreenLayout.settingsControlCornerRadius, style: .continuous)
                    .fill(Color.secondary.opacity(0.12))
            )
        }
        .buttonStyle(.plain)
        .disabled(options.isEmpty)
        .frame(maxWidth: .infinity)
        .accessibilityLabel(title)
        .accessibilityValue(label(selection))
    }
}
