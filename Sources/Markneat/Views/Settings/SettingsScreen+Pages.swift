import AppKit
import MarkneatEditor
import MarkneatEditorCore
import MarkneatKit
import SwiftUI

struct AppearanceSettingsPage: View {
    let model: SettingsModel

    var body: some View {
        let current = model.settings
        let fonts = model.fonts
        VStack(alignment: .leading, spacing: SettingsScreenLayout.settingsSectionSpacing) {
            SettingsFormSection("Theme") {
                SettingsFormRow(showsDivider: false) {
                    SettingsResponsiveControlRow("Theme", helpText: "System follows your Mac's appearance.", horizontalControlSizing: .intrinsic) {
                        SettingsMenuPicker("Theme", selection: binding(\.theme), options: AppTheme.allCases, label: Self.title)
                    }
                }
            }
            SettingsFormSection("Fonts") {
                fontRow("Body", selection: binding(\.bodyFont), options: fonts.choices(including: current.bodyFont))
                fontRow("Headings", selection: binding(\.headingFont), options: fonts.choices(including: current.headingFont))
                fontRow("Code", selection: binding(\.codeFont), options: fonts.codeChoices(including: current.codeFont), isCode: true)
            }
            SettingsFormSection("Layout") {
                SettingsFormRow {
                    SettingsResponsiveControlRow(
                        "Text size",
                        helpText: "⌘+ and ⌘− change it too, and ⌘0 puts it back.",
                        horizontalControlSizing: .intrinsic
                    ) {
                        Stepper(value: binding(\.textSize), in: AppSettings.textSizeRange, step: 1) {
                            Text("\(Int(current.textSize)) pt")
                                .monospacedDigit()
                        }
                        .accessibilityLabel("Text size")
                        .accessibilityValue("\(Int(current.textSize)) points")
                    }
                }
                SettingsFormRow {
                    SettingsResponsiveControlRow("Line spacing", horizontalControlSizing: .intrinsic) {
                        SettingsMenuPicker(
                            "Line spacing",
                            selection: binding(\.lineSpacing),
                            options: LineSpacingPreset.options(including: current.lineSpacing),
                            label: LineSpacingPreset.title
                        )
                    }
                }
                SettingsFormRow(showsDivider: false) {
                    SettingsResponsiveControlRow(
                        "Column width",
                        helpText: "Readable keeps lines short on a wide window.",
                        horizontalControlSizing: .intrinsic
                    ) {
                        SettingsMenuPicker("Column width", selection: binding(\.columnWidth), options: ColumnWidth.allCases, label: Self.title)
                    }
                }
            }
            SettingsFormSection("Preview") {
                let shape = RoundedRectangle(cornerRadius: SettingsScreenLayout.settingsSectionCornerRadius, style: .continuous)
                AppearancePreview(settings: current, fontsGeneration: fonts.generation)
                    .frame(height: 230)
                    .clipShape(shape)
                    // The rendered view's background matches the window's, so without an edge the note floats unframed.
                    .overlay(shape.strokeBorder(.separator))
                    .accessibilityLabel("Preview of a note with these settings")
            }
        }
    }

    private func fontRow(_ title: String, selection: Binding<FontChoice>, options: [FontChoice], isCode: Bool = false) -> some View {
        SettingsFormRow(showsDivider: !isCode) {
            SettingsResponsiveControlRow(title, horizontalControlSizing: .intrinsic) {
                SettingsMenuPicker(title, selection: selection, options: options) { model.fonts.title(for: $0, isCode: isCode) }
            }
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(get: { model.settings[keyPath: keyPath] }, set: { value in model.update { $0[keyPath: keyPath] = value } })
    }

    static func title(for theme: AppTheme) -> String {
        switch theme {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    static func title(for width: ColumnWidth) -> String {
        switch width {
        case .readable: "Readable"
        case .full: "Full Width"
        }
    }
}

struct EditingSettingsPage: View {
    let model: SettingsModel

    var body: some View {
        SettingsFormSection("Proofing") {
            SettingsToggleRow(
                "Check spelling while typing",
                helpText: "Misspelled words are underlined in red, outside code and links.",
                isOn: Binding(get: { model.settings.checksSpelling }, set: { value in model.update { $0.checksSpelling = value } })
            )
            SettingsToggleRow(
                "Check grammar",
                helpText: "Grammar suggestions are underlined in green.",
                isOn: Binding(get: { model.settings.checksGrammar }, set: { value in model.update { $0.checksGrammar = value } }),
                showsDivider: false
            )
        }
    }
}

struct GeneralSettingsPage: View {
    let model: SettingsModel

    var body: some View {
        SettingsFormSection("Default App") {
            SettingsFormRow(showsDivider: false) {
                SettingsResponsiveControlRow(
                    "Markdown files",
                    helpText: "The app Finder opens .md files in.",
                    horizontalControlSizing: .intrinsic
                ) {
                    // The row's title is hidden from VoiceOver, so each control names the files itself.
                    if model.isDefaultMarkdownApp {
                        Label("Open in Markneat", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Markdown files open in Markneat")
                    } else {
                        Button("Make Default") {
                            Task { await model.makeDefaultMarkdownApp() }
                        }
                        .disabled(model.isMakingDefault)
                        .accessibilityLabel("Make Markneat the default app for Markdown files")
                    }
                }
            }
            if let error = model.defaultAppError {
                SettingsFormRow(showsDivider: false) {
                    SettingsErrorLabel(error)
                }
            }
        }
    }
}

/// Line spacing's choices, in em between lines.
enum LineSpacingPreset {
    static let presets: [Double] = [0.15, AppSettings.defaultLineSpacing, 0.5, 0.75]

    /// The presets, and `value` when it's none of them (set on another Mac, or by an older version).
    static func options(including value: Double) -> [Double] {
        presets.contains(value) ? presets : (presets + [value]).sorted()
    }

    static func title(for value: Double) -> String {
        switch value {
        case 0.15: "Tight"
        case AppSettings.defaultLineSpacing: "Normal"
        case 0.5: "Relaxed"
        case 0.75: "Loose"
        default: String(format: "%.2f em", value)
        }
    }
}

/// A short note in the rendered view, drawn with the settings being chosen: what the Appearance page changes, live.
private struct AppearancePreview: NSViewRepresentable {
    static let markdown = """
    # Weekend in Lisbon

    Take the **tram** up to the castle early, before the *queues*, and keep `tickets.pdf` handy.

    - Pastéis by the monastery
    - Sunset from the miradouro

    > Saudade: a longing for what's far away.

    """

    let settings: AppSettings
    /// `InstalledFonts.generation`: a family installed or removed resolves anew.
    let fontsGeneration: Int
    @Environment(\.appAccent) private var accent

    func makeNSView(context: Context) -> BlockListView {
        let list = BlockListView(theme: EditorTheme(settings, accent: accent))
        list.setDocument(MarkdownParser.parse(SourceBuffer(Self.markdown)))
        return list
    }

    func updateNSView(_ list: BlockListView, context: Context) {
        list.setTheme(EditorTheme(settings, accent: accent))
    }
}
