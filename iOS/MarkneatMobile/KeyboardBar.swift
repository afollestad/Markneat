import MarkneatKit
import MarkneatUI
import SwiftUI
import UIKit

/// The Format and Insert controls over the keyboard, where a compact width leaves the toolbar no room for them.
final class KeyboardBar: UIInputView {
    private let host: UIHostingController<KeyboardBarContent>
    /// Called as the bar comes, goes, or lays out.
    var moved: (() -> Void)?

    init(model: WorkspaceWindowModel) {
        host = UIHostingController(rootView: KeyboardBarContent(model: model))
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: 44), inputViewStyle: .keyboard)
        // Grown by the safe area below it when it sits at the screen's foot (a hardware keyboard), so its content keeps
        // clear of the corners: the constraints size it, which a fixed height or `allowsSelfSizing` doesn't let them.
        // The bar keeps clear of the sides' itself, so the content takes none.
        autoresizingMask = .flexibleHeight
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: topAnchor),
            host.view.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor),
            host.view.heightAnchor.constraint(equalToConstant: 44)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not decoded")
    }

    override var intrinsicContentSize: CGSize {
        .zero
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        moved?()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        moved?()
    }

    /// The bar `view` shows over the keyboard, at a compact width only: a regular one has the toolbar's.
    static func shown(by view: UIView, _ bar: UIView?) -> UIView? {
        view.traitCollection.horizontalSizeClass == .compact ? bar : nil
    }

    static func follow(sizeClassOf view: UIView) {
        view.registerForTraitChanges([UITraitHorizontalSizeClass.self]) { (view: UIView, _) in
            if view.isFirstResponder {
                view.reloadInputViews()
            }
        }
    }
}

private struct KeyboardBarContent: View {
    let model: WorkspaceWindowModel

    var body: some View {
        // Tighter where the larger text sizes, with Table showing, overflow a narrow iPhone at the usual spacing.
        ViewThatFits(in: .horizontal) {
            row(spacing: 20)
            row(spacing: 12)
        }
        .labelStyle(.iconOnly)
        // Kept to a size its row fits a narrow iPhone at, and its 44pt height, as a navigation bar caps its items.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(maxHeight: .infinity)
    }

    private func row(spacing: CGFloat) -> some View {
        // Glass of its own: the `.keyboard` input view style draws no backdrop, so the text would show through.
        GlassEffectContainer {
            HStack(spacing: 8) {
                HStack(spacing: 0) {
                    StyleMenu(model: model, route: .responderChain)
                    InlineFormatButtons(route: .responderChain)
                    InsertMenu(model: model, route: .responderChain)
                    if model.takesRenderedCommands, model.document?.selectionIsInTable == true {
                        KeyboardTableMenu()
                    }
                }
                .labelStyle(KeyboardBarItemLabelStyle(spacing: spacing))
                .disabled(!model.takesFormatting)
                .padding(.horizontal, 14 - spacing / 2)
                .frame(height: controlHeight)
                // Not `.interactive()`, which would flex the whole capsule at each of its buttons' taps.
                .glassEffect(.regular, in: .capsule)
                Spacer(minLength: 0)
                Button {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                } label: {
                    Label("Hide Keyboard", systemImage: "keyboard.chevron.compact.down")
                        .frame(width: controlHeight, height: controlHeight)
                        .contentShape(.circle)
                }
                .tooltipOnly("Hide Keyboard")
                .accessibilityLabel("Hide Keyboard")
                .glassEffect(.regular, in: .circle)
            }
        }
        // The navigation bar's margin, so the capsules line up under its own and clear the screen's corners.
        .padding(.horizontal, 16)
    }

    private let controlHeight: CGFloat = 36
}

/// Takes its share of the space between items, and the capsule's height, as its button's tap area: a label's tap
/// area is its frame, and the gaps an `HStack`'s spacing leaves take no taps.
private struct KeyboardBarItemLabelStyle: LabelStyle {
    let spacing: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        Label(configuration)
            .labelStyle(.iconOnly)
            .padding(.horizontal, spacing / 2)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
    }
}

private struct KeyboardTableMenu: View {
    var body: some View {
        Menu {
            TableMenuItems { $0.sendToEditor() }
        } label: {
            Label("Table", systemImage: InsertCommand.table.symbolName)
        }
        .menuOrder(.fixed)
        .tooltipOnly("Table")
        .accessibilityLabel("Table")
    }
}
