//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI

struct BookmarkCellView: View {
    let bookmark: Bookmark

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "bookmark.fill")
                .font(.subheadline)
                .foregroundStyle(AppColors.accentBlue)
                .padding(.top, 2)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(bookmarkTitle).font(.subheadline.weight(.semibold)).foregroundStyle(AppColors.primaryText).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(homeDateText(bookmark.created, dateStyle: .medium, relative: true)).font(.footnote).foregroundStyle(AppColors.tertiaryText)
                }

                if let position = bookmark.positionText, position != bookmarkTitle {
                    Text(position).font(.system(size: 12, weight: .medium)).foregroundStyle(AppColors.accentTeal)
                }

                if let excerpt = bookmarkExcerpt {
                    Text(excerpt).font(.system(.body, design: .serif)).foregroundStyle(AppColors.primaryText).lineLimit(3).lineSpacing(5)
                }
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 8)
    }

    private var bookmarkTitle: String {
        if let title = bookmark.locator.title, !title.isEmpty { return title }
        return bookmark.positionText ?? NSLocalizedString("my_notes_bookmark_label", comment: "")
    }

    private var bookmarkExcerpt: String? {
        let text = bookmark.locator.text.sanitized()
        let parts = [text.before, text.highlight, text.after]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

extension Bookmark {
    var positionText: String? {
        if let position = locator.locations.position {
            return String(format: NSLocalizedString("reader_outline_position_label", comment: "Outline bookmark label when the position is available"), position)
        }
        if let progression = locator.locations.progression {
            return String(format: NSLocalizedString("reader_outline_progression_label", comment: "Outline bookmark label when the progression is available"), progression * 100)
        }
        return nil
    }
}
