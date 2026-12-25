//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import ObjectiveC
import UIKit
import UniformTypeIdentifiers

/// iOS Share Sheet Action Extension (`com.apple.ui-services`) that stages shared ebooks,
/// documents, or web article URLs into the App Group inbox and hands off directly to PagePilot.
final class ImportActionViewController: UIViewController {

    private static let prioritizedDocumentTypes: [(uti: String, fallbackExtension: String?)] = [
        ("org.idpf.epub-container", "epub"),
        ("com.apple.ibooks.epub", "epub"),
        ("com.amazon.kindle.ebook", "mobi"),
        ("org.mobileread.mobi", "mobi"),
        ("com.amazon.azw3", "azw3"),
        ("com.palm.prc", "prc"),
        (UTType.pdf.identifier, "pdf"),
        ("net.daringfireball.markdown", "md"),
        ("cx.c3.cbz-archive", "cbz"),
        ("public.cbz-archive", "cbz"),
        ("org.readium.lcpdf", "lcpdf"),
        ("org.readium.webpub", "webpub"),
        ("org.readium.lcpl", "lcpl"),
        ("org.readium.audiobook", "audiobook"),
        ("org.readium.lcpa", "lcpa"),
        ("org.readium.zab", "zab"),
        (UTType.zip.identifier, "zip"),
        (UTType.audio.identifier, nil),
        (UTType.plainText.identifier, "txt"),
        (UTType.compositeContent.identifier, nil),
        (UTType.package.identifier, nil),
        (UTType.data.identifier, nil),
        (UTType.item.identifier, nil),
    ]

    private let cardView = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
    private let iconImageView = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let doneButton = UIButton(type: .system)

    private var hasStarted = false

    override func viewDidLoad() {
        super.viewDidLoad()
        configureUI()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !hasStarted else { return }
        hasStarted = true
        Task { [weak self] in
            await self?.processSharedItems()
        }
    }

    // MARK: - UI Setup

    private func configureUI() {
        view.backgroundColor = UIColor.black.withAlphaComponent(0.24)

        cardView.translatesAutoresizingMaskIntoConstraints = false
        cardView.layer.cornerRadius = 22
        cardView.layer.cornerCurve = .continuous
        cardView.clipsToBounds = true
        view.addSubview(cardView)

        iconImageView.translatesAutoresizingMaskIntoConstraints = false
        iconImageView.contentMode = .scaleAspectFit
        iconImageView.tintColor = .label
        iconImageView.isHidden = true

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.startAnimating()

        let indicatorHost = UIView()
        indicatorHost.translatesAutoresizingMaskIntoConstraints = false
        indicatorHost.addSubview(spinner)
        indicatorHost.addSubview(iconImageView)

        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 2
        titleLabel.text = localized("import_action_importing")

        subtitleLabel.font = .preferredFont(forTextStyle: .subheadline)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.textAlignment = .center
        subtitleLabel.numberOfLines = 3
        subtitleLabel.isHidden = true

        var buttonConfig = UIButton.Configuration.filled()
        buttonConfig.title = localized("import_action_done")
        buttonConfig.cornerStyle = .capsule
        doneButton.configuration = buttonConfig
        doneButton.addTarget(self, action: #selector(dismissExtension), for: .touchUpInside)
        doneButton.isHidden = true

        let stack = UIStackView(arrangedSubviews: [indicatorHost, titleLabel, subtitleLabel, doneButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.setCustomSpacing(16, after: subtitleLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        cardView.contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            cardView.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            cardView.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            cardView.widthAnchor.constraint(greaterThanOrEqualToConstant: 230),
            cardView.widthAnchor.constraint(lessThanOrEqualToConstant: 310),
            cardView.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            cardView.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),

            indicatorHost.widthAnchor.constraint(equalToConstant: 36),
            indicatorHost.heightAnchor.constraint(equalToConstant: 36),
            spinner.centerXAnchor.constraint(equalTo: indicatorHost.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: indicatorHost.centerYAnchor),
            iconImageView.centerXAnchor.constraint(equalTo: indicatorHost.centerXAnchor),
            iconImageView.centerYAnchor.constraint(equalTo: indicatorHost.centerYAnchor),
            iconImageView.widthAnchor.constraint(equalToConstant: 32),
            iconImageView.heightAnchor.constraint(equalToConstant: 32),

            stack.topAnchor.constraint(equalTo: cardView.contentView.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: cardView.contentView.bottomAnchor, constant: -22),
            stack.leadingAnchor.constraint(equalTo: cardView.contentView.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: cardView.contentView.trailingAnchor, constant: -22),
        ])
    }

    @objc private func dismissExtension() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }

