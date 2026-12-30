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

    init(bookRepository: BookRepository, catalogService: PublicLibraryCatalogService = .shared) {
        self.bookRepository = bookRepository
        self.catalogService = catalogService
        self.selectedCategory = PublicLibraryCategory.ordered(for: AppAppearancePreferences.language).first ?? .popular

        bookRepository.all()
            .receive(on: DispatchQueue.main)
            .sink(receiveCompletion: { _ in }, receiveValue: { [weak self] in self?.localBooks = $0 })
            .store(in: &cancellables)
    }

    var categories: [PublicLibraryCategory] { PublicLibraryCategory.ordered(for: AppAppearancePreferences.language) }

    func loadInitialIfNeeded() {
        guard PublicLibraryAvailabilityService.shared.isAvailable, books.isEmpty, !isLoading else { return }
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
        guard let trimmed = searchQuery.trimmedNonEmpty else { clearSearch(); return }
        activeSearchTerm = trimmed
        loadPage { [catalogService] in try await catalogService.search(query: trimmed) }
    }

    func clearSearch() {
        searchQuery = ""
        guard !activeSearchTerm.isEmpty else { return }
        activeSearchTerm = ""
        loadCategory(selectedCategory)
    }

    func retry() {
        activeSearchTerm.isEmpty ? loadCategory(selectedCategory) : submitSearch()
    }

    func loadMoreIfNeeded(currentBook: PublicCatalogBook) {
        guard PublicLibraryAvailabilityService.shared.isAvailable,
              let nextPageURL, !isLoading, !isLoadingMore,
              let index = books.firstIndex(where: { $0.id == currentBook.id }),
              index >= max(0, books.count - 6) else { return }

        isLoadingMore = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.isLoadingMore = false }
            if let page = try? await catalogService.fetch(url: nextPageURL), !Task.isCancelled {
                let existingIDs = Set(self.books.map(\.id))
                self.books.append(contentsOf: page.books.filter { !existingIDs.contains($0.id) })
                self.nextPageURL = page.nextPageURL
            }
        }
    }

    func existingLocalBook(for catalogBook: PublicCatalogBook) -> Book? {
        let targetTitle = Self.normalizedKey(catalogBook.title)
        let httpID = "http://www.gutenberg.org/\(catalogBook.gutenbergID)"
        let httpsID = "https://www.gutenberg.org/\(catalogBook.gutenbergID)"
        return localBooks.first { book in
            if let id = book.identifier,
               id == httpID || id == httpsID || id.hasSuffix("/\(catalogBook.gutenbergID)") { return true }
            return Self.normalizedKey(book.title) == targetTitle
        }
    }

    func downloadAndImport(_ catalogBook: PublicCatalogBook, libraryService: LibraryService) async throws -> Book {
        if let existing = existingLocalBook(for: catalogBook) { return existing }
        try await libraryService.ensureCanImport(additionalBookCount: 1)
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

        let imported = try await libraryService.importPublication(from: absoluteURL, keepsCover: false)
        PostHogAnalytics.shared.capture("book_imported", properties: [
            "count": 1, "source": "public_domain_library", "gutenberg_id": catalogBook.gutenbergID,
        ])
        return imported
    }

    private func loadCategory(_ category: PublicLibraryCategory) {
        loadPage { [catalogService] in try await catalogService.fetch(category: category) }
    }

    private func loadPage(_ fetch: @escaping @Sendable () async throws -> PublicLibraryPage) {
        loadTask?.cancel()
        isLoading = true
        errorMessage = nil
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let page = try await fetch()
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
        var lastError: Error = URLError(.cannotLoadFromNetwork)
        for remoteURL in [catalogBook.epubURL, catalogBook.fallbackEpubURL] {
            var request = URLRequest(url: remoteURL)
            request.timeoutInterval = 45
            request.setValue("PagePilot/2.0 (iOS)", forHTTPHeaderField: "User-Agent")
            do {
                let (downloadedTempURL, response) = try await URLSession.shared.download(for: request)
                defer { try? FileManager.default.removeItem(at: downloadedTempURL) }
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                    lastError = LibraryError.downloadFailed(URLError(.badServerResponse))
                    continue
                }
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: downloadedTempURL, to: destination)
                return
            } catch { lastError = error }
        }
        throw LibraryError.downloadFailed(lastError)
    }

    private static func normalizedKey(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "  ", with: " ")
    }
}

