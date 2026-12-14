//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import ElementCallHost
import SwiftUI

/// Why the camera or the screen share cannot be used in Low bandwidth mode (055 R6, R8). In the
/// view hierarchy rather than a popover: it stays until dismissed, and a snapshot can draw it.
struct ElementCallLowBandwidthTooltip: View {
    let text: String
    let onDismiss: () -> Void
    
    @Environment(\.elementCallStyle) private var style
    
    var body: some View {
        Text(text)
            .font(style.theme.bodySM)
            .foregroundStyle(style.theme.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .elementCallGlass(in: RoundedRectangle(cornerRadius: 16),
                              fallback: style.theme.bgCanvasDefaultLevel.opacity(0.9),
                              isInteractive: true)
            .onTapGesture(perform: onDismiss)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityAction(named: L10n.actionClose, onDismiss)
            .accessibilityIdentifier(ElementCallAccessibilityIdentifiers.lowBandwidthExplanation)
    }
}

// MARK: - Previews

struct ElementCallLowBandwidthTooltip_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        ElementCallLowBandwidthTooltip(text: L10n.lowBandwidthCameraUnavailable) { }
            .frame(maxWidth: ElementCallControlsView.length(controls: 5, along: .horizontal))
            .padding()
            .background(ElementCallStyle.stock.theme.bgCanvasDefault)
            .environment(\.colorScheme, .dark)
            .snapshotOnPhoneOnly()
            .previewDisplayName("Camera unavailable")
    }
}
