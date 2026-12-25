//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import ReadiumShared
import SwiftUI
import UIKit

typealias OutlineTableViewAdapter = (UIHostingController<OutlineTableView>, AnyPublisher<Locator, Never>)

protocol OutlineTableViewControllerFactory {
    func make(
        publication: Publication,
        bookId: Book.Id,
        bookmarks: BookmarkRepository,
        highlights: HighlightRepository,
        currentLocator: Locator?
    ) -> OutlineTableViewAdapter
}

enum OutlineSection: Int, CaseIterable, Identifiable {
    case tableOfContents = 0, bookmarks, highlights, pageList, landmarks

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .tableOfContents: OutlineTableViewConstants.tabContents
        case .bookmarks: OutlineTableViewConstants.tabBookmarks
        case .highlights: OutlineTableViewConstants.tabHighlights
        case .pageList: OutlineTableViewConstants.tabPagelist
        case .landmarks: OutlineTableViewConstants.tabLandmarks
        }
    }
}

struct OutlineTableView: View {
    private let publication: Publication
    private let currentLocator: Locator?
    @ObservedObject private var bookmarksModel: BookmarksViewModel
    @ObservedObject private var highlightsModel: HighlightsViewModel
    @State private var selectedSection: OutlineSection = .tableOfContents
    @State private var outlines: [OutlineSection: [(level: Int, link: ReadiumShared.Link)]] = [:]
    @State private var coverImage: UIImage?
    @State private var didAutoScrollToCurrent = false
    @State private var postcardPayload: QuotePostcardPayload?
    @State private var highlightQuery = ""
    @State private var copiedHighlightsMarkdown = false
    @Environment(\.colorScheme) private var colorScheme

    init(
        publication: Publication,
        bookId: Book.Id,
        bookmarkRepository: BookmarkRepository,
        highlightRepository: HighlightRepository,
        currentLocator: Locator? = nil
    ) {
        self.publication = publication
        self.currentLocator = currentLocator
        bookmarksModel = BookmarksViewModel(bookId: bookId, repository: bookmarkRepository)
        highlightsModel = HighlightsViewModel(bookId: bookId, repository: highlightRepository)
        outlines = [
            .landmarks: flatten(publication.landmarks),
            .pageList: flatten(publication.pageList),
        ]
    }

    private var visibleSections: [OutlineSection] {
        var sections: [OutlineSection] = [.tableOfContents, .bookmarks, .highlights]
        if !(outlines[.pageList]?.isEmpty ?? true) { sections.append(.pageList) }
        if !(outlines[.landmarks]?.isEmpty ?? true) { sections.append(.landmarks) }
        return sections
    }

    private var bookTitle: String { publication.metadata.title ?? NSLocalizedString("metadata_no_title", comment: "") }
    private var bookAuthors: String? {
        let joined = publication.metadata.authors.map(\.name).joined(separator: ", ")
        return homeCleanAuthor(joined)
    }

    private func loadTableOfContents() async {
        let toc = (try? await publication.tableOfContents().get()) ?? []
        outlines[.tableOfContents] = flatten(toc.isEmpty ? publication.readingOrder : toc)
        if coverImage == nil, let cover = try? await publication.cover().get() { coverImage = cover }
    }

    static func chapterTitle(for link: ReadiumShared.Link, index: Int, identifier: String?) -> String {
        let path = link.href.components(separatedBy: "#")[0]
        let title = link.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !title.isEmpty, title != link.href, title != path, title != (path as NSString).lastPathComponent {
            return title
        }
        if OnboardingSamplePublication.isSampleBook(identifier: identifier),
           let sampleTitle = OnboardingSamplePublication.chapterTitle(at: index) {
            return sampleTitle
        }
        return String(format: NSLocalizedString("txt_chapter_number", comment: ""), index + 1)
    }

