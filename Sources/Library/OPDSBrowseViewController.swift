//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Kingfisher
import ReadiumOPDS
import ReadiumShared
import UIKit

/// Browses a single OPDS feed and imports tapped publications via `LibraryService`.
final class OPDSBrowseViewController: UIViewController {
    private let feed: OPDSFeed
    private let library: LibraryService
    private let onPublicationImported: ((Book) -> Void)?
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)

    private var navigationLinks: [Link] = []
    private var publications: [Publication] = []
    private var nextURL: URL?
    private var currentFeedURL: URL?
    private var loading = false
    private var importingRow: IndexPath?

    private var baseURL: URL? { currentFeedURL ?? URL(string: feed.url) }

    init(feed: OPDSFeed, library: LibraryService, onPublicationImported: ((Book) -> Void)? = nil) {
        self.feed = feed
        self.library = library
        self.onPublicationImported = onPublicationImported
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = feed.title
        configureOPDSTableView(tableView, dataSource: self, delegate: self)
        loadFeed(at: URL(string: feed.url))
    }

    private func loadFeed(at url: URL?) {
        guard let url, !loading else { return }
        loading = true
        currentFeedURL = url
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        spinner.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: 44)
        tableView.tableFooterView = spinner

        OPDSParser.parseURL(url: url) { [weak self] parseData, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.loading = false
                self.tableView.tableFooterView = nil

                if let error {
                    self.presentOPDSAlert("opds_load_error_detail".localized(error.localizedDescription))
                    return
                }
                guard let parsed = parseData?.feed else {
                    self.presentOPDSAlert("opds_load_error".localized)
                    return
                }

                var incomingNav = parsed.navigation
                var incomingPubs = parsed.publications
                for group in parsed.groups {
                    if !group.navigation.isEmpty {
                        incomingNav.append(contentsOf: group.navigation)
                    } else if let groupSelf = group.links.first(where: { $0.rels.contains(.`self`) }) {
                        incomingNav.append(Link(href: groupSelf.href, mediaType: groupSelf.mediaType,
                                                title: groupSelf.title ?? group.metadata.title, rels: groupSelf.rels))
                    }
                    incomingPubs.append(contentsOf: group.publications)
                }

                if url.absoluteString == self.feed.url {
                    self.publications = incomingPubs
                    self.navigationLinks = incomingNav
                } else {
                    let existing = Set(self.publications.compactMap { $0.links.first(where: { $0.rels.contains(.`self`) })?.href })
                    self.publications.append(contentsOf: incomingPubs.filter { pub in
                        pub.links.first(where: { $0.rels.contains(.`self`) }).map { !existing.contains($0.href) } ?? true
                    })
                }
                self.nextURL = parsed.links.first(where: { $0.rels.contains(.next) })
                    .flatMap { URL(string: $0.href, relativeTo: url)?.absoluteURL }
                self.tableView.backgroundView = (self.navigationLinks.isEmpty && self.publications.isEmpty) ? self.makeEmptyView() : nil
                self.tableView.reloadData()
            }
        }
    }

    private func makeEmptyView() -> UIView {
        let label = UILabel()
        label.text = "opds_no_content".localized
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        let container = UIView()
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        return container
    }

    private func downloadURL(for pub: Publication) -> URL? {
        let relPriority: [LinkRelation] = [.opdsAcquisitionOpenAccess, .opdsAcquisition, .opdsAcquisitionSample]
        let links = relPriority.flatMap { rel in pub.links.filter { $0.rels.contains(rel) } }
        return links
            .sorted { Self.acquisitionRank($0) < Self.acquisitionRank($1) }
            .compactMap { URL(string: $0.href, relativeTo: baseURL)?.absoluteURL }
            .first
    }

    private static func acquisitionRank(_ link: Link) -> Int {
        let href = link.href.lowercased()
        let media = link.mediaType?.string.lowercased() ?? ""
        if media.contains("epub") || href.contains(".epub") {
            return href.contains("epub3.images") ? 0 : (href.contains("images") ? 1 : 2)
        }
        if media.contains("pdf") || href.hasSuffix(".pdf") { return 3 }
        if media.contains("mobipocket") || media.contains("amazon") || href.hasSuffix(".mobi") || href.hasSuffix(".azw3") || href.hasSuffix(".azw") { return 4 }
        if media.contains("text/plain") || href.hasSuffix(".txt") { return 5 }
        return 10
    }

    private enum Section: Int, CaseIterable { case navigation = 0, publications = 1 }
}

