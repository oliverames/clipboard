//
//  LibrarySplitViewController.swift
//  Clipboard
//
//  The app's root. With room for columns it shows the sidebar, the history and one clipping side by
//  side. Otherwise, as on a closed iPhone Duo, it shows only the storyboard's history. Opening or closing the
//  device carries the collection, the filters and the open clipping across.
//

import UIKit
import SwiftUI

import ClipboardKit

final class LibrarySplitViewController: UISplitViewController
{
    private let compactNavigationController: UINavigationController
    private let historyViewController = HistoryViewController()
    private let detailNavigationController = UINavigationController()
    private let sidebarModel = SidebarModel()
    private var appliedDisplayMode: DisplayMode?

    private var compactHistoryViewController: HistoryViewController? {
        self.compactNavigationController.viewControllers.first as? HistoryViewController
    }

    init(compactNavigationController: UINavigationController)
    {
        self.compactNavigationController = compactNavigationController
        super.init(style: .tripleColumn)

        self.delegate = self
        self.preferredSplitBehavior = .tile

        let sidebar = LibrarySidebar(model: self.sidebarModel) { [weak self] item in self?.select(item) }
            .environment(\.managedObjectContext, DatabaseManager.shared.persistentContainer.viewContext)
        let sidebarViewController = UIHostingController(rootView: sidebar)
        sidebarViewController.navigationItem.title = NSLocalizedString("Library", comment: "")
        sidebarViewController.navigationItem.rightBarButtonItem = UIBarButtonItem(title: NSLocalizedString("Settings", comment: ""), image: UIImage(systemName: "gearshape"), target: self, action: #selector(LibrarySplitViewController.showSettings(_:)), menu: nil)

        self.historyViewController.navigationItem.title = NSLocalizedString("Clipboard", comment: "")
        self.historyViewController.onFilterChange = { [weak self] in
            guard let self else { return }
            self.sidebarModel.selection = self.historyViewController.sidebarItem
        }
        self.historyViewController.onSelectItem = { [weak self] item in self?.showDetail(for: item) }

        self.setViewController(sidebarViewController, for: .primary)
        self.setViewController(self.historyViewController, for: .supplementary)
        self.setViewController(self.detailNavigationController, for: .secondary)
        self.setViewController(compactNavigationController, for: .compact)

        self.showDetail(for: nil)
    }

    required init?(coder: NSCoder)
    {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad()
    {
        super.viewDidLoad()
        self.view.addInteraction(UIDropInteraction(delegate: self))
        NotificationCenter.default.addObserver(self, selector: #selector(LibrarySplitViewController.hideLockedClippings), name: .willHideLockedClippings, object: nil)
    }

    override func viewWillLayoutSubviews()
    {
        super.viewWillLayoutSubviews()

        // Three columns don't fit beside each other on an open iPhone Duo. There the sidebar starts hidden, and its
        // button slides it in. Only a change of size sets this, so it never overrides that button.
        let width = self.view.bounds.width
        let displayMode = self.displayMode(forWidth: width)

        if self.appliedDisplayMode != displayMode
        {
            self.appliedDisplayMode = displayMode
            self.preferredDisplayMode = displayMode
        }

        let sidebarWidth = (displayMode == .oneBesideSecondary) ? 270 : min(max(width * 0.22, 240), 300)
        let historyWidth = min(max(width * 0.33, 300), 420)

        if self.preferredPrimaryColumnWidth != sidebarWidth { self.preferredPrimaryColumnWidth = sidebarWidth }
        if self.preferredSupplementaryColumnWidth != historyWidth { self.preferredSupplementaryColumnWidth = historyWidth }
        if self.minimumSecondaryColumnWidth != 320 { self.minimumSecondaryColumnWidth = 320 }
        if self.minimumPrimaryColumnWidth != 200 { self.minimumPrimaryColumnWidth = 200 }
        if self.minimumSupplementaryColumnWidth != 280 { self.minimumSupplementaryColumnWidth = 280 }
    }
}

extension LibrarySplitViewController
{
    /// Selects a sidebar row, which shows what it stands for.
    func select(_ item: SidebarItem)
    {
        self.sidebarModel.selection = item
        self.show(item)
    }

    /// Slides the sidebar in when a drag reaches the leading edge, so its lists can be dropped on.
    func revealSidebar(for session: any UIDropSession)
    {
        guard !self.isCollapsed, self.displayMode == .oneBesideSecondary else { return }

        let x = session.location(in: self.view).x
        let distance = self.view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? self.view.bounds.width - x : x
        if distance < 60 { self.show(.primary) }
    }

    /// Shows one clipping, wherever the app is.
    func open(_ item: PasteboardItem)
    {
        self.dismiss(animated: false)

        if self.isCollapsed
        {
            self.compactNavigationController.popToRootViewController(animated: false)
            self.compactNavigationController.pushViewController(ClippingDetailViewController(pasteboardItem: item), animated: false)
        }
        else
        {
            self.select(.collection(.history))
            self.historyViewController.choose(item)
        }
    }
}

private extension LibrarySplitViewController
{
    /// Closes an open clipping of a list that has just been locked, along with anything in front of it.
    @objc func hideLockedClippings()
    {
        func isLocked(_ viewController: UIViewController?) -> Bool
        {
            guard let item = (viewController as? ClippingDetailViewController)?.pasteboardItem else { return false }
            return !item.isGone && item.isLocked
        }

        let isDetailLocked = isLocked(self.detailNavigationController.viewControllers.first)
        let isCompactDetailLocked = isLocked(self.compactNavigationController.topViewController)
        let history = self.isCollapsed ? self.compactHistoryViewController : self.historyViewController
        let wasOnScreen = ListLock.shared.wasUnlocked && (history?.isLocked == true || history?.collection == .trash)

        // A new clipping being written has nothing to hide, and closing it would lose it.
        if isDetailLocked || isCompactDetailLocked || wasOnScreen, history?.newClippingEditor == nil { self.dismiss(animated: false) }
        if isCompactDetailLocked { self.compactNavigationController.popToRootViewController(animated: false) }
        if isDetailLocked { self.showDetail(for: nil) }
    }

    func displayMode(forWidth width: CGFloat) -> DisplayMode
    {
        return width < 1_100 ? .oneBesideSecondary : .twoBesideSecondary
    }

    func show(_ item: SidebarItem)
    {
        // The sidebar covers the history where it can't sit beside it, so get it out of the way.
        if self.displayMode(forWidth: self.view.bounds.width) == .oneBesideSecondary
        {
            self.hide(.primary)
        }

        switch item
        {
        case .collection(let collection): self.historyViewController.show(collection: collection, category: nil)
        case .category(let category): self.historyViewController.show(collection: .history, category: category)
        }
    }

    func showDetail(for item: PasteboardItem?)
    {
        if let item
        {
            // The history reselects its clipping after every change, so leave the one already shown alone.
            guard (self.detailNavigationController.viewControllers.first as? ClippingDetailViewController)?.pasteboardItem != item else { return }
            let detailViewController = ClippingDetailViewController(pasteboardItem: item)
            detailViewController.onUndoTrash = { [weak self] item in self?.historyViewController.choose(item) }
            self.detailNavigationController.setViewControllers([detailViewController], animated: false)
        }
        else
        {
            let placeholder = UIViewController()
            placeholder.view.backgroundColor = .systemGroupedBackground

            var configuration = UIContentUnavailableConfiguration.empty()
            configuration.image = UIImage(systemName: "doc.on.clipboard")
            configuration.text = NSLocalizedString("No Clipping Selected", comment: "")
            placeholder.contentUnavailableConfiguration = configuration

            self.detailNavigationController.setViewControllers([placeholder], animated: false)
        }
    }

    @objc func showSettings(_ sender: UIBarButtonItem)
    {
        self.historyViewController.presentSettings(from: sender)
    }
}

extension LibrarySplitViewController: UIDropInteractionDelegate
{
    // Nothing is dropped here. The history doesn't take its own clippings, so their drags arrive here instead.
    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: any UIDropSession) -> Bool { !self.isCollapsed }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: any UIDropSession) -> UIDropProposal
    {
        self.revealSidebar(for: session)
        return UIDropProposal(operation: .cancel)
    }
}

extension LibrarySplitViewController: UISplitViewControllerDelegate
{
    func splitViewController(_ svc: UISplitViewController, topColumnForCollapsingToProposedTopColumn proposedTopColumn: UISplitViewController.Column) -> UISplitViewController.Column
    {
        guard let compactHistory = self.compactHistoryViewController else { return .compact }

        compactHistory.copyState(from: self.historyViewController)
        self.compactNavigationController.popToRootViewController(animated: false)

        // A clipping the person opened stays open. One that was only filled in as a default doesn't.
        if let item = self.historyViewController.chosenItem
        {
            self.compactNavigationController.pushViewController(ClippingDetailViewController(pasteboardItem: item), animated: false)
        }

        return .compact
    }

    func splitViewController(_ svc: UISplitViewController, displayModeForExpandingToProposedDisplayMode proposedDisplayMode: UISplitViewController.DisplayMode) -> UISplitViewController.DisplayMode
    {
        let displayMode = self.displayMode(forWidth: svc.view.bounds.width)
        guard let compactHistory = self.compactHistoryViewController else { return displayMode }

        let openItem = (self.compactNavigationController.topViewController as? ClippingDetailViewController)?.pasteboardItem
        self.historyViewController.copyState(from: compactHistory)

        self.sidebarModel.selection = self.historyViewController.sidebarItem

        if let openItem
        {
            self.historyViewController.choose(openItem)
        }

        return displayMode
    }
}