    static func activeTOCIndex(in items: [(level: Int, link: ReadiumShared.Link)], currentLocator: Locator?) -> Int? {
        guard let currentLocator else { return nil }
        let currentHref = currentLocator.href.string
        if let exact = items.firstIndex(where: { $0.link.href == currentHref }) { return exact }

        let normalizedCurrent = normalizedHref(currentHref)
        if let currentPage = pageNumber(from: currentLocator) {
            var matchedIndex: Int?
            var matchedPage = 0
            for (index, item) in items.enumerated() {
                guard normalizedHref(item.link.href) == normalizedCurrent,
                      let itemPage = pageNumber(fromHref: item.link.href) else { continue }
                if itemPage <= currentPage, itemPage >= matchedPage {
                    matchedPage = itemPage
                    matchedIndex = index
                }
            }
            if let matchedIndex { return matchedIndex }
        }

        return items.lastIndex(where: { normalizedHref($0.link.href) == normalizedCurrent })
    }

    static func normalizedHref(_ raw: String) -> String {
        raw.split(separator: "#", maxSplits: 1).first.map(String.init) ?? raw
    }

    static func pageNumber(from locator: Locator) -> Int? {
        if let pos = locator.locations.position, pos > 0 { return pos }
        for fragment in locator.locations.fragments where fragment.hasPrefix("page=") {
            if let page = Int(fragment.dropFirst(5)), page > 0 { return page }
        }
        return pageNumber(fromHref: locator.href.string)
    }

    static func pageNumber(fromHref href: String) -> Int? {
        guard let hashIndex = href.firstIndex(of: "#") else { return nil }
        let fragment = href[href.index(after: hashIndex)...]
        for part in fragment.split(separator: "&") where part.hasPrefix("page=") {
            if let page = Int(part.dropFirst(5)), page > 0 { return page }
        }
        return nil
    }

    private func activeTOCIndex(in items: [(level: Int, link: ReadiumShared.Link)]) -> Int? {
        Self.activeTOCIndex(in: items, currentLocator: currentLocator)
    }

    var body: some View {
        VStack(spacing: 0) {
            bookHeader
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 12)

            Picker("", selection: $selectedSection) {
                ForEach(visibleSections) { Text(tabLabel(for: $0)).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.bottom, 10)

            contentSection
        }
        .background(AppColors.background.ignoresSafeArea())
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .sheet(item: $postcardPayload) { QuotePostcardView(payload: $0).appSheetStyle(.content) }
        .onAppear {
            bookmarksModel.loadIfNeeded()
            highlightsModel.loadIfNeeded()
            Task { await loadTableOfContents() }
        }
    }

    private func tabLabel(for section: OutlineSection) -> String {
        switch section {
        case .bookmarks where !bookmarksModel.bookmarks.isEmpty: "\(section.title) (\(bookmarksModel.bookmarks.count))"
        case .highlights where !highlightsModel.highlights.isEmpty: "\(section.title) (\(highlightsModel.highlights.count))"
        default: section.title
        }
    }

    private var bookHeader: some View {
        HStack(spacing: 14) {
            Group {
                if let coverImage {
                    Image(uiImage: coverImage).resizable().aspectRatio(contentMode: .fill)
                } else {
                    GeneratedBookCoverView(title: bookTitle, author: bookAuthors)
                }
            }
            .frame(width: 46, height: 68)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.3 : 0.12), radius: 5, y: 2)

