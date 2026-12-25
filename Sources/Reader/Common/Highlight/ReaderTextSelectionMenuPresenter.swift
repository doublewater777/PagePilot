import ReadiumNavigator
import ReadiumShared
import UIKit

@MainActor
protocol ReaderTextSelectionMenuHandler: AnyObject {
    var selectionPublication: Publication { get }
    func highlightSelection()
    func addNoteToSelection()
    func copySelection() async
    func shareCurrentSelection()
    func presentQuotePostcardForSelection()
    func presentIntelligenceForSelection()
    func performLookupAction()
    func performTranslateAction()
}

@MainActor
final class ReaderTextSelectionMenuPresenter: NSObject, @preconcurrency UIEditMenuInteractionDelegate {
    private weak var hostView: UIView?
    private weak var handler: ReaderTextSelectionMenuHandler?
    private var interaction: UIEditMenuInteraction?

    func attach(to view: UIView, handler: ReaderTextSelectionMenuHandler) {
        if let interaction, let previousHost = hostView {
            previousHost.removeInteraction(interaction)
        }
        hostView = view
        self.handler = handler
        let interaction = UIEditMenuInteraction(delegate: self)
        view.addInteraction(interaction)
        self.interaction = interaction
    }

    func present(selection: Selection) {
        guard let frame = selection.frame else { return }
        present(frame: frame)
    }

    func present(frame: CGRect) {
        guard let hostView else { return }
        let visible = frame.intersection(hostView.bounds)
        guard !visible.isNull else { return }
        let point = CGPoint(x: visible.midX, y: visible.minY)
        interaction?.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
    }

    func dismiss() {
        interaction?.dismissMenu()
    }

    func editMenuInteraction(
        _ interaction: UIEditMenuInteraction,
        menuFor configuration: UIEditMenuConfiguration,
        suggestedActions: [UIMenuElement]
    ) -> UIMenu? {
        guard let handler else { return nil }

        func action(_ key: String, icon: String, _ work: @escaping () -> Void) -> UIAction {
            UIAction(title: NSLocalizedString(key, comment: ""), image: UIImage(systemName: icon)) { _ in work() }
        }

        var secondaryActions: [UIAction] = [
            action("reader_lookup", icon: "character.book.closed") { handler.performLookupAction() },
            action("reader_translate", icon: "translate") { handler.performTranslateAction() },
        ]
        if !handler.selectionPublication.isProtected {
            secondaryActions += [
                action("quote_postcard_title", icon: "sparkles") { handler.presentQuotePostcardForSelection() },
                action("reader_share", icon: "square.and.arrow.up") { handler.shareCurrentSelection() },
            ]
        }

        var primaryActions: [UIMenuElement] = [
            action("reader_highlight", icon: "highlighter") { handler.highlightSelection() },
            action("reader_add_note", icon: "note.text.badge.plus") { handler.addNoteToSelection() },
            action("reader_copy", icon: "doc.on.doc") { Task { await handler.copySelection() } },
        ]
        if ReadingIntelligenceEngine.shared.isFeatureAvailable && !handler.selectionPublication.isProtected {
            primaryActions.append(action("ai_menu_explain", icon: "wand.and.stars") { handler.presentIntelligenceForSelection() })
        }
        primaryActions.append(UIMenu(title: "", image: UIImage(systemName: "chevron.right"), options: [], children: secondaryActions))
        return UIMenu(children: primaryActions)
    }
}
