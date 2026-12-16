//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

enum PageTurnDevice: String, CaseIterable, Identifiable {
    case watch, keys, remote

    var id: String { rawValue }

    var title: String {
        switch self {
        case .watch: return "Apple Watch"
        case .keys: return NSLocalizedString("turn_device_keys", comment: "")
        case .remote: return NSLocalizedString("turn_device_remote", comment: "")
        }
    }

    var image: String {
        switch self {
        case .watch: return "TurnWatch"
        case .keys: return "TurnKeys"
        case .remote: return "TurnRemote"
        }
    }
}

/// Navigation is independent of hardware activation. Multiple inputs may be available at once.
struct PageTurnDevices {
    let isReceiver: Bool
    let watch: WatchAvailability
    let keysEnabled: Bool
    let phoneLinked: Bool

    var watchReady: Bool { !isReceiver && watch == .ready }

    func detail(for device: PageTurnDevice) -> String {
        switch device {
        case .watch:
            if isReceiver { return NSLocalizedString("turn_device_watch_relay", comment: "") }
            switch watch {
            case .checking: return NSLocalizedString("watch_checking_connection", comment: "")
            case .connectionFailed: return NSLocalizedString("watch_connection_failed_title", comment: "")
            case .ready: return NSLocalizedString("guide_watch_status_ready", comment: "")
            case .unreachable: return NSLocalizedString("guide_watch_status_open_app", comment: "")
            case .appNotInstalled: return NSLocalizedString("watch_status_app_missing", comment: "")
            case .unpaired, .unsupported: return NSLocalizedString("watch_status_not_paired", comment: "")
            }
        case .keys:
            // A key mapping preference is not proof that a physical clicker is connected.
            return NSLocalizedString(keysEnabled ? "turn_device_test_keys" : "settings_status_off", comment: "")
        case .remote:
            if isReceiver { return NSLocalizedString(phoneLinked ? "ipad_page_turn_phone_linked" : "turn_device_receive", comment: "") }
            return NSLocalizedString(phoneLinked ? "turn_device_remote_linked" : "turn_device_send", comment: "")
        }
    }

    var summary: [String] {
        var labels: [String] = []
        if watchReady { labels.append(NSLocalizedString("home_watch_ready", comment: "")) }
        if phoneLinked { labels.append(detail(for: .remote)) }
        return labels
    }
}

private struct DeviceSignals: DynamicProperty {
    @ObservedObject private var watch = WatchPageTurnService.shared
    @ObservedObject private var keys = HardwareKeyTurnSettings.shared

    var current: PageTurnDevices {
        let receiver = PagePilotReaderHost.isSupported
        return PageTurnDevices(
            isReceiver: receiver,
            watch: watch.watchAvailability,
            keysEnabled: keys.isEnabled,
            phoneLinked: receiver ? watch.peerHostState.connectedPeerCount > 0 : watch.isIPadLinkConnected
        )
    }
}

struct PageTurnDevicesButton: View {
    private var signals = DeviceSignals()
    let action: () -> Void

    var body: some View {
        let summary = signals.current.summary
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(summary.isEmpty ? Color.primary : AppColors.accentBlue)
                .frame(width: 36, height: 36)
                .background(Color.primary.opacity(0.07), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("turn_devices_title"))
        .accessibilityValue(Text(verbatim: summary.joined(separator: " · ")))
        .accessibilityHint(Text("turn_devices_hint"))
        .accessibilityIdentifier("pageTurn.devices")
    }
}

struct PageTurnDeviceList: View {
    private var signals = DeviceSignals()
    @Environment(\.dynamicTypeSize) private var typeSize
    var items = PageTurnDevice.allCases
    let select: (PageTurnDevice) -> Void

    var body: some View {
        let devices = signals.current
        VStack(spacing: 10) {
            ForEach(items) { device in
                Button {
                    select(device)
                } label: {
                    HStack(spacing: 12) {
                        Image(device.image)
                            .resizable().scaledToFit()
                            .frame(width: typeSize.isAccessibilitySize ? 50 : 66)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(device == .remote && devices.isReceiver ? "iPhone" : device.title)
                                .font(.system(.headline, design: .serif, weight: .bold))
                                .foregroundStyle(AppColors.primaryText)
                            Text(devices.detail(for: device))
                                .font(.subheadline)
                                .foregroundStyle(AppColors.accentBlue)
                        }
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(AppColors.accentBlue)
                    }
                    .padding(8)
                    .padding(.trailing, 6)
                    .background(AppColors.cardBackground.opacity(0.76), in: RoundedRectangle(cornerRadius: 19))
                    .overlay(RoundedRectangle(cornerRadius: 19).stroke(Color.primary.opacity(0.09), lineWidth: 0.8))
                    .contentShape(Rectangle())
                    .shadow(color: Color.black.opacity(0.03), radius: 4, y: 2)
                }
                .buttonStyle(PremiumButtonStyle())
                .accessibilityIdentifier("pageTurn.device." + device.id)
            }
        }
    }
}

