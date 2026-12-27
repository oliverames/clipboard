//
//  ReservedRegion.swift
//  Clipboard
//

import SwiftUI

extension UIViewController
{
    /// Adds the space the system reserves along a side, such as the status bar and toolbar column on iPhone Duo's
    /// outer display, to the safe area. Call this from `viewDidLayoutSubviews()` so it follows every change.
    ///
    /// Lay content out inside the safe area rather than giving a scroll view a side inset. UIKit counts a side inset
    /// as room to scroll, so with one the whole history could be dragged sideways.
    func addReservedRegionsToSafeArea()
    {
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

/// A hosting controller whose SwiftUI content stays clear of reserved regions, which SwiftUI doesn't read itself.
class ReservedRegionHostingController<Content: View>: UIHostingController<Content>
{
    override func viewDidLayoutSubviews()
    {
        super.viewDidLayoutSubviews()
        self.addReservedRegionsToSafeArea()
    }
}

private extension UIView
{
    /// The space the system reserves along each physical side of this view, plus a small gap.
    ///
    /// Controls stay with the hardware, so the side column can sit on either edge (a left-hand Split View app puts it
    /// on the left), and `UIEdgeInsets` is physical to match.
    func reservedRegionInsets(spacing: CGFloat = 8) -> (left: CGFloat, right: CGFloat)
    {
        var left: CGFloat = 0
        var right: CGFloat = 0

        for region in self.reservedRegions(kind: .occlusion, options: []) where region.isActive
        {
            // Only a tall region is a side column. The inner display's status bar sits in a corner when it's upright,
            // where the bars already make room for it, and its width would squeeze everything below it.
            guard region.frame.height > region.frame.width else { continue }

            let touchesLeft = region.frame.minX <= self.bounds.minX + 1
            let touchesRight = region.frame.maxX >= self.bounds.maxX - 1

            if touchesRight && !touchesLeft
            {
                right = max(right, self.bounds.maxX - region.frame.minX)
            }
            else if touchesLeft && !touchesRight
            {
                left = max(left, region.frame.maxX - self.bounds.minX)
            }
        }

        return (left > 0 ? left + spacing : 0, right > 0 ? right + spacing : 0)
    }
}
