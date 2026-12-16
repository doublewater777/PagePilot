//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import ReadiumShared
import SwiftUI
import UIKit

// MARK: - View Model

@MainActor
final class PublicLibraryViewModel: ObservableObject {
    @Published var selectedCategory: PublicLibraryCategory
    @Published var searchQuery: String = ""
    @Published private(set) var activeSearchTerm: String = ""
    @Published private(set) var books: [PublicCatalogBook] = []
    @Published private(set) var nextPageURL: URL?
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var isLoadingMore: Bool = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var localBooks: [Book] = []
    @Published private(set) var downloadingIDs: Set<Int> = []

    private let catalogService: PublicLibraryCatalogService
    private let bookRepository: BookRepository
    private var cancellables = Set<AnyCancellable>()
    private var loadTask: Task<Void, Never>?

    init(
        bookRepository: BookRepository,
        catalogService: PublicLibraryCatalogService = .shared
    ) {
        self.bookRepository = bookRepository
        self.catalogService = catalogService
        self.selectedCategory = PublicLibraryCategory.ordered(for: AppAppearancePreferences.language).first ?? .popular

        bookRepository.all()
            .receive(on: DispatchQueue.main)
            .sink(receiveCompletion: { _ in }, receiveValue: { [weak self] allBooks in
                self?.localBooks = allBooks
            })
            .store(in: &cancellables)
    }

    var categories: [PublicLibraryCategory] {
        PublicLibraryCategory.ordered(for: AppAppearancePreferences.language)
    }

    func loadInitialIfNeeded() {
        guard PublicLibraryAvailabilityService.shared.isAvailable else { return }
        guard books.isEmpty, !isLoading else { return }
        loadCategory(selectedCategory)
    }

    func selectCategory(_ category: PublicLibraryCategory) {
        guard PublicLibraryAvailabilityService.shared.isAvailable else { return }
        selectedCategory = category
        activeSearchTerm = ""
        searchQuery = ""
        loadCategory(category)
    }