            VStack(alignment: .leading, spacing: 5) {
                Text(bookTitle)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(AppColors.primaryText)
                    .lineLimit(2)

                if let bookAuthors {
                    Text(bookAuthors).font(.system(size: 13)).foregroundStyle(AppColors.secondaryText).lineLimit(1)
                }

                if let currentProgression = currentLocator?.locations.totalProgression {
                    let clamped = min(max(currentProgression, 0), 1)
                    HStack(spacing: 8) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(AppColors.progressTrack)
                                Capsule().fill(AppColors.horizontalGradient).frame(width: max(4, geo.size.width * clamped))
                            }
                        }
                        .frame(height: 4)
                        Text("\(Int((clamped * 100).rounded()))%")
                            .font(.system(size: 11.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(AppColors.accentBlue)
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .readerPanelCard(colorScheme: colorScheme, cornerRadius: 14)
    }

    @ViewBuilder
    private var contentSection: some View {
        switch selectedSection {
        case .tableOfContents, .pageList, .landmarks:
            let items = outlines[selectedSection] ?? []
            if outlines[selectedSection] == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                emptyState(icon: "list.bullet.rectangle", title: NSLocalizedString("reader_outline_empty_toc", comment: ""), hint: nil)
            } else {
                let activeIndex = selectedSection == .tableOfContents ? activeTOCIndex(in: items) : nil
                ScrollViewReader { proxy in
                    List {
                        ForEach(items.indices, id: \.self) { index in
                            let item = items[index]
                            let isCurrent = activeIndex == index
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                Task {
                                    if let locator = await publication.locate(item.link) { locatorSubject.send(locator) }
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    if isCurrent {
                                        RoundedRectangle(cornerRadius: 2, style: .continuous).fill(AppColors.accentBlue).frame(width: 3, height: 18)
                                    }
                                    Text(verbatim: selectedSection == .tableOfContents
                                        ? Self.chapterTitle(for: item.link, index: index, identifier: publication.metadata.identifier)
                                        : (item.link.title ?? item.link.href))
                                        .font(.system(size: item.level == 0 ? 15 : 14, weight: isCurrent ? .semibold : (item.level == 0 ? .medium : .regular)))
                                        .foregroundStyle(isCurrent ? AppColors.accentBlue : (item.level == 0 ? AppColors.primaryText : AppColors.secondaryText))
                                        .lineLimit(2)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    if isCurrent {
                                        Circle().fill(AppColors.accentBlue).frame(width: 6, height: 6)
                                    }
                                }
                                .padding(.leading, CGFloat(min(item.level, 4)) * 16)
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(isCurrent ? AppColors.accentBlue.opacity(colorScheme == .dark ? 0.14 : 0.08) : AppColors.cardBackground)
                            .id(index)
                        }
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                    .onAppear { scrollToActiveIfNeeded(proxy: proxy, activeIndex: activeIndex) }
                    .onChange(of: items.count) { _, _ in
                        scrollToActiveIfNeeded(proxy: proxy, activeIndex: selectedSection == .tableOfContents ? activeTOCIndex(in: items) : nil)
                    }
                }
            }

        case .bookmarks:
            savedItemsList(
                items: bookmarksModel.bookmarks,
                emptyIcon: "bookmark",
                emptyTitleKey: "reader_outline_empty_bookmarks",
                emptyHintKey: "reader_outline_empty_bookmarks_hint",
                locator: \.locator,
                onDelete: bookmarksModel.delete
            ) { BookmarkCellView(bookmark: $0) }

        case .highlights:
            highlightsContentSection
        }
    }

    private var filteredHighlights: [Highlight] {
        let words = highlightQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return highlightsModel.highlights }
        return highlightsModel.highlights.filter { highlight in
            [highlight.locator.text.highlight, highlight.note, highlight.locator.title]
                .contains { $0?.localizedStandardContains(words) == true }
        }
    }

    private var highlightsMarkdownDocument: MarkdownExportDocument {
        let markdown = BookHighlightsMarkdownFormatter.format(
            title: bookTitle,
            authors: bookAuthors,
            highlights: filteredHighlights,
            includeFrontmatter: true
        )
        return MarkdownExportDocument(filename: bookTitle, content: markdown)
    }

    private var highlightsCSVDocument: CSVExportDocument {
        let csv = BookHighlightsMarkdownFormatter.formatCSV(
            grouped: [(title: bookTitle, authors: bookAuthors, highlights: filteredHighlights)]
        )
        return CSVExportDocument(filename: bookTitle, content: csv)
    }

