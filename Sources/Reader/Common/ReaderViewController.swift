//
//  Copyright 2026 Readium Foundation. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import ReadiumNavigator
import ReadiumShared
import SafariServices
import SwiftUI
import UIKit

enum ReaderSceneRouting {
    static func matches(eventScene: AnyObject?, readerScene: AnyObject?) -> Bool {
        guard let eventScene, let readerScene else { return false }
        return eventScene === readerScene
    }
}

/// Shared by expiration and completion: only one caller owns the end action.
final class ReadingBackgroundTaskEndGate {
    private let lock = NSLock()
    private var hasEnded = false

    func claimEnd() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !hasEnded else { return false }
        hasEnded = true
        return true
    }
}

/// A finite iOS background execution lease for the final checkpoint.
private final class ReadingFinalCheckpointBackgroundTask {
    private var identifier: UIBackgroundTaskIdentifier = .invalid
    private let endGate = ReadingBackgroundTaskEndGate()

    init() {
        identifier = UIApplication.shared.beginBackgroundTask(withName: "PagePilot Final Reading Checkpoint") { [weak self] in
            self?.end()
        }
    }

    func end() {
        guard endGate.claimEnd() else { return }
        let current = identifier
        guard current != .invalid else { return }
        if Thread.isMainThread {
            UIApplication.shared.endBackgroundTask(current)
        } else {
            DispatchQueue.main.async {
                UIApplication.shared.endBackgroundTask(current)
            }
        }
    }

    deinit { end() }
}

private final class ReaderActivityTouchRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var onActivity: (() -> Void)?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        onActivity?()
        state = .failed
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}

struct ReaderSessionLifecycle {
    /// Maximum continuous unengaged time credited after the last reading signal.
    static let defaultIdleTimeoutSeconds: TimeInterval = 180

    struct ActiveSession {
        let bookId: Book.Id
        let sessionID: String
        let startedAt: Date
        let startedUptime: TimeInterval
        let startProgression: Double
        var accumulatedActiveSeconds: TimeInterval = 0
        var lastActivityUptime: TimeInterval
        var watchPageTurns: Int = 0
        var hadCommittedCheckpoint: Bool = false
    }

    struct FinishedSession {
        let bookId: Book.Id
        let sessionID: String
        let startedAt: Date
        let endedAt: Date
        let elapsedSeconds: Int
        let startProgression: Double
        let watchPageTurns: Int
        let hadCommittedCheckpoint: Bool
    }

    struct Checkpoint {
        let sessionID: String
        let bookId: Book.Id
        let startedAt: Date
        let elapsedSeconds: Int
    }

    private let bookId: Book.Id
    private let idleTimeoutSeconds: TimeInterval
    private let systemUptime: () -> TimeInterval
    private(set) var isReaderVisible = false
    private var activeSession: ActiveSession?

    init(
        bookId: Book.Id,
        idleTimeoutSeconds: TimeInterval = Self.defaultIdleTimeoutSeconds,
        systemUptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.bookId = bookId
        self.idleTimeoutSeconds = idleTimeoutSeconds
        self.systemUptime = systemUptime
    }

    func currentCheckpoint() -> Checkpoint? {
        guard let session = activeSession else { return nil }
        return Checkpoint(
            sessionID: session.sessionID,
            bookId: session.bookId,
            startedAt: session.startedAt,
            elapsedSeconds: elapsedSeconds(since: session)
        )
    }

    private func activeSegmentSeconds(since lastActivityUptime: TimeInterval, at nowUptime: TimeInterval) -> TimeInterval {
        let delta = nowUptime - lastActivityUptime
        guard delta.isFinite, delta > 0 else { return 0 }
        guard idleTimeoutSeconds.isFinite, idleTimeoutSeconds > 0 else { return delta }
        return min(delta, idleTimeoutSeconds)
    }

    private func elapsedSeconds(since session: ActiveSession) -> Int {
        let elapsed = session.accumulatedActiveSeconds + activeSegmentSeconds(since: session.lastActivityUptime, at: systemUptime())
        guard elapsed.isFinite, elapsed > 0 else { return 0 }
        return Int(min(elapsed.rounded(.down), Double(Int.max)))
    }

    mutating func recordReadingActivity() {
        guard var session = activeSession else { return }
        let nowUptime = systemUptime()
        session.accumulatedActiveSeconds += activeSegmentSeconds(since: session.lastActivityUptime, at: nowUptime)
        session.lastActivityUptime = max(session.lastActivityUptime, nowUptime)
        activeSession = session
    }

    mutating func readerDidAppear(at startedAt: Date, progression: Double, applicationIsActive: Bool) -> ActiveSession? {
        isReaderVisible = true
        return startIfNeeded(at: startedAt, progression: progression, applicationIsActive: applicationIsActive)
    }

    mutating func readerWillDisappear(at endedAt: Date) -> FinishedSession? {
        isReaderVisible = false
        return finishIfNeeded(at: endedAt)
    }

    mutating func applicationDidEnterBackground(at endedAt: Date) -> FinishedSession? {
        finishIfNeeded(at: endedAt)
    }

    mutating func applicationDidBecomeActive(at startedAt: Date, progression: Double) -> ActiveSession? {
        startIfNeeded(at: startedAt, progression: progression, applicationIsActive: true)
    }

    mutating func recordSuccessfulWatchPageTurn(origin: WatchPageTurnOrigin) {
        guard activeSession != nil else { return }
        recordReadingActivity()
        activeSession?.watchPageTurns += 1
    }

    mutating func markCheckpointCommitted(sessionID: String) {
        guard activeSession?.sessionID == sessionID else { return }
        activeSession?.hadCommittedCheckpoint = true
    }

    private mutating func startIfNeeded(at startedAt: Date, progression: Double, applicationIsActive: Bool) -> ActiveSession? {
        guard isReaderVisible, applicationIsActive, activeSession == nil else { return nil }
        let nowUptime = systemUptime()
        let session = ActiveSession(
            bookId: bookId,
            sessionID: UUID().uuidString.lowercased(),
            startedAt: startedAt,
            startedUptime: nowUptime,
            startProgression: progression,
            lastActivityUptime: nowUptime
        )
        activeSession = session
        return session
    }

    private mutating func finishIfNeeded(at endedAt: Date) -> FinishedSession? {
        guard let session = activeSession else { return nil }
        activeSession = nil
        return FinishedSession(
            bookId: session.bookId,
            sessionID: session.sessionID,
            startedAt: session.startedAt,
            endedAt: endedAt,
            elapsedSeconds: elapsedSeconds(since: session),
            startProgression: session.startProgression,
            watchPageTurns: session.watchPageTurns,
            hadCommittedCheckpoint: session.hadCommittedCheckpoint
        )
    }
}

enum ReaderSessionRecordingPolicy {
    static let minimumUnengagedSeconds = ReadingSessionSummaryPolicy.minimumSessionFloorSeconds

    static func shouldRecord(
        elapsedSeconds: Int,
        startProgression: Double,
        endProgression: Double,
        watchPageTurns: Int,
        hadCommittedCheckpoint: Bool
    ) -> Bool {
        guard elapsedSeconds > 0 else { return false }
        return hadCommittedCheckpoint
            || elapsedSeconds >= minimumUnengagedSeconds
            || watchPageTurns > 0
            || abs(endProgression - startProgression) > 1e-6
    }
}

