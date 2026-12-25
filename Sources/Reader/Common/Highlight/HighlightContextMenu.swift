//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Combine
import SwiftUI
import UIKit

/// Floating popover bar for picking highlight colors and editing/removing an existing highlight.
struct HighlightContextMenu: View {
    let colors: [HighlightColor]
    var selectedColor: HighlightColor? = nil
    var hasNote: Bool = false
    var showsNoteButton: Bool = false
    var showsCopyButton: Bool = false
    var showsPostcardButton: Bool = false
    var showsIntelligenceButton: Bool = false
    var showsDeleteButton: Bool = true

    private let colorSubject = PassthroughSubject<HighlightColor, Never>()
    private let noteSubject = PassthroughSubject<Void, Never>()
    private let copySubject = PassthroughSubject<Void, Never>()
    private let postcardSubject = PassthroughSubject<Void, Never>()
    private let intelligenceSubject = PassthroughSubject<Void, Never>()
    private let deleteSubject = PassthroughSubject<Void, Never>()

    var selectedColorPublisher: AnyPublisher<HighlightColor, Never> { colorSubject.eraseToAnyPublisher() }
    var selectedNotePublisher: AnyPublisher<Void, Never> { noteSubject.eraseToAnyPublisher() }
    var selectedCopyPublisher: AnyPublisher<Void, Never> { copySubject.eraseToAnyPublisher() }
    var selectedPostcardPublisher: AnyPublisher<Void, Never> { postcardSubject.eraseToAnyPublisher() }
    var selectedIntelligencePublisher: AnyPublisher<Void, Never> { intelligenceSubject.eraseToAnyPublisher() }
    var selectedDeletePublisher: AnyPublisher<Void, Never> { deleteSubject.eraseToAnyPublisher() }

    init(
        colors: [HighlightColor],
        systemFontSize: CGFloat = 20,
        selectedColor: HighlightColor? = nil,
        hasNote: Bool = false,
        showsNoteButton: Bool = false,
        showsCopyButton: Bool = false,
        showsPostcardButton: Bool = false,
        showsIntelligenceButton: Bool = false,
        showsDeleteButton: Bool = true
    ) {
        self.colors = colors
        self.selectedColor = selectedColor
        self.hasNote = hasNote
        self.showsNoteButton = showsNoteButton
        self.showsCopyButton = showsCopyButton
        self.showsPostcardButton = showsPostcardButton
        self.showsIntelligenceButton = showsIntelligenceButton
        self.showsDeleteButton = showsDeleteButton
    }

    private var actionCount: Int {
        [showsNoteButton, showsCopyButton, showsPostcardButton, showsIntelligenceButton, showsDeleteButton].filter { $0 }.count
    }

    private var stacksActions: Bool { actionCount >= 3 }

    var body: some View {
        let layout = stacksActions ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            HStack(spacing: 10) {
                ForEach(colors, id: \.self) { color in
                    let isSelected = selectedColor == color
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        colorSubject.send(color)
                    } label: {
                        ZStack {
                            Circle()
                                .fill(color.swiftUIColor)
                                .frame(width: 28, height: 28)
                                .overlay(Circle().stroke(Color.black.opacity(0.12), lineWidth: 0.8))
                                .shadow(color: color.swiftUIColor.opacity(0.35), radius: 3, y: 1)
                            if isSelected {
                                Circle().stroke(Color.primary.opacity(0.85), lineWidth: 2).frame(width: 34, height: 34)
                                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                            }
                        }
                        .frame(width: 34, height: 34)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(color.accessibilityName)
                }
            }

            if actionCount > 0 {
                if !stacksActions {
                    Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 22)
                }

                HStack(spacing: 6) {
                    if showsNoteButton {
                        actionButton(
                            icon: hasNote ? "note.text" : "square.and.pencil",
                            size: 16,
                            foreground: hasNote ? AppColors.accentBlue : .primary,
                            background: hasNote ? AppColors.accentBlue.opacity(0.12) : Color.primary.opacity(0.05),
                            showsBadgeDot: hasNote,
                            accessibilityKey: "reader_highlight_edit_note",
                            subject: noteSubject
                        )
                    }
                    if showsCopyButton {
                        actionButton(
                            icon: "doc.on.doc",
                            foreground: .primary,
                            background: Color.primary.opacity(0.05),
                            accessibilityKey: "reader_copy",
                            subject: copySubject
                        )
                    }
                    if showsPostcardButton {
                        actionButton(
                            icon: "sparkles",
                            weight: .semibold,
                            foreground: AppColors.accentBlue,
                            background: AppColors.accentBlue.opacity(0.12),
                            accessibilityKey: "quote_postcard_title",
                            subject: postcardSubject
                        )
                    }
                    if showsIntelligenceButton {
                        actionButton(
                            icon: "wand.and.stars",
                            weight: .semibold,
                            foreground: AppColors.accentTeal,
                            background: AppColors.accentTeal.opacity(0.13),
                            accessibilityKey: "ai_explain_title",
                            subject: intelligenceSubject
                        )
                    }
                    if showsDeleteButton {
                        actionButton(
                            icon: "trash",
                            foreground: .red,
                            background: Color.red.opacity(0.1),
                            role: .destructive,
                            accessibilityKey: "delete_button",
                            subject: deleteSubject
                        )
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .fixedSize()
    }

    private func actionButton(
        icon: String,
        size: CGFloat = 15,
        weight: Font.Weight = .medium,
        foreground: Color,
        background: Color,
        role: ButtonRole? = nil,
        showsBadgeDot: Bool = false,
        accessibilityKey: String,
        subject: PassthroughSubject<Void, Never>
    ) -> some View {
        Button(role: role) {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            subject.send()
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: icon)
                    .font(.system(size: size, weight: weight))
                    .foregroundStyle(foreground)
                    .frame(width: 34, height: 34)
                    .background(background, in: Circle())
                if showsBadgeDot {
                    Circle().fill(AppColors.accentBlue).frame(width: 7, height: 7).offset(x: -2, y: 2)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(NSLocalizedString(accessibilityKey, comment: ""))
    }

    var preferredSize: CGSize {
        let colorWidth = CGFloat(colors.count) * 34 + CGFloat(max(0, colors.count - 1)) * 10
        let rowWidth = CGFloat(actionCount) * 34 + CGFloat(max(0, actionCount - 1)) * 6
        if stacksActions {
            return CGSize(width: max(colorWidth, rowWidth) + 28, height: 98)
        }
        let actionsWidth = actionCount > 0 ? 21 + rowWidth : 0
        return CGSize(width: colorWidth + actionsWidth + 28, height: 54)
    }
}
