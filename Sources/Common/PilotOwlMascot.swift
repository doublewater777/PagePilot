//
//  Copyright 2026 PagePilot. All rights reserved.
//  Use of this source code is governed by the BSD-style license
//  available in the top-level LICENSE file of the project.
//

import SwiftUI
import UIKit

// MARK: - Postcard Signature Seal

/// Subtle corner stamp featuring the Pilot Owl figurine for Quote Postcards.
struct MascotPostcardSeal: View {
    let accentColor: Color
    let borderColor: Color
    let surfaceColor: Color

    var body: some View {
        HStack(spacing: 5) {
            if UIImage(named: "MascotOwlReading") != nil {
                Image("MascotOwlReading")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 24, height: 24)
            } else {
                Image(systemName: "bird.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .frame(width: 22, height: 22)
            }

            Text("PagePilot")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .tracking(0.4)
                .foregroundStyle(accentColor)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(surfaceColor, in: Capsule())
        .overlay(
            Capsule()
                .stroke(borderColor, lineWidth: 0.75)
        )
    }
}
