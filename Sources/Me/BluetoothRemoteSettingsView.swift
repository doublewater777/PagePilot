//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import CoreBluetooth
import SwiftUI
import UIKit

/// Elevated-card settings & live HID tester for Bluetooth page-turn rings, clickers, and keyboards.
struct BluetoothRemoteSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var settings = HardwareKeyTurnSettings.shared
    @State private var lastDetectedKey: String?
    @State private var lastDetectedDirection: PageCommand?
    @State private var testPulseID = UUID()

    var body: some View {
        MeCardScrollPage(titleKey: "turn_device_keys") {
            toggleCard
            if settings.isEnabled {
                presetCard.transition(.opacity.combined(with: .move(edge: .top)))
                liveTesterCard.transition(.opacity.combined(with: .move(edge: .top)))
            }
            tipsCard
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: settings.isEnabled)
        .background(
            HardwareKeyCaptureRepresentable(isActive: settings.isEnabled) { key, command in
                meImpact()
                lastDetectedKey = key.displaySymbol
                lastDetectedDirection = command
                testPulseID = UUID()
            }
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
        )
    }

    private var toggleCard: some View {
        HStack(spacing: 14) {
            MeIconBadge(
                icon: "keyboard.chevron.compact.down",
                tint: settings.isEnabled ? AppColors.accentBlue : Color.primary,
                foreground: settings.isEnabled ? AppColors.accentBlue : AppColors.secondaryText,
                size: 46, iconSize: 20, cornerRadius: 13,
                fillOpacity: settings.isEnabled ? (colorScheme == .dark ? 0.22 : 0.12) : (colorScheme == .dark ? 0.10 : 0.06)
            )
            Toggle(isOn: $settings.isEnabled) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(meL10n("hardware_key_enable_toggle")).font(.system(size: 15.5, weight: .semibold)).foregroundStyle(AppColors.primaryText)
                    Text(meL10n("hardware_key_enable_subtitle"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(AppColors.actionFill)
        }
        .meElevatedCard(highlight: settings.isEnabled ? AppColors.accentBlue : nil)
    }

    private var presetCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            MeSectionCaption(text: meL10n("hardware_key_preset_section"))
            VStack(alignment: .leading, spacing: 14) {
                Picker(meL10n("hardware_key_preset_section"), selection: $settings.preset) {
                    ForEach(HardwareKeyDirectionPreset.allCases) { Text(meL10n($0.localizedTitleKey)).tag($0) }
                }
                .pickerStyle(.segmented)

                Text(meL10n(settings.preset.localizedDetailKey))
                    .font(.system(size: 13))
                    .foregroundStyle(AppColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Divider().opacity(colorScheme == .dark ? 0.35 : 0.6)

                VStack(alignment: .leading, spacing: 8) {
                    mappingLegendRow(label: meL10n("sc_next_page"), keys: nextKeyChips, tint: AppColors.accentTeal)
                    if settings.preset != .singleButtonNext {
                        mappingLegendRow(label: meL10n("sc_prev_page"), keys: prevKeyChips, tint: AppColors.accentBlue)
                    }
                }
            }
            .meElevatedCard()
        }
    }

    private var nextKeyChips: [String] {
        switch settings.preset {
        case .standard: return ["→", "↓", "PgDn", "Space", "Enter", "J"]
        case .inverted: return ["←", "↑", "PgUp", "Space", "Enter", "K"]
        case .singleButtonNext: return ["↑", "↓", "←", "→", "Space", "Enter"]
        }
    }

    private var prevKeyChips: [String] {
        switch settings.preset {
        case .standard: return ["←", "↑", "PgUp", "⇧Space", "K"]
        case .inverted: return ["→", "↓", "PgDn", "⇧Space", "J"]
        case .singleButtonNext: return []
        }
    }

    private func mappingLegendRow(label: String, keys: [String], tint: Color) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(label).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(tint).frame(width: 54, alignment: .leading)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(keys, id: \.self) { token in
                        Text(token)
                            .font(.system(size: 11.5, weight: .semibold).monospaced())
                            .foregroundStyle(AppColors.primaryText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.055),
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                }
            }
        }
    }

    private var liveTesterCard: some View {
        let detected = lastDetectedKey != nil
        let badgeTint = detected ? AppColors.accentTeal : AppColors.accentBlue
        return VStack(alignment: .leading, spacing: 8) {
            MeSectionCaption(text: meL10n("hardware_key_tester_section"))
            HStack(spacing: 12) {
                Image(systemName: detected ? "checkmark.circle.fill" : "dot.radiowaves.left.and.right")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(badgeTint)
                    .frame(width: 42, height: 42)
                    .background(badgeTint.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    if let key = lastDetectedKey, let direction = lastDetectedDirection {
                        let actionName = meL10n(direction == .next ? "sc_next_page" : "sc_prev_page")
                        Text(meL10n("hardware_key_tester_detected_format", key, actionName))
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(AppColors.primaryText)
                            .id(testPulseID)
                    } else {
                        Text(meL10n("hardware_key_tester_waiting"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(AppColors.primaryText)
                    }
                    Text(meL10n("hardware_key_tester_hint"))
                        .font(.system(size: 12))
                        .foregroundStyle(AppColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .meElevatedCard(highlight: detected ? AppColors.accentTeal : nil)
        }
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            MeSectionCaption(text: meL10n("hardware_key_tips_section"))
            VStack(alignment: .leading, spacing: 10) {
                tipRow(icon: "circle.dashed", text: meL10n("hardware_key_tip_pairing"))
                if UIDevice.current.userInterfaceIdiom == .phone {
                    tipRow(icon: "speaker.wave.2.fill", text: meL10n("hardware_key_tip_volume_ring"))
                    NavigationLink { VolumeKeySettingsView() } label: {
                        Label(meL10n("settings_volume_key_turn_page"), systemImage: "slider.horizontal.3")
                            .font(.subheadline.weight(.medium))
                            .frame(minHeight: 44)
                    }
                }
            }
            .meElevatedCard()
        }
    }

    private func tipRow(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(AppColors.accentBlue).frame(width: 20, height: 20)
            Text(text).font(.system(size: 13)).foregroundStyle(AppColors.secondaryText).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Live HID Key Capture Responder

private struct HardwareKeyCaptureRepresentable: UIViewControllerRepresentable {
    let isActive: Bool
    let onDetected: (HardwarePageTurnKey, PageCommand) -> Void

    func makeUIViewController(context: Context) -> HardwareKeyCaptureViewController {
        let vc = HardwareKeyCaptureViewController()
        vc.onDetected = onDetected
        return vc
    }

    func updateUIViewController(_ vc: HardwareKeyCaptureViewController, context: Context) {
        vc.onDetected = onDetected
        if isActive { if !vc.isFirstResponder { vc.becomeFirstResponder() } }
        else if vc.isFirstResponder { vc.resignFirstResponder() }
    }
}

private final class HardwareKeyCaptureViewController: UIViewController {
    var onDetected: ((HardwarePageTurnKey, PageCommand) -> Void)?
    override var canBecomeFirstResponder: Bool { true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !isFirstResponder { becomeFirstResponder() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isFirstResponder { resignFirstResponder() }
    }

    override var keyCommands: [UIKeyCommand]? {
        let specs: [(String, UIKeyModifierFlags)] = [
            (UIKeyCommand.inputLeftArrow, []), (UIKeyCommand.inputRightArrow, []),
            (UIKeyCommand.inputUpArrow, []), (UIKeyCommand.inputDownArrow, []),
            (UIKeyCommand.inputPageUp, []), (UIKeyCommand.inputPageDown, []),
            (" ", []), (" ", .shift), ("\r", []), ("j", []), ("k", []), ("n", []), ("p", []),
        ]
        return specs.map { input, modifiers in
            let cmd = UIKeyCommand(input: input, modifierFlags: modifiers, action: #selector(handleCapturedKey(_:)))
            cmd.wantsPriorityOverSystemBehavior = true
            return cmd
        }
    }

    @objc private func handleCapturedKey(_ command: UIKeyCommand) {
        guard let input = command.input,
              let key = HardwarePageTurnKey(input: input, modifiers: command.modifierFlags),
              let resolved = HardwareKeyTurnSettings.shared.resolve(key: key) else { return }
        onDetected?(key, resolved)
    }
}

// MARK: - External E-Reader BLE HID Remote (Kindle / Kobo / Boox / Presentation — Free)

enum ExternalReaderTurnDirection: String, Equatable {
    case next
    case previous
}

enum ExternalReaderKeyProfile: String, CaseIterable, Identifiable {
    case pageKeys
    case arrowKeys
    case volumeKeys

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .pageKeys: return meL10n("external_reader_key_page")
        case .arrowKeys: return meL10n("external_reader_key_arrows")
        case .volumeKeys: return meL10n("external_reader_key_volume")
        }
    }
}

enum ExternalReaderDevicePreset: String, CaseIterable, Identifiable {
    case kindle
    case kobo
    case boox
    case presentation

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .kindle: return "Kindle"
        case .kobo: return "Kobo"
        case .boox: return meL10n("external_reader_preset_boox")
        case .presentation: return meL10n("external_reader_preset_presentation")
        }
    }

    var shortHint: String {
        switch self {
        case .kindle: return meL10n("external_reader_hint_kindle")
        case .kobo: return meL10n("external_reader_hint_kobo")
        case .boox: return meL10n("external_reader_hint_boox")
        case .presentation: return meL10n("external_reader_hint_presentation")
        }
    }

    var defaultKeyProfile: ExternalReaderKeyProfile {
        switch self {
        case .kindle, .kobo: return .pageKeys
        case .boox, .presentation: return .arrowKeys
        }
    }

    /// Standard USB HID Keyboard Usage IDs (Page 0x07):
    /// 0x4E = PageDown, 0x4B = PageUp, 0x4F = RightArrow, 0x50 = LeftArrow.
    var nextKeyUsage: UInt8 {
        switch self {
        case .kindle, .kobo: return 0x4E // Page Down
        case .boox, .presentation: return 0x4F // Right Arrow
        }
    }

    var previousKeyUsage: UInt8 {
        switch self {
        case .kindle, .kobo: return 0x4B // Page Up
        case .boox, .presentation: return 0x50 // Left Arrow
        }
    }

    /// Builds an 8-byte standard USB HID Boot Keyboard input report (modifiers, reserved, 6 keycodes).
    static func keyboardReport(usage: UInt8) -> Data {
        Data([0x00, 0x00, usage, 0x00, 0x00, 0x00, 0x00, 0x00])
    }

    static let emptyKeyboardReport = Data(repeating: 0x00, count: 8)
    /// 1-byte Consumer Control bitfield: bit 0 = Volume Increment (0xE9), bit 1 = Volume Decrement (0xEA).
    static let consumerVolumeUpReport = Data([0x01])
    static let consumerVolumeDownReport = Data([0x02])
    static let emptyConsumerReport = Data([0x00])

    /// Composite BLE HID Report Map:
    /// - Report ID 1: Standard 8-byte Keyboard (PageDown/PageUp/Right/Left)
    /// - Report ID 2: 1-byte Consumer Control (Volume Up / Volume Down for BOOX, WeRead & Android e-readers)
    static let hidKeyboardReportMap = Data([
        // Report ID 1: Keyboard
        0x05, 0x01,       // Usage Page (Generic Desktop)
        0x09, 0x06,       // Usage (Keyboard)
        0xA1, 0x01,       // Collection (Application)
        0x85, 0x01,       //   Report ID (1)
        0x05, 0x07,       //   Usage Page (Key Codes)
        0x19, 0xE0,       //   Usage Minimum (224)
        0x29, 0xE7,       //   Usage Maximum (231)
        0x15, 0x00,       //   Logical Minimum (0)
        0x25, 0x01,       //   Logical Maximum (1)
        0x75, 0x01,       //   Report Size (1)
        0x95, 0x08,       //   Report Count (8)
        0x81, 0x02,       //   Input (Data, Variable, Absolute) - Modifiers
        0x95, 0x01,       //   Report Count (1)
        0x75, 0x08,       //   Report Size (8)
        0x81, 0x01,       //   Input (Constant) - Reserved
        0x95, 0x06,       //   Report Count (6)
        0x75, 0x08,       //   Report Size (8)
        0x15, 0x00,       //   Logical Minimum (0)
        0x25, 0x65,       //   Logical Maximum (101)
        0x05, 0x07,       //   Usage Page (Key Codes)
        0x19, 0x00,       //   Usage Minimum (0)
        0x29, 0x65,       //   Usage Maximum (101)
        0x81, 0x00,       //   Input (Data, Array) - Keycodes
        0xC0,             // End Collection
        // Report ID 2: Consumer Control (Volume Up / Down)
        0x05, 0x0C,       // Usage Page (Consumer)
        0x09, 0x01,       // Usage (Consumer Control)
        0xA1, 0x01,       // Collection (Application)
        0x85, 0x02,       //   Report ID (2)
        0x15, 0x00,       //   Logical Minimum (0)
        0x25, 0x01,       //   Logical Maximum (1)
        0x75, 0x01,       //   Report Size (1)
        0x95, 0x02,       //   Report Count (2)
        0x09, 0xE9,       //   Usage (Volume Increment)
        0x09, 0xEA,       //   Usage (Volume Decrement)
        0x81, 0x02,       //   Input (Data, Variable, Absolute)
        0x75, 0x06,       //   Report Size (6)
        0x95, 0x01,       //   Report Count (1)
        0x81, 0x01,       //   Input (Constant) - Padding
        0xC0,             // End Collection
    ])
}

/// CoreBluetooth Peripheral implementing standard BLE HID over GATT (0x1812) so external e-readers
/// (Kobo, Boox, supported Kindle firmware, computers) can pair with iPhone as a wireless page-turn remote.
@MainActor
final class ExternalReaderBLEHIDService: NSObject, ObservableObject {
    static let shared = ExternalReaderBLEHIDService()

    enum ConnectionState: Equatable {
        case idle
        case starting
        case advertising
        case connected(Int)
        case poweredOff
        case unauthorized
        case unsupported
        case failed(String)
    }

    private struct QueuedReport {
        let isConsumer: Bool
        let data: Data
    }

    @Published private(set) var state: ConnectionState = .idle
    @Published var selectedPreset: ExternalReaderDevicePreset {
        didSet {
            UserDefaults.standard.set(selectedPreset.rawValue, forKey: "external_reader_preset")
            if oldValue != selectedPreset {
                selectedKeyProfile = selectedPreset.defaultKeyProfile
            }
        }
    }
    @Published var selectedKeyProfile: ExternalReaderKeyProfile {
        didSet { UserDefaults.standard.set(selectedKeyProfile.rawValue, forKey: "external_reader_key_profile") }
    }
    @Published private(set) var lastTurnDirection: ExternalReaderTurnDirection?
    @Published private(set) var turnCount: Int = 0
    @Published var watchRelayEnabled: Bool = true

    private var peripheralManager: CBPeripheralManager?
    private var hidReportCharacteristic: CBMutableCharacteristic?
    private var hidConsumerReportCharacteristic: CBMutableCharacteristic?
    private var hidProtocolModeCharacteristic: CBMutableCharacteristic?
    private var hidControlPointCharacteristic: CBMutableCharacteristic?
    private var protocolModeValue: UInt8 = 0x01
    private var lastReportData: Data = ExternalReaderDevicePreset.emptyKeyboardReport
    private var lastConsumerReportData: Data = ExternalReaderDevicePreset.emptyConsumerReport
    private var isServicePublished = false
    private var wantsAdvertising = false
    private var subscribedCentralIDs: Set<UUID> = []
    private var pendingReports: [QueuedReport] = []
    private var keyUpTask: Task<Void, Never>?

    // Standard Bluetooth SIG GATT UUIDs for HID over GATT Profile (HOGP)
    private static let hidServiceUUID = CBUUID(string: "1812")
    private static let hidInfoCharUUID = CBUUID(string: "2A4A")
    private static let hidReportMapCharUUID = CBUUID(string: "2A4B")
    private static let hidControlPointCharUUID = CBUUID(string: "2A4C")
    private static let hidReportCharUUID = CBUUID(string: "2A4D")
    private static let hidProtocolModeCharUUID = CBUUID(string: "2A4E")
    private static let hidReportReferenceDescUUID = CBUUID(string: "2908")
    private static let batteryServiceUUID = CBUUID(string: "180F")
    private static let batteryLevelCharUUID = CBUUID(string: "2A19")
    private static let deviceInfoServiceUUID = CBUUID(string: "180A")
    private static let manufacturerCharUUID = CBUUID(string: "2A29")
    private static let pnpIDCharUUID = CBUUID(string: "2A50")

    private override init() {
        let saved = UserDefaults.standard.string(forKey: "external_reader_preset")
            .flatMap(ExternalReaderDevicePreset.init(rawValue:)) ?? .kindle
        let savedProfile = UserDefaults.standard.string(forKey: "external_reader_key_profile")
            .flatMap(ExternalReaderKeyProfile.init(rawValue:)) ?? saved.defaultKeyProfile
        self.selectedPreset = saved
        self.selectedKeyProfile = savedProfile
        super.init()
    }

    /// Only intercept Apple Watch turns when an external e-reader is actually connected.
    var isActiveForWatchRelay: Bool {
        guard wantsAdvertising, watchRelayEnabled else { return false }
        if case .connected(let count) = state, count > 0 {
            return true
        }
        return false
    }

    var isBroadcastingOrConnected: Bool {
        switch state {
        case .starting, .advertising, .connected:
            return true
        default:
            return false
        }
    }

    var statusBadgeText: String {
        switch state {
        case .idle: return meL10n("external_reader_status_idle")
        case .starting: return meL10n("external_reader_status_starting")
        case .advertising: return meL10n("external_reader_status_advertising")
        case .connected: return meL10n("external_reader_status_connected")
        case .poweredOff: return meL10n("external_reader_status_bt_off")
        case .unauthorized: return meL10n("external_reader_status_unauthorized")
        case .unsupported: return meL10n("external_reader_status_unsupported")
        case .failed(let msg): return msg
        }
    }

    func startAdvertising() {
        wantsAdvertising = true
        if peripheralManager == nil {
            state = .starting
            peripheralManager = CBPeripheralManager(delegate: self, queue: .main, options: [
                CBPeripheralManagerOptionShowPowerAlertKey: true,
            ])
            return
        }
        guard let pm = peripheralManager else { return }
        handlePeripheralState(pm)
    }

    func stopAdvertising() {
        wantsAdvertising = false
        keyUpTask?.cancel()
        keyUpTask = nil
        pendingReports.removeAll()
        if let pm = peripheralManager, pm.isAdvertising {
            pm.stopAdvertising()
        }
        state = .idle
    }

    func sendPageTurn(_ direction: ExternalReaderTurnDirection) {
        lastTurnDirection = direction
        turnCount += 1
        keyUpTask?.cancel()

        let isConsumer: Bool
        let down: Data
        let up: Data
        switch selectedKeyProfile {
        case .pageKeys:
            isConsumer = false
            down = ExternalReaderDevicePreset.keyboardReport(usage: direction == .next ? 0x4E : 0x4B)
            up = ExternalReaderDevicePreset.emptyKeyboardReport
        case .arrowKeys:
            isConsumer = false
            down = ExternalReaderDevicePreset.keyboardReport(usage: direction == .next ? 0x4F : 0x50)
            up = ExternalReaderDevicePreset.emptyKeyboardReport
        case .volumeKeys:
            isConsumer = true
            down = direction == .next
                ? ExternalReaderDevicePreset.consumerVolumeDownReport
                : ExternalReaderDevicePreset.consumerVolumeUpReport
            up = ExternalReaderDevicePreset.emptyConsumerReport
        }

        enqueueReport(QueuedReport(isConsumer: isConsumer, data: down))
        keyUpTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 45_000_000)
            guard !Task.isCancelled else { return }
            self?.enqueueReport(QueuedReport(isConsumer: isConsumer, data: up))
        }
    }

    // MARK: - Main-Queue CoreBluetooth Helpers

    private func handlePeripheralState(_ pm: CBPeripheralManager) {
        switch pm.state {
        case .poweredOn:
            guard wantsAdvertising else { return }
            publishServicesAndAdvertise(pm)
        case .poweredOff:
            subscribedCentralIDs.removeAll()
            pendingReports.removeAll()
            state = .poweredOff
        case .resetting:
            subscribedCentralIDs.removeAll()
            pendingReports.removeAll()
            isServicePublished = false
            state = wantsAdvertising ? .starting : .idle
        case .unauthorized:
            state = .unauthorized
        case .unsupported:
            state = .unsupported
        default:
            break
        }
    }

    private func publishServicesAndAdvertise(_ pm: CBPeripheralManager) {
        if !isServicePublished {
            let hidService = CBMutableService(type: Self.hidServiceUUID, primary: true)

            let hidInfo = CBMutableCharacteristic(
                type: Self.hidInfoCharUUID,
                properties: [.read],
                value: Data([0x11, 0x01, 0x00, 0x02]),
                permissions: [.readable]
            )
            let reportMap = CBMutableCharacteristic(
                type: Self.hidReportMapCharUUID,
                properties: [.read],
                value: ExternalReaderDevicePreset.hidKeyboardReportMap,
                permissions: [.readable]
            )
            let controlPoint = CBMutableCharacteristic(
                type: Self.hidControlPointCharUUID,
                properties: [.writeWithoutResponse],
                value: nil,
                permissions: [.writeable]
            )
            // Dynamic value (nil) required by CoreBluetooth when characteristic is writable
            let protocolMode = CBMutableCharacteristic(
                type: Self.hidProtocolModeCharUUID,
                properties: [.read, .writeWithoutResponse],
                value: nil,
                permissions: [.readable, .writeable]
            )
            let reportChar = CBMutableCharacteristic(
                type: Self.hidReportCharUUID,
                properties: [.read, .notify],
                value: nil,
                permissions: [.readable]
            )
            reportChar.descriptors = [
                CBMutableDescriptor(type: Self.hidReportReferenceDescUUID, value: Data([0x01, 0x01]))
            ]
            let consumerReportChar = CBMutableCharacteristic(
                type: Self.hidReportCharUUID,
                properties: [.read, .notify],
                value: nil,
                permissions: [.readable]
            )
            consumerReportChar.descriptors = [
                CBMutableDescriptor(type: Self.hidReportReferenceDescUUID, value: Data([0x02, 0x01]))
            ]
            hidReportCharacteristic = reportChar
            hidConsumerReportCharacteristic = consumerReportChar
            hidProtocolModeCharacteristic = protocolMode
            hidControlPointCharacteristic = controlPoint
            hidService.characteristics = [hidInfo, reportMap, controlPoint, protocolMode, reportChar, consumerReportChar]

            let batteryService = CBMutableService(type: Self.batteryServiceUUID, primary: true)
            let batteryChar = CBMutableCharacteristic(
                type: Self.batteryLevelCharUUID,
                properties: [.read],
                value: Data([100]),
                permissions: [.readable]
            )
            batteryService.characteristics = [batteryChar]

            let devInfoService = CBMutableService(type: Self.deviceInfoServiceUUID, primary: true)
            let manufacturerChar = CBMutableCharacteristic(
                type: Self.manufacturerCharUUID,
                properties: [.read],
                value: Data("PagePilot".utf8),
                permissions: [.readable]
            )
            let pnpChar = CBMutableCharacteristic(
                type: Self.pnpIDCharUUID,
                properties: [.read],
                value: Data([0x02, 0x4C, 0x00, 0x01, 0x00, 0x01, 0x00]),
                permissions: [.readable]
            )
            devInfoService.characteristics = [manufacturerChar, pnpChar]

            pm.add(batteryService)
            pm.add(devInfoService)
            pm.add(hidService)
            return
        }

        beginAdvertisingIfNeeded(pm)
    }

    private func beginAdvertisingIfNeeded(_ pm: CBPeripheralManager) {
        guard wantsAdvertising else { return }
        if !pm.isAdvertising {
            pm.startAdvertising([
                CBAdvertisementDataLocalNameKey: "PagePilot Remote",
                CBAdvertisementDataServiceUUIDsKey: [Self.hidServiceUUID],
            ])
        }
        state = subscribedCentralIDs.isEmpty ? .advertising : .connected(subscribedCentralIDs.count)
    }

    private func enqueueReport(_ report: QueuedReport) {
        if report.isConsumer {
            lastConsumerReportData = report.data
        } else {
            lastReportData = report.data
        }
        guard let pm = peripheralManager else { return }
        pendingReports.append(report)
        drainPendingReports(pm: pm)
    }

    private func drainPendingReports(pm: CBPeripheralManager) {
        while !pendingReports.isEmpty {
            let next = pendingReports[0]
            guard let char = next.isConsumer ? hidConsumerReportCharacteristic : hidReportCharacteristic else {
                pendingReports.removeFirst()
                continue
            }
            let sent = pm.updateValue(next.data, for: char, onSubscribedCentrals: nil)
            if sent {
                pendingReports.removeFirst()
            } else {
                break
            }
        }
    }
}

extension ExternalReaderBLEHIDService: CBPeripheralManagerDelegate {
    nonisolated func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        MainActor.assumeIsolated {
            self.handlePeripheralState(peripheral)
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            if let error {
                if service.uuid == Self.hidServiceUUID {
                    self.isServicePublished = false
                    self.state = .failed(error.localizedDescription)
                }
                return
            }
            if service.uuid == Self.hidServiceUUID {
                self.isServicePublished = true
                self.beginAdvertisingIfNeeded(peripheral)
            }
        }
    }

    nonisolated func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        MainActor.assumeIsolated {
            if let error {
                self.state = .failed(error.localizedDescription)
            }
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
        MainActor.assumeIsolated {
            if request.characteristic.uuid == Self.hidProtocolModeCharUUID {
                request.value = Data([self.protocolModeValue])
                peripheral.respond(to: request, withResult: .success)
            } else if request.characteristic === self.hidConsumerReportCharacteristic {
                request.value = self.lastConsumerReportData
                peripheral.respond(to: request, withResult: .success)
            } else if request.characteristic === self.hidReportCharacteristic || request.characteristic.uuid == Self.hidReportCharUUID {
                request.value = self.lastReportData
                peripheral.respond(to: request, withResult: .success)
            } else {
                peripheral.respond(to: request, withResult: .attributeNotFound)
            }
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        MainActor.assumeIsolated {
            for request in requests {
                if request.characteristic.uuid == Self.hidProtocolModeCharUUID,
                   let byte = request.value?.first {
                    self.protocolModeValue = byte
                }
            }
            if let first = requests.first {
                peripheral.respond(to: first, withResult: .success)
            }
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didSubscribeTo characteristic: CBCharacteristic) {
        MainActor.assumeIsolated {
            self.subscribedCentralIDs.insert(central.identifier)
            guard self.wantsAdvertising else { return }
            self.state = .connected(self.subscribedCentralIDs.count)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom characteristic: CBCharacteristic) {
        MainActor.assumeIsolated {
            self.subscribedCentralIDs.remove(central.identifier)
            if self.wantsAdvertising {
                self.state = self.subscribedCentralIDs.isEmpty ? .advertising : .connected(self.subscribedCentralIDs.count)
            } else {
                self.state = .idle
            }
        }
    }

    nonisolated func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        MainActor.assumeIsolated {
            self.drainPendingReports(pm: peripheral)
        }
    }
}
