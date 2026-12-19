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
        identifier = UIApplication.shared.beginBackgroundTask(
            withName: "PagePilot Final Reading Checkpoint"
        ) { [weak self] in
            // Expiration may arrive off-main and race the completion callback.
            self?.end()
        }
    }

    func end() {
        // Only the winning caller reads the identifier, and all UIKit ending
        // is delivered on the main thread. A losing caller cannot end twice.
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

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }
}

struct ReaderSessionLifecycle {
    /// Maximum continuous unengaged time credited after the last reading signal
    /// (page turn, touch/scroll, or active TTS / Auto-Turn / Audiobook playback).
    /// Prevents leaving an unlocked screen open unattended from inflating today's reading minutes.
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

    private func activeSegmentSeconds(
        since lastActivityUptime: TimeInterval,
        at nowUptime: TimeInterval
    ) -> TimeInterval {
        let delta = nowUptime - lastActivityUptime
        guard delta.isFinite, delta > 0 else { return 0 }
        guard idleTimeoutSeconds.isFinite, idleTimeoutSeconds > 0 else { return delta }
        return min(delta, idleTimeoutSeconds)
    }

    private func elapsedSeconds(since session: ActiveSession) -> Int {
        let nowUptime = systemUptime()
        let elapsed = session.accumulatedActiveSeconds
            + activeSegmentSeconds(since: session.lastActivityUptime, at: nowUptime)
        guard elapsed.isFinite, elapsed > 0 else { return 0 }
        return Int(min(elapsed.rounded(.down), Double(Int.max)))
    }

    mutating func recordReadingActivity() {
        guard var session = activeSession else { return }
        let nowUptime = systemUptime()
        session.accumulatedActiveSeconds += activeSegmentSeconds(
            since: session.lastActivityUptime,
            at: nowUptime
        )
        session.lastActivityUptime = max(session.lastActivityUptime, nowUptime)
        activeSession = session
    }

    mutating func readerDidAppear(
        at startedAt: Date,
        progression: Double,
        applicationIsActive: Bool
    ) -> ActiveSession? {
        isReaderVisible = true
        return startIfNeeded(
            at: startedAt,
            progression: progression,
            applicationIsActive: applicationIsActive
        )
    }

    mutating func readerWillDisappear(at endedAt: Date) -> FinishedSession? {
        isReaderVisible = false
        return finishIfNeeded(at: endedAt)
    }

    mutating func applicationDidEnterBackground(at endedAt: Date) -> FinishedSession? {
        finishIfNeeded(at: endedAt)
    }

    mutating func applicationDidBecomeActive(
        at startedAt: Date,
        progression: Double
    ) -> ActiveSession? {
        startIfNeeded(
            at: startedAt,
            progression: progression,
            applicationIsActive: true
        )
    }

    mutating func recordSuccessfulWatchPageTurn(origin: WatchPageTurnOrigin) {
        guard var session = activeSession else { return }
        let nowUptime = systemUptime()
        session.accumulatedActiveSeconds += activeSegmentSeconds(
            since: session.lastActivityUptime,
            at: nowUptime
        )
        session.lastActivityUptime = max(session.lastActivityUptime, nowUptime)
        session.watchPageTurns += 1
        activeSession = session
    }

    mutating func markCheckpointCommitted(sessionID: String) {
        guard var session = activeSession, session.sessionID == sessionID else { return }
        session.hadCommittedCheckpoint = true
        activeSession = session
    }

    private mutating func startIfNeeded(
        at startedAt: Date,
        progression: Double,
        applicationIsActive: Bool
    ) -> ActiveSession? {
        guard isReaderVisible,
              applicationIsActive,
              activeSession == nil else {
            return nil
        }

        let nowUptime = systemUptime()
        let session = ActiveSession(
            bookId: bookId,
            sessionID: UUID().uuidString.lowercased(),
            startedAt: startedAt,
            startedUptime: nowUptime,
            startProgression: progression,
            accumulatedActiveSeconds: 0,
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
        if hadCommittedCheckpoint || elapsedSeconds >= minimumUnengagedSeconds {
            return true
        }
        if watchPageTurns > 0 {
            return true
        }
        return abs(endProgression - startProgression) > 1e-6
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

        let isMeaningful =
            session.durationSeconds >= minimumDurationSeconds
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
                let remainingSeconds = max(0, goalSeconds - todaySeconds)
                let remainingMinutes = max(1, (remainingSeconds + 59) / 60)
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
    static let cardBorder = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.06)
            : UIColor.black.withAlphaComponent(0.04)
    }
}

private final class SummaryCardView: UIView {
    init() {
        super.init(frame: .zero)
        backgroundColor = AppColors.uiCardBackground
        layer.cornerRadius = 16
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = SummaryColors.cardBorder.cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.04
        layer.shadowRadius = 10
        layer.shadowOffset = CGSize(width: 0, height: 4)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _: UITraitCollection) in
            self.layer.borderColor = SummaryColors.cardBorder.cgColor
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

}