struct ReadingSessionSummary: Equatable {
    enum DailyGoalFeedback: Equatable {
        case remaining(minutes: Int)
        case complete
    }

    let durationSeconds: Int
    let startProgression: Double
    let endProgression: Double
    let progressDelta: Double
    let watchPageTurns: Int
    let dailyGoalFeedback: DailyGoalFeedback?
}

enum ReadingSessionSummaryPolicy {
    static let minimumDurationSeconds = 2 * 60
    static let minimumSessionFloorSeconds = 10
    static let minimumForwardProgress = 0.01
    static let minimumWatchPageTurns = 5
    private static let progressComparisonTolerance = 1e-9

    static func makeSummary(
        for session: ReadingSession,
        todaySeconds: Int,
        goalMinutes: Int,
        suppressGoalCompletion: Bool
    ) -> ReadingSessionSummary? {
        guard session.durationSeconds >= minimumSessionFloorSeconds else { return nil }
        let isMeaningful = session.durationSeconds >= minimumDurationSeconds
            || session.progressDelta >= minimumForwardProgress - progressComparisonTolerance
            || session.watchPageTurns >= minimumWatchPageTurns
        guard isMeaningful else { return nil }

        let dailyGoalFeedback: ReadingSessionSummary.DailyGoalFeedback?
        if goalMinutes <= 0 {
            dailyGoalFeedback = nil
        } else {
            let goalSeconds = goalMinutes * 60
            if todaySeconds >= goalSeconds {
                dailyGoalFeedback = suppressGoalCompletion ? nil : .complete
            } else {
                let remainingMinutes = max(1, (max(0, goalSeconds - todaySeconds) + 59) / 60)
                dailyGoalFeedback = .remaining(minutes: remainingMinutes)
            }
        }

        return ReadingSessionSummary(
            durationSeconds: session.durationSeconds,
            startProgression: session.startProgression,
            endProgression: session.endProgression,
            progressDelta: session.progressDelta,
            watchPageTurns: session.watchPageTurns,
            dailyGoalFeedback: dailyGoalFeedback
        )
    }
}

enum ReadingSessionSummaryLayoutPolicy {
    static let horizontalInset: CGFloat = 24
    static let maximumContentWidth: CGFloat = 480

    static func contentWidth(for containerWidth: CGFloat) -> CGFloat {
        max(0, min(maximumContentWidth, containerWidth - horizontalInset * 2))
    }
}

private enum SummaryColors {
    static func dynamicWhiteBlack(dark: CGFloat, light: CGFloat) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? UIColor.white.withAlphaComponent(dark) : UIColor.black.withAlphaComponent(light) }
    }
    static let cardBorder = dynamicWhiteBlack(dark: 0.06, light: 0.04)
}

private final class SummaryCardView: UIView {
    init() {
        super.init(frame: .zero)
        applyCardSurface(background: AppColors.uiCardBackground, cornerRadius: 16, borderColor: SummaryColors.cardBorder)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.04
        layer.shadowRadius = 10
        layer.shadowOffset = CGSize(width: 0, height: 4)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _: UITraitCollection) in
            self.layer.borderColor = SummaryColors.cardBorder.cgColor
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

private final class SummaryActionRowButton: UIButton {
    init(title: String, iconName: String, tintColor: UIColor) {
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityLabel = title
        accessibilityTraits = .button
        applyCardSurface(background: AppColors.uiCardBackground, cornerRadius: 14, borderColor: SummaryColors.cardBorder)

        let iconContainer = UIView()
        iconContainer.translatesAutoresizingMaskIntoConstraints = false
        iconContainer.applyCardSurface(background: tintColor.withAlphaComponent(0.12), cornerRadius: 10, borderColor: nil, borderWidth: 0)
        iconContainer.isUserInteractionEnabled = false
        addSubview(iconContainer)

        let iconImageView = UIImageView.symbol(iconName, pointSize: 14, weight: .semibold, tint: tintColor)
        iconImageView.isUserInteractionEnabled = false
        iconContainer.addSubview(iconImageView)

        let titleLabelView = UILabel()
        titleLabelView.translatesAutoresizingMaskIntoConstraints = false
        titleLabelView.text = title
        titleLabelView.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabelView.textColor = .label
        titleLabelView.isUserInteractionEnabled = false
        addSubview(titleLabelView)

        let chevron = UIImageView.symbol("chevron.right", pointSize: 11, weight: .semibold, tint: .tertiaryLabel)
        chevron.isUserInteractionEnabled = false
        addSubview(chevron)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 48),
            iconContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            iconContainer.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconContainer.widthAnchor.constraint(equalToConstant: 30),
            iconContainer.heightAnchor.constraint(equalToConstant: 30),
            iconImageView.centerXAnchor.constraint(equalTo: iconContainer.centerXAnchor),
            iconImageView.centerYAnchor.constraint(equalTo: iconContainer.centerYAnchor),
            titleLabelView.leadingAnchor.constraint(equalTo: iconContainer.trailingAnchor, constant: 12),
            titleLabelView.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabelView.trailingAnchor.constraint(lessThanOrEqualTo: chevron.leadingAnchor, constant: -8),
            chevron.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            chevron.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _: UITraitCollection) in
            self.layer.borderColor = SummaryColors.cardBorder.cgColor
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isHighlighted: Bool {
        didSet { animateHighlightPress(isHighlighted, dimmedAlpha: 0.65) }
    }
}

private final class SummaryBrandButton: UIButton {
    private let gradientLayer = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        gradientLayer.colors = AppColors.bindingCGColors
        gradientLayer.startPoint = .zero
        gradientLayer.endPoint = CGPoint(x: 1, y: 1)
        gradientLayer.cornerRadius = 14
        layer.insertSublayer(gradientLayer, at: 0)
        layer.cornerRadius = 14
        layer.cornerCurve = .continuous
        clipsToBounds = true
        setTitleColor(.white, for: .normal)
        titleLabel?.font = .systemFont(ofSize: 16, weight: .bold)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        gradientLayer.frame = bounds
    }

    override var isHighlighted: Bool {
        didSet { animateHighlightPress(isHighlighted, dimmedAlpha: 0.85) }
    }
}

final class ReadingSessionSummaryViewController: UIViewController {
    let summary: ReadingSessionSummary
    var onHistoryRequested: (() -> Void)?
    var onPredictionRequested: (() -> Void)?
    private(set) var contentStack = UIStackView()
    private(set) var historyButton = UIButton(type: .custom)
    private(set) var predictionButton = UIButton(type: .custom)
    private(set) var dismissButton = UIButton(type: .custom)