struct PageTurnDevicesSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selected: PageTurnDevice?
    @State private var showRemote = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    Text(NSLocalizedString("turn_devices_title", comment: ""))
                        .font(.system(.largeTitle, design: .serif, weight: .bold))
                        .foregroundStyle(AppColors.accentBlue)
                        .accessibilityAddTraits(.isHeader)
                    Text(NSLocalizedString("turn_devices_hint", comment: ""))
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    PageTurnDeviceList { device in
                        if device == .remote && !PagePilotReaderHost.isSupported {
                            showRemote = true
                        } else {
                            selected = device
                        }
                    }
                    .padding(.top, 10)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
                .frame(maxWidth: 580)
                .frame(maxWidth: .infinity)
            }
            .background(AppColors.paper.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $selected) { device in
                switch device {
                case .watch:
                    if PagePilotReaderHost.isSupported {
                        IPadWatchConnectionView()
                    } else {
                        WatchSettingsView()
                    }
                case .keys: BluetoothRemoteSettingsView()
                case .remote:
                    IPadWatchConnectionView(titleKey: "turn_connect_iphone")
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { SheetCloseButton { dismiss() } }
            }
            .onAppear {
                WatchPageTurnService.shared.activate()
            }
        }
        .appSheetStyle(.content)
        .environment(\.locale, AppAppearancePreferences.locale)
        .fullScreenCover(isPresented: $showRemote) {
            PhoneControlView()
                .environment(\.locale, AppAppearancePreferences.locale)
        }
    }
}

final class RemoteHubPresentation: ObservableObject {
    @Published var picker = false
    @Published var receiver = false
    var openLibrary: (() -> Void)?
}

struct RemoteHubView: View {
    @ObservedObject var presentation: RemoteHubPresentation
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ObservedObject private var watchService = WatchPageTurnService.shared
    @State private var showAutoTurnSettings = false
    @AppStorage("page_turn_tab_control") private var control = TourControl.watch
    @AppStorage(VolumeKeyService.volumeKeyEnabledKey) private var volumeKeyEnabled = false
    @AppStorage(VolumeKeySettingsView.educationSeenKey) private var volumeEducationSeen = false

    @State private var localizationRefreshID = AppAppearancePreferences.language.rawValue
    @State private var showRemote = false
    @State private var selectedNearbyTarget: PagePilotNearbyTarget? = PagePilotNearbySelectionStore.selectedTarget()
    @State private var showWatchSettings = false
    @State private var showVolumeSettings = false
    @State private var showVolumeEducation = false
    @State private var showBluetoothKeySettings = false
    @State private var showPaywall = false
    @State private var showSettingsSheet = false
    @State private var showPageTurnGuide = false
    @State private var guideInitialTopic: PageTurnGuideTopic = .watch
    @State private var pendingGuideAction: (() -> Void)?

    private var isPhone: Bool {
        UIDevice.current.userInterfaceIdiom == .phone
    }

    private var platform: OnboardingFlow.Platform { isPhone ? .iPhone : .iPad }

