//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import UIKit

/// Lists curated and user-added OPDS feeds; add / edit / delete + tap to browse.
final class OPDSFeedListViewController: UIViewController {
    private let feedsRepo: OPDSFeedRepository
    private let library: LibraryService
    private let onPublicationImported: ((Book) -> Void)?
    private var feeds: [OPDSFeed] = []
    private var recommendedFeeds: [RecommendedOPDSFeed] = []
    private var subscriptions = Set<AnyCancellable>()
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)

    private var hasRecommendedSection: Bool { !recommendedFeeds.isEmpty }

    init(feeds: OPDSFeedRepository, library: LibraryService, onPublicationImported: ((Book) -> Void)? = nil) {
        self.feedsRepo = feeds
        self.library = library
        self.onPublicationImported = onPublicationImported
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "opds_my_feeds".localized
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(close))
        navigationItem.rightBarButtonItems = [
            editButtonItem,
            UIBarButtonItem(barButtonSystemItem: .add, target: self, action: #selector(presentAddFeedAlert)),
        ]
        configureOPDSTableView(tableView, dataSource: self, delegate: self)

        recommendedFeeds = RecommendedOPDSCatalogs.currentRegionFeeds()
        PublicLibraryAvailabilityService.shared.$isAvailable
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.recommendedFeeds = RecommendedOPDSCatalogs.currentRegionFeeds()
                self?.reloadFeeds()
            }
            .store(in: &subscriptions)

        feedsRepo.observeAll()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] completion in
                if case let .failure(error) = completion { self?.alert(UserError(error)) }
            } receiveValue: { [weak self] feeds in
                self?.feeds = feeds
                self?.reloadFeeds()
            }
            .store(in: &subscriptions)
    }

    override func setEditing(_ editing: Bool, animated: Bool) {
        super.setEditing(editing, animated: animated)
        tableView.setEditing(editing, animated: animated)
    }

    private func reloadFeeds() {
        tableView.reloadData()
        tableView.backgroundView = (feeds.isEmpty && recommendedFeeds.isEmpty) ? OPDSEmptyView(
            title: "opds_empty_title".localized,
            subtitle: "opds_empty_subtitle".localized,
            buttonTitle: "opds_empty_add_button".localized,
            action: { [weak self] in self?.presentAddFeedAlert() }
        ) : nil
    }

    @objc private func close() { dismiss(animated: true) }

    @objc private func presentAddFeedAlert() {
        presentFeedEditor(title: nil, url: nil) { [weak self] newTitle, newURL in
            Task {
                do { try await self?.feedsRepo.add(OPDSFeed(title: newTitle, url: newURL)) }
                catch { await MainActor.run { self?.alert(UserError(error)) } }
            }
        }
    }

    private func presentFeedEditor(title: String?, url: String?, onSave: @escaping (String, String) -> Void) {
        let alert = UIAlertController(title: "opds_add_title".localized, message: nil, preferredStyle: .alert)
        alert.addTextField {
            $0.text = title
            $0.placeholder = "opds_feed_title_caption".localized
        }
        alert.addTextField {
            $0.text = url
            $0.placeholder = "opds_feed_url_caption".localized
            $0.keyboardType = .URL
            $0.autocapitalizationType = .none
            $0.autocorrectionType = .no
        }

        let save = UIAlertAction(title: "save_button".localized, style: .default) { [weak alert, weak self] _ in
            guard let self, let alert else { return }
            let t = (alert.textFields?[0].text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let u = (alert.textFields?[1].text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else {
                self.presentOPDSAlert("opds_error_enter_title".localized)
                self.presentFeedEditor(title: t, url: u, onSave: onSave)
                return
            }
            guard let parsed = URL(string: u), parsed.scheme == "http" || parsed.scheme == "https" else {
                self.presentOPDSAlert("opds_error_enter_valid_url".localized)
                self.presentFeedEditor(title: t, url: u, onSave: onSave)
                return
            }
            onSave(t, u)
        }
        alert.addAction(save)
        alert.addAction(UIAlertAction(title: "cancel_button".localized, style: .cancel))
        alert.preferredAction = save
        present(alert, animated: true)
    }
}

extension OPDSFeedListViewController: UITableViewDataSource, UITableViewDelegate {
    private func isRecommendedSection(_ section: Int) -> Bool { hasRecommendedSection && section == 0 }

    func numberOfSections(in tableView: UITableView) -> Int { hasRecommendedSection ? 2 : 1 }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        if isRecommendedSection(section) { return "opds_section_recommended".localized }
        return hasRecommendedSection ? "opds_section_custom".localized : nil
    }

    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if isRecommendedSection(section) { return "opds_section_recommended_footer".localized }
        return (hasRecommendedSection && feeds.isEmpty) ? "opds_empty_subtitle".localized : nil
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        isRecommendedSection(section) ? recommendedFeeds.count : feeds.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        var content = UIListContentConfiguration.subtitleCell()
        content.secondaryTextProperties.color = .secondaryLabel

        if isRecommendedSection(indexPath.section) {
            let recommended = recommendedFeeds[indexPath.row]
            content.text = recommended.localizedTitle
            content.secondaryText = recommended.localizedSubtitle
            content.image = UIImage(systemName: recommended.iconName)
            content.imageProperties.tintColor = AppColors.uiAccentBlue
        } else {
            let feed = feeds[indexPath.row]
            content.text = feed.title
            content.secondaryText = feed.url
            content.image = UIImage(systemName: "books.vertical")
        }
        cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let feed = isRecommendedSection(indexPath.section) ? recommendedFeeds[indexPath.row].toOPDSFeed() : feeds[indexPath.row]
        let browse = OPDSBrowseViewController(feed: feed, library: library, onPublicationImported: onPublicationImported)
        navigationController?.pushViewController(browse, animated: true)
    }

    func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        !isRecommendedSection(indexPath.section)
    }

    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard !isRecommendedSection(indexPath.section) else { return nil }
        let delete = UIContextualAction(style: .destructive, title: "remove_button".localized) { [weak self] _, _, done in
            guard let self, let id = self.feeds[indexPath.row].id else { done(false); return }
            Task {
                try? await self.feedsRepo.remove(id)
                done(true)
            }
        }
        return UISwipeActionsConfiguration(actions: [delete])
    }

    func tableView(_ tableView: UITableView, accessoryButtonTappedForRowWith indexPath: IndexPath) {
        guard !isRecommendedSection(indexPath.section) else { return }
        let feed = feeds[indexPath.row]
        presentFeedEditor(title: feed.title, url: feed.url) { [weak self] newTitle, newURL in
            guard let self, feed.id != nil else { return }
            Task {
                var updated = feed
                updated.title = newTitle
                updated.url = newURL
                try? await self.feedsRepo.update(updated)
            }
        }
    }
}

// MARK: - Shared OPDS UIKit Helpers

extension UIViewController {
    func configureOPDSTableView(_ tableView: UITableView, dataSource: UITableViewDataSource, delegate: UITableViewDelegate) {
        view.backgroundColor = AppColors.uiBackground
        tableView.backgroundColor = .clear
        tableView.dataSource = dataSource
        tableView.delegate = delegate
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    func presentOPDSAlert(_ message: String) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "ok_button".localized, style: .cancel))
        present(alert, animated: true)
    }
}

private final class OPDSEmptyView: UIView {
    init(title: String, subtitle: String, buttonTitle: String, action: @escaping () -> Void) {
        super.init(frame: .zero)
        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .preferredFont(forTextStyle: .title3)
        titleLabel.textAlignment = .center

        let subtitleLabel = UILabel()
        subtitleLabel.text = subtitle
        subtitleLabel.font = .preferredFont(forTextStyle: .subheadline)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 0
        subtitleLabel.textAlignment = .center

        let button = UIButton(type: .system)
        button.setTitle(buttonTitle, for: .normal)
        button.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel, button])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -20),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -32),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
}