    // MARK: - Processing

    private func processSharedItems() async {
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        let providers = items.flatMap { $0.attachments ?? [] }

        guard !providers.isEmpty else {
            showFailure(message: localized("import_action_failed_unsupported"))
            return
        }

        let batchID = UUID().uuidString
        var stagedFiles: [URL] = []
        var firstWebURL: URL?

        for provider in providers {
            if let stagedURL = await stageDocument(from: provider, batchID: batchID) {
                stagedFiles.append(stagedURL)
            } else if firstWebURL == nil, let webURL = await extractWebURL(from: provider) {
                firstWebURL = webURL
            }
        }

        if !stagedFiles.isEmpty {
            let deepLink = ShareInboxStore.makeImportInboxDeepLink(batchID: batchID)
            await finishWithDeepLink(deepLink, fallbackSavedToInbox: true)
            return
        }

        if let webURL = firstWebURL, let deepLink = ShareInboxStore.makeImportWebDeepLink(webURL: webURL) {
            await finishWithDeepLink(deepLink, fallbackSavedToInbox: false)
            return
        }

        showFailure(message: localized("import_action_failed_unsupported"))
    }

    private func finishWithDeepLink(_ deepLink: URL?, fallbackSavedToInbox: Bool) async {
        guard let deepLink else {
            if fallbackSavedToInbox {
                showSavedConfirmation()
            } else {
                showFailure(message: localized("import_action_failed_unsupported"))
            }
            return
        }

        let opened = await openHostApp(url: deepLink)
        if opened {
            extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
            return
        }

        if fallbackSavedToInbox {
            showSavedConfirmation()
        } else {
            showFailure(message: localized("import_action_failed_unsupported"))
        }
    }