private final class SummaryActionRowButton: UIButton {
    init(title: String, iconName: String, tintColor: UIColor) {
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityLabel = title
        accessibilityTraits = .button
        backgroundColor = AppColors.uiCardBackground
        layer.cornerRadius = 14
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = SummaryColors.cardBorder.cgColor

        let iconContainer = UIView()
        iconContainer.translatesAutoresizingMaskIntoConstraints = false
        iconContainer.backgroundColor = tintColor.withAlphaComponent(0.12)
        iconContainer.layer.cornerRadius = 10
        iconContainer.layer.cornerCurve = .continuous
        iconContainer.isUserInteractionEnabled = false
        addSubview(iconContainer)

        let iconImageView = UIImageView(image: UIImage(
            systemName: iconName,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        ))
        iconImageView.translatesAutoresizingMaskIntoConstraints = false
        iconImageView.tintColor = tintColor
        iconImageView.contentMode = .scaleAspectFit
        iconImageView.isUserInteractionEnabled = false
        iconContainer.addSubview(iconImageView)

        let titleLabelView = UILabel()
        titleLabelView.translatesAutoresizingMaskIntoConstraints = false
        titleLabelView.text = title
        titleLabelView.font = .systemFont(ofSize: 14, weight: .semibold)
        titleLabelView.textColor = .label
        titleLabelView.isUserInteractionEnabled = false
        addSubview(titleLabelView)

        let chevron = UIImageView(image: UIImage(
            systemName: "chevron.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        ))
        chevron.translatesAutoresizingMaskIntoConstraints = false
        chevron.tintColor = .tertiaryLabel
        chevron.contentMode = .scaleAspectFit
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
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.1) {
                self.alpha = self.isHighlighted ? 0.65 : 1.0
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.98, y: 0.98) : .identity
            }
        }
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
        gradientLayer.startPoint = CGPoint(x: 0, y: 0)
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
        didSet {
            UIView.animate(withDuration: 0.1) {
                self.alpha = self.isHighlighted ? 0.85 : 1.0
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.98, y: 0.98) : .identity
            }
        }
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
        preferredContentSize = CGSize(
            width: ReadingSessionSummaryLayoutPolicy.maximumContentWidth,
            height: 420
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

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

        let titleLabel = makeLabel(
            text: NSLocalizedString("reader_session_summary_title", comment: ""),
            textStyle: .title2
        )
        titleLabel.font = UIFontMetrics(forTextStyle: .title2)
            .scaledFont(for: UIFont.systemFont(ofSize: 20, weight: .bold))
        titleLabel.accessibilityTraits.insert(.header)
        titleLabel.accessibilityIdentifier = "readingSessionSummary.title"
        contentStack.addArrangedSubview(titleLabel)

        // Core metric card
        let metricCard = SummaryCardView()
        metricCard.translatesAutoresizingMaskIntoConstraints = false

        let cardStack = UIStackView()
        cardStack.axis = .vertical
        cardStack.alignment = .fill
        cardStack.spacing = 14
        cardStack.translatesAutoresizingMaskIntoConstraints = false
        metricCard.addSubview(cardStack)

        NSLayoutConstraint.activate([
            cardStack.topAnchor.constraint(equalTo: metricCard.topAnchor, constant: 16),
            cardStack.bottomAnchor.constraint(equalTo: metricCard.bottomAnchor, constant: -16),
            cardStack.leadingAnchor.constraint(equalTo: metricCard.leadingAnchor, constant: 16),
            cardStack.trailingAnchor.constraint(equalTo: metricCard.trailingAnchor, constant: -16),
        ])

        // Duration row
        let durationRow = UIStackView()
        durationRow.axis = .horizontal
        durationRow.alignment = .center
        durationRow.spacing = 12

        let timerIconContainer = UIView()
        timerIconContainer.translatesAutoresizingMaskIntoConstraints = false
        timerIconContainer.backgroundColor = AppColors.uiAccentBlue.withAlphaComponent(0.12)
        timerIconContainer.layer.cornerRadius = 18
        timerIconContainer.layer.cornerCurve = .continuous
        let timerIcon = UIImageView(image: UIImage(
            systemName: "timer",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        ))
        timerIcon.tintColor = AppColors.uiAccentBlue
        timerIcon.translatesAutoresizingMaskIntoConstraints = false
        timerIconContainer.addSubview(timerIcon)

        NSLayoutConstraint.activate([
            timerIconContainer.widthAnchor.constraint(equalToConstant: 36),
            timerIconContainer.heightAnchor.constraint(equalToConstant: 36),
            timerIcon.centerXAnchor.constraint(equalTo: timerIconContainer.centerXAnchor),
            timerIcon.centerYAnchor.constraint(equalTo: timerIconContainer.centerYAnchor),
        ])
        durationRow.addArrangedSubview(timerIconContainer)

        let durationTextStack = UIStackView()
        durationTextStack.axis = .vertical
        durationTextStack.alignment = .leading
        durationTextStack.spacing = 1

        let durationCaption = UILabel()
        durationCaption.text = NSLocalizedString("stats_metric_time", comment: "")
        durationCaption.font = .systemFont(ofSize: 11, weight: .medium)
        durationCaption.textColor = .secondaryLabel
        durationTextStack.addArrangedSubview(durationCaption)

        let durationLabel = makeLabel(
            text: Self.durationText(seconds: summary.durationSeconds),
            textStyle: .title1
        )
        durationLabel.font = .monospacedDigitSystemFont(ofSize: 26, weight: .bold)
        durationLabel.accessibilityIdentifier = "readingSessionSummary.duration"
        durationTextStack.addArrangedSubview(durationLabel)

        durationRow.addArrangedSubview(durationTextStack)
        cardStack.addArrangedSubview(durationRow)

        // Progress row
        let progressStack = UIStackView()
        progressStack.axis = .vertical
        progressStack.alignment = .fill
        progressStack.spacing = 6

        let progressHeaderStack = UIStackView()
        progressHeaderStack.axis = .horizontal
        progressHeaderStack.alignment = .firstBaseline
        progressHeaderStack.distribution = .equalSpacing

        let progressCaption = UILabel()
        progressCaption.text = NSLocalizedString("reader_session_summary_book_progress", comment: "")
        progressCaption.font = .systemFont(ofSize: 11, weight: .medium)
        progressCaption.textColor = .secondaryLabel
        progressHeaderStack.addArrangedSubview(progressCaption)

        let progressLabel = makeLabel(
            text: progressText(),
            textStyle: .body
        )
        progressLabel.font = .systemFont(ofSize: 13, weight: .bold)
        progressLabel.textColor = .label
        progressLabel.accessibilityIdentifier = "readingSessionSummary.progress"
        progressHeaderStack.addArrangedSubview(progressLabel)

        progressStack.addArrangedSubview(progressHeaderStack)

        let progressTrack = UIView()
        progressTrack.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor.white.withAlphaComponent(0.08)
                : UIColor.black.withAlphaComponent(0.06)
        }
        progressTrack.layer.cornerRadius = 3
        progressTrack.clipsToBounds = true

        let progressFill = UIView()
        progressFill.translatesAutoresizingMaskIntoConstraints = false
        progressFill.backgroundColor = AppColors.uiAccentBlue
        progressFill.layer.cornerRadius = 3
        progressTrack.addSubview(progressFill)

        let progressMultiplier = CGFloat(min(max(summary.endProgression, 0.03), 1.0))
        NSLayoutConstraint.activate([
            progressTrack.heightAnchor.constraint(equalToConstant: 6),
            progressFill.leadingAnchor.constraint(equalTo: progressTrack.leadingAnchor),
            progressFill.topAnchor.constraint(equalTo: progressTrack.topAnchor),
            progressFill.bottomAnchor.constraint(equalTo: progressTrack.bottomAnchor),
            progressFill.widthAnchor.constraint(equalTo: progressTrack.widthAnchor, multiplier: progressMultiplier),
        ])
        progressStack.addArrangedSubview(progressTrack)
        cardStack.addArrangedSubview(progressStack)

        if summary.watchPageTurns > 0 {
            let watchRow = UIStackView()
            watchRow.axis = .horizontal
            watchRow.alignment = .center
            watchRow.spacing = 6

            let watchIcon = UIImageView(image: UIImage(
                systemName: "applewatch",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .medium)
            ))
            watchIcon.tintColor = AppColors.uiAccentBlue
            watchIcon.contentMode = .scaleAspectFit
            watchRow.addArrangedSubview(watchIcon)

            let format = NSLocalizedString("reader_session_summary_watch_turns_format", comment: "")
            let watchLabel = makeLabel(
                text: String(format: format, summary.watchPageTurns),
                textStyle: .body
            )
            watchLabel.font = .systemFont(ofSize: 12, weight: .medium)
            watchLabel.textColor = .secondaryLabel
            watchLabel.accessibilityIdentifier = "readingSessionSummary.watchTurns"
            watchRow.addArrangedSubview(watchLabel)

            cardStack.addArrangedSubview(watchRow)
        }

        if let dailyGoalFeedback = summary.dailyGoalFeedback {
            let divider = UIView()
            divider.translatesAutoresizingMaskIntoConstraints = false
            divider.backgroundColor = UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor.white.withAlphaComponent(0.06)
                    : UIColor.black.withAlphaComponent(0.05)
            }
            NSLayoutConstraint.activate([
                divider.heightAnchor.constraint(equalToConstant: 1),
            ])
            cardStack.addArrangedSubview(divider)

            let goalRow = UIStackView()
            goalRow.axis = .horizontal
            goalRow.alignment = .center
            goalRow.spacing = 6

            let isComplete: Bool
            let goalText: String
            switch dailyGoalFeedback {
            case let .remaining(minutes):
                isComplete = false
                goalText = String(
                    format: NSLocalizedString("stats_goal_remaining_message", comment: ""),
                    minutes
                )
            case .complete:
                isComplete = true
                goalText = NSLocalizedString("stats_goal_complete_message", comment: "")
            }

            let goalIcon = UIImageView(image: UIImage(
                systemName: isComplete ? "checkmark.circle.fill" : "target",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            ))
            goalIcon.tintColor = isComplete ? AppColors.uiAccentTeal : AppColors.uiAccentBlue
            goalIcon.contentMode = .scaleAspectFit
            goalRow.addArrangedSubview(goalIcon)

            let goalLabel = makeLabel(text: goalText, textStyle: .subheadline)
            goalLabel.font = .systemFont(ofSize: 12, weight: .medium)
            goalLabel.textColor = .secondaryLabel
            goalLabel.accessibilityIdentifier = "readingSessionSummary.dailyGoal"
            goalRow.addArrangedSubview(goalLabel)

            cardStack.addArrangedSubview(goalRow)
        }

        contentStack.addArrangedSubview(metricCard)

        // Action row buttons
        historyButton = SummaryActionRowButton(
            title: NSLocalizedString("reader_session_summary_history_action", comment: ""),
            iconName: "chart.bar.xaxis",
            tintColor: AppColors.uiAccentBlue
        )
        historyButton.addTarget(self, action: #selector(openHistory), for: .touchUpInside)
        historyButton.accessibilityIdentifier = "readingSessionSummary.history"
        contentStack.addArrangedSubview(historyButton)

        predictionButton = SummaryActionRowButton(
            title: NSLocalizedString("reader_session_summary_prediction_action", comment: ""),
            iconName: "speedometer",
            tintColor: AppColors.uiAccentBlue
        )
        predictionButton.addTarget(self, action: #selector(openPrediction), for: .touchUpInside)
        predictionButton.accessibilityIdentifier = "readingSessionSummary.prediction"
        contentStack.addArrangedSubview(predictionButton)

        let brandDoneButton = SummaryBrandButton()
        brandDoneButton.translatesAutoresizingMaskIntoConstraints = false
        brandDoneButton.setTitle(NSLocalizedString("reader_session_summary_done", comment: ""), for: .normal)
        brandDoneButton.heightAnchor.constraint(equalToConstant: 48).isActive = true
        dismissButton = brandDoneButton
        dismissButton.addTarget(self, action: #selector(dismissSummary), for: .touchUpInside)
        dismissButton.accessibilityIdentifier = "readingSessionSummary.dismiss"
        contentStack.addArrangedSubview(dismissButton)

        let safeArea = view.safeAreaLayoutGuide
        let fillWidth = contentStack.widthAnchor.constraint(
            equalTo: scrollView.frameLayoutGuide.widthAnchor,
            constant: -(ReadingSessionSummaryLayoutPolicy.horizontalInset * 2)
        )
        fillWidth.priority = .defaultHigh

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: safeArea.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 16),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -16),
            contentStack.centerXAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerXAnchor),
            contentStack.widthAnchor.constraint(
                lessThanOrEqualToConstant: ReadingSessionSummaryLayoutPolicy.maximumContentWidth
            ),
            fillWidth,
        ])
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

        guard summary.progressDelta > 0 else {
            return "\(start) → \(end)"
        }

        let delta = Self.percentText(summary.progressDelta)
        return String(
            format: NSLocalizedString("reader_session_summary_progress_format", comment: ""),
            start,
            end,
            delta
        )
    }

    private static func durationText(seconds: Int) -> String {
        let formatter = DateComponentsFormatter()
        var calendar = Calendar.current
        calendar.locale = AppAppearancePreferences.locale
        formatter.calendar = calendar
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        formatter.allowedUnits = seconds >= 3600
            ? [.hour, .minute]
            : (seconds >= 60 ? [.minute] : [.second])

        return formatter.string(from: TimeInterval(max(0, seconds)))
            ?? "\(max(0, seconds))s"
    }

    private static func percentText(_ progression: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = AppAppearancePreferences.locale
        formatter.numberStyle = .percent
        formatter.maximumFractionDigits = 0

        return formatter.string(from: NSNumber(value: progression))
            ?? "\(Int((progression * 100).rounded()))%"
    }

    @objc private func openHistory() {
        onHistoryRequested?()
    }

    @objc private func openPrediction() {
        onPredictionRequested?()
    }

    @objc private func dismissSummary() {
        dismiss(animated: true)
    }
}