    private var highlightsJSONDocument: JSONExportDocument {
        let json = BookHighlightsMarkdownFormatter.formatJSON(
            grouped: [(title: bookTitle, authors: bookAuthors, highlights: filteredHighlights)]
        )
        return JSONExportDocument(filename: bookTitle, content: json)
    }

    @ViewBuilder
    private var highlightsContentSection: some View {
        if highlightsModel.highlights.isEmpty {
            emptyState(
                icon: "highlighter",
                title: NSLocalizedString("reader_outline_empty_highlights", comment: ""),
                hint: NSLocalizedString("reader_outline_empty_highlights_hint", comment: "")
            )
        } else {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 13))
                            .foregroundStyle(AppColors.secondaryText)
                        TextField(NSLocalizedString("reader_highlights_search_prompt", comment: ""), text: $highlightQuery)
                            .font(.system(size: 14))
                            .textFieldStyle(.plain)
                        if !highlightQuery.isEmpty {
                            Button {
                                highlightQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(AppColors.secondaryText)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .readerPanelCard(colorScheme: colorScheme, cornerRadius: 11)

                    if !filteredHighlights.isEmpty {
                        let mdDoc = highlightsMarkdownDocument
                        let csvDoc = highlightsCSVDocument
                        let jsonDoc = highlightsJSONDocument
                        Menu {
                            ShareLink(
                                item: mdDoc,
                                preview: SharePreview("\(bookTitle).md", image: Image(systemName: "doc.text"))
                            ) {
                                Label(
                                    NSLocalizedString("export_notes_markdown_obsidian", comment: ""),
                                    systemImage: "doc.text"
                                )
                            }
                            if !csvDoc.content.isEmpty {
                                ShareLink(
                                    item: csvDoc,
                                    preview: SharePreview("\(bookTitle).csv", image: Image(systemName: "tablecells"))
                                ) {
                                    Label(
                                        NSLocalizedString("export_notes_csv_readwise", comment: ""),
                                        systemImage: "tablecells"
                                    )
                                }
                            }
                            if !jsonDoc.content.isEmpty {
                                ShareLink(
                                    item: jsonDoc,
                                    preview: SharePreview("\(bookTitle).json", image: Image(systemName: "curlybraces"))
                                ) {
                                    Label(
                                        NSLocalizedString("export_notes_json_backup", comment: ""),
                                        systemImage: "curlybraces"
                                    )
                                }
                            }
                            Divider()
                            Button {
                                UIPasteboard.general.string = mdDoc.content
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                copiedHighlightsMarkdown = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                                    copiedHighlightsMarkdown = false
                                }
                            } label: {
                                Label(
                                    NSLocalizedString(
                                        copiedHighlightsMarkdown ? "export_notes_copied" : "export_notes_copy_markdown",
                                        comment: ""
                                    ),
                                    systemImage: copiedHighlightsMarkdown ? "checkmark" : "doc.on.doc"
                                )
                            }
                        } label: {
                            Label(
                                NSLocalizedString(
                                    copiedHighlightsMarkdown ? "export_notes_copied" : "export_markdown_short",
                                    comment: ""
                                ),
                                systemImage: copiedHighlightsMarkdown ? "checkmark" : "square.and.arrow.up"
                            )
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(AppColors.accentBlue)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .readerPanelCard(colorScheme: colorScheme, cornerRadius: 11)
                        }
                        .accessibilityLabel(Text("export_notes_menu"))
                    }
                }
                .padding(.horizontal, 16)