    private func showSavedConfirmation() {
        spinner.stopAnimating()
        spinner.isHidden = true
        iconImageView.image = UIImage(systemName: "checkmark.circle.fill")
        iconImageView.tintColor = .systemGreen
        iconImageView.isHidden = false
        titleLabel.text = localized("import_action_saved_title")
        subtitleLabel.text = localized("import_action_saved_subtitle")
        subtitleLabel.isHidden = false
        doneButton.isHidden = false

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.35) { [weak self] in
            self?.dismissExtension()
        }
    }

    private func showFailure(message: String) {
        spinner.stopAnimating()
        spinner.isHidden = true
        iconImageView.image = UIImage(systemName: "exclamationmark.circle")
        iconImageView.tintColor = .systemOrange
        iconImageView.isHidden = false
        titleLabel.text = localized("import_action_failed_title")
        subtitleLabel.text = message
        subtitleLabel.isHidden = false
        doneButton.isHidden = false
    }

    // MARK: - Attachment Extraction

    private func stageDocument(from provider: NSItemProvider, batchID: String) async -> URL? {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            if let staged = await stageFromFileURLItem(provider: provider, batchID: batchID) {
                return staged
            }
        }

        for candidate in Self.prioritizedDocumentTypes {
            guard provider.hasItemConformingToTypeIdentifier(candidate.uti) else { continue }
            if (candidate.uti == UTType.data.identifier || candidate.uti == UTType.item.identifier),
               !provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
               (provider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
                || provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier)) {
                continue
            }

            if let staged = await stageFromFileRepresentation(
                provider: provider,
                typeIdentifier: candidate.uti,
                fallbackExtension: candidate.fallbackExtension,
                batchID: batchID
            ) {
                return staged
            }

            if candidate.uti == UTType.plainText.identifier,
               let staged = await stageFromPlainTextItem(provider: provider, batchID: batchID) {
                return staged
            }
        }

        return nil
    }

    private func stageFromFileURLItem(provider: NSItemProvider, batchID: String) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let resolvedURL: URL? = {
                    if let url = item as? URL { return url }
                    if let data = item as? Data, let raw = String(data: data, encoding: .utf8) {
                        return URL(string: raw)
                    }
                    if let raw = item as? String { return URL(string: raw) }
                    return nil
                }()

                guard let fileURL = resolvedURL, fileURL.isFileURL else {
                    continuation.resume(returning: nil)
                    return
                }

                let didAccess = fileURL.startAccessingSecurityScopedResource()
                defer { if didAccess { fileURL.stopAccessingSecurityScopedResource() } }

                let preferredName = Self.preferredFilename(
                    suggestedName: provider.suggestedName,
                    sourceURL: fileURL,
                    fallbackExtension: fileURL.pathExtension
                )

                var coordinationError: NSError?
                var stagedURL: URL?
                let coordinator = NSFileCoordinator(filePresenter: nil)
                coordinator.coordinate(readingItemAt: fileURL, options: [], error: &coordinationError) { coordinatedURL in
                    stagedURL = try? ShareInboxStore.shared.stageFile(
                        from: coordinatedURL,
                        preferredFilename: preferredName,
                        batchID: batchID
                    )
                }

                if stagedURL == nil {
                    stagedURL = try? ShareInboxStore.shared.stageFile(
                        from: fileURL,
                        preferredFilename: preferredName,
                        batchID: batchID
                    )
                }

                continuation.resume(returning: stagedURL)
            }
        }
    }

    private func stageFromFileRepresentation(
        provider: NSItemProvider,
        typeIdentifier: String,
        fallbackExtension: String?,
        batchID: String
    ) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { tempURL, _ in
                guard let tempURL else {
                    continuation.resume(returning: nil)
                    return
                }
                let ext = tempURL.pathExtension.isEmpty ? fallbackExtension : tempURL.pathExtension
                let preferredName = Self.preferredFilename(
                    suggestedName: provider.suggestedName,
                    sourceURL: tempURL,
                    fallbackExtension: ext
                )
                let staged = try? ShareInboxStore.shared.stageFile(
                    from: tempURL,
                    preferredFilename: preferredName,
                    batchID: batchID
                )
                continuation.resume(returning: staged)
            }
        }
    }

    private func stageFromPlainTextItem(provider: NSItemProvider, batchID: String) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                let textData: Data? = {
                    if let text = item as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        return text.data(using: .utf8)
                    }
                    if let data = item as? Data, !data.isEmpty { return data }
                    return nil
                }()
                guard let textData else {
                    continuation.resume(returning: nil)
                    return
                }
                let filename = ShareInboxStore.sanitizeFilename(
                    provider.suggestedName ?? "SharedText",
                    fallbackExtension: "txt"
                )
                let staged = try? ShareInboxStore.shared.stageData(
                    textData,
                    filename: filename,
                    fallbackExtension: "txt",
                    batchID: batchID
                )
                continuation.resume(returning: staged)
            }
        }
    }

    private func extractWebURL(from provider: NSItemProvider) async -> URL? {
        guard provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
              !provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else {
            return nil
        }
        return await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                let url: URL? = {
                    if let u = item as? URL { return u }
                    if let s = item as? String { return URL(string: s) }
                    if let d = item as? Data, let s = String(data: d, encoding: .utf8) { return URL(string: s) }
                    return nil
                }()
                guard let url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: url)
            }
        }
    }

    private static func preferredFilename(
        suggestedName: String?,
        sourceURL: URL,
        fallbackExtension: String?
    ) -> String {
        let trimmedSuggested = suggestedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let base = trimmedSuggested.isEmpty ? sourceURL.lastPathComponent : trimmedSuggested
        let ext = sourceURL.pathExtension.isEmpty ? fallbackExtension : sourceURL.pathExtension
        return ShareInboxStore.sanitizeFilename(base, fallbackExtension: ext)
    }

    // MARK: - Host App Handoff

    @MainActor
    private func openHostApp(url: URL) async -> Bool {
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        var responder: UIResponder? = self
        while let current = responder {
            if let cls = object_getClass(current),
               NSStringFromClass(cls).contains("UIApplication"),
               cls.instancesRespond(to: selector),
               let method = class_getInstanceMethod(cls, selector) {
                typealias OpenURLCompletion = @convention(block) (Bool) -> Void
                typealias OpenURLIMP = @convention(c) (
                    AnyObject,
                    Selector,
                    NSURL,
                    NSDictionary,
                    OpenURLCompletion
                ) -> Void
                let implementation = unsafeBitCast(method_getImplementation(method), to: OpenURLIMP.self)
                return await withCheckedContinuation { continuation in
                    var hasResumed = false
                    let completion: OpenURLCompletion = { success in
                        guard !hasResumed else { return }
                        hasResumed = true
                        continuation.resume(returning: success)
                    }
                    implementation(current, selector, url as NSURL, NSDictionary(), completion)
                }
            }
            responder = current.next
        }

        if let context = extensionContext {
            return await withCheckedContinuation { continuation in
                context.open(url) { success in
                    continuation.resume(returning: success)
                }
            }
        }
        return false
    }

    private func localized(_ key: String) -> String {
        NSLocalizedString(key, bundle: Bundle(for: Self.self), comment: "")
    }
}