    init(summary: ReadingSessionSummary) {
        self.summary = summary
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .pageSheet
        isModalInPresentation = false
        preferredContentSize = CGSize(width: ReadingSessionSummaryLayoutPolicy.maximumContentWidth, height: 420)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppColors.uiBackground
        view.accessibilityViewIsModal = true

        let scrollView = UIScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = false
        view.addSubview(scrollView)

        contentStack.axis = .vertical
        contentStack.alignment = .fill
        contentStack.spacing = 10
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.accessibilityIdentifier = "readingSessionSummary.content"
        scrollView.addSubview(contentStack)

        let titleLabel = makeLabel(text: NSLocalizedString("reader_session_summary_title", comment: ""), textStyle: .title2)
        titleLabel.font = UIFontMetrics(forTextStyle: .title2).scaledFont(for: .systemFont(ofSize: 20, weight: .bold))
        titleLabel.accessibilityTraits.insert(.header)
        titleLabel.accessibilityIdentifier = "readingSessionSummary.title"
        contentStack.addArrangedSubview(titleLabel)
        contentStack.addArrangedSubview(makeMetricCard())

        historyButton = makeActionButton(
            titleKey: "reader_session_summary_history_action",
            icon: "chart.bar.xaxis",
            action: #selector(openHistory),
            accessibilityID: "readingSessionSummary.history"
        )
        predictionButton = makeActionButton(
            titleKey: "reader_session_summary_prediction_action",
            icon: "speedometer",
            action: #selector(openPrediction),
            accessibilityID: "readingSessionSummary.prediction"
        )
        contentStack.addArrangedSubview(historyButton)
        contentStack.addArrangedSubview(predictionButton)

        let brandDoneButton = SummaryBrandButton()
        brandDoneButton.translatesAutoresizingMaskIntoConstraints = false
        brandDoneButton.setTitle(NSLocalizedString("reader_session_summary_done", comment: ""), for: .normal)
        brandDoneButton.heightAnchor.constraint(equalToConstant: 48).isActive = true
        dismissButton = brandDoneButton
        dismissButton.addTarget(self, action: #selector(dismissSummary), for: .touchUpInside)
        dismissButton.accessibilityIdentifier = "readingSessionSummary.dismiss"
        contentStack.addArrangedSubview(dismissButton)

        let fillWidth = contentStack.widthAnchor.constraint(
            equalTo: scrollView.frameLayoutGuide.widthAnchor,
            constant: -(ReadingSessionSummaryLayoutPolicy.horizontalInset * 2)
        )
        fillWidth.priority = .defaultHigh
        scrollView.pinEdges(to: view.safeAreaLayoutGuide)
        NSLayoutConstraint.activate([
            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 16),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -16),
            contentStack.centerXAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerXAnchor),
            contentStack.widthAnchor.constraint(
                lessThanOrEqualToConstant: ReadingSessionSummaryLayoutPolicy.maximumContentWidth
            ),
            fillWidth,
        ])
    }

    private func makeMetricCard() -> UIView {
        let metricCard = SummaryCardView()
        metricCard.translatesAutoresizingMaskIntoConstraints = false
        let cardStack = UIStackView(axis: .vertical, spacing: 14)
        metricCard.addSubview(cardStack)
        cardStack.pinEdges(to: metricCard, insets: UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16))

        let timerIconContainer = UIView()
        timerIconContainer.translatesAutoresizingMaskIntoConstraints = false
        timerIconContainer.applyCardSurface(background: AppColors.uiAccentBlue.withAlphaComponent(0.12), cornerRadius: 18, borderColor: nil, borderWidth: 0)
        let timerIcon = UIImageView.symbol("timer", pointSize: 18, weight: .semibold, tint: AppColors.uiAccentBlue)
        timerIconContainer.addSubview(timerIcon)
        NSLayoutConstraint.activate([
            timerIconContainer.widthAnchor.constraint(equalToConstant: 36),
            timerIconContainer.heightAnchor.constraint(equalToConstant: 36),
            timerIcon.centerXAnchor.constraint(equalTo: timerIconContainer.centerXAnchor),
            timerIcon.centerYAnchor.constraint(equalTo: timerIconContainer.centerYAnchor),
        ])

        let durationLabel = makeLabel(text: Self.durationText(seconds: summary.durationSeconds), textStyle: .title1)
        durationLabel.font = .monospacedDigitSystemFont(ofSize: 26, weight: .bold)
        durationLabel.accessibilityIdentifier = "readingSessionSummary.duration"

        let durationTextStack = UIStackView(
            axis: .vertical,
            alignment: .leading,
            spacing: 1,
            arrangedSubviews: [makeCaptionLabel("stats_metric_time"), durationLabel]
        )
        cardStack.addArrangedSubview(UIStackView(axis: .horizontal, alignment: .center, spacing: 12, arrangedSubviews: [timerIconContainer, durationTextStack]))

        let progressLabel = makeLabel(text: progressText(), textStyle: .body)
        progressLabel.font = .systemFont(ofSize: 13, weight: .bold)
        progressLabel.accessibilityIdentifier = "readingSessionSummary.progress"

        let progressTrack = UIView()
        progressTrack.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.backgroundColor = SummaryColors.dynamicWhiteBlack(dark: 0.08, light: 0.06)
        progressTrack.layer.cornerRadius = 3
        progressTrack.clipsToBounds = true

        let progressFill = UIView()
        progressFill.translatesAutoresizingMaskIntoConstraints = false
        progressFill.backgroundColor = AppColors.uiAccentBlue
        progressFill.layer.cornerRadius = 3
        progressTrack.addSubview(progressFill)
        NSLayoutConstraint.activate([
            progressTrack.heightAnchor.constraint(equalToConstant: 6),
            progressFill.leadingAnchor.constraint(equalTo: progressTrack.leadingAnchor),
            progressFill.topAnchor.constraint(equalTo: progressTrack.topAnchor),
            progressFill.bottomAnchor.constraint(equalTo: progressTrack.bottomAnchor),
            progressFill.widthAnchor.constraint(equalTo: progressTrack.widthAnchor, multiplier: CGFloat(min(max(summary.endProgression, 0.03), 1.0))),
        ])

        let progressHeader = UIStackView(
            axis: .horizontal,
            alignment: .firstBaseline,
            distribution: .equalSpacing,
            arrangedSubviews: [makeCaptionLabel("reader_session_summary_book_progress"), progressLabel]
        )
        cardStack.addArrangedSubview(UIStackView(axis: .vertical, spacing: 6, arrangedSubviews: [progressHeader, progressTrack]))

        if summary.watchPageTurns > 0 {
            let format = NSLocalizedString("reader_session_summary_watch_turns_format", comment: "")
            cardStack.addArrangedSubview(makeDetailRow(
                icon: "applewatch",
                pointSize: 12,
                weight: .medium,
                tint: AppColors.uiAccentBlue,
                text: String(format: format, summary.watchPageTurns),
                textStyle: .body,
                accessibilityID: "readingSessionSummary.watchTurns"
            ))
        }

        if let dailyGoalFeedback = summary.dailyGoalFeedback {
            let divider = UIView()
            divider.translatesAutoresizingMaskIntoConstraints = false
            divider.backgroundColor = SummaryColors.dynamicWhiteBlack(dark: 0.06, light: 0.05)
            divider.heightAnchor.constraint(equalToConstant: 1).isActive = true
            cardStack.addArrangedSubview(divider)

            let (isComplete, goalText): (Bool, String) = switch dailyGoalFeedback {
            case let .remaining(minutes):
                (false, String(format: NSLocalizedString("stats_goal_remaining_message", comment: ""), minutes))
            case .complete:
                (true, NSLocalizedString("stats_goal_complete_message", comment: ""))
            }
            cardStack.addArrangedSubview(makeDetailRow(
                icon: isComplete ? "checkmark.circle.fill" : "target",
                pointSize: 13,
                weight: .semibold,
                tint: isComplete ? AppColors.uiAccentTeal : AppColors.uiAccentBlue,
                text: goalText,
                textStyle: .subheadline,
                accessibilityID: "readingSessionSummary.dailyGoal"
            ))
        }
        return metricCard
    }

    private func makeCaptionLabel(_ key: String) -> UILabel {
        let label = UILabel()
        label.text = NSLocalizedString(key, comment: "")
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .secondaryLabel
        return label
    }

    private func makeDetailRow(
        icon: String,
        pointSize: CGFloat,
        weight: UIImage.SymbolWeight,
        tint: UIColor,
        text: String,
        textStyle: UIFont.TextStyle,
        accessibilityID: String
    ) -> UIStackView {
        let iconView = UIImageView.symbol(icon, pointSize: pointSize, weight: weight, tint: tint)
        let label = makeLabel(text: text, textStyle: textStyle)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .secondaryLabel
        label.accessibilityIdentifier = accessibilityID
        return UIStackView(axis: .horizontal, alignment: .center, spacing: 6, arrangedSubviews: [iconView, label])
    }

    private func makeActionButton(titleKey: String, icon: String, action: Selector, accessibilityID: String) -> UIButton {
        let button = SummaryActionRowButton(title: NSLocalizedString(titleKey, comment: ""), iconName: icon, tintColor: AppColors.uiAccentBlue)
        button.addTarget(self, action: action, for: .touchUpInside)
        button.accessibilityIdentifier = accessibilityID
        return button
    }

    private func makeLabel(text: String, textStyle: UIFont.TextStyle) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = UIFont.preferredFont(forTextStyle: textStyle)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.textColor = .label
        return label
    }

    private func progressText() -> String {
        let start = Self.percentText(summary.startProgression)
        let end = Self.percentText(summary.endProgression)
        guard summary.progressDelta > 0 else { return "\(start) → \(end)" }
        return String(format: NSLocalizedString("reader_session_summary_progress_format", comment: ""), start, end, Self.percentText(summary.progressDelta))
    }

    private static func durationText(seconds: Int) -> String {
        let formatter = DateComponentsFormatter()
        var calendar = Calendar.current
        calendar.locale = AppAppearancePreferences.locale
        formatter.calendar = calendar
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : (seconds >= 60 ? [.minute] : [.second])
        return formatter.string(from: TimeInterval(max(0, seconds))) ?? "\(max(0, seconds))s"
    }

    private static func percentText(_ progression: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = AppAppearancePreferences.locale
        formatter.numberStyle = .percent
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: progression)) ?? "\(Int((progression * 100).rounded()))%"
    }

    @objc private func openHistory() { onHistoryRequested?() }
    @objc private func openPrediction() { onPredictionRequested?() }
    @objc private func dismissSummary() { dismiss(animated: true) }
}