// MARK: - Root Public Library View

struct PublicLibraryView: View {
    @StateObject private var viewModel: PublicLibraryViewModel
    @StateObject private var recommender: BookRecommendationViewModel
    @ObservedObject private var availability = PublicLibraryAvailabilityService.shared
    @ObservedObject private var intelligenceEngine = ReadingIntelligenceEngine.shared
    @ObservedObject private var proPurchase = ProPurchaseManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum LibraryPaywall: String, Identifiable {
        case bookLimit, aiBookPicker
        var id: String { rawValue }
        var context: PaywallContext {
            switch self {
            case .bookLimit: return .bookLimit
            case .aiBookPicker: return .aiBookPicker
            }
        }
        var analyticsSource: String {
            switch self {
            case .bookLimit: return "public_library_book_limit"
            case .aiBookPicker: return "public_library_for_you_pro"
            }
        }
    }

    @State private var isForYouSelected = false
    @State private var isImportingRecommendation = false
    @State private var recommendationActionError: String?
    @State private var selectedBook: PublicCatalogBook?
    @State private var showAttributionInfo = false
    @State private var showSettingsSheet = false
    @State private var activePaywall: LibraryPaywall?
    @FocusState private var searchFocused: Bool
    @State private var localizationRefreshID = AppAppearancePreferences.language.rawValue
    @Namespace private var categoryPillNamespace

    let libraryService: LibraryService
    let onOpenBook: @MainActor (Book) -> Void

    init(bookRepository: BookRepository, libraryService: LibraryService, onOpenBook: @escaping @MainActor (Book) -> Void) {
        _viewModel = StateObject(wrappedValue: PublicLibraryViewModel(bookRepository: bookRepository))
        _recommender = StateObject(wrappedValue: BookRecommendationViewModel(bookRepository: bookRepository))
        self.libraryService = libraryService
        self.onOpenBook = onOpenBook
    }

