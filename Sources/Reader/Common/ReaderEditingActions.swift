import ReadiumNavigator

enum ReaderEditingActions {
    /// Native actions kept for Readium copy-rights checks. Custom items use UIEditMenuInteraction.
    static let epubConfiguration: [EditingAction] = [
        .copy, .share, .lookup, .translate,
    ]

    /// Native actions kept for Readium PDF copy-rights checks. Custom items use UIEditMenuInteraction.
    static let pdfConfiguration: [EditingAction] = [
        .copy, .share, .lookup, .translate,
    ]
}