private struct ReadingSessionInsightSheet: View {
    @Environment(\.dismiss) private var dismiss
    let book: Book?

    var body: some View {
        NavigationStack {
            readingHistoryDestination(book: book)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { SheetCloseButton { dismiss() } }
                }
        }
    }
}

enum ReadingSessionSummaryPresenter {
    static func present(_ summary: ReadingSessionSummary, bookId: Book.Id, after reader: UIViewController) {
        guard let navigationController = reader.navigationController else { return }
        let readerIdentifier = ObjectIdentifier(reader)
        let presentationBlock: () -> Void = { [weak navigationController] in
            guard let navigationController,
                  let host = navigationController.topViewController,
                  ObjectIdentifier(host) != readerIdentifier,
                  host.presentedViewController == nil else {
                return
            }

            let summaryViewController = ReadingSessionSummaryViewController(summary: summary)
            summaryViewController.onHistoryRequested = { [weak summaryViewController, weak host] in
                Analytics.shared.log(.readingSessionInsightIntent(destination: .history, source: .sessionSummary))
                summaryViewController?.dismiss(animated: true) { [weak host] in
                    guard let host else { return }
                    Task { @MainActor in presentInsight(book: nil, from: host) }
                }
            }
            summaryViewController.onPredictionRequested = { [weak summaryViewController, weak host] in
                Analytics.shared.log(.readingSessionInsightIntent(destination: .prediction, source: .sessionSummary))
                summaryViewController?.dismiss(animated: true) { [weak host] in
                    guard let host, let books = AppModule.shared?.books else { return }
                    Task { @MainActor in
                        guard let book = try? await books.get(bookId) else { return }
                        presentInsight(book: book, from: host)
                    }
                }
            }

            if host.traitCollection.horizontalSizeClass == .regular {
                summaryViewController.modalPresentationStyle = .formSheet
            } else if let sheet = summaryViewController.sheetPresentationController {
                if #available(iOS 16.0, *) {
                    sheet.detents = [.custom(identifier: .init("compactSummary")) { _ in 420 }, .medium()]
                } else {
                    sheet.detents = [.medium()]
                }
                sheet.prefersGrabberVisible = true
            }
            host.present(summaryViewController, animated: true)
        }

        reader.runAfterTransition { DispatchQueue.main.async(execute: presentationBlock) }
    }

    @MainActor
    private static func presentInsight(book: Book?, from host: UIViewController) {
        guard host.presentedViewController == nil else { return }
        host.presentHostingSheet(
            ReadingSessionInsightSheet(book: book),
            regularSize: CGSize(width: 560, height: 640),
            detents: [.large()]
        )
    }
}

@MainActor
protocol ReaderLocationRouting: AnyObject {
    func navigateToReadingLocation(_ locator: Locator)
}