    func submitSearch() {
        guard PublicLibraryAvailabilityService.shared.isAvailable else { return }
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            clearSearch()
            return
        }
        activeSearchTerm = trimmed
        loadTask?.cancel()
        isLoading = true
        errorMessage = nil

        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let page = try await catalogService.search(query: trimmed)
                guard !Task.isCancelled else { return }
                self.books = page.books
                self.nextPageURL = page.nextPageURL
                self.isLoading = false
            } catch {
                guard !Task.isCancelled else { return }
                self.isLoading = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func clearSearch() {
        searchQuery = ""
        guard !activeSearchTerm.isEmpty else { return }
        activeSearchTerm = ""
        loadCategory(selectedCategory)
    }

    func retry() {
        if !activeSearchTerm.isEmpty {
            submitSearch()
        } else {
            loadCategory(selectedCategory)
        }
    }

    func loadMoreIfNeeded(currentBook: PublicCatalogBook) {
        guard PublicLibraryAvailabilityService.shared.isAvailable else { return }
        guard let nextPageURL, !isLoading, !isLoadingMore else { return }
        guard let index = books.firstIndex(where: { $0.id == currentBook.id }),
              index >= max(0, books.count - 6) else {
            return
        }

        isLoadingMore = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.isLoadingMore = false }
            do {
                let page = try await catalogService.fetch(url: nextPageURL)
                guard !Task.isCancelled else { return }
                let existingIDs = Set(self.books.map(\.id))
                let fresh = page.books.filter { !existingIDs.contains($0.id) }
                self.books.append(contentsOf: fresh)
                self.nextPageURL = page.nextPageURL
            } catch {
                // Keep existing list intact if pagination fails transiently.
            }
        }
    }

    func existingLocalBook(for catalogBook: PublicCatalogBook) -> Book? {
        let targetTitle = Self.normalizedKey(catalogBook.title)
        let gutenbergIdentifier = "http://www.gutenberg.org/\(catalogBook.gutenbergID)"
        let httpsIdentifier = "https://www.gutenberg.org/\(catalogBook.gutenbergID)"
        return localBooks.first { book in
            if let identifier = book.identifier,
               identifier == gutenbergIdentifier || identifier == httpsIdentifier || identifier.hasSuffix("/\(catalogBook.gutenbergID)") {
                return true
            }
            return Self.normalizedKey(book.title) == targetTitle
        }
    }

    func downloadAndImport(
        _ catalogBook: PublicCatalogBook,
        libraryService: LibraryService
    ) async throws -> Book {
        if let existing = existingLocalBook(for: catalogBook) {
            return existing
        }

        downloadingIDs.insert(catalogBook.id)
        defer { downloadingIDs.remove(catalogBook.id) }

        let tempDirectory = Paths.makeTemporaryURL().url
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let localEPUBURL = tempDirectory.appendingPathComponent("gutenberg-\(catalogBook.gutenbergID).epub")
        try await downloadEPUB(for: catalogBook, destination: localEPUBURL)

        guard let absoluteURL = localEPUBURL.anyURL.absoluteURL else {
            throw LibraryError.downloadFailed(URLError(.badURL))
        }

        let imported = try await libraryService.importPublication(
            from: absoluteURL,
            // The book arrives in the jacket it had here.
            keepsCover: false
        )

        PostHogAnalytics.shared.capture("book_imported", properties: [
            "count": 1,
            "source": "public_domain_library",
            "gutenberg_id": catalogBook.gutenbergID,
        ])
        return imported
    }

    private func loadCategory(_ category: PublicLibraryCategory) {
        loadTask?.cancel()
        isLoading = true
        errorMessage = nil

        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let page = try await catalogService.fetch(category: category)
                guard !Task.isCancelled else { return }
                self.books = page.books
                self.nextPageURL = page.nextPageURL
                self.isLoading = false
            } catch {
                guard !Task.isCancelled else { return }
                self.isLoading = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private func downloadEPUB(for catalogBook: PublicCatalogBook, destination: URL) async throws {
        let candidateURLs = [catalogBook.epubURL, catalogBook.fallbackEpubURL]
        var lastError: Error = URLError(.cannotLoadFromNetwork)

        for remoteURL in candidateURLs {
            var request = URLRequest(url: remoteURL)
            request.timeoutInterval = 45
            request.setValue("PagePilot/2.0 (iOS)", forHTTPHeaderField: "User-Agent")

            do {
                let (downloadedTempURL, response) = try await URLSession.shared.download(for: request)
                defer { try? FileManager.default.removeItem(at: downloadedTempURL) }

                guard let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode) else {
                    lastError = LibraryError.downloadFailed(URLError(.badServerResponse))
                    continue
                }

                if FileManager.default.fileExists(atPath: destination.path) {
                    try? FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.moveItem(at: downloadedTempURL, to: destination)
                return
            } catch {
                lastError = error
            }
        }

        throw LibraryError.downloadFailed(lastError)
    }

    private static func normalizedKey(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "  ", with: " ")
    }
}

// MARK: - Root Public Library View

struct PublicLibraryView: View {
    @StateObject private var viewModel: PublicLibraryViewModel
    @ObservedObject private var availability = PublicLibraryAvailabilityService.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedBook: PublicCatalogBook?
    @State private var showAttributionInfo = false
    @State private var showSettingsSheet = false
    @State private var showBookLimitPaywall = false
    @FocusState private var searchFocused: Bool
    @State private var localizationRefreshID = AppAppearancePreferences.language.rawValue
    @Namespace private var categoryPillNamespace

    let libraryService: LibraryService
    let onOpenBook: @MainActor (Book) -> Void

