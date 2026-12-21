import ReadiumNavigator
import ReadiumShared
import UIKit
import WebKit

@MainActor
final class ReaderTextSelectionMenuPresenter: NSObject, @preconcurrency UIEditMenuInteractionDelegate {
    private weak var hostView: UIView?
    private weak var viewController: EPUBViewController?
    private var interaction: UIEditMenuInteraction?

    func attach(to view: UIView, viewController: EPUBViewController) {
        hostView = view
        self.viewController = viewController
        if let interaction { view.removeInteraction(interaction) }
        let interaction = UIEditMenuInteraction(delegate: self)
        view.addInteraction(interaction)
        self.interaction = interaction
    }

    func present(selection: Selection) {
        guard hostView != nil, let frame = selection.frame else { return }
        interaction?.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: CGPoint(x: frame.midX, y: frame.minY)))
    }

    func editMenuInteraction(
        _ interaction: UIEditMenuInteraction,
        menuFor configuration: UIEditMenuConfiguration,
        suggestedActions: [UIMenuElement]
    ) -> UIMenu? {
        guard let viewController else { return nil }

        func action(_ key: String, icon: String, _ handler: @escaping () -> Void) -> UIAction {
            UIAction(title: NSLocalizedString(key, comment: ""), image: UIImage(systemName: icon)) { _ in handler() }
        }

        var secondaryActions: [UIAction] = [
            action("reader_lookup", icon: "character.book.closed") { viewController.performWebViewAction(["lookup", "_lookup:", "define:", "_define:"]) },
            action("reader_translate", icon: "translate") { viewController.performWebViewAction(["translate:", "_translate:"]) },
        ]
        if !viewController.publication.isProtected {
            secondaryActions += [
                action("quote_postcard_title", icon: "sparkles") { viewController.presentQuotePostcardForSelection() },
                action("reader_share", icon: "square.and.arrow.up") { viewController.shareCurrentSelection() },
            ]
        }

        var primaryActions: [UIMenuElement] = [
            action("reader_highlight", icon: "highlighter") { viewController.highlightSelection() },
            action("reader_add_note", icon: "note.text.badge.plus") { viewController.addNoteToSelection() },
            action("reader_copy", icon: "doc.on.doc") { Task { await viewController.copySelection() } },
        ]
        if ReadingIntelligenceEngine.shared.isFeatureAvailable && !viewController.publication.isProtected {
            primaryActions.append(action("ai_menu_explain", icon: "wand.and.stars") { viewController.presentIntelligenceForSelection() })
        }
        primaryActions.append(UIMenu(title: "", image: UIImage(systemName: "chevron.right"), options: [], children: secondaryActions))
        return UIMenu(children: primaryActions)
    }
}