/// Base class for all reader view controllers.
class ReaderViewController<N: Navigator>: UIViewController,
    NavigatorDelegate, UIPopoverPresentationControllerDelegate, Loggable, ReaderLocationRouting
{
    weak var moduleDelegate: ReaderFormatModuleDelegate?

    func navigateToReadingLocation(_ locator: Locator) {
        Task { await navigator.go(to: locator, options: NavigatorGoOptions(animated: false)) }
    }

    // MARK: - Keyboard shortcuts (Mac Catalyst)

    override var keyCommands: [UIKeyCommand]? {
        func cmd(_ key: String? = nil, _ input: String, _ mods: UIKeyModifierFlags = [], _ action: Selector) -> UIKeyCommand {
            if let key {
                return UIKeyCommand(title: NSLocalizedString(key, comment: ""), action: action, input: input, modifierFlags: mods)
            }
            return UIKeyCommand(action: action, input: input, modifierFlags: mods)
        }

        let turnAction = #selector(handleHardwarePageTurnKey(_:))
        var commands: [UIKeyCommand] = [
            cmd("sc_prev_page", UIKeyCommand.inputLeftArrow, [], turnAction),
            cmd("sc_next_page", UIKeyCommand.inputRightArrow, [], turnAction),
            cmd(nil, " ", .shift, turnAction),
            cmd(nil, " ", [], turnAction),
            cmd("sc_outline", PagePilotReaderHost.isMac ? "o" : "t", PagePilotReaderHost.isMac ? [.command, .shift] : .command, #selector(presentOutline)),
            cmd("sc_search_book", "f", .command, #selector(showSearchUI)),
            cmd("sc_bookmark", "d", .command, #selector(bookmarkCurrentPosition)),
            cmd("sc_reader_preferences", PagePilotReaderHost.isMac ? "p" : ",", PagePilotReaderHost.isMac ? [.command, .shift] : .command, #selector(presentUserPreferences)),
        ]
        if HardwareKeyTurnSettings.shared.isEnabled {
            let extraInputs = [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow, UIKeyCommand.inputPageUp, UIKeyCommand.inputPageDown, "\r", "j", "k", "n", "p"]
            commands += extraInputs.map {
                let c = UIKeyCommand(input: $0, modifierFlags: [], action: turnAction)
                c.wantsPriorityOverSystemBehavior = true
                return c
            }
        }
        #if targetEnvironment(macCatalyst)
        for command in commands where command.modifierFlags.contains(.command) {
            command.wantsPriorityOverSystemBehavior = true
        }
        #endif
        return commands
    }

    @objc private func handleHardwarePageTurnKey(_ keyCommand: UIKeyCommand) {
        guard presentedViewController == nil, !isTextInputFirstResponder, let input = keyCommand.input else { return }
        if let mapped = HardwareKeyTurnSettings.shared.resolve(input: input, modifiers: keyCommand.modifierFlags) {
            performKeyboardPageTurn(mapped)
        } else if !HardwareKeyTurnSettings.shared.isEnabled {
            if input == UIKeyCommand.inputLeftArrow || (input == " " && keyCommand.modifierFlags.contains(.shift)) {
                performKeyboardPageTurn(.prev)
            } else if input == UIKeyCommand.inputRightArrow || input == " " {
                performKeyboardPageTurn(.next)
            }
        }
    }

    var isTextInputFirstResponder: Bool {
        func findFirstResponder(in view: UIView) -> UIResponder? {
            view.isFirstResponder ? view : view.subviews.lazy.compactMap(findFirstResponder).first
        }
        guard let window = viewIfLoaded?.window, let responder = findFirstResponder(in: window) else { return false }
        return responder is UITextField || responder is UITextView || responder is UISearchBar
    }

    @MainActor
    func performKeyboardPageTurn(_ command: PageCommand) {
        Task {
            let options = NavigatorGoOptions(animated: true)
            _ = command == .next ? await navigator.goForward(options: options) : await navigator.goBackward(options: options)
        }
    }

    let navigator: N
    let publication: Publication
    let bookId: Book.Id
    private let books: BookRepository
    private let bookmarks: BookmarkRepository
    private var readingSessionLifecycle: ReaderSessionLifecycle
    private var readingCheckpointTimer: Timer?
    private var nonWatchTurnMethodUsed: String?

    func recordNonWatchTurnMethod(_ method: String) {
        nonWatchTurnMethodUsed = method
    }

    private var analyticsBookFormat: String {
        if publication.conforms(to: .epub) { return "epub" }
        if publication.conforms(to: .pdf) { return "pdf" }
        if publication.conforms(to: .audiobook) { return "audiobook" }
        if publication.conforms(to: .divina) { return "comic" }
        return "other"
    }

    var supportsDetailedReadingSessions: Bool { false }
    var isContinuousReadingActive: Bool { false }

    func noteReadingActivity() { readingSessionLifecycle.recordReadingActivity() }

    private var suppressedReadingProgress: Locator?
    private(set) var isReadingProgressPersistenceSuppressed = false
    var subscriptions = Set<AnyCancellable>()
    private(set) var searchViewModel: SearchViewModel?
    private var searchViewController: UIHostingController<SearchView>?
    private var bookBookmarks: [Bookmark] = []
    private weak var bookmarkBarButtonItem: UIBarButtonItem?
    private var hasHiddenSidebar = false

    init(navigator: N, publication: Publication, bookId: Book.Id, books: BookRepository, bookmarks: BookmarkRepository) {
        self.navigator = navigator
        self.publication = publication
        self.bookId = bookId
        self.books = books
        self.bookmarks = bookmarks
        self.readingSessionLifecycle = ReaderSessionLifecycle(bookId: bookId)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        readingCheckpointTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItems = makeNavigationBarButtons()
        #if compiler(>=6.4.1)
        if #available(iOS 27.1, *) {
            navigationItem.verticalBarCompressionBehavior = .prefersBarItems
        }
        #endif
        bookmarks.all(for: bookId)
            .receive(on: DispatchQueue.main)
            .sink(receiveCompletion: { _ in }, receiveValue: { [weak self] list in
                self?.bookBookmarks = list
                self?.refreshBookmarkButtonState()
            })
            .store(in: &subscriptions)

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(readingWindowDidActivate), name: UIApplication.didBecomeActiveNotification, object: nil)
        let observers: [(Selector, Notification.Name)] = [
            (#selector(appDidEnterBackground), UIApplication.didEnterBackgroundNotification),
            (#selector(sceneWillDeactivate(_:)), UIScene.willDeactivateNotification),
            (#selector(sceneDidActivate(_:)), UIScene.didActivateNotification),
            (#selector(systemTimeDidChange), UIApplication.significantTimeChangeNotification),
            (#selector(watchPageTurnDidSucceed(_:)), .watchPageTurnDidSucceed),
        ]
        for (selector, name) in observers {
            nc.addObserver(self, selector: selector, name: name, object: nil)
        }
        #if targetEnvironment(macCatalyst)
        nc.addObserver(self, selector: #selector(readerWindowDidBecomeKey(_:)), name: UIWindow.didBecomeKeyNotification, object: nil)
        nc.addObserver(self, selector: #selector(readerWindowDidResignKey(_:)), name: UIWindow.didResignKeyNotification, object: nil)
        #endif

        let activityTouchRecognizer = ReaderActivityTouchRecognizer(target: nil, action: nil)
        activityTouchRecognizer.onActivity = { [weak self] in self?.noteReadingActivity() }
        view.addGestureRecognizer(activityTouchRecognizer)
        LastReadBooks.record(id: bookId.rawValue)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        setMainTabBarHidden(true, animated: animated)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        PostHogAnalytics.shared.screen("reader", properties: ["book_id": bookId.rawValue])
        PostHogAnalytics.shared.capture("reader_opened", properties: ["book_id": bookId.rawValue])
        beginReadingSession(
            readingSessionLifecycle.readerDidAppear(
                at: Date(),
                progression: currentReadingProgression,
                applicationIsActive: UIApplication.shared.applicationState == .active && isReadingWindowActive
            )
        )
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let isReaderExit = isMovingFromParent || isBeingDismissed || navigationController?.isBeingDismissed == true
        if isContinuousReadingActive { readingSessionLifecycle.recordReadingActivity() }
        finishReadingSession(
            readingSessionLifecycle.readerWillDisappear(at: Date()),
            isVisibleReaderExit: isReaderExit
        )
        setMainTabBarHidden(false, animated: animated)
        if isReaderExit, UIApplication.shared.applicationState == .active {
            runAfterTransition { [bookId] in
                PostHogAnalytics.shared.capture("reader_closed", properties: ["book_id": bookId.rawValue])
                ReviewPromptManager.shared.tryPromptReview()
            }
        }
    }

    private func setMainTabBarHidden(_ hidden: Bool, animated: Bool) {
        guard let tabBarController else { return }
        if #available(iOS 18.0, *) {
            if hidden, !tabBarController.sidebar.isHidden {
                hasHiddenSidebar = true
                tabBarController.sidebar.isHidden = true
            } else if !hidden, hasHiddenSidebar {
                hasHiddenSidebar = false
                tabBarController.sidebar.isHidden = tabBarController.view.bounds.width < tabBarController.view.bounds.height
            }
            tabBarController.setTabBarHidden(hidden, animated: animated)
        } else {
            tabBarController.tabBar.isHidden = hidden
        }
    }

    private var currentReadingProgression: Double {
        navigator.currentLocation?.locations.totalProgression ?? WatchPageTurnService.shared.currentBookProgress
    }

    private func beginReadingSession(_ session: ReaderSessionLifecycle.ActiveSession?) {
        guard let session else { return }
        nonWatchTurnMethodUsed = nil
        WatchReadingSessionContext.begin(at: session.startedAt, progression: session.startProgression)
        readingCheckpointTimer?.invalidate()
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in self?.persistReadingCheckpoint() }
        readingCheckpointTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func persistReadingCheckpoint() {
        if isContinuousReadingActive { readingSessionLifecycle.recordReadingActivity() }
        guard let checkpoint = readingSessionLifecycle.currentCheckpoint() else { return }
        ReadingStatsStore.shared.enqueueReadingCheckpoint(
            sessionID: checkpoint.sessionID,
            startedAt: checkpoint.startedAt,
            elapsedSeconds: checkpoint.elapsedSeconds,
            recordedAt: Date(),
            bookId: checkpoint.bookId
        ) { [weak self] success in
            if success {
                self?.readingSessionLifecycle.markCheckpointCommitted(sessionID: checkpoint.sessionID)
            } else {
                print("ReaderViewController: reading checkpoint persistence failed; retry on next tick")
            }
        }
    }

    @objc private func systemTimeDidChange() { persistReadingCheckpoint() }

    private func finishReadingSession(
        _ finishedSession: ReaderSessionLifecycle.FinishedSession?,
        isVisibleReaderExit: Bool
    ) {
        guard let finishedSession else { return }
        readingCheckpointTimer?.invalidate()
        readingCheckpointTimer = nil
        WatchReadingSessionContext.end()

        let detailedSession: ReadingSession? = supportsDetailedReadingSessions
            ? ReadingSession(
                sessionID: finishedSession.sessionID,
                bookId: finishedSession.bookId,
                startedAt: finishedSession.startedAt,
                endedAt: finishedSession.endedAt,
                measuredDurationSeconds: finishedSession.elapsedSeconds,
                startProgression: finishedSession.startProgression,
                endProgression: navigator.currentLocation?.locations.totalProgression ?? finishedSession.startProgression,
                watchPageTurns: finishedSession.watchPageTurns
            )
            : nil

        let endProgression = detailedSession?.endProgression
            ?? navigator.currentLocation?.locations.totalProgression
            ?? finishedSession.startProgression
        guard ReaderSessionRecordingPolicy.shouldRecord(
            elapsedSeconds: finishedSession.elapsedSeconds,
            startProgression: finishedSession.startProgression,
            endProgression: endProgression,
            watchPageTurns: finishedSession.watchPageTurns,
            hadCommittedCheckpoint: finishedSession.hadCommittedCheckpoint
        ) else { return }

        if let detailedSession, detailedSession.durationSeconds > 0 {
            Task {
                do { try await AppModule.shared?.readingSessions.add(detailedSession) }
                catch { print("ReaderViewController: failed to save reading session: \(error)") }
            }
        }

        let backgroundTask = ReadingFinalCheckpointBackgroundTask()
        ReadingStatsStore.shared.enqueueFinalReadingCheckpoint(
            sessionID: finishedSession.sessionID,
            startedAt: finishedSession.startedAt,
            elapsedSeconds: finishedSession.elapsedSeconds,
            recordedAt: Date(),
            bookId: finishedSession.bookId
        ) { [weak self, backgroundTask] result in
            backgroundTask.end()
            if !result.aggregateSaved {
                print(result.recoveryJournalSaved
                    ? "ReaderViewController: final checkpoint safely journaled; awaiting replay"
                    : "ReaderViewController: final checkpoint not durable; retry is memory-only")
            }
            self?.presentReadingSessionFeedback(
                finishedSession,
                detailedSession: detailedSession,
                isVisibleReaderExit: isVisibleReaderExit
            )
        }
    }

    private func presentReadingSessionFeedback(
        _ finishedSession: ReaderSessionLifecycle.FinishedSession,
        detailedSession: ReadingSession?,
        isVisibleReaderExit: Bool
    ) {
        let todaySeconds = ReadingStatsStore.shared.todayReadingSeconds()
        let goalMinutes = ReadingPreferences.dailyGoalMinutes
        let currentStreakDays = ReadingStatsStore.shared.snapshot(for: .day).currentStreakDays
        let turnMethod = finishedSession.watchPageTurns > 0 ? "watch" : (nonWatchTurnMethodUsed ?? "touch")
        ReadingRetentionAnalyticsTracker.shared.recordFinishedSession(
            sessionDurationSeconds: finishedSession.elapsedSeconds,
            bookFormat: analyticsBookFormat,
            turnMethod: turnMethod,
            todaySeconds: todaySeconds,
            goalMinutes: goalMinutes,
            currentStreakDays: currentStreakDays
        )
        let shouldCelebrateGoal = isVisibleReaderExit
            && ReadingGoalPolicy.goalReached(todaySeconds: todaySeconds, goalMinutes: goalMinutes)
            && !ReadingGoalCelebration.alreadyCelebratedToday()

        let summary: ReadingSessionSummary?
        if isVisibleReaderExit, let detailedSession {
            summary = ReadingSessionSummaryPolicy.makeSummary(
                for: detailedSession,
                todaySeconds: todaySeconds,
                goalMinutes: goalMinutes,
                suppressGoalCompletion: shouldCelebrateGoal
            )
        } else {
            summary = nil
        }

        if shouldCelebrateGoal {
            let hostView = navigationController?.view ?? view
            runAfterTransition { [weak hostView] in
                guard let hostView else { return }
                ReadingGoalCelebration.markCelebratedToday()
                toast(NSLocalizedString("reader_goal_reached", comment: ""), on: hostView, duration: 2)
            }
        }

        if let summary {
            ReadingSessionSummaryPresenter.present(summary, bookId: finishedSession.bookId, after: self)
        }
    }

    var isReadingWindowActive: Bool {
        #if targetEnvironment(macCatalyst)
        viewIfLoaded?.window?.isKeyWindow == true
        #else
        viewIfLoaded?.window?.windowScene?.activationState == .foregroundActive
        #endif
    }

    var isReadingWindowActiveForAppearance: Bool {
        guard let window = viewIfLoaded?.window
            ?? navigationController?.viewIfLoaded?.window
            ?? presentingViewController?.viewIfLoaded?.window else { return false }
        #if targetEnvironment(macCatalyst)
        return window.isKeyWindow
        #else
        return window.windowScene?.activationState == .foregroundActive
        #endif
    }

    @objc func readingWindowDidActivate() { appDidBecomeActive() }

    #if targetEnvironment(macCatalyst)
    @objc private func readerWindowDidBecomeKey(_ notification: Notification) {
        guard (notification.object as? UIWindow) === viewIfLoaded?.window else { return }
        readingWindowDidActivate()
    }

    @objc private func readerWindowDidResignKey(_ notification: Notification) {
        guard (notification.object as? UIWindow) === viewIfLoaded?.window else { return }
        appDidEnterBackground()
    }
    #endif

    @objc private func sceneWillDeactivate(_ notification: Notification) {
        guard ReaderSceneRouting.matches(eventScene: notification.object as? UIScene, readerScene: viewIfLoaded?.window?.windowScene) else { return }
        appDidEnterBackground()
    }

    @objc private func sceneDidActivate(_ notification: Notification) {
        guard ReaderSceneRouting.matches(eventScene: notification.object as? UIScene, readerScene: viewIfLoaded?.window?.windowScene) else { return }
        readingWindowDidActivate()
    }

    @objc private func appDidEnterBackground() {
        if isContinuousReadingActive { readingSessionLifecycle.recordReadingActivity() }
        finishReadingSession(
            readingSessionLifecycle.applicationDidEnterBackground(at: Date()),
            isVisibleReaderExit: false
        )
    }

    @objc private func appDidBecomeActive() {
        ReadingStatsStore.shared.enqueuePendingFinalCheckpointRetry()
        guard isReadingWindowActive else { return }
        beginReadingSession(
            readingSessionLifecycle.applicationDidBecomeActive(at: Date(), progression: currentReadingProgression)
        )
    }

    @objc private func watchPageTurnDidSucceed(_ notification: Notification) {
        guard isReadingWindowActive, let origin = notification.object as? WatchPageTurnOrigin else { return }
        readingSessionLifecycle.recordSuccessfulWatchPageTurn(origin: origin)
    }

    // MARK: - Navigation bar

    var usesBottomControlBar: Bool { false }

    func makeNavigationBarButtons() -> [UIBarButtonItem] {
        var buttons: [UIBarButtonItem] = []
        if !usesBottomControlBar || PagePilotReaderHost.isMac {
            buttons.append(makeBarButton(image: "list.bullet", titleKey: "sc_outline", action: #selector(presentOutline), highPriority: true))
            buttons.append(makeBarButton(image: "textformat.size", titleKey: "sc_reader_preferences", action: #selector(presentUserPreferences)))
        }
        if publication.isProtected {
            buttons.append(makeBarButton(image: "lock.doc", titleKey: "drm_view_title", action: #selector(presentDRMManagement)))
        }
        let isBookmarked = isCurrentPositionBookmarked
        let bookmarkButton = makeBarButton(
            image: isBookmarked ? "bookmark.fill" : "bookmark",
            titleKey: "sc_bookmark",
            action: #selector(bookmarkCurrentPosition),
            highPriority: true
        )
        bookmarkButton.tintColor = isBookmarked ? AppColors.uiAccentBlue : nil
        bookmarkBarButtonItem = bookmarkButton
        buttons.append(bookmarkButton)

        if publication.isSearchable {
            buttons.append(makeBarButton(image: "magnifyingglass", titleKey: "sc_search_book", action: #selector(showSearchUI), highPriority: true))
        }
        return buttons
    }

    func refreshBookmarkButtonState() {
        guard let bookmarkBarButtonItem else { return }
        let isBookmarked = isCurrentPositionBookmarked
        bookmarkBarButtonItem.image = UIImage(systemName: isBookmarked ? "bookmark.fill" : "bookmark")
        bookmarkBarButtonItem.tintColor = isBookmarked ? AppColors.uiAccentBlue : nil
    }

    var isCurrentPositionBookmarked: Bool { matchingCurrentBookmark() != nil }

    private func matchingCurrentBookmark() -> Bookmark? {
        guard let current = navigator.currentLocation else { return nil }
        return bookBookmarks.first { bookmark in
            if let curPos = current.locations.position, let bmPos = bookmark.locator.locations.position {
                return curPos == bmPos
            }
            if bookmark.locator.href == current.href,
               let curProg = current.locations.progression,
               let bmProg = bookmark.locator.locations.progression {
                return abs(curProg - bmProg) < 0.005
            }
            return false
        }
    }

    // MARK: - NavigatorDelegate

    func navigator(_ navigator: Navigator, locationDidChange locator: Locator) {
        noteReadingActivity()
        refreshBookmarkButtonState()
        guard !isReadingProgressPersistenceSuppressed else {
            suppressedReadingProgress = locator
            return
        }
        persistReadingProgress(locator)
    }

    func beginSuppressingReadingProgressPersistence() {
        isReadingProgressPersistenceSuppressed = true
        suppressedReadingProgress = nil
    }

    func endSuppressingReadingProgressPersistence(commit: Bool) {
        let locator = suppressedReadingProgress
        suppressedReadingProgress = nil
        isReadingProgressPersistenceSuppressed = false
        if commit, let locator { persistReadingProgress(locator) }
    }

    private func persistReadingProgress(_ locator: Locator) {
        Task {
            do {
                try await books.saveProgress(for: bookId, locator: locator)
                LastReadBooks.record(id: bookId.rawValue)
            } catch {
                moduleDelegate?.presentError(UserError(error), from: self)
            }
        }
    }

    func navigator(_ navigator: Navigator, presentExternalURL url: URL) {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        present(SFSafariViewController(url: url), animated: true)
    }

    func navigator(_ navigator: Navigator, presentError error: NavigatorError) {
        moduleDelegate?.presentError(UserError(error), from: self)
    }

    func navigator(_ navigator: any Navigator, didFailToLoadResourceAt href: RelativeURL, withError error: ReadError) {
        log(.error, "Failed to load resource at \(href): \(error)")
    }

    // MARK: - Locations, Outlines, Preferences, Bookmarks, Search & DRM

    var currentBookmark: Bookmark? {
        navigator.currentLocation.map { Bookmark(bookId: bookId, locator: $0) }
    }

    @objc func presentOutline() {
        guard let publisher = moduleDelegate?.presentOutline(of: publication, bookId: bookId, currentLocator: navigator.currentLocation, from: self) else { return }
        publisher.sink { [weak self] locator in
            Task {
                await self?.navigator.go(to: locator, options: NavigatorGoOptions(animated: false))
                self?.dismiss(animated: true)
            }
        }.store(in: &subscriptions)
    }

    @objc func presentUserPreferences() {}

    @objc func bookmarkCurrentPosition() {
        if let existingId = matchingCurrentBookmark()?.id {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            Task {
                do {
                    try await bookmarks.remove(existingId)
                    toast(NSLocalizedString("reader_bookmark_removed_message", comment: ""), on: self.view, duration: 1.2)
                } catch { print(error) }
            }
            return
        }
        guard let bookmark = currentBookmark else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task {
            do {
                try await bookmarks.add(bookmark)
                toast(NSLocalizedString("reader_bookmark_success_message", comment: "Success message when adding a bookmark"), on: self.view, duration: 1.2)
            } catch {
                print(error)
                toast(NSLocalizedString("reader_bookmark_failure_message", comment: "Error message when adding a new bookmark failed"), on: self.view, duration: 2)
            }
        }
    }

    @objc func showSearchUI() {
        if searchViewModel == nil {
            searchViewModel = SearchViewModel(publication: publication)
            searchViewModel?.$selectedLocator.sink { [weak self] locator in
                guard let self else { return }
                self.searchViewController?.dismiss(animated: true)
                if let locator {
                    Task { await self.navigator.go(to: locator, options: NavigatorGoOptions(animated: true)) }
                }
                self.applySearchResultHighlight(locator: locator)
            }.store(in: &subscriptions)
        }

        let searchView = SearchView(viewModel: searchViewModel!) { [weak self] in
            self?.searchViewController?.dismiss(animated: true)
        }
        searchViewController = presentHostingSheet(searchView, detents: [.large()], configureKeyboard: true)
    }

    func applySearchResultHighlight(locator: Locator?) {
        guard let decorator = navigator as? DecorableNavigator else { return }
        let decorations = locator.map {
            [Decoration(id: "selectedSearchResult", locator: $0, style: .highlight(tint: HighlightColor.yellow.uiColor, isActive: false))]
        } ?? []
        decorator.apply(decorations: decorations, in: "search")
    }

    @objc func presentDRMManagement() {
        guard publication.isProtected else { return }
        moduleDelegate?.presentDRM(for: publication, from: self)
    }

    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle {
        .none
    }
}

// MARK: - Shared Reader UIKit Helpers

extension UIView {
    func pinEdges(to target: UIView, insets: UIEdgeInsets = .zero) {
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: target.topAnchor, constant: insets.top),
            bottomAnchor.constraint(equalTo: target.bottomAnchor, constant: -insets.bottom),
            leadingAnchor.constraint(equalTo: target.leadingAnchor, constant: insets.left),
            trailingAnchor.constraint(equalTo: target.trailingAnchor, constant: -insets.right),
        ])
    }

    func pinEdges(to guide: UILayoutGuide, insets: UIEdgeInsets = .zero) {
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: guide.topAnchor, constant: insets.top),
            bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -insets.bottom),
            leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: insets.left),
            trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -insets.right),
        ])
    }

    func applyCardSurface(background: UIColor? = nil, cornerRadius: CGFloat, borderColor: UIColor? = nil, borderWidth: CGFloat = 1) {
        if let background { backgroundColor = background }
        layer.cornerRadius = cornerRadius
        layer.cornerCurve = .continuous
        layer.borderWidth = borderWidth
        layer.borderColor = borderColor?.cgColor
    }

    func animateHighlightPress(_ highlighted: Bool, dimmedAlpha: CGFloat) {
        UIView.animate(withDuration: 0.1) {
            self.alpha = highlighted ? dimmedAlpha : 1.0
            self.transform = highlighted ? CGAffineTransform(scaleX: 0.98, y: 0.98) : .identity
        }
    }
}

extension UIStackView {
    convenience init(
        axis: NSLayoutConstraint.Axis,
        alignment: Alignment = .fill,
        spacing: CGFloat = 0,
        distribution: Distribution = .fill,
        arrangedSubviews: [UIView] = []
    ) {
        self.init(arrangedSubviews: arrangedSubviews)
        self.axis = axis
        self.alignment = alignment
        self.spacing = spacing
        self.distribution = distribution
    }
}

extension UIImageView {
    static func symbol(_ name: String, pointSize: CGFloat, weight: UIImage.SymbolWeight = .regular, tint: UIColor? = nil) -> UIImageView {
        let view = UIImageView(image: UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)))
        view.translatesAutoresizingMaskIntoConstraints = false
        view.contentMode = .scaleAspectFit
        if let tint { view.tintColor = tint }
        return view
    }
}

extension UIViewController {
    func configureReaderPanelKeyboard() {
        #if targetEnvironment(macCatalyst)
        let command = UIKeyCommand(title: NSLocalizedString("cancel_button", comment: ""), action: #selector(dismissReaderPanel), input: UIKeyCommand.inputEscape)
        command.wantsPriorityOverSystemBehavior = true
        addKeyCommand(command)
        #endif
    }

    @objc private func dismissReaderPanel() { dismiss(animated: true) }

    func runAfterTransition(_ action: @escaping () -> Void) {
        if let coordinator = transitionCoordinator {
            coordinator.animate(alongsideTransition: nil) { context in
                guard !context.isCancelled else { return }
                action()
            }
        } else {
            action()
        }
    }

    func embedChild(_ child: UIViewController, clearBackground: Bool = true, constraints: (UIView) -> [NSLayoutConstraint]) {
        if clearBackground { child.view.backgroundColor = .clear }
        child.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(child)
        view.addSubview(child.view)
        NSLayoutConstraint.activate(constraints(child.view))
        child.didMove(toParent: self)
    }

    func removeChild(_ child: UIViewController?) {
        guard let child else { return }
        child.willMove(toParent: nil)
        child.view.removeFromSuperview()
        child.removeFromParent()
    }

    func makeBarButton(
        image: String,
        titleKey: String,
        target: AnyObject? = nil,
        action: Selector? = nil,
        menu: UIMenu? = nil,
        highPriority: Bool = false
    ) -> UIBarButtonItem {
        let title = NSLocalizedString(titleKey, comment: "")
        let item: UIBarButtonItem
        if let menu {
            item = UIBarButtonItem(image: UIImage(systemName: image), menu: menu)
        } else {
            item = UIBarButtonItem(image: UIImage(systemName: image), style: .plain, target: target ?? self, action: action)
        }
        item.title = title
        item.accessibilityLabel = title
        if highPriority, #available(iOS 27.0, *) {
            item.visibilityPriority = .high
        }
        return item
    }

    @discardableResult
    func presentHostingSheet<V: View>(
        _ rootView: V,
        regularSize: CGSize? = nil,
        detents: [UISheetPresentationController.Detent] = [.medium(), .large()],
        selectedDetent: UISheetPresentationController.Detent.Identifier? = nil,
        configureKeyboard: Bool = false
    ) -> UIHostingController<V> {
        let hosting = UIHostingController(rootView: rootView)
        let isRegular = traitCollection.horizontalSizeClass == .regular
        hosting.modalPresentationStyle = isRegular ? .formSheet : .pageSheet
        if isRegular, let regularSize {
            hosting.preferredContentSize = regularSize
        } else if !isRegular, let sheet = hosting.sheetPresentationController {
            sheet.detents = detents
            if let selectedDetent { sheet.selectedDetentIdentifier = selectedDetent }
            sheet.prefersGrabberVisible = true
        } else if isRegular && regularSize == nil, let sheet = hosting.sheetPresentationController {
            sheet.detents = detents
            sheet.prefersGrabberVisible = true
        }
        if configureKeyboard { hosting.configureReaderPanelKeyboard() }
        present(hosting, animated: true)
        return hosting
    }
}