    init(
        bookRepository: BookRepository,
        libraryService: LibraryService,
        onOpenBook: @escaping @MainActor (Book) -> Void
    ) {
        _viewModel = StateObject(wrappedValue: PublicLibraryViewModel(bookRepository: bookRepository))
        self.libraryService = libraryService
        self.onOpenBook = onOpenBook
    }

    var body: some View {
        Group {
            if availability.isAvailable {
                catalogBody
            } else {
                // Fail-closed guard: never renders catalog content in ineligible storefronts.
                Color.clear
            }
        }
        .background(AppColors.paper.ignoresSafeArea())
        .environment(\.locale, AppAppearancePreferences.locale)
        .id(localizationRefreshID)
        .onReceive(NotificationCenter.default.publisher(for: AppAppearancePreferences.languageDidChange)) { _ in
            localizationRefreshID = AppAppearancePreferences.language.rawValue
            let preferred = PublicLibraryCategory.ordered(for: AppAppearancePreferences.language)
            if !preferred.contains(viewModel.selectedCategory), let first = preferred.first {
                viewModel.selectCategory(first)
            }
        }
        .onAppear {
            viewModel.loadInitialIfNeeded()
        }
        .sheet(item: $selectedBook) { book in
            PublicBookDetailSheet(
                book: book,
                existingBook: viewModel.existingLocalBook(for: book),
                isDownloading: viewModel.downloadingIDs.contains(book.id),
                onReadExisting: { localBook in
                    selectedBook = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        onOpenBook(localBook)
                    }
                },
                onDownloadAndRead: {
                    try await importCatalogBook(book, openImmediately: true)
                },
                onAddToShelfOnly: {
                    try await importCatalogBook(book, openImmediately: false)
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .settingsSheet(isPresented: $showSettingsSheet)
        .sheet(isPresented: $showBookLimitPaywall) {
            PaywallView(context: .bookLimit, analyticsSource: "public_library_book_limit")
        }
        .alert(
            NSLocalizedString("public_library_source_title", comment: ""),
            isPresented: $showAttributionInfo
        ) {
            Button(NSLocalizedString("ok_button", comment: ""), role: .cancel) {}
        } message: {
            Text(NSLocalizedString("public_library_source_message", comment: ""))
        }
    }

    private var isSearching: Bool { searchFocused || !viewModel.activeSearchTerm.isEmpty }

    private var catalogBody: some View {
        VerticalBarAwareReader { hasVerticalBar in
            PaintedReader { layout in
                PaintedTab(layout: layout, title: "public_library_tab",
                           artHeight: layout.paintingHeight(0.46, typeSize, isSearching: isSearching)) {
                    PaintedScene(name: "LibraryGarden", scale: 1.24, point: layout.isWide ? .center : UnitPoint(x: 0.5, y: 0.7),
                                 spot: layout.isWide ? .center : UnitPoint(x: 0.5, y: 0.86)) { _ in }
                        .paintedEdges(layout)
                } actions: {
                    if !hasVerticalBar {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            showSettingsSheet = true
                        } label: {
                            RoundIcon(name: "gearshape", onPainting: !layout.isWide)
                        }
                        .accessibilityLabel(Text("settings_title"))
                        .padding(.trailing, -4)
                    }
                } page: {
                    VStack(spacing: 14) {
                        if !isSearching || layout.isWide { invitation(layout) }
                        searchField
                        categoryPillsRow
                        books(layout)
                    }
                }
                .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: isSearching)
            }
            .verticalBarActions(visible: hasVerticalBar) {
                Button(NSLocalizedString("settings_title", comment: ""), systemImage: "gearshape") {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    showSettingsSheet = true
                }
            }
        }
    }

