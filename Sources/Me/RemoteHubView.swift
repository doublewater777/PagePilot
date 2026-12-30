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
        case .keys: return meL10n("turn_device_keys")
        case .remote: return meL10n("turn_device_remote")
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
            if isReceiver { return meL10n("turn_device_watch_relay") }
            switch watch {
            case .checking: return meL10n("watch_checking_connection")
            case .connectionFailed: return meL10n("watch_connection_failed_title")
            case .ready: return meL10n("guide_watch_status_ready")
            case .unreachable: return meL10n("guide_watch_status_open_app")
            case .appNotInstalled: return meL10n("watch_status_app_missing")
            case .unpaired, .unsupported: return meL10n("watch_status_not_paired")
            }
        case .keys:
            return meL10n(keysEnabled ? "turn_device_test_keys" : "settings_status_off")
        case .remote:
            if isReceiver { return meL10n(phoneLinked ? "ipad_page_turn_phone_linked" : "turn_device_receive") }
            return meL10n(phoneLinked ? "turn_device_remote_linked" : "turn_device_send")
        }
    }

    var summary: [String] {
        (watchReady ? [meL10n("home_watch_ready")] : []) + (phoneLinked ? [detail(for: .remote)] : [])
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
        Button { meImpact(); action() } label: {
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
        let cardShape = RoundedRectangle(cornerRadius: 19)
        VStack(spacing: 10) {
            ForEach(items) { device in
                Button { select(device) } label: {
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
                            Text(devices.detail(for: device)).font(.subheadline).foregroundStyle(AppColors.accentBlue)
                        }
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(AppColors.accentBlue)
                    }
                    .padding(8)
                    .padding(.trailing, 6)
                    .background(AppColors.cardBackground.opacity(0.76), in: cardShape)
                    .overlay(cardShape.stroke(Color.primary.opacity(0.09), lineWidth: 0.8))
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
                    Text(meL10n("turn_devices_title"))
                        .font(.system(.largeTitle, design: .serif, weight: .bold))
                        .foregroundStyle(AppColors.accentBlue)
                        .accessibilityAddTraits(.isHeader)
                    Text(meL10n("turn_devices_hint"))
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    PageTurnDeviceList { device in
                        if device == .remote && !PagePilotReaderHost.isSupported { showRemote = true }
                        else { selected = device }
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
                    if PagePilotReaderHost.isSupported { IPadWatchConnectionView() }
                    else { WatchSettingsView() }
                case .keys: BluetoothRemoteSettingsView()
                case .remote: IPadWatchConnectionView(titleKey: "turn_connect_iphone")
                }
            }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { SheetCloseButton { dismiss() } } }
            .onAppear { WatchPageTurnService.shared.activate() }
        }
        .appSheetStyle(.content)
        .environment(\.locale, AppAppearancePreferences.locale)
        .fullScreenCover(isPresented: $showRemote) {
            PhoneControlView().environment(\.locale, AppAppearancePreferences.locale)
        }
    }
}

final class RemoteHubPresentation: ObservableObject {
    @Published var picker = false
    @Published var receiver = false
    var openLibrary: (() -> Void)?
}

struct RemoteHubView: View {
    private enum HubSheet: String, Identifiable {
        case autoTurn, watchSettings, volumeSettings, volumeEducation, bluetoothKeys, paywall, settings, guide
        var id: String { rawValue }
    }

    @ObservedObject var presentation: RemoteHubPresentation
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ObservedObject private var watchService = WatchPageTurnService.shared
    @AppStorage("page_turn_tab_control") private var control = TourControl.watch
    @AppStorage(RemoteTurnControlStyle.userDefaultsKey) private var remoteStyleRaw = RemoteTurnControlStyle.blindTap.rawValue
    @AppStorage(VolumeKeyService.volumeKeyEnabledKey) private var volumeKeyEnabled = false
    @AppStorage(VolumeKeySettingsView.educationSeenKey) private var volumeEducationSeen = false

    private struct RemotePresentation: Identifiable {
        let id = UUID()
        let externalPreset: ExternalReaderDevicePreset?
    }

