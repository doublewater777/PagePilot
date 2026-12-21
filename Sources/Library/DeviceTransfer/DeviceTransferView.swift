//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import ReadiumShared
import SwiftUI

struct DeviceTransferView: View {
    let books: [Book]
    let library: LibraryService
    @State private var selectedTab = 0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TabView(selection: $selectedTab) {
                SendBooksView(books: books)
                    .tabItem { Label("transfer_tab_send".localized, systemImage: "arrow.up.circle") }
                    .tag(0)
                ReceiveBooksView(library: library)
                    .tabItem { Label("transfer_tab_receive".localized, systemImage: "arrow.down.circle") }
                    .tag(1)
            }
            .navigationTitle("transfer_title".localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { SheetCloseButton { dismiss() } } }
        }
    }
}

// MARK: - Send Tab

private struct SendBooksView: View {
    let books: [Book]

    @ObservedObject private var service = DeviceTransferService.shared
    @State private var selectedBooks: Set<Book.Id> = []
    @State private var isSending = false
    @State private var sendProgress: [Book.Id: SendState] = [:]
    @State private var errorMessage: String?
    @State private var coverImages: [Book.Id: UIImage] = [:]
    private let coverLoader = CoverImageLoader()

    private enum SendState { case sending, done, failed }

    var body: some View {
        VStack(spacing: 0) {
            peerStatusBar
            if books.isEmpty { emptyLibraryView } else { bookList }
            if !selectedBooks.isEmpty { sendBar }
        }
        .background(AppColors.paper.ignoresSafeArea())
        .onAppear { service.startDiscovery() }
        .onDisappear { service.stopDiscovery() }
    }

    private var peerStatusBar: some View {
        HStack(spacing: 8) {
            if service.discoveredPeers.isEmpty {
                ProgressView().controlSize(.small)
                Text("transfer_searching".localized).font(.footnote).foregroundStyle(.secondary)
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("transfer_peers_found".localized(service.discoveredPeers.count)).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var bookList: some View {
        List(books, id: \.id) { book in
            let bookId = book.id!
            let state = sendProgress[bookId]
            HStack(spacing: 14) {
                Image(systemName: selectedBooks.contains(bookId) ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selectedBooks.contains(bookId) ? .blue : .secondary).font(.title3)

                coverThumbnail(for: book)
                    .frame(width: 36, height: 52).clipShape(RoundedRectangle(cornerRadius: 4))
                    .task(id: bookId) {
                        guard let coverURL = book.cover?.url else { return }
                        if let image = await coverLoader.load(url: coverURL, bookId: bookId.rawValue) {
                            coverImages[bookId] = image
                        }
                    }

                VStack(alignment: .leading, spacing: 2) {
                    Text(book.title).font(.system(size: 15, weight: .medium)).lineLimit(2)
                    if let authors = book.authors {
                        Text(authors).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                if let state {
                    switch state {
                    case .sending: ProgressView().controlSize(.small)
                    case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                guard state == nil else { return }
                if selectedBooks.remove(bookId) == nil { selectedBooks.insert(bookId) }
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
    }

    private var sendBar: some View {
        VStack(spacing: 0) {
            Divider()
            VStack(spacing: 8) {
                if let error = errorMessage {
                    Text(error).font(.caption).foregroundStyle(.red).multilineTextAlignment(.center)
                }
                if service.discoveredPeers.isEmpty {
                    Text("transfer_no_peers_hint".localized)
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                } else {
                    ForEach(service.discoveredPeers) { peer in
                        Button { sendSelected(to: peer) } label: {
                            HStack {
                                Image(systemName: "ipad.and.iphone")
                                Text("transfer_send_to".localized(peer.name)).fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity).frame(height: 48)
                            .background(AppColors.primaryButtonFill)
                            .foregroundStyle(AppColors.primaryButtonForeground)
                            .cornerRadius(12)
                        }
                        .disabled(isSending)
                    }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12).background(AppColors.paper)
        }
    }

    private var emptyLibraryView: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "books.vertical").font(.system(size: 44)).foregroundStyle(.secondary)
            Text("transfer_empty_library".localized).font(.subheadline).foregroundStyle(.secondary)
            Spacer()
        }
    }

    private func sendSelected(to peer: TransferPeer) {
        guard !isSending else { return }
        isSending = true
        errorMessage = nil
        let booksToSend = books.filter { selectedBooks.contains($0.id!) }

        Task { @MainActor in
            defer { isSending = false }
            for book in booksToSend {
                guard let bookId = book.id else { continue }
                sendProgress[bookId] = .sending
                do {
                    guard let fileURL = try? book.absoluteFileURL() else { sendProgress[bookId] = .failed; continue }
                    try await DeviceTransferService.shared.sendBook(at: fileURL, to: peer) { _ in }
                    sendProgress[bookId] = .done
                } catch {
                    sendProgress[bookId] = .failed
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    @ViewBuilder
    private func coverThumbnail(for book: Book) -> some View {
        if let bookId = book.id, let image = coverImages[bookId] {
            Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
        } else {
            ZStack {
                Color.teal.opacity(0.3)
                Text(String(book.title.prefix(1))).font(.system(size: 14, weight: .bold)).foregroundStyle(.teal)
            }
        }
    }
}

// MARK: - Receive Tab

private struct ReceiveBooksView: View {
    let library: LibraryService
    @ObservedObject private var service = DeviceTransferService.shared

    var body: some View {
        VStack(spacing: 32) {
            Spacer()
            Image(systemName: service.isReceiving ? "antenna.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(service.isReceiving ? .blue : .secondary)
                .symbolEffect(.pulse, isActive: service.isReceiving)

            VStack(spacing: 8) {
                Text((service.isReceiving ? "transfer_receiving_active" : "transfer_receiving_idle").localized).font(.headline)
                Text("transfer_receiving_hint".localized)
                    .font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal, 32)
            }

            if service.receivedCount > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("transfer_received_count".localized(service.receivedCount)).font(.subheadline.weight(.medium))
                }
            }
            Spacer()

            Button {
                service.isReceiving ? service.stopReceiving() : service.startReceiving()
            } label: {
                Text((service.isReceiving ? "transfer_stop_receiving" : "transfer_start_receiving").localized)
                    .fontWeight(.semibold).frame(maxWidth: .infinity).frame(height: 52)
                    .background(service.isReceiving ? Color.red.opacity(0.12) : AppColors.primaryButtonFill)
                    .foregroundStyle(service.isReceiving ? .red : AppColors.primaryButtonForeground)
                    .cornerRadius(14)
            }
            .padding(.horizontal, 32).padding(.bottom, 32)
        }
        .frame(maxWidth: .infinity).background(AppColors.paper.ignoresSafeArea())
        .onAppear {
            service.startReceiving()
            service.onFileReceived = { importToLibrary(fileURL: $0) }
        }
        .onDisappear { service.stopReceiving() }
    }

    private func importToLibrary(fileURL: URL) {
        guard let absoluteURL = fileURL.anyURL.absoluteURL else { return }
        Task { @MainActor in
            do {
                try await library.importPublication(
                    from: absoluteURL, sender: UIApplication.shared.libraryPresenterViewController, progress: { _ in }
                )
            } catch {
                print("DeviceTransfer: import failed: \(error)")
            }
        }
    }
}