    private func invitation(_ layout: PaintedLayout) -> some View {
        PaintedWords(title: NSLocalizedString("public_library_headline", comment: ""), layout: layout) {
            // Says where the books come from.
            Button { showAttributionInfo = true } label: {
                let info = Image(systemName: "info.circle")
                ViewThatFits(in: .horizontal) {
                    // A text with a picture in it is measured a little too narrow and may break into a second line without room.
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text("public_library_free_line")
                        info.font(.footnote)
                    }
                    Text("\(Text("public_library_free_line")) \(Text(info).font(.footnote))")
                }
                .font(layout.textFont)
                .foregroundStyle(.primary.opacity(0.62))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .padding(.vertical, -9)
            .accessibilityHint(Text("public_library_source_title"))
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity)
    }

    private var searchField: some View {
        HStack(spacing: 0) {
            PaintedSearchField(prompt: "public_library_search_placeholder", text: $viewModel.searchQuery)
                .focused($searchFocused)
                .onSubmit { viewModel.submitSearch() }
            if isSearching {
                Button("cancel_button") {
                    searchFocused = false
                    viewModel.clearSearch()
                }
                .foregroundStyle(AppColors.accentBlue)
                .frame(minHeight: 44)
                .padding(.leading, 14)
                .transition(.opacity)
            }
        }
    }

    private var categoryPillsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 9) {
                ForEach(viewModel.categories) { category in
                    let isSelected = viewModel.activeSearchTerm.isEmpty && viewModel.selectedCategory == category
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        searchFocused = false
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                            viewModel.selectCategory(category)
                        }
                    } label: {
                        Text(category.localizedTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(isSelected ? AppColors.primaryButtonForeground : AppColors.secondaryText)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 38)
                            .background {
                                if isSelected {
                                    Capsule()
                                        .fill(AppColors.primaryButtonFill)
                                        .matchedGeometryEffect(id: "publicLibCategoryPill", in: categoryPillNamespace)
                                } else {
                                    Capsule()
                                        .fill(AppColors.cardBackground)
                                        .overlay(Capsule().stroke(Color.paintedRim(false, colorScheme), lineWidth: 0.75))
                                }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .contentMargins(.horizontal, 24, for: .scrollContent)
        .padding(.horizontal, -24)
    }

    @ViewBuilder
    private func books(_ layout: PaintedLayout) -> some View {
        let width = max(1, layout.pageWidth)
        let gap: CGFloat = 18
        let columns = typeSize.isAccessibilitySize ? 2 : min(6, max(2, Int((width + gap) / 112)))
        let coverWidth = (width - CGFloat(columns - 1) * gap) / CGFloat(columns)

        if viewModel.isLoading, viewModel.books.isEmpty {
            ShelfRows(items: Array(0..<columns * 2), id: \.self, columns: columns, width: coverWidth, gap: gap, spacing: 33) { _ in
                Rectangle()
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06))
                    .frame(width: coverWidth, height: coverWidth * 1.5)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("public_library_downloading"))
        } else if viewModel.books.isEmpty {
            VStack(spacing: 14) {
                Text(LocalizedStringKey(viewModel.errorMessage == nil ? "public_library_empty_results" : "public_library_load_failed"))
                    .foregroundStyle(AppColors.secondaryText)
                    .multilineTextAlignment(.center)
                if viewModel.errorMessage != nil {
                    Button("paywall_retry_button") { viewModel.retry() }
                        .buttonStyle(PaintedButtonStyle())
                        .frame(maxWidth: 280)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
        } else {
            ShelfRows(items: viewModel.books, id: \.id, columns: columns, width: coverWidth, gap: gap, spacing: 33) { book in
                bookCell(book, width: coverWidth)
                    .onAppear { viewModel.loadMoreIfNeeded(currentBook: book) }
            }
            .padding(.bottom, 9)
            if viewModel.isLoadingMore {
                ProgressView().padding(.vertical, 16)
            }
        }
    }

    /// A book in the jacket that PagePilot paints. Its title is on it.
    private func bookCell(_ book: PublicCatalogBook, width: CGFloat) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            searchFocused = false
            selectedBook = book
        } label: {
            DeskBookJacket(title: book.title, author: book.author)
                .frame(width: width, height: width * 1.5)
                .boundCover()
                .overlay(alignment: .bottomTrailing) {
                    if viewModel.downloadingIDs.contains(book.id) {
                        ProgressView()
                            .scaleEffect(0.72)
                            .tint(.white)
                            .frame(width: 26, height: 26)
                            .background(Color.black.opacity(0.55), in: Circle())
                            .padding(6)
                    } else if viewModel.existingLocalBook(for: book) != nil {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, AppColors.actionFill)
                            .padding(6)
                            .accessibilityLabel(Text("public_library_in_shelf"))
                    }
                }
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text([book.title, book.author].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityValue(Text(LocalizedStringKey(viewModel.existingLocalBook(for: book) == nil ? "" : "public_library_in_shelf")))
    }

    @MainActor
    private func importCatalogBook(_ book: PublicCatalogBook, openImmediately: Bool) async throws {
        do {
            let imported = try await viewModel.downloadAndImport(book, libraryService: libraryService)
            if openImmediately {
                selectedBook = nil
                try? await Task.sleep(for: .milliseconds(160))
                onOpenBook(imported)
            }
        } catch LibraryError.bookLimitReached {
            selectedBook = nil
            try? await Task.sleep(for: .milliseconds(200))
            showBookLimitPaywall = true
        }
    }
}