    @State private var localizationRefreshID = AppAppearancePreferences.language.rawValue
    @State private var selectedNearbyTarget: PagePilotNearbyTarget? = PagePilotNearbySelectionStore.selectedTarget()
    @State private var remotePresentation: RemotePresentation? = nil
    @State private var activeSheet: HubSheet?
    @State private var pendingGuideAction: (() -> Void)?

    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private var platform: OnboardingFlow.Platform { isPhone ? .iPhone : .iPad }
    private var remoteStyle: RemoteTurnControlStyle { RemoteTurnControlStyle(rawValue: remoteStyleRaw) ?? .blindTap }
    private var isPhoneLinked: Bool { watchService.peerHostState.connectedPeerCount > 0 }

    var body: some View {
        VerticalBarAwareReader { hasVerticalBar in
            PaintedReader { layout in
                PaintedTab(layout: layout, title: "remote_tab", artHeight: layout.paintingHeight(0.545, typeSize), overlap: 64) {
                    painting(layout)
                } actions: {
                    if !hasVerticalBar {
                        Button(action: showGuide) { RoundIcon(name: "questionmark", onPainting: !layout.isWide) }
                            .accessibilityLabel(Text("guide_sheet_title"))
                        Button(action: showSettings) { RoundIcon(name: "gearshape", onPainting: !layout.isWide) }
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
                        if isPhone, control == .phone || control == .watch {
                            RemoteControlStyleCard(analyticsSource: "remote_hub").frame(maxWidth: 480)
                        }
                        otherWays
                    }
                }
            }
            .verticalBarActions(visible: hasVerticalBar) {
                Button(meL10n("guide_sheet_title"), systemImage: "questionmark", action: showGuide)
                Button(meL10n("settings_title"), systemImage: "gearshape", action: showSettings)
            }
        }
        .environment(\.locale, AppAppearancePreferences.locale)
        .id(localizationRefreshID)
        .onAppear {
            watchService.activate()
            refreshTarget()
            PostHogAnalytics.shared.screen("remote_hub")
        }
        .onReceive(NotificationCenter.default.publisher(for: AppAppearancePreferences.languageDidChange)) { _ in
            localizationRefreshID = AppAppearancePreferences.language.rawValue
        }
        .onChange(of: watchService.isIPadLinkConnected) { _, _ in refreshTarget() }
        .sheet(isPresented: $presentation.picker, onDismiss: refreshTarget) { NearbyIPadSelectionView() }
        .sheet(isPresented: $presentation.receiver) {
            IPadReceiverView(control: control == .phone ? .phone : .watch, chooseBook: chooseBook)
        }
        .fullScreenCover(item: $remotePresentation, onDismiss: refreshTarget) { item in
            PhoneControlView(initialExternalPreset: item.externalPreset)
        }
        .sheet(item: $activeSheet, onDismiss: {
            refreshTarget()
            let action = pendingGuideAction
            pendingGuideAction = nil
            action?()
        }) { sheetContent(for: $0) }
    }

    @ViewBuilder
    private func sheetContent(for sheet: HubSheet) -> some View {
        switch sheet {
        case .autoTurn: AutoTurnSettingsSheet()
        case .watchSettings: DoneSheet { WatchSettingsView() }
        case .volumeSettings: DoneSheet { VolumeKeySettingsView() }
        case .bluetoothKeys: DoneSheet { BluetoothRemoteSettingsView() }
        case .settings: DoneSheet(useCloseButton: true) { MeView() }
        case .volumeEducation:
            VolumeKeyEducationView {
                volumeEducationSeen = true
                volumeKeyEnabled = true
                activeSheet = nil
                meImpact()
            }
        case .paywall:
            PaywallView(context: .iPadWatchRelay, analyticsSource: "remote_hub_pro_card")
        case .guide:
            PageTurnGuideView(
                initialTopic: .watch,
                onOpenWatchSettings: {
                    pendingGuideAction = { if isPhone { activeSheet = .watchSettings } else { presentation.receiver = true } }
                },
                onOpenPhoneRemote: isPhone ? { pendingGuideAction = { remotePresentation = RemotePresentation(externalPreset: nil) } } : nil
            )
            .appSheetStyle(.content)
        }
    }

