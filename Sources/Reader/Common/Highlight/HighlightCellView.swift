//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import Foundation
import SwiftUI
import UIKit

struct HighlightCellView: View {
    let highlight: Highlight

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let quote = highlight.locator.text.sanitized().highlight ?? ""
            if !quote.isEmpty {
                MarkedSentence(text: .init(highlight: quote), color: highlight.color.swiftUIColor)
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(AppColors.primaryText)
                    .lineSpacing(5)
                    .lineLimit(5)
            }
            if let note = highlight.note, !note.isEmpty {
                Text(note).font(.subheadline).foregroundStyle(AppColors.secondaryText)
                    .lineSpacing(3).lineLimit(3)
            }
            HStack(spacing: 6) {
                if let title = highlight.locator.title, !title.isEmpty {
                    Text(title).lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(homeDateText(highlight.created, dateStyle: .medium, relative: true))
            }
            .font(.footnote).foregroundStyle(AppColors.secondaryText)
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 8)
    }
}