                if filteredHighlights.isEmpty {
                    emptyState(
                        icon: "magnifyingglass",
                        title: NSLocalizedString("journal_no_match", comment: ""),
                        hint: nil
                    )
                } else {
                    savedItemsList(
                        items: filteredHighlights,
                        emptyIcon: "highlighter",
                        emptyTitleKey: "reader_outline_empty_highlights",
                        emptyHintKey: "reader_outline_empty_highlights_hint",
                        locator: \.locator,
                        onDelete: highlightsModel.delete,
                        postcard: { QuotePostcardPayload(highlight: $0, bookTitle: bookTitle, author: bookAuthors) }
                    ) { HighlightCellView(highlight: $0) }
                }
            }
        }
    }

    private func scrollToActiveIfNeeded(proxy: ScrollViewProxy, activeIndex: Int?) {
        guard !didAutoScrollToCurrent, let activeIndex else { return }
        didAutoScrollToCurrent = true
        DispatchQueue.main.async { proxy.scrollTo(activeIndex, anchor: .center) }
    }

    @ViewBuilder
    private func savedItemsList<Item: Hashable, Row: View>(
        items: [Item],
        emptyIcon: String,
        emptyTitleKey: String,
        emptyHintKey: String,
        locator: KeyPath<Item, Locator>,
        onDelete: @escaping (Item) -> Void,
        postcard: ((Item) -> QuotePostcardPayload?)? = nil,
        @ViewBuilder row: @escaping (Item) -> Row
    ) -> some View {
        if items.isEmpty {
            emptyState(icon: emptyIcon, title: NSLocalizedString(emptyTitleKey, comment: ""), hint: NSLocalizedString(emptyHintKey, comment: ""))
        } else {
            List {
                ForEach(items, id: \.self) { item in
                    HStack(spacing: 8) {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            locatorSubject.send(item[keyPath: locator])
                        } label: {
                            row(item).contentShape(Rectangle())
                        }
                        if let payload = postcard?(item) {
                            Button {
                                postcardPayload = payload
                            } label: {
                                Image(systemName: "square.and.arrow.up")
                                    .foregroundStyle(AppColors.secondaryText)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel(Text("quote_postcard_title"))
                        }
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(AppColors.cardBackground)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) { onDelete(item) } label: {
                            Label(NSLocalizedString("delete_button", comment: ""), systemImage: "trash")
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .contentMargins(.top, 6, for: .scrollContent)
            .scrollContentBackground(.hidden)
        }
    }

    private func emptyState(icon: String, title: String, hint: String?) -> some View {
        VStack(spacing: 12) {
            ZStack {
                Circle().fill(AppColors.accentBlue.opacity(colorScheme == .dark ? 0.16 : 0.08)).frame(width: 58, height: 58)
                Image(systemName: icon).font(.system(size: 24, weight: .light)).foregroundStyle(AppColors.accentBlue)
            }
            Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(AppColors.primaryText)
            if let hint {
                Text(hint)
                    .font(.system(size: 13.5))
                    .foregroundStyle(AppColors.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private let locatorSubject = PassthroughSubject<Locator, Never>()
    var goToLocatorPublisher: AnyPublisher<Locator, Never> { locatorSubject.eraseToAnyPublisher() }
}

enum OutlineTableViewConstants {
    static let tabContents = NSLocalizedString("reader_outline_tab_contents", comment: "Outline contents tab name")
    static let tabBookmarks = NSLocalizedString("reader_outline_tab_bookmarks", comment: "Outline bookmarks tab name")
    static let tabPagelist = NSLocalizedString("reader_outline_tab_pagelist", comment: "Outline pagelist tab name")
    static let tabLandmarks = NSLocalizedString("reader_outline_tab_landmarks", comment: "Outline landmarks tab name")
    static let tabHighlights = NSLocalizedString("reader_outline_tab_highlights", comment: "Outline highlights tab name")
}

private func flatten(_ links: [ReadiumShared.Link], level: Int = 0) -> [(level: Int, link: ReadiumShared.Link)] {
    links.flatMap { [(level, $0)] + flatten($0.children, level: level + 1) }
}