private struct ReadingSessionInsightSheet: View {
    @Environment(\.dismiss) private var dismiss

    let book: Book?

    var body: some View {
        NavigationStack {
            readingHistoryDestination(book: book)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        SheetCloseButton { dismiss() }
                    }
                }
        }
    }
}

enum ReadingSessionSummaryPresenter {
    static func present(
        _ summary: ReadingSessionSummary,
        bookId: Book.Id,
        after reader: UIViewController
    ) {
        guard let navigationController = reader.navigationController else { return }

        // A completed pop can release the Reader before this deferred block
        // runs. Keep only its identity so presentation does not depend on the
        // popped Reader still being alive.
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
                Analytics.shared.log(.readingSessionInsightIntent(
                    destination: .history,
                    source: .sessionSummary
                ))
                summaryViewController?.dismiss(animated: true) { [weak host] in
                    guard let host else { return }
                    Task { @MainActor in
                        presentInsight(book: nil, from: host)
                    }
                }
            }
            summaryViewController.onPredictionRequested = { [weak summaryViewController, weak host] in
                Analytics.shared.log(.readingSessionInsightIntent(
                    destination: .prediction,
                    source: .sessionSummary
                ))
                summaryViewController?.dismiss(animated: true) { [weak host] in
                    guard let host,
                          let books = AppModule.shared?.books else {
                        return
                    }
                    Task { @MainActor in
                        guard let book = try? await books.get(bookId) else { return }
                        presentInsight(book: book, from: host)
                    }
                }
            }

