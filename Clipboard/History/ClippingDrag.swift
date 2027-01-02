//
//  ClippingDrag.swift
//  Clipboard
//
//  Drags a clipping from wherever a SwiftUI screen shows it. SwiftUI's own drag carries only one thing, and a view laid
//  over the content to start one would take its taps, its text selection and Live Text.
//

import UIKit
import SwiftUI
import VisionKit

import ClipboardKit

extension View
{
    /// Touching and dragging this drags the screen's clipping.
    func dragsClipping(cornerRadius: Double) -> some View
    {
        self.background { ClippingDragArea(cornerRadius: cornerRadius).accessibilityHidden(true) }
    }

    /// Keeps the drag away from text that can be selected.
    func selectsTextInsteadOfDragging() -> some View
    {
        self.background { ClippingDragArea(cornerRadius: nil).accessibilityHidden(true) }
    }
}

/// Marks where something is. It takes no touches.
private struct ClippingDragArea: UIViewRepresentable
{
    /// Nil for text, which doesn't drag.
    var cornerRadius: Double?

    final class AreaView: UIView
    {
        var cornerRadius: Double?
    }

    func makeUIView(context: Context) -> AreaView
    {
        let view = AreaView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: AreaView, context: Context) { view.cornerRadius = self.cornerRadius }
}

/// Starts the drag from the areas marked in a screen's view. The screen has to keep it.
@MainActor final class ClippingDragSource: NSObject
{
    private let item: PasteboardItem
    private weak var draggedArea: ClippingDragArea.AreaView?

    init(item: PasteboardItem, in view: UIView)
    {
        self.item = item
        super.init()

        let interaction = UIDragInteraction(delegate: self)
        interaction.isEnabled = true // It's off on iPhone.
        view.addInteraction(interaction)
    }

    private func area(at point: CGPoint, in view: UIView) -> ClippingDragArea.AreaView?
    {
        func contains(_ subview: UIView) -> Bool { subview.bounds.contains(subview.convert(point, from: view)) }

        let areas = view.descendants.compactMap { $0 as? ClippingDragArea.AreaView }.filter(contains)
        guard UserDefaults.standard.bool(forKey: "ClipboardProbeTextDrags") || !areas.contains(where: { $0.cornerRadius == nil }) else { return nil }

        // Live Text selects words in an image, and opens its links and codes.
        let hasLiveText = view.descendants.filter(contains).contains { (subview) in
            subview.interactions.contains { ($0 as? ImageAnalysisInteraction)?.hasInteractiveItem(at: subview.convert(point, from: view)) == true }
        }
        return hasLiveText ? nil : areas.first { $0.cornerRadius != nil }
    }
}

extension ClippingDragSource: UIDragInteractionDelegate
{
    func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning session: any UIDragSession) -> [UIDragItem]
    {
        guard let view = interaction.view, let area = self.area(at: session.location(in: view), in: view) else { return [] }
        self.draggedArea = area
        return self.item.dragItems()
    }

    func dragInteraction(_ interaction: UIDragInteraction, previewForLifting item: UIDragItem, session: any UIDragSession) -> UITargetedDragPreview?
    {
        guard let view = interaction.view, view.window != nil, let area = self.draggedArea else { return nil }

        // Part of it can be scrolled off the screen.
        let frame = area.convert(area.bounds, to: view).intersection(view.bounds)
        guard !frame.isEmpty, let preview = view.resizableSnapshotView(from: frame, afterScreenUpdates: false, withCapInsets: .zero) else { return nil }

        let parameters = UIDragPreviewParameters()
        parameters.visiblePath = UIBezierPath(roundedRect: preview.bounds, cornerRadius: area.cornerRadius ?? 0)
        return UITargetedDragPreview(view: preview, parameters: parameters, target: UIDragPreviewTarget(container: view, center: CGPoint(x: frame.midX, y: frame.midY)))
    }
}

private extension UIView
{
    var descendants: [UIView] { self.subviews.flatMap { [$0] + $0.descendants } }
}