    private func refreshTarget() { selectedNearbyTarget = PagePilotNearbySelectionStore.selectedTarget() }
    private func showGuide() { meImpact(); activeSheet = .guide }
    private func showSettings() { meImpact(); activeSheet = .settings }
    private func chooseBook() { presentation.receiver = false; presentation.openLibrary?() }

    // MARK: - Selected Control Presentation

    private func painting(_ layout: PaintedLayout) -> some View {
        let paintingName = control.painting(for: platform, style: remoteStyle)
        return ZStack {
            PaintedScene(name: paintingName, scale: 1.16,
                         point: UnitPoint(x: 0.5, y: layout.isWide ? 0.5 : 0.52),
                         spot: UnitPoint(x: 0.5, y: layout.isWide ? 0.5 : 0.55)) { _ in }
                .id(paintingName)
                .transition(.opacity)
                .blendMode(.plusLighter)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: paintingName)
        .compositingGroup()
        .paintedEdges(layout)
        .accessibilityHidden(true)
    }

    private func words(_ layout: PaintedLayout) -> some View {
        ZStack(alignment: .top) {
            ForEach(TourControl.options(for: platform).filter { !typeSize.isAccessibilitySize || $0 == control }, id: \.self) { option in
                PaintedWords(title: meL10n(title(of: option)), layout: layout) {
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
        if option == .clicker && isPhone {
            return "turn_clicker_ereader_title"
        }
        return "turn_\(option.rawValue)_title" + (option == .phone && PagePilotReaderHost.isMac ? "_mac" : "")
    }

    private func line(for option: TourControl) -> String {
        switch option {
        case .watch where isPhoneLinked, .phone where isPhoneLinked: return "turn_linked_line"
        case .watch where !isPhone: return "tour_tablet_watch"
        case .watch:
            switch watchService.watchAvailability {
            case .ready: return "turn_watch_ready_line"
            case .unreachable: return "guide_watch_status_open_app"
            case .appNotInstalled: return "guide_watch_status_install"
            case .checking, .connectionFailed, .unpaired, .unsupported: return "turn_watch_line"
            }
        case .phone: return "turn_phone_line"
        case .volume: return "turn_volume_line"
        case .clicker: return isPhone ? "turn_clicker_ereader_line" : "turn_clicker_line"
        }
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
            action = { activeSheet = .watchSettings }
        case .watch, .phone where !isPhone:
            labelKey = control == .watch ? "turn_connect_watch" : "turn_connect_iphone"
            action = { presentation.receiver = true }
        case .phone:
            labelKey = selectedNearbyTarget == nil ? "remote_hub_connect_ipad" : "turn_phone_start"
            action = { remotePresentation = RemotePresentation(externalPreset: nil) }
        case .volume:
            labelKey = volumeKeyEnabled ? "turn_volume_settings" : "turn_volume_on"
            action = {
                if volumeKeyEnabled { activeSheet = .volumeSettings }
                else if volumeEducationSeen { volumeKeyEnabled = true }
                else { activeSheet = .volumeEducation }
            }
        case .clicker where isPhone:
            labelKey = "turn_clicker_ereader_start"
            action = {
                remotePresentation = RemotePresentation(externalPreset: ExternalReaderBLEHIDService.shared.selectedPreset)
            }
        case .clicker:
            labelKey = "turn_clicker_try"
            action = { activeSheet = .bluetoothKeys }
        }
        return Button { meImpact(); action() } label: { Text(meL10n(labelKey)) }
            .buttonStyle(PaintedButtonStyle())
            .frame(maxWidth: 480)
            .accessibilityIdentifier("pageTurn.start")
    }

    // MARK: - Other Ways

    private var otherWays: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isPhone { PaintedHeading("turn_screens_title") }
            VStack(spacing: 0) {
                if isPhone {
                    screenRow
                    Divider().padding(.leading, 56)
                    if control == .clicker {
                        TurnRow(
                            icon: "keyboard",
                            title: meL10n("turn_device_keys"),
                            detail: meL10n("turn_clicker_line"),
                            label: "turn_clicker_try"
                        ) {
                            activeSheet = .bluetoothKeys
                        }
                    } else {
                        TurnRow(
                            icon: "wave.3.right.circle",
                            title: meL10n("external_reader_title"),
                            detail: meL10n("external_reader_row_subtitle"),
                            label: "external_reader_open"
                        ) {
                            remotePresentation = RemotePresentation(externalPreset: ExternalReaderBLEHIDService.shared.selectedPreset)
                        }
                    }
                    Divider().padding(.leading, 56)
                }
                if !PagePilotReaderHost.isMac {
                    TurnRow(icon: "play.circle", title: meL10n("reader_bar_auto_turn"),
                            detail: meL10n("turn_auto_line")) { activeSheet = .autoTurn }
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
        let detail: String = {
            guard let target else { return meL10n("turn_nearby_line") }
            return meL10n(isLinked ? "turn_linked_format" : "turn_offline_format", target.name)
        }()
        return TurnRow(
            icon: target?.systemImage ?? "ipad",
            title: target?.isMac == true ? "Mac" : "iPad",
            detail: detail,
            label: isLinked ? "turn_change_button" : "turn_connect_button"
        ) { presentation.picker = true }
    }

    private var proNote: some View {
        ProNote(key: control.proNote(for: platform) ?? "phone_control_pro_banner") { activeSheet = .paywall }
            .multilineTextAlignment(isPhone ? .leading : .center)
            .padding(.top, -6)
            .accessibilityIdentifier("remoteHub.proNotice")
    }
}

private struct DoneSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    var useCloseButton = false
    @ViewBuilder let content: Content

    var body: some View {
        NavigationStack {
            content.toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if useCloseButton { SheetCloseButton { dismiss() } }
                    else { Button(meL10n("done_button")) { dismiss() } }
                }
            }
        }
        .appSheetStyle(.content)
    }
}