            let isRegular = host.traitCollection.horizontalSizeClass == .regular
            if isRegular {
                summaryViewController.modalPresentationStyle = .formSheet
                // On iPad and regular-width displays, formSheet respects preferredContentSize and centers nicely.
                // Do not apply iPhone-style detents or grabber.
            } else if let sheet = summaryViewController.sheetPresentationController {
                if #available(iOS 16.0, *) {
                    let compactDetent = UISheetPresentationController.Detent.custom(identifier: .init("compactSummary")) { _ in
                        420
                    }
                    sheet.detents = [compactDetent, .medium()]
                } else {
                    sheet.detents = [.medium()]
                }
                sheet.prefersGrabberVisible = true
            }
            host.present(summaryViewController, animated: true)
        }

        if let transitionCoordinator = reader.transitionCoordinator {
            transitionCoordinator.animate(alongsideTransition: nil) { context in
                guard !context.isCancelled else { return }
                DispatchQueue.main.async(execute: presentationBlock)
            }
        } else {
            DispatchQueue.main.async(execute: presentationBlock)
        }
    }

    @MainActor
    private static func presentInsight(book: Book?, from host: UIViewController) {
        guard host.presentedViewController == nil else { return }

        let viewController = UIHostingController(
            rootView: ReadingSessionInsightSheet(book: book)
        )
        let isRegular = host.traitCollection.horizontalSizeClass == .regular
        if isRegular {
            viewController.modalPresentationStyle = .formSheet
            viewController.preferredContentSize = CGSize(width: 560, height: 640)
        } else {
            viewController.modalPresentationStyle = .pageSheet
            if let sheet = viewController.sheetPresentationController {
                sheet.detents = [.large()]
                sheet.prefersGrabberVisible = true
            }
        }
        host.present(viewController, animated: true)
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

    /// Reader-wide shortcuts: page navigation, outline, search, bookmark,
    /// preferences, and dismiss/exit. `VisualReaderViewController` appends
    /// TTS on top of these.
    override var keyCommands: [UIKeyCommand]? {
        var commands: [UIKeyCommand] = [
            // Previous / next page (also Space and Shift-Space).
            UIKeyCommand(
                title: NSLocalizedString("sc_prev_page", comment: "Keyboard shortcut: previous page"),
                action: #selector(handleHardwarePageTurnKey(_:)),
                input: UIKeyCommand.inputLeftArrow
            ),
            UIKeyCommand(
                title: NSLocalizedString("sc_next_page", comment: "Keyboard shortcut: next page"),
                action: #selector(handleHardwarePageTurnKey(_:)),
                input: UIKeyCommand.inputRightArrow
            ),
            UIKeyCommand(
                action: #selector(handleHardwarePageTurnKey(_:)),
                input: " ",
                modifierFlags: .shift
            ),
            UIKeyCommand(
                action: #selector(handleHardwarePageTurnKey(_:)),
                input: " "
            ),
            // Table of contents.
            UIKeyCommand(
                title: NSLocalizedString("sc_outline", comment: "Keyboard shortcut: table of contents"),
                action: #selector(presentOutline),
                input: PagePilotReaderHost.isMac ? "o" : "t",
                modifierFlags: PagePilotReaderHost.isMac ? [.command, .shift] : .command
            ),
            // Search within the book.
            UIKeyCommand(
                title: NSLocalizedString("sc_search_book", comment: "Keyboard shortcut: search in book"),
                action: #selector(showSearchUI),
                input: "f",
                modifierFlags: .command
            ),
            // Bookmark current position.
            UIKeyCommand(
                title: NSLocalizedString("sc_bookmark", comment: "Keyboard shortcut: add bookmark"),
                action: #selector(bookmarkCurrentPosition),
                input: "d",
                modifierFlags: .command
            ),
            // Reading preferences (font, theme, etc.).
            UIKeyCommand(
                title: NSLocalizedString("sc_reader_preferences", comment: "Keyboard shortcut: reading preferences"),
                action: #selector(presentUserPreferences),
                input: PagePilotReaderHost.isMac ? "p" : ",",
                modifierFlags: PagePilotReaderHost.isMac ? [.command, .shift] : .command
            ),
        ]
        if HardwareKeyTurnSettings.shared.isEnabled {
            let extraInputs: [String] = [
                UIKeyCommand.inputUpArrow,
                UIKeyCommand.inputDownArrow,
                UIKeyCommand.inputPageUp,
                UIKeyCommand.inputPageDown,
                "\r",
                "j",
                "k",
                "n",
                "p",
            ]
            for input in extraInputs {
                let cmd = UIKeyCommand(input: input, modifierFlags: [], action: #selector(handleHardwarePageTurnKey(_:)))
                cmd.wantsPriorityOverSystemBehavior = true
                commands.append(cmd)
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
            // Preserve basic arrow/space navigation on Mac/iPad if user turned off custom ring mapping.
            if input == UIKeyCommand.inputLeftArrow || (input == " " && keyCommand.modifierFlags.contains(.shift)) {
                performKeyboardPageTurn(.prev)
            } else if input == UIKeyCommand.inputRightArrow || input == " " {
                performKeyboardPageTurn(.next)
            }
        }
    }

    var isTextInputFirstResponder: Bool {
        func findFirstResponder(in view: UIView) -> UIResponder? {
            if view.isFirstResponder { return view }
            for subview in view.subviews {
                if let found = findFirstResponder(in: subview) { return found }
            }
            return nil
        }
        guard let window = viewIfLoaded?.window,
              let responder = findFirstResponder(in: window) else {
            return false
        }
        return responder is UITextField || responder is UITextView || responder is UISearchBar
    }

    @MainActor
    func performKeyboardPageTurn(_ command: PageCommand) {
        Task {
            switch command {
            case .next:
                _ = await navigator.goForward(options: NavigatorGoOptions(animated: true))
            case .prev:
                _ = await navigator.goBackward(options: NavigatorGoOptions(animated: true))
            }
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
    /// Subclasses return `true` while non-touch continuous reading is actively progressing
    /// (e.g. Text-to-Speech, Auto-Turn, or Audiobook playback) so the idle cap stays warm.
    var isContinuousReadingActive: Bool { false }

    func noteReadingActivity() {
        readingSessionLifecycle.recordReadingActivity()
    }
    private var suppressedReadingProgress: Locator?
    private(set) var isReadingProgressPersistenceSuppressed = false

    var subscriptions = Set<AnyCancellable>()

    private(set) var searchViewModel: SearchViewModel?
    private var searchViewController: UIHostingController<SearchView>?
    private var bookBookmarks: [Bookmark] = []
    private weak var bookmarkBarButtonItem: UIBarButtonItem?

    init(
        navigator: N,
        publication: Publication,
        bookId: Book.Id,
        books: BookRepository,
        bookmarks: BookmarkRepository
    ) {
        self.navigator = navigator
        self.publication = publication
        self.bookId = bookId
        self.books = books
        self.bookmarks = bookmarks
        self.readingSessionLifecycle = ReaderSessionLifecycle(bookId: bookId)

        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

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
        NotificationCenter.default.addObserver(self, selector: #selector(appDidEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(readingWindowDidActivate), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(sceneWillDeactivate(_:)), name: UIScene.willDeactivateNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(sceneDidActivate(_:)), name: UIScene.didActivateNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(systemTimeDidChange), name: UIApplication.significantTimeChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(watchPageTurnDidSucceed(_:)), name: .watchPageTurnDidSucceed, object: nil)

        #if targetEnvironment(macCatalyst)
        NotificationCenter.default.addObserver(self, selector: #selector(readerWindowDidBecomeKey(_:)), name: UIWindow.didBecomeKeyNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(readerWindowDidResignKey(_:)), name: UIWindow.didResignKeyNotification, object: nil)
        #endif

        let activityTouchRecognizer = ReaderActivityTouchRecognizer(target: nil, action: nil)
        activityTouchRecognizer.onActivity = { [weak self] in
            self?.noteReadingActivity()
        }
        view.addGestureRecognizer(activityTouchRecognizer)

        LastReadBooks.record(id: bookId.rawValue)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        setMainTabBarHidden(true, animated: animated)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        PostHogAnalytics.shared.screen("reader", properties: [
            "book_id": bookId.rawValue
        ])
        PostHogAnalytics.shared.capture("reader_opened", properties: [
            "book_id": bookId.rawValue
        ])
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

        let isReaderExit =
            isMovingFromParent
            || isBeingDismissed
            || navigationController?.isBeingDismissed == true

        if isContinuousReadingActive {
            readingSessionLifecycle.recordReadingActivity()
        }
        finishReadingSession(
            readingSessionLifecycle.readerWillDisappear(at: Date()),
            isVisibleReaderExit: isReaderExit
        )
        setMainTabBarHidden(false, animated: animated)
        if isReaderExit,
           UIApplication.shared.applicationState == .active {
            let reportExit = { [bookId] in
                PostHogAnalytics.shared.capture("reader_closed", properties: [
                    "book_id": bookId.rawValue
                ])
                ReviewPromptManager.shared.tryPromptReview()
            }
            if let coordinator = transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { context in
                    guard !context.isCancelled else { return }
                    reportExit()
                }
            } else {
                reportExit()
            }
        }
    }

    /// An open sidebar leaves the page the whole screen, and comes back when the book is closed.
    /// Not on an upright screen, where it would cover half of the desk.
    private var hasHiddenSidebar = false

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
        navigator.currentLocation?.locations.totalProgression
            ?? WatchPageTurnService.shared.currentBookProgress
    }

    private func beginReadingSession(_ session: ReaderSessionLifecycle.ActiveSession?) {
        guard let session else { return }

        nonWatchTurnMethodUsed = nil
        WatchReadingSessionContext.begin(
            at: session.startedAt,
            progression: session.startProgression
        )
        readingCheckpointTimer?.invalidate()
        readingCheckpointTimer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            self?.persistReadingCheckpoint()
        }
        if let readingCheckpointTimer {
            RunLoop.main.add(readingCheckpointTimer, forMode: .common)
        }
    }

    private func persistReadingCheckpoint() {
        if isContinuousReadingActive {
            readingSessionLifecycle.recordReadingActivity()
        }
        guard let checkpoint = readingSessionLifecycle.currentCheckpoint() else { return }
        let observedAt = Date()
        ReadingStatsStore.shared.enqueueReadingCheckpoint(
            sessionID: checkpoint.sessionID,
            startedAt: checkpoint.startedAt,
            elapsedSeconds: checkpoint.elapsedSeconds,
            recordedAt: observedAt,
            bookId: checkpoint.bookId
        ) { [weak self] success in
            if success {
                self?.readingSessionLifecycle.markCheckpointCommitted(sessionID: checkpoint.sessionID)
            } else {
                print("ReaderViewController: reading checkpoint persistence failed; retry on next tick")
            }
        }
    }

    @objc private func systemTimeDidChange() {
        // Refresh the wall-clock anchor promptly rather than extrapolating
        // local dates from the session's original startedAt timestamp.
        persistReadingCheckpoint()
    }

    private func finishReadingSession(
        _ finishedSession: ReaderSessionLifecycle.FinishedSession?,
        isVisibleReaderExit: Bool
    ) {
        guard let finishedSession else { return }

        readingCheckpointTimer?.invalidate()
        readingCheckpointTimer = nil
        WatchReadingSessionContext.end()

        // Freeze all Reader/Navigator facts before crossing the async boundary.
        // The navigator may move or disappear before disk persistence finishes.
        let detailedSession: ReadingSession? = supportsDetailedReadingSessions
            ? ReadingSession(
                sessionID: finishedSession.sessionID,
                bookId: finishedSession.bookId,
                startedAt: finishedSession.startedAt,
                endedAt: finishedSession.endedAt,
                measuredDurationSeconds: finishedSession.elapsedSeconds,
                startProgression: finishedSession.startProgression,
                endProgression: navigator.currentLocation?.locations.totalProgression
                    ?? finishedSession.startProgression,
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
        ) else {
            return
        }

        if let detailedSession, detailedSession.durationSeconds > 0 {
            Task {
                do {
                    try await AppModule.shared?.readingSessions.add(detailedSession)
                } catch {
                    print("ReaderViewController: failed to save reading session: \(error)")
                }
            }
        }

        let recordedAt = Date()
        // Begin before enqueueing: a normal background DispatchQueue alone
        // does not have an iOS background execution allowance.
        let backgroundTask = ReadingFinalCheckpointBackgroundTask()
        ReadingStatsStore.shared.enqueueFinalReadingCheckpoint(
            sessionID: finishedSession.sessionID,
            startedAt: finishedSession.startedAt,
            elapsedSeconds: finishedSession.elapsedSeconds,
            recordedAt: recordedAt,
            bookId: finishedSession.bookId
        ) { [weak self, backgroundTask] result in
            backgroundTask.end()
            if !result.aggregateSaved {
                if result.recoveryJournalSaved {
                    print("ReaderViewController: final checkpoint safely journaled; awaiting replay")
                } else {
                    // Neither durable path succeeded. Only earlier committed
                    // checkpoints are guaranteed to survive process termination.
                    print("ReaderViewController: final checkpoint not durable; retry is memory-only")
                }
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
        let turnMethod = finishedSession.watchPageTurns > 0
            ? "watch"
            : (nonWatchTurnMethodUsed ?? "touch")
        ReadingRetentionAnalyticsTracker.shared.recordFinishedSession(
            sessionDurationSeconds: finishedSession.elapsedSeconds,
            bookFormat: analyticsBookFormat,
            turnMethod: turnMethod,
            todaySeconds: todaySeconds,
            goalMinutes: goalMinutes,
            currentStreakDays: currentStreakDays
        )
        let goalReached = ReadingGoalPolicy.goalReached(
            todaySeconds: todaySeconds,
            goalMinutes: goalMinutes
        )
        let shouldCelebrateGoal =
            isVisibleReaderExit
            && goalReached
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
            let celebrateGoal = { [weak hostView] in
                guard let hostView else { return }
                ReadingGoalCelebration.markCelebratedToday()
                toast(NSLocalizedString("reader_goal_reached", comment: ""), on: hostView, duration: 2)
            }
            if let coordinator = transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { context in
                    guard !context.isCancelled else { return }
                    celebrateGoal()
                }
            } else {
                celebrateGoal()
            }
        }

        if let summary {
            ReadingSessionSummaryPresenter.present(
                summary,
                bookId: finishedSession.bookId,
                after: self
            )
        }
    }

    var isReadingWindowActive: Bool {
        #if targetEnvironment(macCatalyst)
        return viewIfLoaded?.window?.isKeyWindow == true
        #else
        return viewIfLoaded?.window?.windowScene?.activationState == .foregroundActive
        #endif
    }

    /// Evaluates active-window state during `viewWillAppear`, before UIKit has
    /// attached `view.window` for a pushed or presented Reader.
    var isReadingWindowActiveForAppearance: Bool {
        guard let window = viewIfLoaded?.window
            ?? navigationController?.viewIfLoaded?.window
            ?? presentingViewController?.viewIfLoaded?.window
        else {
            return false
        }
        #if targetEnvironment(macCatalyst)
        return window.isKeyWindow
        #else
        return window.windowScene?.activationState == .foregroundActive
        #endif
    }

    @objc func readingWindowDidActivate() {
        appDidBecomeActive()
    }

    #if targetEnvironment(macCatalyst)
    @objc private func readerWindowDidBecomeKey(_ notification: Notification) {
        guard let window = notification.object as? UIWindow,
              window === viewIfLoaded?.window else { return }
        readingWindowDidActivate()
    }

    @objc private func readerWindowDidResignKey(_ notification: Notification) {
        guard let window = notification.object as? UIWindow,
              window === viewIfLoaded?.window else { return }
        appDidEnterBackground()
    }
    #endif

    @objc private func sceneWillDeactivate(_ notification: Notification) {
        guard let scene = notification.object as? UIScene,
              ReaderSceneRouting.matches(
                  eventScene: scene,
                  readerScene: viewIfLoaded?.window?.windowScene
              ) else { return }
        appDidEnterBackground()
    }

    @objc private func sceneDidActivate(_ notification: Notification) {
        guard let scene = notification.object as? UIScene,
              ReaderSceneRouting.matches(
                  eventScene: scene,
                  readerScene: viewIfLoaded?.window?.windowScene
              ) else { return }
        readingWindowDidActivate()
    }

    @objc private func appDidEnterBackground() {
        // Backgrounding ends the active interval without changing visibility,
        // so didBecomeActive can start a fresh interval only if this Reader
        // is still on screen.
        if isContinuousReadingActive {
            readingSessionLifecycle.recordReadingActivity()
        }
        finishReadingSession(
            readingSessionLifecycle.applicationDidEnterBackground(at: Date()),
            isVisibleReaderExit: false
        )
    }

    /// The Watch Live Activity requires applicationState == .active;
    /// willEnterForeground fires while the app is still .inactive, so the
    /// restart must wait for didBecomeActive.
    @objc private func appDidBecomeActive() {
        ReadingStatsStore.shared.enqueuePendingFinalCheckpointRetry()
        guard isReadingWindowActive else { return }
        beginReadingSession(
            readingSessionLifecycle.applicationDidBecomeActive(
                at: Date(),
                progression: currentReadingProgression
            )
        )
    }

    @objc private func watchPageTurnDidSucceed(_ notification: Notification) {
        guard isReadingWindowActive else { return }
        guard let origin = notification.object as? WatchPageTurnOrigin else { return }
        readingSessionLifecycle.recordSuccessfulWatchPageTurn(origin: origin)
    }

    // MARK: - Navigation bar

    var usesBottomControlBar: Bool { false }

    func makeNavigationBarButtons() -> [UIBarButtonItem] {
        var buttons: [UIBarButtonItem] = []

        if !usesBottomControlBar || PagePilotReaderHost.isMac {
            // Table of Contents
            let outlineTitle = NSLocalizedString("sc_outline", comment: "")
            let outlineButton = UIBarButtonItem(
                image: UIImage(systemName: "list.bullet"),
                style: .plain,
                target: self,
                action: #selector(presentOutline)
            )
            outlineButton.title = outlineTitle
            outlineButton.accessibilityLabel = outlineTitle
            if #available(iOS 27.0, *) {
                outlineButton.visibilityPriority = .high
            }
            buttons.append(outlineButton)

            // User preferences
            let prefsTitle = NSLocalizedString("sc_reader_preferences", comment: "")
            let prefsButton = UIBarButtonItem(
                image: UIImage(systemName: "textformat.size"),
                style: .plain,
                target: self,
                action: #selector(presentUserPreferences)
            )
            prefsButton.title = prefsTitle
            prefsButton.accessibilityLabel = prefsTitle
            buttons.append(prefsButton)
        }

        // DRM management
        if publication.isProtected {
            let drmTitle = NSLocalizedString("drm_view_title", comment: "")
            let drmButton = UIBarButtonItem(
                image: UIImage(systemName: "lock.doc"),
                style: .plain,
                target: self,
                action: #selector(presentDRMManagement)
            )
            drmButton.title = drmTitle
            drmButton.accessibilityLabel = drmTitle
            buttons.append(drmButton)
        }

        // Bookmarks (filled state when current location is bookmarked)
        let isBookmarked = matchingCurrentBookmark() != nil
        let bookmarkTitle = NSLocalizedString("sc_bookmark", comment: "")
        let bookmarkButton = UIBarButtonItem(
            image: UIImage(systemName: isBookmarked ? "bookmark.fill" : "bookmark"),
            style: .plain,
            target: self,
            action: #selector(bookmarkCurrentPosition)
        )
        bookmarkButton.title = bookmarkTitle
        bookmarkButton.tintColor = isBookmarked ? AppColors.uiAccentBlue : nil
        bookmarkButton.accessibilityLabel = bookmarkTitle
        if #available(iOS 27.0, *) {
            bookmarkButton.visibilityPriority = .high
        }
        bookmarkBarButtonItem = bookmarkButton
        buttons.append(bookmarkButton)

        // Search
        if publication.isSearchable {
            let searchTitle = NSLocalizedString("sc_search_book", comment: "")
            let searchButton = UIBarButtonItem(
                image: UIImage(systemName: "magnifyingglass"),
                style: .plain,
                target: self,
                action: #selector(showSearchUI)
            )
            searchButton.title = searchTitle
            searchButton.accessibilityLabel = searchTitle
            if #available(iOS 27.0, *) {
                searchButton.visibilityPriority = .high
            }
            buttons.append(searchButton)
        }

        return buttons
    }

    func refreshBookmarkButtonState() {
        guard let bookmarkBarButtonItem else { return }
        let isBookmarked = matchingCurrentBookmark() != nil
        bookmarkBarButtonItem.image = UIImage(systemName: isBookmarked ? "bookmark.fill" : "bookmark")
        bookmarkBarButtonItem.tintColor = isBookmarked ? AppColors.uiAccentBlue : nil
    }

    var isCurrentPositionBookmarked: Bool {
        matchingCurrentBookmark() != nil
    }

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
        if commit, let locator {
            persistReadingProgress(locator)
        }
    }

    private func persistReadingProgress(_ locator: Locator) {
        Task {
            do {
                try await books.saveProgress(for: bookId, locator: locator)

                // Keep MRU order warm while the user reads.
                LastReadBooks.record(id: bookId.rawValue)
            } catch {
                moduleDelegate?.presentError(UserError(error), from: self)
            }
        }
    }

    func navigator(_ navigator: Navigator, presentExternalURL url: URL) {
        // SFSafariViewController crashes when given an URL without an HTTP scheme.
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            return
        }
        present(SFSafariViewController(url: url), animated: true)
    }

    func navigator(_ navigator: Navigator, presentError error: NavigatorError) {
        moduleDelegate?.presentError(UserError(error), from: self)
    }

    func navigator(_ navigator: any Navigator, didFailToLoadResourceAt href: RelativeURL, withError error: ReadError) {
        log(.error, "Failed to load resource at \(href): \(error)")
    }

    // MARK: - Locations

    var currentBookmark: Bookmark? {
        guard let locator = navigator.currentLocation else {
            return nil
        }

        return Bookmark(bookId: bookId, locator: locator)
    }

    // MARK: - Outlines

    @objc func presentOutline() {
        guard let locatorPublisher = moduleDelegate?.presentOutline(
            of: publication,
            bookId: bookId,
            currentLocator: navigator.currentLocation,
            from: self
        ) else {
            return
        }

        locatorPublisher
            .sink(receiveValue: { [weak self] locator in
                Task {
                    await self?.navigator.go(to: locator, options: NavigatorGoOptions(animated: false))
                    self?.dismiss(animated: true)
                }
            })
            .store(in: &subscriptions)
    }

    // MARK: - User Preferences

    @objc func presentUserPreferences() {}

    // MARK: - Bookmarks

    @objc func bookmarkCurrentPosition() {
        if let existing = matchingCurrentBookmark(), let existingId = existing.id {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            Task {
                do {
                    try await bookmarks.remove(existingId)
                    toast(NSLocalizedString("reader_bookmark_removed_message", comment: ""), on: self.view, duration: 1.2)
                } catch {
                    print(error)
                }
            }
            return
        }

        guard let bookmark = currentBookmark else {
            return
        }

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

    // MARK: - Search

    @objc func showSearchUI() {
        if searchViewModel == nil {
            searchViewModel = SearchViewModel(publication: publication)
            searchViewModel?.$selectedLocator.sink { [weak self] locator in
                guard let self else { return }

                self.searchViewController?.dismiss(animated: true, completion: nil)
                if let locator = locator {
                    Task {
                        await self.navigator.go(
                            to: locator,
                            options: NavigatorGoOptions(animated: true)
                        )
                    }
                }

                if let decorator = self.navigator as? DecorableNavigator {
                    var decorations: [Decoration] = []
                    if let locator = locator {
                        decorations.append(Decoration(
                            id: "selectedSearchResult",
                            locator: locator,
                            style: .highlight(tint: HighlightColor.yellow.uiColor, isActive: false)
                        ))
                    }
                    decorator.apply(decorations: decorations, in: "search")
                }
            }
            .store(in: &subscriptions)
        }

        let searchView = SearchView(viewModel: searchViewModel!) { [weak self] in
            self?.searchViewController?.dismiss(animated: true)
        }
        let vc = UIHostingController(rootView: searchView)
        vc.modalPresentationStyle = traitCollection.horizontalSizeClass == .regular ? .formSheet : .pageSheet
        if let sheet = vc.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        vc.configureReaderPanelKeyboard()
        present(vc, animated: true, completion: nil)
        searchViewController = vc
    }

    // MARK: - DRM

    @objc func presentDRMManagement() {
        guard publication.isProtected else {
            return
        }
        moduleDelegate?.presentDRM(for: publication, from: self)
    }

    // MARK: - UIPopoverPresentationControllerDelegate

    /// Prevent the popOver to be presented fullscreen on iPhones.
    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle {
        .none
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

    @objc private func dismissReaderPanel() {
        dismiss(animated: true)
    }
}