    var body: some View {
        VerticalBarAwareReader { hasVerticalBar in
            PaintedReader { layout in
                PaintedTab(layout: layout, title: "remote_tab", artHeight: layout.paintingHeight(0.545, typeSize), overlap: 64) {
                    painting(layout)
                } actions: {
                    if !hasVerticalBar {
                        Button(action: showGuide) {
                            RoundIcon(name: "questionmark", onPainting: !layout.isWide)
                        }
                        .accessibilityLabel(Text("guide_sheet_title"))

                        Button(action: showSettings) {
                            RoundIcon(name: "gearshape", onPainting: !layout.isWide)
                        }
                        .accessibilityLabel(Text("settings_title"))
                        .padding(.trailing, -4)
                    }
                } page: {
                    VStack(spacing: 18) {
                        TourControlPicker(platform: platform, control: $control)
                            .padding(10)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
                        words(layout)
                        startButton
                        if !isPhone, control.proNote(for: platform) != nil { proNote }
                        otherWays
                    }
                }
            }
            .verticalBarActions(visible: hasVerticalBar) {
                Button(NSLocalizedString("guide_sheet_title", comment: ""), systemImage: "questionmark", action: showGuide)
                Button(NSLocalizedString("settings_title", comment: ""), systemImage: "gearshape", action: showSettings)
            }
        }
        .environment(\.locale, AppAppearancePreferences.locale)
        .id(localizationRefreshID)
        .onAppear {
            watchService.activate()
            selectedNearbyTarget = PagePilotNearbySelectionStore.selectedTarget()
            PostHogAnalytics.shared.screen("remote_hub")
        }
        .onReceive(NotificationCenter.default.publisher(for: AppAppearancePreferences.languageDidChange)) { _ in
            localizationRefreshID = AppAppearancePreferences.language.rawValue
        }
        .onChange(of: watchService.isIPadLinkConnected) { _, _ in
            selectedNearbyTarget = PagePilotNearbySelectionStore.selectedTarget()
        }
        .sheet(isPresented: $presentation.picker, onDismiss: {
            selectedNearbyTarget = PagePilotNearbySelectionStore.selectedTarget()
        }) {
            NearbyIPadSelectionView()
        }
        .fullScreenCover(isPresented: $showRemote, onDismiss: {
            selectedNearbyTarget = PagePilotNearbySelectionStore.selectedTarget()
        }) {
            PhoneControlView()
        }
        .sheet(isPresented: $showAutoTurnSettings) {
            AutoTurnSettingsSheet()
        }
        .sheet(isPresented: $presentation.receiver) {
            IPadReceiverView(control: control == .phone ? .phone : .watch, chooseBook: chooseBook)
        }
        .sheet(isPresented: $showWatchSettings, onDismiss: {
            selectedNearbyTarget = PagePilotNearbySelectionStore.selectedTarget()
        }) {
            NavigationStack {
                WatchSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(NSLocalizedString("done_button", comment: "")) {
                                showWatchSettings = false
                            }
                        }
                    }
            }
            .appSheetStyle(.content)
        }
        .sheet(isPresented: $showVolumeSettings) {
            NavigationStack {
                VolumeKeySettingsView()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(NSLocalizedString("done_button", comment: "")) {
                                showVolumeSettings = false
                            }
                        }
                    }
            }
            .appSheetStyle(.content)
        }
        .sheet(isPresented: $showVolumeEducation) {
            VolumeKeyEducationView {
                volumeEducationSeen = true
                volumeKeyEnabled = true
                showVolumeEducation = false
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        }
        .sheet(isPresented: $showBluetoothKeySettings) {
            NavigationStack {
                BluetoothRemoteSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(NSLocalizedString("done_button", comment: "")) {
                                showBluetoothKeySettings = false
                            }
                        }
                    }
            }
            .appSheetStyle(.content)
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView(context: .iPadWatchRelay, analyticsSource: "remote_hub_pro_card")
        }
        .sheet(isPresented: $showSettingsSheet) {
            NavigationStack {
                MeView()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            SheetCloseButton { showSettingsSheet = false }
                        }
                    }
            }
            .appSheetStyle(.content)
        }
        .sheet(isPresented: $showPageTurnGuide, onDismiss: {
            let action = pendingGuideAction
            pendingGuideAction = nil
            action?()
        }) {
            PageTurnGuideView(
                initialTopic: guideInitialTopic,
                onOpenWatchSettings: {
                    pendingGuideAction = { if isPhone { showWatchSettings = true } else { presentation.receiver = true } }
                },
                onOpenPhoneRemote: isPhone ? {
                    pendingGuideAction = { showRemote = true }
                } : nil
            )
            .appSheetStyle(.content)
        }
    }

    private func showGuide() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        guideInitialTopic = .watch
        showPageTurnGuide = true
    }

    private func showSettings() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        showSettingsSheet = true
    }

    // MARK: - The chosen way

    private func painting(_ layout: PaintedLayout) -> some View {
        ZStack {
            // Two half-transparent paintings would let the paper shine through. Adding them up does not.
            PaintedScene(name: control.painting(for: platform), scale: 1.16, point: UnitPoint(x: 0.5, y: layout.isWide ? 0.5 : 0.52),
                         spot: UnitPoint(x: 0.5, y: layout.isWide ? 0.5 : 0.55)) { _ in }
                .id(control)
                .transition(.opacity)
                .blendMode(.plusLighter)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: control)
        .compositingGroup()
        .paintedEdges(layout)
        .accessibilityHidden(true)
    }

    private func words(_ layout: PaintedLayout) -> some View {
        // All of them keep their room, so choosing another way never moves the button.
        ZStack(alignment: .top) {
            ForEach(TourControl.options(for: platform).filter { !typeSize.isAccessibilitySize || $0 == control }, id: \.self) { option in
                PaintedWords(title: NSLocalizedString(title(of: option), comment: ""), layout: layout) {
                    PaintedText(line(for: option), font: layout.textFont)
                }
                .opacity(option == control ? 1 : 0)
                .accessibilityHidden(option != control)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: control)
        .multilineTextAlignment(.center)
        .frame(maxWidth: 480)
    }

    private func title(of option: TourControl) -> String {
        "turn_\(option.rawValue)_title" + (option == .phone && PagePilotReaderHost.isMac ? "_mac" : "")
    }

    /// Says what is still missing, or how to turn the page.
    private func line(for option: TourControl) -> String {
        switch option {
        case .watch where isPhoneLinked, .phone where isPhoneLinked: return "turn_linked_line"
        case .watch where !isPhone: return "turn_watch_line"
        case .watch:
            switch watchService.watchAvailability {
            case .ready: return "turn_watch_ready_line"
            case .unreachable: return "guide_watch_status_open_app"
            case .appNotInstalled: return "guide_watch_status_install"
            case .checking, .connectionFailed, .unpaired, .unsupported: return "turn_watch_line"
            }
        case .phone: return "turn_phone_line"
        case .volume: return "turn_volume_line"
        case .clicker: return "turn_clicker_line"
        }
    }

    /// An iPad or Mac gets every turn of a watch or a phone from the iPhone.
    private var isPhoneLinked: Bool { watchService.peerHostState.connectedPeerCount > 0 }

    private func chooseBook() {
        presentation.receiver = false
        presentation.openLibrary?()
    }

    private var startButton: some View {
        let labelKey: String
        let action: () -> Void
        switch control {
        case .watch where isPhoneLinked, .phone where isPhoneLinked:
            labelKey = "remote_receive_read"
            action = chooseBook
        case .watch where isPhone:
            labelKey = watchService.watchAvailability == .ready ? "turn_try_button" : "turn_connect_watch"
            action = { showWatchSettings = true }
        case .watch,
             .phone where !isPhone:
            labelKey = control == .watch ? "turn_connect_watch" : "turn_connect_iphone"
            action = { presentation.receiver = true }
        case .phone:
            // The remote looks for an iPad first when it has none.
            labelKey = selectedNearbyTarget == nil ? "remote_hub_connect_ipad" : "turn_phone_start"
            action = { showRemote = true }
        case .volume:
            labelKey = volumeKeyEnabled ? "turn_volume_settings" : "turn_volume_on"
            action = {
                if volumeKeyEnabled {
                    showVolumeSettings = true
                } else if volumeEducationSeen {
                    volumeKeyEnabled = true
                } else {
                    showVolumeEducation = true
                }
            }
        case .clicker:
            labelKey = "turn_clicker_try"
            action = { showBluetoothKeySettings = true }
        }
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Text(NSLocalizedString(labelKey, comment: ""))
        }
        .buttonStyle(PaintedButtonStyle())
        .frame(maxWidth: 480)
        .accessibilityIdentifier("pageTurn.start")
    }

    // MARK: - Other ways

    private var otherWays: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isPhone { PaintedHeading("turn_screens_title") }
            VStack(spacing: 0) {
                if isPhone {
                    screenRow
                    Divider().padding(.leading, 56)
                }
                // The reader on the Mac has no button for it.
                if !PagePilotReaderHost.isMac {
                    TurnRow(icon: "play.circle", title: NSLocalizedString("reader_bar_auto_turn", comment: ""),
                            detail: NSLocalizedString("turn_auto_line", comment: "")) { showAutoTurnSettings = true }
                }
            }
            .background(AppColors.cardBackground, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.paintedRim(false, colorScheme), lineWidth: 0.75))
            if isPhone { proNote }
        }
        .padding(.top, 10)
    }

    private var screenRow: some View {
        let target = selectedNearbyTarget
        let isLinked = target != nil && watchService.isIPadLinkConnected
        return TurnRow(icon: target?.systemImage ?? "ipad", title: target?.isMac == true ? "Mac" : "iPad",
                       detail: isLinked ? String(format: NSLocalizedString("turn_linked_format", comment: ""), target?.name ?? "")
                           : target?.name ?? NSLocalizedString("turn_nearby_line", comment: ""),
                       label: isLinked ? "turn_change_button" : "turn_connect_button") { presentation.picker = true }
    }

    private var proNote: some View {
        ProNote(key: control.proNote(for: platform) ?? "phone_control_pro_banner") { showPaywall = true }
            .multilineTextAlignment(isPhone ? .leading : .center)
            .padding(.top, -6)
            .accessibilityIdentifier("remoteHub.proNotice")
    }
}

