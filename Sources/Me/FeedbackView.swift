import SwiftUI

struct FeedbackView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var message = ""
    @State private var sendState: FeedbackSendState = .idle
    @State private var isToastVisible = false
    @State private var isMailUnavailable = false
    @State private var didCopyEmail = false
    @FocusState private var isMessageFocused: Bool

    private var messageLength: Int { FeedbackPayloadBuilder.messageLength(message) }
    private var isMessageOverLimit: Bool { messageLength > FeedbackPayloadBuilder.maximumMessageLength }
    private var isSubmitDisabled: Bool {
        sendState == .sending || sendState == .sent
            || message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isMessageOverLimit
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    ZStack(alignment: .topLeading) {
                        if message.isEmpty {
                            Text(meL10n("feedback_message_placeholder"))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 8)
                                .allowsHitTesting(false)
                        }
                        TextEditor(text: $message)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 150)
                            .focused($isMessageFocused)
                            .disabled(sendState == .sending || sendState == .sent)
                            .accessibilityLabel(meL10n("settings_feedback_section"))
                            .onChange(of: message) { _, _ in
                                if case .failed = sendState { sendState = .idle }
                            }
                    }
                    .font(.body)

                    HStack {
                        if isMessageOverLimit { Text(meL10n("feedback_message_too_long")).foregroundStyle(.red) }
                        Spacer()
                        Text("\(messageLength) / \(FeedbackPayloadBuilder.maximumMessageLength)")
                            .foregroundStyle(isMessageOverLimit ? Color.red : Color.secondary)
                    }
                    .font(.caption)
                }
                .padding(16)
                .cardStyle()

                Text(meL10n("feedback_reply_hint")).font(.footnote).foregroundStyle(.secondary)

                Button(action: submitFeedback) {
                    Group {
                        if sendState == .sending {
                            HStack(spacing: 8) {
                                ProgressView().tint(AppColors.primaryButtonForeground)
                                Text(meL10n("feedback_submit"))
                                    .font(.system(size: 15.5, weight: .semibold))
                            }
                        } else {
                            Label(meL10n("feedback_submit"), systemImage: "paperplane.fill").font(.system(size: 15.5, weight: .semibold))
                        }
                    }
                    .foregroundStyle(AppColors.primaryButtonForeground)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(AppColors.primaryButtonFill.opacity(isSubmitDisabled ? 0.35 : 1.0),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PremiumButtonStyle())
                .disabled(isSubmitDisabled)

                if case .failed(let error) = sendState {
                    Label(meL10n(error.localizationKey), systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.red)
                }

                emailSection
            }
            .frame(maxWidth: 600)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppColors.paper.ignoresSafeArea())
        .navigationTitle(meL10n("settings_feedback_section"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            FeedbackSubmissionService().warmUp()
        }
        .overlay(alignment: .bottom) {
            if isToastVisible, let result = sendState.toastResult {
                Label(meL10n(result.messageKey), systemImage: result.icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppColors.primaryText)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 0.6))
                    .shadow(color: Color.black.opacity(0.14), radius: 12, y: 5)
                    .frame(maxWidth: 560)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: isToastVisible)
        .task(id: sendState) {
            guard let result = sendState.toastResult else { isToastVisible = false; return }
            UIAccessibility.post(notification: .announcement, argument: meL10n(result.messageKey))
            guard sendState == .sent else { return }
            isToastVisible = true
            do { try await Task.sleep(for: .seconds(1.1)) } catch { return }
            isToastVisible = false
            dismiss()
        }
        .alert(meL10n("settings_feedback_mail_error_title"), isPresented: $isMailUnavailable) {
            Button(meL10n("settings_feedback_copy_email"), action: copyEmailAddress)
            Button(meL10n("cancel_button"), role: .cancel) {}
        } message: {
            Text(meL10n("settings_feedback_mail_error_message", FeedbackEmail.address))
        }
    }

    private var emailSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(meL10n("feedback_email_hint", FeedbackEmail.address)).font(.footnote).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                emailActionButton(
                    titleKey: "feedback_email_button", icon: "envelope", fontSize: 14.5, weight: .semibold,
                    foreground: AppColors.primaryText, bgOpacity: 0.06, fullWidth: true, action: composeEmail
                )
                emailActionButton(
                    titleKey: didCopyEmail ? "feedback_email_copied" : "settings_feedback_copy_email",
                    icon: didCopyEmail ? "checkmark" : "doc.on.doc", fontSize: 13.5, weight: .medium,
                    foreground: didCopyEmail ? AppColors.accentBlue : AppColors.secondaryText,
                    bgOpacity: 0.05, fullWidth: false, action: copyEmailAddress
                )
            }
        }
        .padding(16)
        .cardStyle()
        .padding(.top, 4)
    }

    private func emailActionButton(
        titleKey: String, icon: String, fontSize: CGFloat, weight: Font.Weight,
        foreground: Color, bgOpacity: Double, fullWidth: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(meL10n(titleKey), systemImage: icon)
                .font(.system(size: fontSize, weight: weight))
                .foregroundStyle(foreground)
                .padding(.horizontal, fullWidth ? 0 : 12)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .frame(height: 42)
                .background(Color.primary.opacity(bgOpacity), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func composeEmail() {
        isMessageFocused = false
        guard let url = FeedbackEmail.mailtoURL(message: message) else { isMailUnavailable = true; return }
        openURL(url) { if !$0 { isMailUnavailable = true } }
    }

    private func copyEmailAddress() {
        UIPasteboard.general.string = FeedbackEmail.address
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        didCopyEmail = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            didCopyEmail = false
        }
    }

    private func submitFeedback() {
        guard sendState != .sending, sendState != .sent,
              let payload = try? FeedbackPayloadBuilder().build(message: message) else { return }
        isMessageFocused = false
        sendState = .sending
        Task { @MainActor in
            do {
                try await FeedbackSubmissionService().submit(payload)
                sendState = .sent
                message = ""
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch let error as FeedbackSubmissionError {
                sendState = .failed(error)
            } catch {
                sendState = .failed(.rejected)
            }
        }
    }
}

private enum FeedbackSendState: Equatable {
    case idle, sending, sent, failed(FeedbackSubmissionError)

    var toastResult: (messageKey: String, icon: String)? {
        switch self {
        case .sent: return ("feedback_received", "checkmark.circle.fill")
        case .failed(let error): return (error.localizationKey, "exclamationmark.circle.fill")
        case .idle, .sending: return nil
        }
    }
}