struct TurnRow: View {
    let icon: String
    let title: String
    let detail: String
    var label: String?
    var isBusy = false
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let row = typeSize.isAccessibilitySize && label != nil
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 16))
        Button(action: action) {
            row {
                HStack(spacing: 12) {
                    Image(systemName: icon).font(.system(size: 20)).foregroundStyle(AppColors.accentBlue).frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.body.weight(.semibold)).foregroundStyle(AppColors.primaryText)
                        Text(detail).font(.footnote).foregroundStyle(AppColors.secondaryText)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let label {
                    Text(meL10n(label))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppColors.accentBlue)
                        .fixedSize()
                        .opacity(isBusy ? 0 : 1)
                        .overlay { if isBusy { ProgressView() } }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 34)
                        .background(AppColors.progressTrack, in: Capsule())
                } else {
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(AppColors.tertiaryText)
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

struct ProNote: View {
    @ObservedObject private var proPurchase = ProPurchaseManager.shared
    let key: String
    let action: () -> Void

    var body: some View {
        if !proPurchase.hasProAccess {
            Button(action: action) {
                HStack(spacing: 6) {
                    Text(meL10n(key))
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
                    Toggle(meL10n("turn_auto_adaptive"), isOn: $adaptive)
                        .tint(AppColors.actionFill)
                        .onChange(of: adaptive) { _, enabled in
                            if enabled { UserDefaults.standard.removeObject(forKey: AutoPageTurnPreferences.intervalKey) }
                            else { AutoPageTurnPreferences.savedIntervalSeconds = interval }
                        }
                    if !adaptive {
                        Stepper(meL10n("auto_turn_seconds_per_page_format", Int(interval)),
                                value: $interval, in: AutoPageTurnStateMachine.minInterval...AutoPageTurnStateMachine.maxInterval)
                            .onChange(of: interval) { _, value in AutoPageTurnPreferences.savedIntervalSeconds = value }
                    }
                    Picker(meL10n("auto_turn_sleep_timer"), selection: $timer) {
                        ForEach(AutoPageTurnSleepTimer.allCases) { Text($0.localizedTitle).tag($0) }
                    }
                    .onChange(of: timer) { _, value in AutoPageTurnPreferences.savedSleepTimer = value }
                } footer: { Text(meL10n("turn_auto_hint")) }
            }
            .scrollContentBackground(.hidden)
            .background(AppColors.paper.ignoresSafeArea())
            .navigationTitle(meL10n("reader_bar_auto_turn"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { SheetCloseButton { dismiss() } } }
        }
        .environment(\.locale, AppAppearancePreferences.locale)
        .appSheetStyle(.content)
    }
}