    var body: some View {
        Group {
            if availability.isAvailable { catalogBody } else { Color.clear }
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
            recommender.handleLanguageChange(reloadIfActive: showsForYouInline && proPurchase.hasProAccess)
        }
        .onChange(of: proPurchase.hasProAccess) { _, hasPro in
            if hasPro, showsForYouInline {
                intelligenceEngine.refreshAvailability(prewarm: true)
                recommender.loadInitialIfNeeded()
            }
        }
        .onAppear {
            viewModel.loadInitialIfNeeded()
            if proPurchase.hasProAccess {
                intelligenceEngine.refreshAvailability(prewarm: true)
            }
        }
        .sheet(item: $selectedBook) { book in
            PublicBookDetailSheet(
                book: book,
                existingBook: viewModel.existingLocalBook(for: book),
                isDownloading: viewModel.downloadingIDs.contains(book.id),
                onReadExisting: { localBook in
                    selectedBook = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { onOpenBook(localBook) }
                },
                onDownloadAndRead: { try await importCatalogBook(book, openImmediately: true) },
                onAddToShelfOnly: { try await importCatalogBook(book, openImmediately: false) }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .settingsSheet(isPresented: $showSettingsSheet)
        .sheet(item: $activePaywall) { paywall in
            PaywallView(context: paywall.context, analyticsSource: paywall.analyticsSource)
        }
        .alert("public_library_source_title".localized, isPresented: $showAttributionInfo) {
            Button("ok_button".localized, role: .cancel) {}
        } message: {
            Text("public_library_source_message".localized)
        }
    }

    private var isSearching: Bool { searchFocused || !viewModel.activeSearchTerm.isEmpty }
    private var showsForYouInline: Bool { isForYouSelected && !isSearching }

    private var catalogBody: some View {
        VerticalBarAwareReader { hasVerticalBar in
            PaintedReader { layout in
                PaintedTab(layout: layout, title: "public_library_tab",
                           artHeight: layout.paintingHeight(showsForYouInline ? 0.27 : 0.46, typeSize, isSearching: isSearching)) {
                    PaintedScene(name: "LibraryGarden", scale: 1.24, point: layout.isWide ? .center : UnitPoint(x: 0.5, y: 0.7),
                                 spot: layout.isWide ? .center : UnitPoint(x: 0.5, y: 0.86)) { _ in }
                        .paintedEdges(layout)
                } actions: {
                    if !hasVerticalBar {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            showSettingsSheet = true
                        } label: { RoundIcon(name: "gearshape", onPainting: !layout.isWide) }
                        .accessibilityLabel(Text("settings_title"))
                        .padding(.trailing, -4)
                    }
                } page: {
                    VStack(spacing: showsForYouInline ? 10 : 14) {
                        if !isSearching || layout.isWide { invitation(layout) }
                        if !showsForYouInline || layout.isWide { searchField }
                        categoryPillsRow
                        if showsForYouInline { forYouSection(layout) } else { books(layout) }
                    }
                }
                .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: isSearching)
                .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: showsForYouInline)
            }
            .verticalBarActions(visible: hasVerticalBar) {
                Button("settings_title".localized, systemImage: "gearshape") {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    showSettingsSheet = true
                }
            }
        }
    }

    private func invitation(_ layout: PaintedLayout) -> some View {
        PaintedWords(title: "public_library_headline".localized, layout: layout) {
            Button { showAttributionInfo = true } label: {
                let info = Image(systemName: "info.circle")
                ViewThatFits(in: .horizontal) {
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
        .multilineTextAlignment(.center).frame(maxWidth: 480).frame(maxWidth: .infinity)
    }

    private var searchField: some View {
        HStack(spacing: 0) {
            PaintedSearchField(prompt: "public_library_search_placeholder", text: $viewModel.searchQuery)
                .focused($searchFocused)
                .onSubmit {
                    isForYouSelected = false
                    viewModel.submitSearch()
                }
            if isSearching {
                Button("cancel_button") {
                    searchFocused = false
                    viewModel.clearSearch()
                }
                .foregroundStyle(AppColors.accentBlue)
                .frame(minHeight: 44).padding(.leading, 14)
                .transition(.opacity)
            }
        }
    }

    private var categoryPillsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 9) {
                categoryPill(isSelected: showsForYouInline) {
                    viewModel.clearSearch()
                    recommendationActionError = nil
                    isForYouSelected = true
                    if proPurchase.hasProAccess {
                        intelligenceEngine.refreshAvailability(prewarm: true)
                        recommender.loadInitialIfNeeded()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkle").font(.caption.weight(.bold)).accessibilityHidden(true)
                        Text("public_library_for_you_pill")
                        if !proPurchase.hasProAccess {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .opacity(showsForYouInline ? 0.82 : 0.62)
                                .accessibilityHidden(true)
                        }
                    }
                }
                ForEach(viewModel.categories) { category in
                    let isSelected = !showsForYouInline && viewModel.activeSearchTerm.isEmpty && viewModel.selectedCategory == category
                    categoryPill(isSelected: isSelected) {
                        isForYouSelected = false
                        viewModel.selectCategory(category)
                    } label: { Text(category.localizedTitle) }
                }
            }
        }
        .contentMargins(.horizontal, 24, for: .scrollContent)
        .padding(.horizontal, -24)
    }

    private func categoryPill<Label: View>(isSelected: Bool, action: @escaping () -> Void, @ViewBuilder label: () -> Label) -> some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            searchFocused = false
            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82), action)
        } label: {
            label()
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isSelected ? AppColors.primaryButtonForeground : AppColors.secondaryText)
                .padding(.horizontal, 16)
                .frame(minHeight: 38)
                .background {
                    if isSelected {
                        Capsule().fill(AppColors.primaryButtonFill)
                            .matchedGeometryEffect(id: "publicLibCategoryPill", in: categoryPillNamespace)
                    } else {
                        Capsule().fill(AppColors.cardBackground)
                            .overlay(Capsule().stroke(Color.paintedRim(false, colorScheme), lineWidth: 0.75))
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Inline Apple Intelligence 「✦ 为你挑」 (Native Wooden Shelf Style)

    private func forYouCoverWidth(_ layout: PaintedLayout) -> CGFloat {
        if typeSize.isAccessibilitySize { return 96 }
        return layout.isWide ? 126 : 114
    }

    private func forYouSection(_ layout: PaintedLayout) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            forYouMoodStrip
            if !proPurchase.hasProAccess {
                forYouProLockedRow(layout)
            } else if recommender.isLoading && recommender.currentPick == nil {
                forYouLoadingRow(layout)
            } else if let pick = recommender.currentPick {
                forYouPickRow(pick, layout: layout)
            } else {
                emptyRetryView(
                    text: Text(recommender.errorMessage ?? "public_library_ai_empty".localized).font(.subheadline),
                    maxButtonWidth: 260, verticalPadding: 28
                ) { recommender.retry() }
            }
        }
        .padding(.bottom, 16)
    }

    private var forYouMoodStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(Array(recommender.availableMoods.enumerated()), id: \.element.id) { index, mood in
                    if index > 0 {
                        Text(verbatim: "·").font(.subheadline).foregroundStyle(AppColors.tertiaryText)
                            .padding(.horizontal, 8).accessibilityHidden(true)
                    }
                    let isSelected = recommender.selectedMood == mood
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        recommendationActionError = nil
                        if proPurchase.hasProAccess {
                            recommender.selectMood(mood)
                        } else {
                            recommender.selectedMood = mood
                        }
                    } label: {
                        Text(mood.localizedTitle)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? AppColors.primaryText : AppColors.secondaryText)
                            .padding(.vertical, 8)
                            .overlay(alignment: .bottom) {
                                if isSelected { Rectangle().fill(AppColors.primaryText).frame(height: 1.5).padding(.bottom, 4) }
                            }
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .contentMargins(.horizontal, 24, for: .scrollContent)
        .padding(.horizontal, -24).padding(.vertical, -4)
    }

    private func forYouProLockedRow(_ layout: PaintedLayout) -> some View {
        let coverWidth = forYouCoverWidth(layout)
        let coverHeight = coverWidth * 1.5
        let mysteryCover = ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.16, green: 0.21, blue: 0.30),
                    Color(red: 0.10, green: 0.13, blue: 0.19)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RoundedRectangle(cornerRadius: 2)
                .stroke(Color(red: 0.87, green: 0.72, blue: 0.49).opacity(0.32), lineWidth: 0.85)
                .padding(8)
            VStack(spacing: 10) {
                Image(systemName: "sparkle")
                    .font(.system(size: coverWidth * 0.26, weight: .regular))
                    .foregroundStyle(Color(red: 0.92, green: 0.78, blue: 0.56))
                Text("PRO")
                    .font(.system(size: 10, weight: .bold, design: .serif))
                    .tracking(2.2)
                    .foregroundStyle(Color(red: 0.92, green: 0.78, blue: 0.56).opacity(0.82))
            }
        }
        .frame(width: coverWidth, height: coverHeight)
        .boundCover()
        .accessibilityHidden(true)

        let textAlignment: HorizontalAlignment = typeSize.isAccessibilitySize ? .center : .leading
        let copyBlock = VStack(alignment: textAlignment, spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: "sparkle")
                    .font(.caption2.weight(.bold))
                Text("PagePilot Pro")
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(AppColors.accentBlue)
            .padding(.bottom, 6)

            Text("public_library_ai_pro_title")
                .font(.system(.title3, design: .serif, weight: .bold))
                .foregroundStyle(AppColors.primaryText)
                .lineLimit(2)
                .minimumScaleFactor(0.88)
                .fixedSize(horizontal: false, vertical: true)

            Text("public_library_ai_pro_subtitle")
                .font(.subheadline)
                .foregroundStyle(AppColors.primaryText.opacity(0.78))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
        }
        .multilineTextAlignment(typeSize.isAccessibilitySize ? .center : .leading)
        .frame(maxWidth: .infinity, alignment: typeSize.isAccessibilitySize ? .center : .leading)

        return VStack(spacing: 0) {
            if typeSize.isAccessibilitySize {
                VStack(spacing: 0) { mysteryCover; forYouShelfPlank }
                copyBlock.padding(.top, 16)
            } else {
                VStack(spacing: 0) {
                    HStack(alignment: .bottom, spacing: 18) {
                        mysteryCover
                        copyBlock
                            .padding(.bottom, 8)
                            .frame(maxWidth: .infinity, minHeight: coverHeight, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    forYouShelfPlank
                }
                .frame(maxWidth: layout.isWide ? 540 : .infinity)
            }

            Button("public_library_ai_pro_cta") {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                activePaywall = .aiBookPicker
            }
            .buttonStyle(PaintedButtonStyle())
            .frame(maxWidth: 440)
            .padding(.top, 20)

            Text("public_library_ai_pro_footnote")
                .font(.caption)
                .foregroundStyle(AppColors.tertiaryText)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
        }
        .padding(.top, 4)
    }

    private func forYouLoadingRow(_ layout: PaintedLayout) -> some View {
        let coverWidth = forYouCoverWidth(layout)
        let coverHeight = coverWidth * 1.5
        let placeholderFill = Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06)
        return VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 18) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(placeholderFill)
                    .frame(width: coverWidth, height: coverHeight)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(AppColors.secondaryText)
                        Text("public_library_ai_picking").font(.subheadline).foregroundStyle(AppColors.secondaryText)
                    }
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(placeholderFill)
                        .frame(width: 96, height: 11)
                    VStack(alignment: .leading, spacing: 7) {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.045))
                            .frame(height: 11).frame(maxWidth: .infinity)
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.045))
                            .frame(height: 11).frame(maxWidth: 148)
                    }
                    .padding(.top, 4)
                }
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity, minHeight: coverHeight, maxHeight: coverHeight, alignment: .leading)
            }
            forYouShelfPlank
        }
        .frame(maxWidth: layout.isWide ? 540 : .infinity)
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
        .padding(.bottom, 24)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("public_library_ai_picking"))
    }

    private var forYouShelfPlank: some View {
        Image(decorative: "ShelfBoard")
            .resizable().frame(height: 9).clipShape(RoundedRectangle(cornerRadius: 1.5))
            .shadow(color: Color(red: 0.27, green: 0.16, blue: 0.05).opacity(0.28), radius: 4, y: 4)
            .padding(.horizontal, -10)
    }

    private func forYouPickRow(_ pick: BookRecommendationResult, layout: PaintedLayout) -> some View {
        let coverWidth = forYouCoverWidth(layout)
        let coverHeight = coverWidth * 1.5
        let catalogBook = pick.candidate.catalogBook
        let existingLocal = pick.candidate.localBook ?? catalogBook.flatMap(viewModel.existingLocalBook(for:))
        let isBusy = isImportingRecommendation || catalogBook.map { viewModel.downloadingIDs.contains($0.id) } == true

        let coverArt = Group {
            if let local = pick.candidate.localBook {
                DeskBookCoverView(bookId: local.id, title: local.title, author: local.authors, coverPath: local.coverPath, maxPixelSize: 420)
            } else {
                DeskBookJacket(title: pick.candidate.title, author: pick.candidate.author)
            }
        }

        let coverButton = Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            if let catalogBook { selectedBook = catalogBook } else if let local = pick.candidate.localBook { onOpenBook(local) }
        } label: {
            coverArt
                .frame(width: coverWidth, height: coverHeight)
                .boundCover()
                .overlay(alignment: .bottomTrailing) {
                    if existingLocal != nil, catalogBook != nil { shelfCheckmarkBadge(size: 19) }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text([pick.candidate.title, pick.candidate.author].compactMap { $0 }.joined(separator: ", ")))

        let textAlignment: HorizontalAlignment = typeSize.isAccessibilitySize ? .center : .leading
        let bookTextBlock = VStack(alignment: textAlignment, spacing: 0) {
            Text(pick.candidate.title)
                .font(.system(.title3, design: .serif, weight: .bold))
                .foregroundStyle(AppColors.primaryText)
                .lineLimit(2)
                .minimumScaleFactor(0.88)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let author = pick.candidate.author, !author.isEmpty {
                Text(author)
                    .font(.subheadline)
                    .foregroundStyle(AppColors.secondaryText)
                    .lineLimit(1)
                    .padding(.top, 3)
            }
            Text(pick.reason)
                .font(.subheadline)
                .foregroundStyle(AppColors.primaryText.opacity(0.82))
                .lineSpacing(3)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
        }
        .multilineTextAlignment(typeSize.isAccessibilitySize ? .center : .leading)
        .frame(maxWidth: .infinity, alignment: typeSize.isAccessibilitySize ? .center : .leading)
        .opacity(recommender.isLoading ? 0.45 : 1)

        let addOnlyButton = Group {
            if existingLocal == nil, let catalogBook {
                Button { runRecommendationImport(catalogBook, openImmediately: false, mood: pick.mood) } label: {
                    Text("public_library_add_to_shelf")
                        .font(.body.weight(.medium)).foregroundStyle(AppColors.accentBlue)
                        .lineLimit(1).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(isBusy || recommender.isLoading).opacity(isBusy ? 0.4 : 1)
            }
        }

        let pickAnotherButton = Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            recommendationActionError = nil
            recommender.pickAnother()
        } label: {
            HStack(spacing: 5) {
                if recommender.isLoading { ProgressView().controlSize(.small).tint(AppColors.secondaryText) }
                else { Image(systemName: "arrow.clockwise").font(.footnote.weight(.semibold)).accessibilityHidden(true) }
                Text("public_library_ai_pick_another").lineLimit(1)
            }
            .font(.body.weight(.medium)).foregroundStyle(AppColors.secondaryText)
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(isBusy || recommender.isLoading)

        return VStack(spacing: 0) {
            if typeSize.isAccessibilitySize {
                VStack(spacing: 0) { coverButton; forYouShelfPlank }
                bookTextBlock.padding(.top, 16)
            } else {
                VStack(spacing: 0) {
                    HStack(alignment: .bottom, spacing: 18) {
                        coverButton
                        bookTextBlock
                            .padding(.bottom, 6)
                            .frame(maxWidth: .infinity, minHeight: coverHeight, maxHeight: coverHeight, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    forYouShelfPlank
                }
                .frame(maxWidth: layout.isWide ? 540 : .infinity)
            }

            if let error = recommendationActionError {
                Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center).padding(.top, 14)
            }

            Group {
                if let existingLocal {
                    Button("public_library_open_now") {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        Analytics.shared.log(.aiBookRecommendationAction(action: "open_existing", mood: pick.mood.rawValue))
                        onOpenBook(existingLocal)
                    }
                    .buttonStyle(PaintedButtonStyle())
                } else if let catalogBook {
                    Button { runRecommendationImport(catalogBook, openImmediately: true, mood: pick.mood) } label: {
                        DownloadReadButtonLabel(isBusy: isBusy)
                    }
                    .buttonStyle(PaintedButtonStyle()).disabled(isBusy || recommender.isLoading)
                }
            }
            .frame(maxWidth: 440).padding(.top, 18)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 28) { addOnlyButton; pickAnotherButton }
                VStack(spacing: 2) { addOnlyButton; pickAnotherButton }
            }
            .padding(.top, 6)

            let usesAIFootnote = pick.usedAppleIntelligence || intelligenceEngine.effectiveAvailability.isSimulated
            let footnoteKey = pick.candidate.localBook != nil
                ? (usesAIFootnote ? "public_library_ai_footnote_shelf" : "public_library_local_footnote_shelf")
                : (usesAIFootnote ? "public_library_ai_footnote_catalog" : "public_library_local_footnote_catalog")
            HStack(spacing: 6) {
                Text(LocalizedStringKey(footnoteKey))
                if intelligenceEngine.effectiveAvailability.isSimulated {
                    Text(verbatim: "·").accessibilityHidden(true)
                    Text("ai_badge_simulated_preview").foregroundStyle(.orange)
                }
            }
            .font(.caption).foregroundStyle(AppColors.tertiaryText).multilineTextAlignment(.center).padding(.top, 4)
        }
        .padding(.top, 4)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: pick.candidate.id)
    }

    private func runRecommendationImport(_ book: PublicCatalogBook, openImmediately: Bool, mood: BookRecommendationMood) {
        guard !isImportingRecommendation else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        isImportingRecommendation = true
        recommendationActionError = nil
        Analytics.shared.log(.aiBookRecommendationAction(action: openImmediately ? "download_and_read" : "add_to_shelf", mood: mood.rawValue))
        Task { @MainActor in
            defer { isImportingRecommendation = false }
            do { try await importCatalogBook(book, openImmediately: openImmediately) }
            catch { recommendationActionError = error.localizedDescription }
        }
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
            emptyRetryView(
                text: Text(LocalizedStringKey(viewModel.errorMessage == nil ? "public_library_empty_results" : "public_library_load_failed")),
                maxButtonWidth: 280, verticalPadding: 36,
                retry: viewModel.errorMessage != nil ? { viewModel.retry() } : nil
            )
        } else {
            ShelfRows(items: viewModel.books, id: \.id, columns: columns, width: coverWidth, gap: gap, spacing: 33) { book in
                bookCell(book, width: coverWidth).onAppear { viewModel.loadMoreIfNeeded(currentBook: book) }
            }
            .padding(.bottom, 9)
            if viewModel.isLoadingMore { ProgressView().padding(.vertical, 16) }
        }
    }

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
                        ProgressView().scaleEffect(0.72).tint(.white)
                            .frame(width: 26, height: 26)
                            .background(Color.black.opacity(0.55), in: Circle())
                            .padding(6)
                    } else if viewModel.existingLocalBook(for: book) != nil {
                        shelfCheckmarkBadge(size: 20).accessibilityLabel(Text("public_library_in_shelf"))
                    }
                }
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text([book.title, book.author].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityValue(Text(LocalizedStringKey(viewModel.existingLocalBook(for: book) == nil ? "" : "public_library_in_shelf")))
    }

    private func shelfCheckmarkBadge(size: CGFloat) -> some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: size, weight: .semibold))
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, AppColors.actionFill)
            .padding(6)
    }

    private func emptyRetryView<Message: View>(text: Message, maxButtonWidth: CGFloat, verticalPadding: CGFloat, retry: (() -> Void)?) -> some View {
        VStack(spacing: 14) {
            text.foregroundStyle(AppColors.secondaryText).multilineTextAlignment(.center)
            if let retry {
                Button("paywall_retry_button", action: retry)
                    .buttonStyle(PaintedButtonStyle()).frame(maxWidth: maxButtonWidth)
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, verticalPadding)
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
            activePaywall = .bookLimit
        }
    }
}

