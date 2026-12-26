//
//  ReservedRegionHostingController.swift
//  Clipboard
//

import SwiftUI

/// A hosting controller whose SwiftUI content stays clear of the regions the system reserves along a side,
/// such as the status bar and toolbar column on iPhone Duo's outer display. SwiftUI doesn't read those regions
/// itself, so they arrive as extra safe area.
class ReservedRegionHostingController<Content: View>: UIHostingController<Content>
{
    override func viewDidLayoutSubviews()
    {
        super.viewDidLayoutSubviews()

        let reserved = self.view.reservedRegionInsets()

        // The safe area may already cover part of a reserved column, so only add what it doesn't. Measure that from the
        // superview: this view's own safe area includes the inset added here but can update a pass late, and working
        // from it changed the inset on every pass until iOS ended the app.
        let parentInsets = self.view.superview?.safeAreaInsets ?? .zero
        let parentWidth = self.view.superview?.bounds.width ?? self.view.bounds.width
        let baseLeft = max(0, parentInsets.left - self.view.frame.minX)
        let baseRight = max(0, parentInsets.right - (parentWidth - self.view.frame.maxX))

        let insets = UIEdgeInsets(top: 0, left: max(0, reserved.left - baseLeft), bottom: 0, right: max(0, reserved.right - baseRight))
        if self.additionalSafeAreaInsets != insets
        {
            self.additionalSafeAreaInsets = insets
        }
    }
}
