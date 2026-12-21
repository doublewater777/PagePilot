//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import UIKit

private final class ToastPillView: UIVisualEffectView {
    static let tagValue = 0x5050_7054

    init(text: String?, isActivity: Bool) {
        super.init(effect: UIBlurEffect(style: .systemThinMaterial))
        tag = Self.tagValue
        translatesAutoresizingMaskIntoConstraints = false
        clipsToBounds = true
        applyCardSurface(cornerRadius: 22, borderColor: UIColor.separator.withAlphaComponent(0.35), borderWidth: 0.5)
        isUserInteractionEnabled = false

        var arranged: [UIView] = []
        if isActivity {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            spinner.color = .label
            arranged.append(spinner)
        } else {
            let iconView = UIImageView.symbol(Self.semanticSymbol(for: text ?? ""), pointSize: 13, weight: .semibold, tint: AppColors.uiAccentBlue)
            iconView.setContentHuggingPriority(.required, for: .horizontal)
            arranged.append(iconView)
        }

        if let text, !text.isEmpty {
            let label = UILabel()
            label.text = text
            label.font = .systemFont(ofSize: 14, weight: .semibold)
            label.textColor = .label
            label.numberOfLines = 2
            label.textAlignment = .center
            arranged.append(label)
        }

        let contentStack = UIStackView(axis: .horizontal, alignment: .center, spacing: 8, arrangedSubviews: arranged)
        contentView.addSubview(contentStack)
        contentStack.pinEdges(to: contentView, insets: UIEdgeInsets(top: 11, left: 16, bottom: 11, right: 16))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func semanticSymbol(for text: String) -> String {
        let lower = text.lowercased()
        if lower.contains("bookmark") || text.contains("书签") || lower.contains("marcador") || lower.contains("signet") || lower.contains("lesezeichen") {
            return "bookmark.fill"
        }
        if lower.contains("highlight") || text.contains("高亮") { return "highlighter" }
        if lower.contains("fail") || lower.contains("error") || text.contains("失败") || text.contains("无法") { return "exclamationmark.circle.fill" }
        return "checkmark.circle.fill"
    }
}

private func makeToastContainer(pill: ToastPillView, shadowRadius: CGFloat, tag: Int? = nil, interactive: Bool = true) -> UIView {
    let container = UIView()
    if let tag { container.tag = tag }
    container.translatesAutoresizingMaskIntoConstraints = false
    container.isUserInteractionEnabled = interactive
    container.layer.shadowColor = UIColor.black.cgColor
    container.layer.shadowOpacity = 0.14
    container.layer.shadowRadius = shadowRadius
    container.layer.shadowOffset = CGSize(width: 0, height: 6)
    container.addSubview(pill)
    pill.pinEdges(to: container)
    return container
}

private func runOnMain(_ block: @escaping () -> Void) {
    if Thread.isMainThread { block() } else { DispatchQueue.main.async(execute: block) }
}

/// Displays a sleek floating material pill near the top safe area.
func toast(_ text: String, on view: UIView, duration: TimeInterval) {
    runOnMain {
        view.subviews.filter { $0.tag == ToastPillView.tagValue }.forEach { $0.removeFromSuperview() }
        let container = makeToastContainer(pill: ToastPillView(text: text, isActivity: false), shadowRadius: 16, tag: ToastPillView.tagValue, interactive: false)
        view.addSubview(container)
        NSLayoutConstraint.activate([
            container.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            container.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            container.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            container.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
        ])

        container.alpha = 0
        container.transform = CGAffineTransform(translationX: 0, y: -12).scaledBy(x: 0.94, y: 0.94)
        UIView.animate(withDuration: 0.34, delay: 0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0.2, options: [.curveEaseOut, .allowUserInteraction]) {
            container.alpha = 1
            container.transform = .identity
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.8, duration)) { [weak container] in
            guard let container, container.superview != nil else { return }
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseIn]) {
                container.alpha = 0
                container.transform = CGAffineTransform(translationX: 0, y: -8).scaledBy(x: 0.96, y: 0.96)
            } completion: { _ in container.removeFromSuperview() }
        }
    }
}

/// Displays a sleek centered material activity pill in the view.
func toastActivity(on view: UIView) -> () -> Void {
    let container = makeToastContainer(pill: ToastPillView(text: nil, isActivity: true), shadowRadius: 18)
    runOnMain {
        view.addSubview(container)
        NSLayoutConstraint.activate([
            container.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            container.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        container.alpha = 0
        container.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        UIView.animate(withDuration: 0.22) {
            container.alpha = 1
            container.transform = .identity
        }
    }

    return {
        DispatchQueue.main.async {
            UIView.animate(withDuration: 0.18, animations: { container.alpha = 0 }, completion: { _ in container.removeFromSuperview() })
        }
    }
}