extension OPDSBrowseViewController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in tableView: UITableView) -> Int { Section.allCases.count }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section)! {
        case .navigation: return navigationLinks.count
        case .publications: return publications.count + (nextURL == nil ? 0 : 1)
        }
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch Section(rawValue: section)! {
        case .navigation: return navigationLinks.isEmpty ? nil : "opds_section_navigation".localized
        case .publications: return publications.isEmpty ? nil : "opds_section_books".localized
        }
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        cell.accessoryView = nil

        switch Section(rawValue: indexPath.section)! {
        case .navigation:
            var content = cell.defaultContentConfiguration()
            content.text = navigationLinks[indexPath.row].title ?? "opds_untitled".localized
            content.image = UIImage(systemName: "folder")
            cell.contentConfiguration = content
            cell.accessoryType = .disclosureIndicator
            return cell

        case .publications:
            if indexPath.row == publications.count, nextURL != nil {
                var content = cell.defaultContentConfiguration()
                content.text = "opds_loading".localized
                content.textProperties.color = .secondaryLabel
                cell.contentConfiguration = content
                cell.accessoryType = .none
                return cell
            }

            let pub = publications[indexPath.row]
            var content = UIListContentConfiguration.subtitleCell()
            content.text = pub.metadata.title ?? "opds_untitled".localized
            content.secondaryText = pub.metadata.authors.map(\.name).joined(separator: ", ")
            cell.contentConfiguration = content

            if let href = pub.links.first(where: { $0.rels.contains(.opdsImageThumbnail) || $0.rels.contains(.opdsImage) })?.href,
               !href.hasPrefix("data:"),
               let url = URL(string: href, relativeTo: baseURL)?.absoluteURL {
                cell.imageView?.kf.setImage(with: url, placeholder: UIImage(systemName: "book"))
            } else {
                cell.imageView?.image = UIImage(systemName: "book")
            }
            if importingRow == indexPath {
                let spinner = UIActivityIndicatorView(style: .medium)
                spinner.startAnimating()
                cell.accessoryView = spinner
            }
            cell.accessoryType = downloadURL(for: pub) == nil ? .none : .disclosureIndicator
            return cell
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        switch Section(rawValue: indexPath.section)! {
        case .navigation:
            let link = navigationLinks[indexPath.row]
            guard let url = URL(string: link.href, relativeTo: baseURL)?.absoluteURL else {
                presentOPDSAlert("opds_error_enter_valid_url".localized)
                return
            }
            let subFeed = OPDSFeed(title: link.title ?? "opds_untitled".localized, url: url.absoluteString)
            let vc = OPDSBrowseViewController(feed: subFeed, library: library, onPublicationImported: onPublicationImported)
            navigationController?.pushViewController(vc, animated: true)

        case .publications:
            if indexPath.row == publications.count, nextURL != nil { loadFeed(at: nextURL); return }

            let pub = publications[indexPath.row]
            guard let url = downloadURL(for: pub) else {
                presentOPDSAlert("opds_no_acquisition_link".localized)
                return
            }
            guard let absolute = AnyURL(string: url.absoluteString)?.absoluteURL else {
                presentOPDSAlert("opds_error_enter_valid_url".localized)
                return
            }
            guard importingRow == nil else { return }
            importingRow = indexPath
            tableView.reloadRows(at: [indexPath], with: .none)

            Task { @MainActor [weak self] in
                defer {
                    self?.importingRow = nil
                    self?.tableView.cellForRow(at: indexPath)?.accessoryView = nil
                }
                do {
                    try await self?.library.ensureCanImport(additionalBookCount: 1)
                    guard let book = try await self?.library.importPublication(from: absolute, sender: self, progress: { _ in }) else { return }
                    if let onPublicationImported = self?.onPublicationImported { onPublicationImported(book) }
                    else { self?.presentOPDSAlert("opds_download_done".localized) }
                } catch LibraryError.bookLimitReached {
                    self?.presentOPDSAlert("library_book_limit_title".localized)
                } catch {
                    self?.presentOPDSAlert("opds_failure_message".localized)
                }
            }
        }
    }
}