/// A row on a white card: what it is, how it stands, and a pill at the end.
struct TurnRow: View {
    let icon: String
    let title: String
    let detail: String
    /// Without one an arrow shows that a page comes next.
    var label: String?
    var isBusy = false
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Very large text leaves no room for a pill beside it.
        let row = typeSize.isAccessibilitySize && label != nil
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 16))
        Button(action: action) {
            row {
                HStack(spacing: 12) {
                    Image(systemName: icon)
                        .font(.system(size: 20))
                        .foregroundStyle(AppColors.accentBlue)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(AppColors.primaryText)
                        Text(detail)
                            .font(.footnote)
                            .foregroundStyle(AppColors.secondaryText)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let label {
                    Text(NSLocalizedString(label, comment: ""))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppColors.accentBlue)
                        .fixedSize()
                        .opacity(isBusy ? 0 : 1)
                        .overlay { if isBusy { ProgressView() } }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 34)
                        .background(AppColors.progressTrack, in: Capsule())
                } else {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(AppColors.tertiaryText)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A quiet line for people without Pro. It leads to the paywall.
struct ProNote: View {
    @ObservedObject private var proPurchase = ProPurchaseManager.shared
    let key: String
    let action: () -> Void

    var body: some View {
        if !proPurchase.hasProAccess {
            Button(action: action) {
                HStack(spacing: 6) {
                    Text(NSLocalizedString(key, comment: ""))
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                }
                .font(.footnote)
                .foregroundStyle(AppColors.secondaryText)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

private struct AutoTurnSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var interval = AutoPageTurnPreferences.savedIntervalSeconds
    @State private var adaptive = !AutoPageTurnPreferences.hasUserCustomizedInterval
    @State private var timer = AutoPageTurnPreferences.savedSleepTimer

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(NSLocalizedString("turn_auto_adaptive", comment: ""), isOn: $adaptive)
                        .tint(AppColors.actionFill)
                        .onChange(of: adaptive) { _, enabled in
                            if enabled {
                                UserDefaults.standard.removeObject(forKey: AutoPageTurnPreferences.intervalKey)
                            } else {
                                AutoPageTurnPreferences.savedIntervalSeconds = interval
                            }
                        }
                    if !adaptive {
                        Stepper(String(format: NSLocalizedString("auto_turn_seconds_per_page_format", comment: ""), Int(interval)),
                                value: $interval, in: AutoPageTurnStateMachine.minInterval...AutoPageTurnStateMachine.maxInterval)
                            .onChange(of: interval) { _, value in AutoPageTurnPreferences.savedIntervalSeconds = value }
                    }
                    Picker(NSLocalizedString("auto_turn_sleep_timer", comment: ""), selection: $timer) {
                        ForEach(AutoPageTurnSleepTimer.allCases) { option in
                            Text(option.localizedTitle).tag(option)
                        }
                    }
                    .onChange(of: timer) { _, value in AutoPageTurnPreferences.savedSleepTimer = value }
                } footer: {
                    Text(NSLocalizedString("turn_auto_hint", comment: ""))
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppColors.paper.ignoresSafeArea())
            .navigationTitle(NSLocalizedString("reader_bar_auto_turn", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { SheetCloseButton { dismiss() } }
            }
        }
        .environment(\.locale, AppAppearancePreferences.locale)
        .appSheetStyle(.content)
    }
}
