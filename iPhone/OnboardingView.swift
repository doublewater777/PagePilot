//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI

struct OnboardingPublicationPresentation {
    let bookID: Int64
    let title: String
    let coverURL: URL?
}

struct OnboardingView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title2) private var rawBrandIconSize: CGFloat = 28
    @ObservedObject private var proPurchase = ProPurchaseManager.shared

    @State private var flow: OnboardingFlow
    @State private var control: TourControl
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var showsIPadPaywall = false
    @State private var currentPage: Int
    @State private var hasHandledInitialURL = false
    @State private var selectedPublication: OnboardingPublicationPresentation?
    @State private var isOpeningReader = false
    @State private var isReaderTransitionActive = false
    @State private var hasFinished = false
    @State private var didLogOnboardingView = false
    @State private var didLogReaderOpened = false
    @State private var workTask: Task<Void, Never>?
    @State private var readerOpenTask: Task<Void, Never>?

    private enum ImportEntryPoint: String {
        case externalFile = "external_file"
    }

    let importPublication: (URL) async throws -> OnboardingPublicationPresentation
    let loadPublication: (Int64) async -> OnboardingPublicationPresentation?
    let onFlowChange: (OnboardingFlow) -> Void
    let onOpenPublication: (Int64, Bool) -> Void
    let onFinish: () -> Void
    let initialURL: URL?

    init(
        flow: OnboardingFlow,
        importPublication: @escaping (URL) async throws -> OnboardingPublicationPresentation,
        loadPublication: @escaping (Int64) async -> OnboardingPublicationPresentation?,
        onFlowChange: @escaping (OnboardingFlow) -> Void,
        onOpenPublication: @escaping (Int64, Bool) -> Void,
        onFinish: @escaping () -> Void,
        initialURL: URL? = nil
    ) {
        _flow = State(initialValue: flow)
        _control = State(initialValue: TourControl.options(for: flow.platform)[0])
        _currentPage = State(initialValue: flow.tourPages.lowerBound)
        self.importPublication = importPublication
        self.loadPublication = loadPublication
        self.onFlowChange = onFlowChange
        self.onOpenPublication = onOpenPublication
        self.onFinish = onFinish
        self.initialURL = initialURL
    }

    var body: some View {
        Group {
            switch flow.step {
            case .choosePublication, .watchIntro:
                tourScreen
            default:
                VStack(spacing: 0) {
                    header(brandColor: AppColors.primaryText, skipOnPaper: true)
                    Group {
                        switch flow.step {
                        case .chooseControlTarget:
                            controlTargetScreen
                        case .iPadHandoff:
                            iPadHandoffScreen
                        case .reader:
                            readerTransitionScreen
                        default:
                            EmptyView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
        }
        .background(AppColors.paper.ignoresSafeArea())
        .overlay {
            if isWorking {
                ProgressView()
                    .controlSize(.large)
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            }
        }
        .sheet(isPresented: $showsIPadPaywall, onDismiss: finishIPadPurchaseIfNeeded) {
            PaywallView(context: .iPadWatchRelay, analyticsSource: "onboarding_ipad_paywall")
        }
        .environment(\.locale, AppAppearancePreferences.locale)
        .onReceive(NotificationCenter.default.publisher(for: .onboardingImportURLRequested)) { notification in
            guard let url = notification.object as? URL else { return }
            importURL(url, entryPoint: .externalFile)
        }
        .onAppear {
            if !didLogOnboardingView {
                didLogOnboardingView = true
                Analytics.shared.log(.onboardingViewed(platform: analyticsPlatformName))
            }
            if !hasHandledInitialURL, let initialURL {
                hasHandledInitialURL = true
                importURL(initialURL, entryPoint: .externalFile)
            } else {
                resumeIfNeeded()
            }
            if ProcessInfo.processInfo.arguments.contains("-AutoDismissOnboarding") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    finish()
                }
            }
        }
    }

    private var brandIconSize: CGFloat {
        min(max(rawBrandIconSize, 24), 38)
    }

    private func header(brandColor: Color, skipOnPaper: Bool) -> some View {
        HStack(spacing: 10) {
            onboardingBrandIcon
            Text(verbatim: "PagePilot")
                .font(.system(.title2, design: .serif, weight: .bold))
                .foregroundStyle(brandColor)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer()
            Button(action: handleSkip) {
                Text("onboarding_tour_skip")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(skipOnPaper ? AppColors.accentBlue : .white)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 7)
                    .background(skipOnPaper ? AppColors.cardBackground : Color(red: 0.08, green: 0.07, blue: 0.06).opacity(0.34), in: Capsule())
                    .overlay(Capsule().stroke(skipOnPaper ? Color.primary.opacity(0.1) : .white.opacity(0.28), lineWidth: 0.75))
                    .fixedSize()
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isWorking || isOpeningReader || !showsSkipButton)
            .opacity(showsSkipButton ? 1 : 0)
            .accessibilityHidden(!showsSkipButton)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: showsSkipButton)
        }
        .besideWindowButtons()
        .padding(.leading, 24)
        .padding(.trailing, 20)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var onboardingBrandIcon: some View {
        let size = brandIconSize
        let cornerRadius = size * 0.225
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return Image(decorative: "PagePilotAppIcon")
            .resizable()
            .interpolation(.high)
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(shape)
            .overlay(shape.stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
            .accessibilityHidden(true)
    }

    private var tourScreen: some View {
        PaintedReader { layout in
            ZStack(alignment: .top) {
                ScrollViewReader { pager in
                    ScrollView(.horizontal) {
                        HStack(spacing: 0) {
                            ForEach(flow.tourPages, id: \.self) { page in
                                tourPage(page, layout)
                                    .frame(width: layout.size.width, height: layout.size.height)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollIndicators(.hidden)
                    .clearTopEdge()
                    .scrollTargetBehavior(.paging)
                    .scrollPosition(id: Binding(get: { currentPage }, set: { currentPage = $0 ?? currentPage }))
                    // Turning the iPad or resizing its window would otherwise stop between two pages.
                    .onChange(of: layout.size.width) { pager.scrollTo(currentPage, anchor: .leading) }
                }

                // The same page without its painting and words keeps the button still while the pages slide under it.
                PaintedPage(layout: layout) {
                    Color.clear
                } words: {
                    if layout.isWide { tourWordsSpace(layout) }
                } controls: {
                    tourControls(layout)
                }

                header(brandColor: .white, skipOnPaper: layout.isWide)
                    .padding(.top, layout.insets.top)
                    .padding(.leading, layout.insets.leading)
                    .padding(.trailing, layout.insets.trailing)
            }
        }
    }

    private func tourPage(_ page: Int, _ layout: PaintedLayout) -> some View {
        PaintedPage(layout: layout) {
            OnboardingStage(page: page, control: control, platform: flow.platform, layout: layout)
                .overlay(alignment: .bottom) {
                    if page == 1 && !dynamicTypeSize.isAccessibilitySize {
                        TourControlPicker(platform: flow.platform, control: $control)
                            .padding(10)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
                            .padding(.horizontal, 18)
                            .padding(.leading, layout.insets.leading)
                            .padding(.trailing, layout.isWide ? 0 : layout.insets.trailing)
                            .padding(.bottom, 16)
                    }
                }
        } words: {
            if layout.isWide {
                // Beside the painting, taller words would push the button down.
                tourWordsSpace(layout).overlay(alignment: .bottom) { tourWords(page, layout) }
            } else {
                tourWords(page, layout)
            }
        } controls: {
            tourControls(layout).hidden()
        }
    }

    /// The room that the longest page needs.
    private func tourWordsSpace(_ layout: PaintedLayout) -> some View {
        ZStack {
            ForEach(flow.tourPages, id: \.self) { tourWords($0, layout) }
        }
        .hidden()
    }

    private func tourWords(_ page: Int, _ layout: PaintedLayout) -> some View {
        PaintedWords(title: NSLocalizedString("onboarding_tour_page\(page + 1)_title", comment: ""), layout: layout) {
            if page == 1 {
                let isLarge = dynamicTypeSize.isAccessibilitySize
                if isLarge { TourControlPicker(platform: flow.platform, control: $control) }
                // All hints keep their room, so choosing another way never moves the painting.
                ZStack(alignment: .top) {
                    ForEach(TourControl.options(for: flow.platform).filter { !isLarge || $0 == control }, id: \.self) { option in
                        let isShown = option == control
                        tourText(option.hint(for: flow.platform), proNote: option.proNote(for: flow.platform), layout)
                            .opacity(isShown ? 1 : 0)
                            // The old hint leaves before the new one arrives.
                            .animation(reduceMotion ? nil : isShown ? .easeOut(duration: 0.2).delay(0.1) : .easeIn(duration: 0.1), value: isShown)
                            .accessibilityHidden(!isShown)
                    }
                }
            } else {
                tourText("onboarding_tour_page\(page + 1)_desc",
                         proNote: page == 0 ? TourControl.watch.proNote(for: flow.platform) : nil, layout)
            }
        }
    }

    private func tourText(_ key: String, proNote: String?, _ layout: PaintedLayout) -> some View {
        VStack(spacing: 10) {
            PaintedText(key, font: layout.textFont)
            if let proNote, !proPurchase.hasProAccess {
                PaintedText(proNote, font: .footnote)
            }
        }
    }

    private func tourControls(_ layout: PaintedLayout) -> some View {
        VStack(spacing: 18) {
            if let errorMessage {
                Text(errorMessage).font(.footnote).foregroundStyle(.red)
            }

            let pages = flow.tourPages
            if pages.count > 1 {
                HStack(spacing: 8) {
                    ForEach(pages, id: \.self) { index in
                        Capsule()
                            .fill(currentPage == index ? AppColors.accentBlue : .primary.opacity(0.2))
                            .frame(width: currentPage == index ? 22 : 7, height: 7)
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: currentPage)
                .accessibilityHidden(true)
            }

            let isLast = currentPage == 2
            primaryButton(action: {
                if isLast {
                    PostHogAnalytics.shared.capture("onboarding_tour_completed", properties: ["platform": analyticsPlatformName])
                    completeTour()
                } else {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.32)) {
                        currentPage += 1
                    }
                }
            }) {
                ZStack {
                    Text("onboarding_tour_next").opacity(isLast ? 0 : 1)
                    Text("tour_start").opacity(isLast ? 1 : 0)
                }
            }
            .accessibilityLabel(Text(isLast ? "tour_start" : "onboarding_tour_next"))
        }
        .padding(.top, 26)
        .padding(.bottom, layout.isWide ? 0 : max(layout.insets.bottom, 16))
    }

    private var showsSkipButton: Bool {
        switch flow.step {
        case .choosePublication, .watchIntro:
            return currentPage < flow.tourPages.upperBound - 1
        case .chooseControlTarget, .iPadHandoff:
            return true
        case .reader, .completed:
            return false
        }
    }

    private var controlTargetScreen: some View {
        scrollingScreen {
            VStack(spacing: 24) {
            Spacer(minLength: 72)

            selectedPublicationCover

            VStack(spacing: 10) {
                Text("onboarding_target_title")
                    .font(.title.bold())
                    .multilineTextAlignment(.center)
                Text("onboarding_target_subtitle")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: 14) {
                targetCard(
                    title: "onboarding_target_this_iphone",
                    detail: "onboarding_target_iphone_detail",
                    systemImage: "iphone",
                    badge: nil
                ) {
                    chooseTarget(.iPhone)
                }

                targetCard(
                    title: "onboarding_target_nearby_ipad",
                    detail: "onboarding_target_ipad_detail",
                    systemImage: "ipad",
                    badge: "PRO"
                ) {
                    chooseTarget(.iPad)
                }
            }

            Spacer()

            Button("onboarding_skip_watch") {
                flow.skipControlTarget()
                persistAndOpenReader()
            }
            .font(.body.weight(.semibold))
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 36)
        }
    }

    private var iPadHandoffScreen: some View {
        scrollingScreen {
            VStack(spacing: 26) {
            Spacer(minLength: 64)

            Image(systemName: "applewatch.and.arrow.forward")
                .font(.system(size: 54, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(AppColors.accentBlue)
                .accessibilityHidden(true)

            VStack(spacing: 10) {
                Text("onboarding_ipad_handoff_title")
                    .font(.title.bold())
                    .multilineTextAlignment(.center)
                Text("onboarding_ipad_handoff_subtitle")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            VStack(alignment: .leading, spacing: 18) {
                handoffStep(1, "onboarding_ipad_handoff_step1")
                handoffStep(2, "onboarding_ipad_handoff_step2")
                handoffStep(3, "onboarding_ipad_handoff_step3")
            }
            .padding(22)
            .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

            Spacer()

            primaryButton(action: { finish() }) {
                Label("onboarding_handoff_done", systemImage: "checkmark")
            }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 36)
        }
    }

    private func scrollingScreen<Content: View>(@ViewBuilder content: @escaping () -> Content) -> some View {
        GeometryReader { proxy in
            ScrollView {
                content()
                    .frame(minHeight: proxy.size.height)
            }
            .scrollIndicators(.hidden)
        }
    }

    private var readerTransitionScreen: some View {
        selectedPublicationCover
            .scaleEffect(isReaderTransitionActive && !reduceMotion ? 1.16 : 1)
            .offset(y: isReaderTransitionActive && !reduceMotion ? -24 : 0)
            .opacity(isReaderTransitionActive ? 0 : 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityHidden(true)
    }

    private func primaryButton<Label: View>(action: @escaping () -> Void, @ViewBuilder label: () -> Label) -> some View {
        Button(action: action, label: label)
            .buttonStyle(PaintedButtonStyle())
            .disabled(isWorking)
    }

    private func targetCard(
        title: LocalizedStringKey,
        detail: LocalizedStringKey,
        systemImage: String,
        badge: String?,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: systemImage)
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(AppColors.accentBlue)
                    .frame(width: 48, height: 48)
                    .background(AppColors.accentBlue.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(title).font(.headline)
                        if let badge {
                            Text(badge)
                                .font(.caption2.bold())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(AppColors.accentGradient, in: Capsule())
                        }
                    }
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }

                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.bold())
                    .foregroundStyle(.tertiary)
            }
            .padding(18)
            .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }

    private func handoffStep(_ number: Int, _ textKey: LocalizedStringKey) -> some View {
        HStack(spacing: 14) {
            Text("\(number)")
                .font(.caption.bold())
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(AppColors.actionFill, in: Circle())
            Text(textKey)
                .font(.body)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var selectedPublicationCover: some View {
        if let publication = selectedPublication {
            AsyncImage(url: publication.coverURL) { phase in
                if case let .success(image) = phase {
                    image
                        .resizable()
                        .scaledToFill()
                } else {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(AppColors.accentGradient)
                        .overlay {
                            Image(systemName: "book.closed.fill")
                                .font(.system(size: 34, weight: .medium))
                                .foregroundStyle(.white)
                        }
                }
            }
            .frame(width: 88, height: 116)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: AppColors.accentBlue.opacity(0.2), radius: 18, y: 9)
            .accessibilityLabel(publication.title)
        } else {
            Image(systemName: "applewatch.side.right")
                .font(.system(size: 58, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(AppColors.accentBlue)
                .accessibilityHidden(true)
        }
    }

    private func importURL(
        _ url: URL,
        source: OnboardingFlow.PublicationSource = .user,
        entryPoint: ImportEntryPoint
    ) {
        guard !hasFinished, !isOpeningReader else { return }
        workTask?.cancel()
        isWorking = true
        errorMessage = nil
        Analytics.shared.log(.onboardingImportStarted(source: entryPoint.rawValue))
        workTask = Task {
            do {
                let publication = try await importPublication(url)
                guard !Task.isCancelled, !hasFinished, !isOpeningReader else { return }
                Analytics.shared.log(.onboardingImportSucceeded(source: entryPoint.rawValue))
                selectedPublication = publication
                didChoosePublication(bookID: publication.bookID, source: source)
            } catch {
                guard !Task.isCancelled, !hasFinished else { return }
                Analytics.shared.log(
                    .onboardingImportFailed(
                        source: entryPoint.rawValue,
                        error: String(describing: type(of: error))
                    )
                )
                errorMessage = error.localizedDescription
            }
            isWorking = false
        }
    }

    private func didChoosePublication(bookID: Int64, source: OnboardingFlow.PublicationSource) {
        guard !hasFinished, !isOpeningReader else { return }
        withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8)) {
            flow.didChoosePublication(bookID: bookID, source: source)
        }
        onFlowChange(flow)
        if flow.step == .reader {
            persistAndOpenReader()
        }
    }

    private func handleSkip() {
        Analytics.shared.log(.onboardingTourSkipped(page: currentPage))
        Analytics.shared.log(.onboardingDismissed(step: analyticsStepName))
        if flow.step == .watchIntro || flow.step == .choosePublication {
            completeTour()
        } else {
            finish()
        }
    }

    private func chooseTarget(_ target: OnboardingFlow.ControlTarget) {
        guard !hasFinished else { return }
        let effect = flow.didChooseControlTarget(
            target,
            hasProAccess: ProPurchaseManager.shared.hasProAccess
        )
        if effect == .showIPadPaywall {
            showsIPadPaywall = true
            return
        }
        var settings = WatchPageTurnSettings()
        settings.controlTarget = target == .iPad ? .iPad : .iPhone
        settings.syncToWatch()
        if target == .iPad {
            WatchPageTurnService.shared.prepareIPadRelay()
        }
        onFlowChange(flow)
        if flow.step == .reader {
            persistAndOpenReader()
        }
    }

    private func finishIPadPurchaseIfNeeded() {
        guard ProPurchaseManager.shared.hasProAccess else { return }
        chooseTarget(.iPad)
    }

    private func persistAndOpenReader() {
        onFlowChange(flow)
        guard let selection = flow.publication else {
            finish()
            return
        }
        guard !isOpeningReader else { return }
        isOpeningReader = true
        if !didLogReaderOpened {
            didLogReaderOpened = true
            Analytics.shared.log(.onboardingReaderOpened(source: selection.source.analyticsValue))
        }
        if reduceMotion {
            hasFinished = true
            onOpenPublication(selection.bookID, flow.shouldShowWatchGuide)
            return
        }
        readerOpenTask = Task {
            await Task.yield()
            guard !Task.isCancelled, !hasFinished else { return }
            withAnimation(.easeInOut(duration: 0.28)) {
                isReaderTransitionActive = true
            }
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled, !hasFinished else { return }
            hasFinished = true
            onOpenPublication(selection.bookID, flow.shouldShowWatchGuide)
        }
    }

    private func resumeIfNeeded() {
        guard !hasFinished else { return }
        if flow.step == .reader,
           selectedPublication == nil,
           let bookID = flow.publication?.bookID {
            workTask = Task {
                selectedPublication = await loadPublication(bookID)
                guard !Task.isCancelled, !hasFinished else { return }
                persistAndOpenReader()
            }
            return
        }
        switch flow.step {
        case .reader:
            persistAndOpenReader()
        case .completed:
            onFinish()
        default:
            break
        }
    }

    private func completeTour() {
        guard !hasFinished else { return }
        hasFinished = true
        workTask?.cancel()
        readerOpenTask?.cancel()
        flow.didFinishTour()
        onFlowChange(flow)
        onFinish()
    }

    private func finish() {
        guard !hasFinished else { return }
        hasFinished = true
        workTask?.cancel()
        readerOpenTask?.cancel()
        flow.finish()
        onFlowChange(flow)
        onFinish()
    }

    private var analyticsPlatformName: String {
        switch flow.platform {
        case .iPhone: return "iphone"
        case .iPad: return "ipad"
        }
    }

    private var analyticsStepName: String {
        switch flow.step {
        case .choosePublication: return "choose_publication"
        case .chooseControlTarget: return "choose_control_target"
        case .watchIntro: return "watch_intro"
        case .reader: return "reader"
        case .iPadHandoff: return "ipad_handoff"
        case .completed: return "completed"
        }
    }
}

extension Notification.Name {
    static let onboardingImportURLRequested = Notification.Name("onboardingImportURLRequested")
}