private struct DownloadReadButtonLabel: View {
    let isBusy: Bool
    var body: some View {
        HStack(spacing: 10) {
            if isBusy { ProgressView().tint(AppColors.primaryButtonForeground) }
            Text(LocalizedStringKey(isBusy ? "public_library_downloading" : "public_library_download_and_read"))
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
                    .frame(width: 120, height: 180).boundCover().accessibilityHidden(true)
                Text(book.title)
                    .font(.system(.title2, design: .serif, weight: .bold))
                    .foregroundStyle(AppColors.primaryText).padding(.top, 20)
                    .accessibilityAddTraits(.isHeader)
                if let author = book.author {
                    Text(author).font(.subheadline).foregroundStyle(AppColors.secondaryText).padding(.top, 4)
                }
                if let errorMessage {
                    Text(errorMessage).font(.footnote).foregroundStyle(.red).padding(.top, 12)
                }

                if let existingBook {
                    Button("public_library_open_now") {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        onReadExisting(existingBook)
                    }
                    .buttonStyle(PaintedButtonStyle()).padding(.top, 22)
                } else {
                    let isBusy = isWorking || isDownloading
                    Button { runAction(openAfter: true) } label: { DownloadReadButtonLabel(isBusy: isBusy) }
                        .buttonStyle(PaintedButtonStyle()).padding(.top, 22)
                    Button { runAction(openAfter: false) } label: {
                        Text("public_library_add_to_shelf")
                            .font(.body.weight(.medium)).foregroundStyle(AppColors.accentBlue)
                            .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                    }
                    .padding(.top, 6).opacity(isBusy ? 0.4 : 1).disabled(isBusy)
                }

                Text("public_library_source_footnote")
                    .font(.footnote).foregroundStyle(AppColors.secondaryText).padding(.top, 10)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 480).frame(maxWidth: .infinity)
            .padding(.horizontal, 24).padding(.top, 36).padding(.bottom, 20)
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
                if openAfter { try await onDownloadAndRead() } else { try await onAddToShelfOnly() }
            } catch {
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }
}
