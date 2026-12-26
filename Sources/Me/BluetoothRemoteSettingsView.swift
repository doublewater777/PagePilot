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
        let isNext = lastDetectedDirection == .next
        let isPrev = detected && !isNext
        return VStack(alignment: .leading, spacing: 8) {
            MeSectionCaption(text: meL10n("hardware_key_tester_section"))
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    keycapTile(
                        icon: "chevron.left",
                        label: meL10n("sc_prev_page"),
                        isLit: isPrev,
                        tint: AppColors.accentBlue
                    )
                    keycapTile(
                        icon: "chevron.right",
                        label: meL10n("sc_next_page"),
                        isLit: isNext,
                        tint: AppColors.accentTeal
                    )
                }
                .id(testPulseID)

                HStack(spacing: 8) {
                    Image(systemName: detected ? "checkmark.circle.fill" : "dot.radiowaves.left.and.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(detected ? AppColors.accentTeal : AppColors.accentBlue)
                    if let key = lastDetectedKey, let direction = lastDetectedDirection {
                        let actionName = meL10n(direction == .next ? "sc_next_page" : "sc_prev_page")
                        Text(meL10n("hardware_key_tester_detected_format", key, actionName))
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(AppColors.primaryText)
                    } else {
                        Text(meL10n("hardware_key_tester_waiting"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(AppColors.secondaryText)
                    }
                    Spacer(minLength: 0)
                }
            }
            .meElevatedCard(highlight: detected ? AppColors.accentTeal : nil)
        }
    }

    private func keycapTile(icon: String, label: String, isLit: Bool, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
            Text(label)
                .font(.system(size: 13, weight: .bold))
                .lineLimit(1)
        }
        .foregroundStyle(isLit ? .white : AppColors.primaryText)
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .background(
            isLit ? AnyShapeStyle(tint)
                : AnyShapeStyle(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045)),
            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(isLit ? tint : Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: isLit ? 1.5 : 0.8)
        )
        .scaleEffect(isLit ? 1.02 : 1.0)
        .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.72), value: isLit)
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            MeSectionCaption(text: meL10n("hardware_key_tips_section"))
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    MeIconBadge(
                        icon: "keyboard",
                        tint: AppColors.accentBlue,
                        size: 34, iconSize: 16, cornerRadius: 10,
                        fillOpacity: colorScheme == .dark ? 0.20 : 0.11
                    )
                    Text(meL10n("hardware_card_hid_title"))
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(AppColors.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(meL10n("hardware_card_hid_step"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(AppColors.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(13)
                .meElevatedCard(cornerRadius: 16, padding: nil)

                if UIDevice.current.userInterfaceIdiom == .phone {
                    NavigationLink { VolumeKeySettingsView() } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                MeIconBadge(
                                    icon: "speaker.wave.2.fill",
                                    tint: .orange,
                                    size: 34, iconSize: 16, cornerRadius: 10,
                                    fillOpacity: colorScheme == .dark ? 0.20 : 0.11
                                )
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(AppColors.tertiaryText)
                            }
                            Text(meL10n("hardware_card_vol_title"))
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(AppColors.primaryText)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                            Text(meL10n("hardware_card_vol_step"))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(AppColors.accentBlue)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(13)
                        .meElevatedCard(cornerRadius: 16, padding: nil)
                    }
                    .buttonStyle(.plain)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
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
        case .boox: return NSLocalizedString("external_reader_preset_boox", comment: "")
        case .presentation: return NSLocalizedString("external_reader_preset_presentation", comment: "")
        }
    }

    var shortHint: String {
        switch self {
        case .kindle: return NSLocalizedString("external_reader_hint_kindle", comment: "")
        case .kobo: return NSLocalizedString("external_reader_hint_kobo", comment: "")
        case .boox: return NSLocalizedString("external_reader_hint_boox", comment: "")
        case .presentation: return NSLocalizedString("external_reader_hint_presentation", comment: "")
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

    /// Standard USB HID Report Descriptor for a Boot Keyboard (Report ID not prefixed so 8-byte reports work natively).
    static let hidKeyboardReportMap = Data([
        0x05, 0x01,       // Usage Page (Generic Desktop)
        0x09, 0x06,       // Usage (Keyboard)
        0xA1, 0x01,       // Collection (Application)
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

    @Published private(set) var state: ConnectionState = .idle
    @Published var selectedPreset: ExternalReaderDevicePreset {
        didSet { UserDefaults.standard.set(selectedPreset.rawValue, forKey: "external_reader_preset") }
    }
    @Published private(set) var lastTurnDirection: ExternalReaderTurnDirection?
    @Published private(set) var turnCount: Int = 0
    @Published var watchRelayEnabled: Bool = true

    private var peripheralManager: CBPeripheralManager?
    private var hidReportCharacteristic: CBMutableCharacteristic?
    private var hidProtocolModeCharacteristic: CBMutableCharacteristic?
    private var hidControlPointCharacteristic: CBMutableCharacteristic?
    private var protocolModeValue: UInt8 = 0x01
    private var lastReportData: Data = ExternalReaderDevicePreset.emptyKeyboardReport
    private var isServicePublished = false
    private var wantsAdvertising = false
    private var subscribedCentralIDs: Set<UUID> = []
    private var pendingReports: [Data] = []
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
        self.selectedPreset = saved
        super.init()
    }

    /// Only intercept Apple Watch turns when an external e-reader is actually connected.
    var isActiveForWatchRelay: Bool {
        guard watchRelayEnabled else { return false }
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
        case .idle: return NSLocalizedString("external_reader_status_idle", comment: "")
        case .starting: return NSLocalizedString("external_reader_status_starting", comment: "")
        case .advertising: return NSLocalizedString("external_reader_status_advertising", comment: "")
        case .connected: return NSLocalizedString("external_reader_status_connected", comment: "")
        case .poweredOff: return NSLocalizedString("external_reader_status_bt_off", comment: "")
        case .unauthorized: return NSLocalizedString("external_reader_status_unauthorized", comment: "")
        case .unsupported: return NSLocalizedString("external_reader_status_unsupported", comment: "")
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
        subscribedCentralIDs.removeAll()
        pendingReports.removeAll()
        if let pm = peripheralManager, pm.isAdvertising {
            pm.stopAdvertising()
        }
        state = .idle
    }

    func sendPageTurn(_ direction: ExternalReaderTurnDirection) {
        let usage = direction == .next ? selectedPreset.nextKeyUsage : selectedPreset.previousKeyUsage
        let down = ExternalReaderDevicePreset.keyboardReport(usage: usage)
        let up = ExternalReaderDevicePreset.emptyKeyboardReport

        lastTurnDirection = direction
        turnCount += 1
        keyUpTask?.cancel()

        enqueueReport(down)
        keyUpTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 45_000_000)
            guard !Task.isCancelled else { return }
            self?.enqueueReport(up)
        }
    }

    // MARK: - Main-Queue CoreBluetooth Helpers

    private func handlePeripheralState(_ pm: CBPeripheralManager) {
        switch pm.state {
        case .poweredOn:
            guard wantsAdvertising else { return }
            publishServicesAndAdvertise(pm)
        case .poweredOff:
            state = .poweredOff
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
                CBMutableDescriptor(type: Self.hidReportReferenceDescUUID, value: Data([0x00, 0x01]))
            ]
            hidReportCharacteristic = reportChar
            hidProtocolModeCharacteristic = protocolMode
            hidControlPointCharacteristic = controlPoint
            hidService.characteristics = [hidInfo, reportMap, controlPoint, protocolMode, reportChar]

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

    private func enqueueReport(_ report: Data) {
        lastReportData = report
        guard let pm = peripheralManager, let char = hidReportCharacteristic else { return }
        pendingReports.append(report)
        drainPendingReports(pm: pm, characteristic: char)
    }

    private func drainPendingReports(pm: CBPeripheralManager, characteristic: CBMutableCharacteristic) {
        while !pendingReports.isEmpty {
            let next = pendingReports[0]
            let sent = pm.updateValue(next, for: characteristic, onSubscribedCentrals: nil)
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
            } else if request.characteristic.uuid == Self.hidReportCharUUID {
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
            guard let char = self.hidReportCharacteristic else { return }
            self.drainPendingReports(pm: peripheral, characteristic: char)
        }
    }
}