// MARK: - Book Detail & 1-Tap Read Sheet

private struct PublicBookDetailSheet: View {
    @Environment(\.dismiss) private var dismiss

    let book: PublicCatalogBook
    let existingBook: Book?
    let isDownloading: Bool
    let onReadExisting: (Book) -> Void
    let onDownloadAndRead: () async throws -> Void
    let onAddToShelfOnly: () async throws -> Void

    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 0) {
                DeskBookJacket(title: book.title, author: book.author)
                    .frame(width: 120, height: 180)
                    .boundCover()
                    .accessibilityHidden(true)
                Text(book.title)
                    .font(.system(.title2, design: .serif, weight: .bold))
                    .foregroundStyle(AppColors.primaryText)
                    .padding(.top, 20)
                    .accessibilityAddTraits(.isHeader)
                if let author = book.author {
                    Text(author)
                        .font(.subheadline)
                        .foregroundStyle(AppColors.secondaryText)
                        .padding(.top, 4)
                }
                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(.top, 12)
                }

                if let existingBook {
                    Button("public_library_open_now") {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        onReadExisting(existingBook)
                    }
                    .buttonStyle(PaintedButtonStyle())
                    .padding(.top, 22)
                } else {
                    let isBusy = isWorking || isDownloading
                    Button { runAction(openAfter: true) } label: {
                        HStack(spacing: 10) {
                            if isBusy { ProgressView().tint(AppColors.primaryButtonForeground) }
                            Text(LocalizedStringKey(isBusy ? "public_library_downloading" : "public_library_download_and_read"))
                        }
                    }
                    .buttonStyle(PaintedButtonStyle())
                    .padding(.top, 22)
                    Button { runAction(openAfter: false) } label: {
                        Text("public_library_add_to_shelf")
                            .font(.body.weight(.medium))
                            .foregroundStyle(AppColors.accentBlue)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .padding(.top, 6)
                    .opacity(isBusy ? 0.4 : 1)
                    .disabled(isBusy)
                }

                Text("public_library_source_footnote")
                    .font(.footnote)
                    .foregroundStyle(AppColors.secondaryText)
                    .padding(.top, 10)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.top, 36)
            .padding(.bottom, 20)
        }
        .background(AppColors.paper.ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            SheetCloseButton(usesInlineOverlayStyle: true) { dismiss() }.padding(16)
        }
    }

    private func runAction(openAfter: Bool) {
        guard !isWorking else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        isWorking = true
        errorMessage = nil

        Task {
            do {
                if openAfter {
                    try await onDownloadAndRead()
                } else {
                    try await onAddToShelfOnly()
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }
}
