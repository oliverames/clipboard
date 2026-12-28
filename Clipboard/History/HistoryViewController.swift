//
//  HistoryViewController.swift
//  Clipboard
//
//  Created by Riley Testut on 6/10/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import UIKit
import SwiftUI
import WidgetKit
import Combine
import CoreData

import ClipboardKit
import Roxas

/// The groups of clippings the history screen can show.
enum HistoryCollection: Hashable
{
    case history
    case favorites
    case trash
    /// Clippings that went past the history limit and can still be put back.
    case expired
    case list(NSManagedObjectID)

    /// Whether these clippings are on their way out, so they can only be put back or deleted.
    var isForRecovery: Bool { self == .trash || self == .expired }
}

/// The content types the history screen can filter to.
enum ContentFilter: CaseIterable
{
    case all
    case text
    case richText
    case image
    case link
    case code
    case color
    case document

    var title: String {
        switch self
        {
        case .all: return NSLocalizedString("All", comment: "")
        case .text: return NSLocalizedString("Text", comment: "")
        case .richText: return NSLocalizedString("Rich Text", comment: "")
        case .image: return NSLocalizedString("Images", comment: "")
        case .link: return NSLocalizedString("Links", comment: "")
        case .code: return NSLocalizedString("Code", comment: "")
        case .color: return NSLocalizedString("Colors", comment: "")
        case .document: return NSLocalizedString("Documents", comment: "")
        }
    }

    var symbolName: String {
        switch self
        {
        case .all: return "square.grid.2x2"
        case .text: return "text.alignleft"
        case .richText: return "textformat"
        case .image: return "photo"
        case .link: return "link"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .color: return "paintpalette"
        case .document: return "doc"
        }
    }

    func matches(_ kind: ClippingKind) -> Bool
    {
        switch (self, kind)
        {
        case (.all, _): return true
        case (.text, .text): return true
        case (.richText, .richText): return true
        case (.image, .image): return true
        case (.link, .link): return true
        case (.code, .code): return true
        case (.color, .color): return true
        case (.document, .document): return true
        default: return false
        }
    }
}

class HistoryViewController: UIViewController
{
    enum Section: Hashable
    {
        case main
    }

    var collectionView: UICollectionView!
    var dataSource: UICollectionViewDiffableDataSource<Section, NSManagedObjectID>!
    private var fetchedResultsController: NSFetchedResultsController<PasteboardItem>!

    var collection = HistoryCollection.history

    /// The editor of a clipping that isn't saved yet, while it's open.
    weak var newClippingEditor: UIViewController?
    private var contentFilter = ContentFilter.all
    private var category: SmartCategory?

    /// The smart categories the current collection has clippings in.
    private var availableCategories = [SmartCategory]()

    /// Set when the history is one column of several. It then keeps a clipping selected and reports it here,
    /// or nil when there's none to show, instead of pushing the clipping onto its own navigation stack.
    var onSelectItem: ((PasteboardItem?) -> Void)?

    /// Called when a chip changes the category, so the sidebar can follow.
    var onFilterChange: (() -> Void)?

    /// The clipping the next column shows, and whether the person picked it.
    private var selectedObjectID: NSManagedObjectID?
    private var isSelectionChosen = false
    private var listedCollection: HistoryCollection?
    private var listedCategory: SmartCategory?
    private var listedFilter: ContentFilter?
    private var layoutMode = HistoryLayout.saved
    private var searchText: String?
    private var searchTokens = [SearchToken]()
    private var searchSuggestions = [SearchToken]()

    private var isSearching: Bool { self.searchText?.isEmpty == false || !self.searchTokens.isEmpty }

    /// The clippings chosen while selecting, in the order they were chosen.
    var chosenObjectIDs = [NSManagedObjectID]()
    var isSelecting = false

    /// What a search found, and the text it was found in.
    private var matches = [NSManagedObjectID: (text: String, match: FuzzyMatch)]()

    /// The text search looks through. Reading it out of formatted clippings is slow, so each is only read once.
    private var searchTexts = [NSManagedObjectID: String]()
    private var isLoadingSearchTexts = false

    /// Clippings that changed since their text was read. Search goes by the old text until the new one is there, so that
    /// starring a result doesn't make it leave the list for a moment.
    private var staleSearchTexts = Set<NSManagedObjectID>()

    /// The clippings that changed since the list was last updated.
    private var changedObjectIDs = Set<NSManagedObjectID>()
    private var imageSizes = [NSManagedObjectID: CGSize]()

    private let thumbnailCache = NSCache<NSManagedObjectID, UIImage>()
    private var pendingThumbnails = Set<NSManagedObjectID>()

    private var defaultTitle: String?
    private var isEmpty = false
    private var note: HistoryNote?
    private var shownPauseEndDate: Date?

    private let _undoManager = UndoManager()

    private var updateTimer: Timer?
    private var fetchLimitSettingObservation: NSKeyValueObservation?
    private var cancellables = Set<AnyCancellable>()

    override var undoManager: UndoManager? {
        return _undoManager
    }

    override var canBecomeFirstResponder: Bool {
        return true
    }

    override func viewDidLoad()
    {
        super.viewDidLoad()

        self.defaultTitle = self.navigationItem.title

        self.collectionView = UICollectionView(frame: self.view.bounds, collectionViewLayout: self.makeLayout())
        self.collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        self.collectionView.delegate = self
        self.collectionView.keyboardDismissMode = .onDrag
        self.collectionView.allowsMultipleSelectionDuringEditing = true
        self.collectionView.dragDelegate = self
        self.collectionView.dropDelegate = self
        self.collectionView.dragInteractionEnabled = true

        // The last clipping can scroll clear of the message that offers Undo.
        self.collectionView.contentInset.bottom = 72
        self.view.addSubview(self.collectionView)
        self.updateBackgroundColor()

        let searchController = UISearchController(searchResultsController: nil)
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchResultsUpdater = self
        searchController.searchBar.placeholder = NSLocalizedString("Search Clippings", comment: "")
        searchController.searchBar.searchTextField.textDropDelegate = self
        self.navigationItem.searchController = searchController
        self.navigationItem.hidesSearchBarWhenScrolling = false
        // At the bottom, the field would cover the last clippings.
        self.navigationItem.preferredSearchBarPlacement = .stacked
        self.definesPresentationContext = true

        self.dataSource = self.makeDataSource()
        self.updateFetchedResultsController()

        // At launch the store can still be loading, and a fetch made before then finds nothing.
        DatabaseManager.shared.prepare { [weak self] (result) in
            guard case .success = result else { return }
            DispatchQueue.main.async { self?.updateFetchedResultsController() }
        }

        NotificationCenter.default.addObserver(self, selector: #selector(HistoryViewController.didEnterBackground(_:)), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(HistoryViewController.willEnterForeground(_:)), name: UIApplication.willEnterForegroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(HistoryViewController.settingsDidChange(_:)), name: .settingsDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(HistoryViewController.backgroundSavingDidChange(_:)), name: .backgroundSavingDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(HistoryViewController.listLockDidChange(_:)), name: .listLockDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(HistoryViewController.backgroundSavingDidChange(_:)), name: .didSkipPossiblyPausedCopy, object: nil)

        self.fetchLimitSettingObservation = UserDefaults.shared.observe(\.historyLimit) { [weak self] (defaults, change) in
            DispatchQueue.main.async {
                // Clippings go past the new limit, or come back within it.
                DatabaseManager.shared.purge(returnsOlderClippings: true)
                DatabaseManager.shared.reloadWidget()
                self?.applySnapshot(animated: true)
            }
        }

        LinkPreviewStore.shared.$previews
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reconfigureVisibleItems() }
            .store(in: &self.cancellables)

        self.registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            // Grid columns depend on the text size, so rebuild the layout when it changes.
            self.collectionView.setCollectionViewLayout(self.makeLayout(), animated: false)
        }

        self.startUpdating()
    }

    override func viewDidLayoutSubviews()
    {
        super.viewDidLayoutSubviews()

        // The outer display reserves a column along one edge for the status bar and toolbar, so content stops short of it.
        self.addReservedRegionsToSafeArea()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator)
    {
        super.viewWillTransition(to: size, with: coordinator)

        // The layout that isn't showing also hears about size changes, before it has loaded its view.
        guard self.isViewLoaded else { return }

        coordinator.animate(alongsideTransition: { _ in
            self.collectionView.collectionViewLayout.invalidateLayout()
        })
    }

    override func viewWillAppear(_ animated: Bool)
    {
        super.viewWillAppear(animated)

        // The narrow and wide layouts each have a history, so changes register with whichever is on screen.
        DatabaseManager.shared.undoManager = self.undoManager
        SmartCategorizer.shared.run()
    }

    override func viewDidAppear(_ animated: Bool)
    {
        super.viewDidAppear(animated)

        self.becomeFirstResponder()
        self.presentOnboardingIfNeeded()

        #if DEBUG
        self.showDemoScreenIfRequested()
        #endif
    }

    override func viewWillDisappear(_ animated: Bool)
    {
        super.viewWillDisappear(animated)

        self.resignFirstResponder()
    }

    override func updateContentUnavailableConfiguration(using state: UIContentUnavailableConfigurationState)
    {
        guard self.isEmpty else
        {
            self.contentUnavailableConfiguration = nil
            return
        }

        var configuration: UIContentUnavailableConfiguration

        if self.isLocked
        {
            configuration = .empty()
            configuration.image = UIImage(systemName: "lock.fill")
            configuration.text = NSLocalizedString("This List Is Locked", comment: "")

            var button = UIButton.Configuration.glass()
            button.title = NSLocalizedString("Unlock", comment: "")
            configuration.button = button
            configuration.buttonProperties.primaryAction = UIAction { _ in Task { await ListLock.shared.unlock() } }
        }
        else if self.isSearching
        {
            configuration = .search()
            configuration.secondaryText = NSLocalizedString("Check the spelling or try a different search.", comment: "")
        }
        else if self.contentFilter != .all || self.category != nil
        {
            configuration = .empty()
            configuration.image = UIImage(systemName: self.category?.symbolName ?? self.contentFilter.symbolName)
            configuration.text = String(format: NSLocalizedString("No %@", comment: "No [content type], such as No Links"), self.contentFilter == .all ? self.category?.title ?? "" : self.contentFilter.title)
            configuration.secondaryText = NSLocalizedString("Nothing here matches this filter.", comment: "")

            var button = UIButton.Configuration.glass()
            button.title = NSLocalizedString("Show All", comment: "")
            configuration.button = button
            configuration.buttonProperties.primaryAction = UIAction { [weak self] _ in
                self?.setContentFilter(.all)
            }
        }
        else
        {
            configuration = .empty()

            switch self.collection
            {
            case .history:
                configuration.image = UIImage(systemName: "doc.on.clipboard")
                configuration.text = NSLocalizedString("No Clippings Yet", comment: "")
                configuration.secondaryText = NSLocalizedString("Copy something in any app, and it appears here.", comment: "")

                var button = UIButton.Configuration.glass()
                button.title = NSLocalizedString("Set Up Capture", comment: "")
                configuration.button = button
                configuration.buttonProperties.primaryAction = UIAction { [weak self] _ in
                    self?.presentOnboarding()
                }

            case .favorites:
                configuration.image = UIImage(systemName: "star")
                configuration.text = NSLocalizedString("No Favorites", comment: "")
                configuration.secondaryText = NSLocalizedString("Swipe left on a clipping, or touch and hold it, to add it to Favorites.", comment: "")

            case .trash:
                configuration.image = UIImage(systemName: "trash")
                configuration.text = NSLocalizedString("Trash Is Empty", comment: "")
                configuration.secondaryText = NSLocalizedString("Clippings you delete stay here until you empty the Trash.", comment: "")

            case .expired:
                configuration.image = UIImage(systemName: "clock.arrow.circlepath")
                configuration.text = NSLocalizedString("No Older Clippings", comment: "")
                configuration.secondaryText = NSLocalizedString("Clippings past your history limit stay here for up to 30 days.", comment: "")

            case .list:
                configuration.image = UIImage(systemName: "list.bullet.rectangle")
                configuration.text = NSLocalizedString("Empty List", comment: "")
                configuration.secondaryText = self.currentList()?.isSmart == true ? NSLocalizedString("Clippings that match its rules appear here.", comment: "")
                    : NSLocalizedString("Touch and hold a clipping, then choose Add to List.", comment: "")
            }
        }

        // The note and filters scroll with the clippings, so the message goes below them.
        self.collectionView.layoutIfNeeded()
        configuration.directionalLayoutMargins.top += self.collectionView.contentSize.height
        self.contentUnavailableConfiguration = configuration
    }
}

// MARK: - Columns

extension HistoryViewController
{
    /// The clipping the person picked for the next column. Nil if the history only filled in its first one.
    var chosenItem: PasteboardItem? {
        guard self.isSelectionChosen, let selectedObjectID else { return nil }
        return self.item(withObjectID: selectedObjectID)
    }

    /// The sidebar row that matches what the history shows.
    var sidebarItem: SidebarItem {
        guard self.collection == .history, let category = self.category else { return .collection(self.collection) }
        return .category(category)
    }

    func choose(_ item: PasteboardItem)
    {
        self.loadViewIfNeeded()
        self.setSelecting(false)

        // One opened from Spotlight can be hidden by a filter or a search.
        if self.dataSource.indexPath(for: item.objectID) == nil, self.contentFilter != .all || self.isSearching
        {
            self.contentFilter = .all
            self.searchText = nil
            self.searchTokens = []
            self.navigationItem.searchController?.searchBar.text = nil
            self.navigationItem.searchController?.searchBar.searchTextField.tokens = []
            self.applySnapshot(animated: false)
            self.refreshFilterBar()
        }

        self.selectedObjectID = item.objectID
        self.isSelectionChosen = true
        self.updateSelection()

        // The list may still be about to change size, as when the device opens.
        DispatchQueue.main.async { self.scrollToSelection() }
    }

    /// The clipping beside the history, which keyboard shortcuts act on. Nil where the history has no column beside it.
    var selectedItem: PasteboardItem? { self.isColumn ? self.selectedObjectID.flatMap { self.item(withObjectID: $0) } : nil }

    /// A clipping by its place in the list.
    func listedItem(at index: Int) -> PasteboardItem?
    {
        let objectIDs = self.dataSource.snapshot().itemIdentifiers
        return objectIDs.indices.contains(index) ? self.item(withObjectID: objectIDs[index]) : nil
    }

    /// Selects the clipping before or after the selected one.
    func moveSelection(by offset: Int)
    {
        guard let selectedObjectID, let index = self.dataSource.snapshot().indexOfItem(selectedObjectID),
              let item = self.listedItem(at: index + offset) else { return }
        self.choose(item)
    }

    func startSearching()
    {
        self.navigationItem.searchController?.isActive = true
        self.navigationItem.searchController?.searchBar.becomeFirstResponder()
    }

    func show(collection: HistoryCollection, category: SmartCategory?)
    {
        guard collection != self.collection || category != self.category else { return }

        self.loadViewIfNeeded()
        self.category = category
        self.select(collection: collection)
        self.refreshFilterBar()
    }

    /// Shows what the other layout's history was showing, when the device opens or closes.
    func copyState(from other: HistoryViewController)
    {
        self.contentFilter = other.contentFilter
        self.show(collection: other.collection, category: other.category)

        guard self.isViewLoaded else { return }

        self.setLayoutMode(HistoryLayout.saved)
        self.applySnapshot(animated: false)
        self.refreshFilterBar()
        // The list may have been edited in the other layout.
        self.updateNavigationItems()
    }

    func presentSettings(from sender: UIBarButtonItem)
    {
        self.showSettings(sender)
    }
}

// MARK: - Layout and data

extension HistoryViewController
{
    func makeLayout() -> UICollectionViewLayout
    {
        return self.layoutMode.makeCollectionViewLayout(leadingSwipeActions: { [weak self] indexPath in self?.leadingSwipeActions(for: indexPath) },
                                                        trailingSwipeActions: { [weak self] indexPath in self?.trailingSwipeActions(for: indexPath) })
    }

    func makeDataSource() -> UICollectionViewDiffableDataSource<Section, NSManagedObjectID>
    {
        let listRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, NSManagedObjectID> { [weak self] (cell, indexPath, objectID) in
            guard let self, let content = self.content(for: objectID) else { return }

            cell.configurationUpdateHandler = { [weak self] (cell, state) in
                // A cell can be drawn once more after its clipping is deleted.
                guard !content.item.isGone else { return }

                let number = state.isEditing ? self?.selectionNumber(of: objectID) : nil
                cell.accessibilityValue = number.map { String(format: NSLocalizedString("Number %d", comment: "Place in the order chosen"), $0) }
                cell.accessibilityHint = state.isEditing ? nil : NSLocalizedString("Opens the clipping.", comment: "")
                cell.contentConfiguration = UIHostingConfiguration { HistoryRow(content: content, isSelecting: state.isEditing, selectionNumber: number) }
                    .margins(.horizontal, 16)
                    .margins(.vertical, 8)

                var background = UIBackgroundConfiguration.listCell().updated(for: state)
                if state.isSelected { background.backgroundColor = .tintColor.withAlphaComponent(0.14) }
                cell.backgroundConfiguration = background
            }
            self.configureAccessibility(of: cell, content: content)
        }

        let gridRegistration = UICollectionView.CellRegistration<UICollectionViewCell, NSManagedObjectID> { [weak self] (cell, indexPath, objectID) in
            guard let self, let content = self.content(for: objectID) else { return }

            cell.configurationUpdateHandler = { [weak self] (cell, state) in
                // A cell can be drawn once more after its clipping is deleted.
                guard !content.item.isGone else { return }

                let number = state.isEditing ? self?.selectionNumber(of: objectID) : nil
                cell.accessibilityValue = number.map { String(format: NSLocalizedString("Number %d", comment: "Place in the order chosen"), $0) }
                cell.accessibilityHint = state.isEditing ? nil : NSLocalizedString("Opens the clipping.", comment: "")
                cell.contentConfiguration = UIHostingConfiguration { HistoryCard(content: content, isSelected: state.isSelected, selectionNumber: number) }
                    .margins(.all, 0)
            }
            self.configureAccessibility(of: cell, content: content)
        }

        let headerRegistration = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: HistoryLayout.filterBarKind) { [weak self] (header, kind, indexPath) in
            self?.configure(header)
        }

        let dataSource = UICollectionViewDiffableDataSource<Section, NSManagedObjectID>(collectionView: self.collectionView) { [weak self] (collectionView, indexPath, objectID) in
            switch self?.layoutMode ?? .list
            {
            case .list: return collectionView.dequeueConfiguredReusableCell(using: listRegistration, for: indexPath, item: objectID)
            case .grid: return collectionView.dequeueConfiguredReusableCell(using: gridRegistration, for: indexPath, item: objectID)
            }
        }

        dataSource.supplementaryViewProvider = { (collectionView, kind, indexPath) in
            collectionView.dequeueConfiguredReusableSupplementary(using: headerRegistration, for: indexPath)
        }

        return dataSource
    }

    func configureAccessibility(of cell: UICollectionViewCell, content: HistoryItemContent)
    {
        let plainTitle = String(content.title.characters)
        cell.isAccessibilityElement = true
        cell.accessibilityLabel = content.item.accessibilityDescription(kind: content.kind, title: content.subtitle.map { plainTitle + ", " + $0 } ?? plainTitle)
        cell.accessibilityCustomActions = self.accessibilityActions(for: content.item)
    }

    /// Fetches the current collection and keeps the list in sync with Core Data changes.
    func updateFetchedResultsController()
    {
        let fetchRequest = self.fetchRequest(for: self.collection)
        fetchRequest.returnsObjectsAsFaults = false
        fetchRequest.relationshipKeyPathsForPrefetching = [#keyPath(PasteboardItem.preferredRepresentation)]

        let fetchedResultsController = NSFetchedResultsController(fetchRequest: fetchRequest, managedObjectContext: DatabaseManager.shared.persistentContainer.viewContext, sectionNameKeyPath: nil, cacheName: nil)
        fetchedResultsController.delegate = self
        self.fetchedResultsController = fetchedResultsController

        do
        {
            try fetchedResultsController.performFetch()
        }
        catch
        {
            print("Failed to fetch clippings.", error)
        }

        self.applySnapshot(animated: false, reconfiguresAll: true)
        self.updateNavigationItems()
    }

    func fetchRequest(for collection: HistoryCollection) -> NSFetchRequest<PasteboardItem>
    {
        switch collection
        {
        case .history:
            // The history limit applies after filtering, so visibleItems() trims the results instead of the fetch.
            return PasteboardItem.historyFetchRequest()

        case .favorites:
            let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
            fetchRequest.predicate = NSPredicate(format: "isMarkedForDeletion == NO AND trashedDate == nil AND isFavorite == YES AND \(PasteboardItem.unlockedFormat)")
            fetchRequest.sortDescriptors = [NSSortDescriptor(keyPath: \PasteboardItem.isPinned, ascending: false), NSSortDescriptor(keyPath: \PasteboardItem.date, ascending: false)]
            return fetchRequest

        case .trash:
            return PasteboardItem.trashFetchRequest(includesLocked: ListLock.shared.isUnlocked)

        case .expired:
            return PasteboardItem.expiredFetchRequest()

        case .list(let objectID):
            let fetchRequest = PasteboardItem.fetchRequest() as NSFetchRequest<PasteboardItem>
            let list = try? DatabaseManager.shared.persistentContainer.viewContext.existingObject(with: objectID) as? ClippingList
            guard list?.isSmart != true else { return PasteboardItem.historyFetchRequest() } // visibleItems() applies the rule.
            // A clipping that's also in a locked list only shows in that one.
            let format = "isMarkedForDeletion == NO AND trashedDate == nil AND ANY lists == %@" + (list?.isLocked == true ? "" : " AND \(PasteboardItem.unlockedFormat)")
            fetchRequest.predicate = self.isLocked ? NSPredicate(value: false) : NSPredicate(format: format, list ?? NSNull())
            fetchRequest.sortDescriptors = [NSSortDescriptor(keyPath: \PasteboardItem.isPinned, ascending: false), NSSortDescriptor(keyPath: \PasteboardItem.date, ascending: false)]
            return fetchRequest
        }
    }

    /// The clippings the list shows: the collection, narrowed by content type, then ranked by the search.
    func visibleItems() -> [PasteboardItem]
    {
        self.matches.removeAll()

        var items = self.fetchedResultsController.fetchedObjects ?? []

        if self.collection == .history
        {
            items = items.withinHistoryLimit
        }
        else if let rule = self.currentList()?.rule
        {
            items = items.withinHistoryLimit.filter(rule.matches)
        }

        let categories = UserDefaults.shared.usesSmartCategories ? Set(items.compactMap(\.category)) : []
        self.availableCategories = SmartCategory.allCases.filter { categories.contains($0) }

        items = items.filter { (item) in
            let kind = self.kind(for: item)
            return self.contentFilter.matches(kind) && (self.category == nil || item.category == self.category) && self.searchTokens.allSatisfy { $0.matches(item, kind: kind) }
        }

        guard let searchText = self.searchText?.trimmingCharacters(in: .whitespacesAndNewlines), !searchText.isEmpty else { return items }

        self.loadSearchTexts(for: items)

        var scoredItems = [(item: PasteboardItem, score: Int)]()

        for item in items
        {
            // A link can be found by its page's title, which is what its row shows, or by its address.
            let texts = [item.linkURL.flatMap { LinkPreviewStore.shared.preview(for: $0)?.title }, self.searchTexts[item.objectID]].compactMap { $0 }
            let matches = texts.compactMap { (text) in FuzzyMatcher.match(searchText, in: text).map { (text: text, match: $0) } }
            guard let match = matches.max(by: { $0.match.score < $1.match.score }) else { continue }

            self.matches[item.objectID] = match
            scoredItems.append((item, match.match.score))
        }

        return scoredItems.sorted { $0.score > $1.score }.map { $0.item }
    }

    func kind(for item: PasteboardItem) -> ClippingKind
    {
        // Older clippings get their kind stored in the background, and looking for code in all of them here would freeze the app.
        return ClippingKind(item, detectsCode: false)
    }

    /// Reads the text of clippings that search hasn't looked through yet, then searches again.
    func loadSearchTexts(for items: [PasteboardItem])
    {
        let objectIDs = items.map(\.objectID).filter { self.searchTexts[$0] == nil || self.staleSearchTexts.contains($0) }
        guard !objectIDs.isEmpty, !self.isLoadingSearchTexts else { return }
        self.isLoadingSearchTexts = true
        self.staleSearchTexts.subtract(objectIDs)

        DatabaseManager.shared.persistentContainer.performBackgroundTask { (context) in
            var searchTexts = [NSManagedObjectID: String]()
            for objectID in objectIDs
            {
                autoreleasepool {
                    let item = try? context.existingObject(with: objectID) as? PasteboardItem
                    searchTexts[objectID] = item.map { (item) in
                        [item.linkURL?.absoluteString ?? item.contentText ?? item.filesTitle, item.recognizedText, item.customTitle, item.note].compactMap { $0 }.joined(separator: "\n")
                    } ?? ""
                }
            }

            DispatchQueue.main.async {
                self.searchTexts.merge(searchTexts) { $1 }
                self.isLoadingSearchTexts = false
                if self.searchText?.isEmpty == false { self.applySnapshot(animated: false) }
            }
        }
    }

    /// - Parameter reconfiguresAll: Whether to redraw every row, rather than only those that changed.
    func applySnapshot(animated: Bool, reconfiguresAll: Bool = false)
    {
        let previousCategories = self.availableCategories
        var changedObjectIDs = self.changedObjectIDs.union(self.matches.keys)
        self.changedObjectIDs.removeAll()
        let items = self.visibleItems()
        let objectIDs = items.map { $0.objectID }
        changedObjectIDs.formUnion(self.matches.keys)

        var snapshot = NSDiffableDataSourceSnapshot<Section, NSManagedObjectID>()
        snapshot.appendSections([.main])
        snapshot.appendItems(objectIDs)

        // Items keep their identity when their contents change, so reconfigure the ones that already exist.
        let previousObjectIDs = self.dataSource.snapshot().itemIdentifiers
        let existingObjectIDs = Set(previousObjectIDs)
        snapshot.reconfigureItems(objectIDs.filter { existingObjectIDs.contains($0) && (reconfiguresAll || changedObjectIDs.contains($0)) })

        self.dataSource.apply(snapshot, animatingDifferences: animated && !UIAccessibility.isReduceMotionEnabled)

        // While search is still reading the clippings, there's nothing to say yet.
        self.isEmpty = objectIDs.isEmpty && !(self.isLoadingSearchTexts && self.searchText?.isEmpty == false)
        self.setNeedsUpdateContentUnavailableConfiguration()

        if previousCategories != self.availableCategories
        {
            self.refreshFilterBar()
        }

        let isSameList = (self.listedCollection == self.collection && self.listedCategory == self.category && self.listedFilter == self.contentFilter)
        self.listedCollection = self.collection
        self.listedCategory = self.category
        self.listedFilter = self.contentFilter

        if isSameList { self.selectNeighbor(from: previousObjectIDs, to: objectIDs) }
        self.updateSelection()

        // Nothing out of sight may be trashed or merged along with the rest.
        if self.isSelecting, !self.chosenObjectIDs.allSatisfy(objectIDs.contains)
        {
            self.chosenObjectIDs = self.chosenObjectIDs.filter(objectIDs.contains)
            self.updateSelectionItems()
        }
    }

    /// When the selected clipping leaves the list, selects the one after it, or the one before if it was last.
    func selectNeighbor(from previousObjectIDs: [NSManagedObjectID], to objectIDs: [NSManagedObjectID])
    {
        let remaining = Set(objectIDs)
        guard self.isColumn, let selectedObjectID, !remaining.contains(selectedObjectID),
              let index = previousObjectIDs.firstIndex(of: selectedObjectID),
              let neighbor = previousObjectIDs[index...].first(where: remaining.contains) ?? previousObjectIDs[..<index].last(where: remaining.contains) else { return }

        self.selectedObjectID = neighbor
        self.isSelectionChosen = false
        DispatchQueue.main.async { self.scrollToSelection() }
    }

    /// Brings the selected row into view, unless the person is scrolling.
    func scrollToSelection()
    {
        guard self.isColumn, !self.collectionView.isTracking, !self.collectionView.isDecelerating,
              let selectedObjectID, let indexPath = self.dataSource.indexPath(for: selectedObjectID),
              let frame = self.collectionView.layoutAttributesForItem(at: indexPath)?.frame else { return }

        let visibleBounds = self.collectionView.bounds.inset(by: self.collectionView.adjustedContentInset)
        guard !visibleBounds.contains(frame) else { return }
        self.collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
    }

    /// Whether the history is one column of several.
    var isColumn: Bool { self.onSelectItem != nil }

    /// Keeps a clipping selected beside the next column: the current one while it's listed, otherwise the first.
    func updateSelection()
    {
        // While selecting, the checkmarks are the person's.
        guard let onSelectItem = self.onSelectItem, !self.collectionView.isEditing else { return }

        let objectIDs = self.dataSource.snapshot().itemIdentifiers

        if self.selectedObjectID.map({ !objectIDs.contains($0) }) ?? true
        {
            self.selectedObjectID = objectIDs.first
            self.isSelectionChosen = false
        }

        // Reloading a section clears the selection, so set it again each time.
        if let objectID = self.selectedObjectID, let indexPath = self.dataSource.indexPath(for: objectID)
        {
            self.collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
            onSelectItem(self.item(withObjectID: objectID))
        }
        else
        {
            onSelectItem(nil)
        }
    }

    func toggleCategory(_ category: SmartCategory)
    {
        Haptics.selection()
        self.category = (self.category == category) ? nil : category
        self.applySnapshot(animated: true)
        self.refreshFilterBar()
        self.navigationItem.title = self.title(for: self.collection)
        self.onFilterChange?()
    }

    func item(withObjectID objectID: NSManagedObjectID) -> PasteboardItem?
    {
        return try? DatabaseManager.shared.persistentContainer.viewContext.existingObject(with: objectID) as? PasteboardItem
    }

    func item(at indexPath: IndexPath) -> PasteboardItem?
    {
        guard let objectID = self.dataSource.itemIdentifier(for: indexPath) else { return nil }
        return self.item(withObjectID: objectID)
    }

    func content(for objectID: NSManagedObjectID) -> HistoryItemContent?
    {
        guard let item = self.item(withObjectID: objectID) else { return nil }

        let kind = self.kind(for: item)
        let match = self.matches[objectID]

        var title: String
        var subtitle: String?
        var linkPreview: LinkPreview?
        var isLinkAddress = false

        if let link = item.linkURL
        {
            LinkPreviewStore.shared.fetchPreviewIfNeeded(for: link)
            let preview = LinkPreviewStore.shared.preview(for: link)

            linkPreview = preview
            subtitle = link.host()

            if let previewTitle = item.customTitle ?? preview?.title
            {
                title = previewTitle
            }
            else
            {
                // Raw addresses keep a single line so the middle of the address stays visible.
                title = link.absoluteString
                isLinkAddress = true
            }
        }
        else
        {
            title = item.listTitle ?? kind.title

            // Collapse runs of whitespace so a multi-line clipping fills its preview instead of showing blank lines.
            if kind != .image, !kind.isCode
            {
                title = title.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
            }

            if kind == .document
            {
                let files = item.files
                subtitle = files.count == 1 ? files[0].typeName : files.compactMap(\.documentName).formatted(.list(type: .and))
            }

            if kind == .image, item.files.count == 1
            {
                subtitle = self.imageSize(for: item).map { "\(Int($0.width)) × \(Int($0.height))" }
            }
        }

        // Search hits are bolded only where the shown text is the text that was searched.
        let attributedTitle: AttributedString
        if let match, !match.match.ranges.isEmpty, title == match.text
        {
            attributedTitle = self.attributedText(for: match.text, match: match.match)
        }
        else
        {
            attributedTitle = AttributedString(title)
        }

        return HistoryItemContent(item: item,
                                  kind: kind,
                                  title: attributedTitle,
                                  subtitle: subtitle,
                                  thumbnail: kind == .image || kind == .document ? self.thumbnail(for: item) : nil,
                                  linkPreview: linkPreview,
                                  isLinkAddress: isLinkAddress,
                                  fileCount: item.files.count,
                                  isSearchHit: match != nil,
                                  size: self.layoutMode == .grid ? self.sizeText(for: item, kind: kind) : nil)
    }

    /// What a card says about a clipping's size: pixels, characters or bytes.
    func sizeText(for item: PasteboardItem, kind: ClippingKind) -> String?
    {
        switch kind
        {
        case .link, .color: return nil
        case .image, .document:
            if kind == .image, item.files.count == 1, let size = self.imageSize(for: item) { return "\(Int(size.width)) × \(Int(size.height))" }
            return Int64(item.files.reduce(0) { $0 + ($1.dataValue?.count ?? 0) }).formatted(.byteCount(style: .file))
        case .text, .richText, .code:
            // Counting characters in a very long text would hold up scrolling.
            guard let text = item.searchableText else { return nil }
            let count = text.utf16.count
            guard count <= 100_000 else { return Int64(text.utf8.count).formatted(.byteCount(style: .file)) }
            let characterCount = text.count
            return String.localizedStringWithFormat(NSLocalizedString(characterCount == 1 ? "%d character" : "%d characters", comment: ""), characterCount)
        }
    }

    /// Marks the characters a search matched, the way Spotlight and Mail mark search hits.
    func attributedText(for text: String, match: FuzzyMatch) -> AttributedString
    {
        let attributedText = NSMutableAttributedString(string: text)

        for range in match.ranges
        {
            let nsRange = NSRange(range, in: text)
            attributedText.addAttribute(.foregroundColor, value: UIColor.tintColor, range: nsRange)
            attributedText.addAttribute(.font, value: UIFont.preferredFont(forTextStyle: .headline), range: nsRange)
        }

        var result = (try? AttributedString(attributedText, including: \.uiKit)) ?? AttributedString(text)

        // SwiftUI reads its own attribute scope, so carry the bold and tint across.
        for run in result.runs where run.uiKit.foregroundColor != nil
        {
            result[run.range].foregroundColor = Color.accentColor
            result[run.range].font = .body.weight(.bold)
        }

        return result
    }

    func imageSize(for item: PasteboardItem) -> CGSize?
    {
        if let size = self.imageSizes[item.objectID] { return size }

        let size = item.preferredRepresentation?.imagePixelSize
        self.imageSizes[item.objectID] = size
        return size
    }

    /// Returns a cached thumbnail, or decodes one in the background and reconfigures the item when it's ready.
    func thumbnail(for item: PasteboardItem) -> UIImage?
    {
        let objectID = item.objectID

        if let image = self.thumbnailCache.object(forKey: objectID)
        {
            return image
        }

        guard !self.pendingThumbnails.contains(objectID), let data = item.preferredRepresentation?.dataValue else { return nil }
        self.pendingThumbnails.insert(objectID)

        func show(_ image: UIImage?)
        {
            // Without an image it stays pending, so it isn't tried again each time the row is drawn.
            guard let image else { return }

            self.pendingThumbnails.remove(objectID)
            self.thumbnailCache.setObject(image, forKey: objectID)
            self.reconfigureItems([objectID])
        }

        if let file = item.preferredRepresentation, file.type == .document
        {
            let typeIdentifier = file.uti
            Task { show(await DocumentThumbnail.make(from: data, typeIdentifier: typeIdentifier, size: CGSize(width: 300, height: 300))) }
            return nil
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let image = UIImage(data: data)?.preparingThumbnail(of: CGSize(width: 600, height: 600))
            DispatchQueue.main.async { show(image) }
        }

        return nil
    }

    func reconfigureItems(_ objectIDs: [NSManagedObjectID])
    {
        var snapshot = self.dataSource.snapshot()
        let objectIDs = objectIDs.filter { snapshot.itemIdentifiers.contains($0) }
        guard !objectIDs.isEmpty else { return }

        snapshot.reconfigureItems(objectIDs)
        self.dataSource.apply(snapshot, animatingDifferences: false)
    }

    func reconfigureVisibleItems()
    {
        // The diffable data source owns the collection view, so items must be reconfigured through its snapshot.
        let objectIDs = self.collectionView.indexPathsForVisibleItems.compactMap { self.dataSource.itemIdentifier(for: $0) }
        self.reconfigureItems(objectIDs)
    }

    /// Updates the note and the filters above the clippings, and leaves the clippings alone.
    func refreshFilterBar()
    {
        for case let header as UICollectionViewListCell in self.collectionView.visibleSupplementaryViews(ofKind: HistoryLayout.filterBarKind)
        {
            self.configure(header)
        }
    }

    func configure(_ header: UICollectionViewListCell)
    {
        header.contentConfiguration = UIHostingConfiguration {
            VStack(spacing: 0) {
                // A search needs the room for its results.
                if let note = self.note, self.navigationItem.searchController?.isActive != true { HistoryNoteView(note: note) }

                // The system's list of suggestions would cover the results.
                if !self.searchSuggestions.isEmpty { SearchSuggestionBar(suggestions: self.searchSuggestions) { [weak self] token in self?.addSearchToken(token) } }

                FilterBar(selection: self.contentFilter,
                          categories: self.availableCategories,
                          selectedCategory: self.category,
                          onSelect: { [weak self] filter in self?.setContentFilter(filter) },
                          onSelectCategory: { [weak self] category in self?.toggleCategory(category) })
            }
        }
        // The bar spans the full width and insets its own content, so chips scroll off at the list's edge.
        .margins(.all, 0)
        header.backgroundConfiguration = .clear()
    }

    func setContentFilter(_ filter: ContentFilter)
    {
        // All clears the category along with the type.
        let clearsCategory = (filter == .all && self.category != nil)
        guard filter != self.contentFilter || clearsCategory else { return }

        Haptics.selection()
        self.contentFilter = filter
        if clearsCategory
        {
            self.category = nil
            self.navigationItem.title = self.title(for: self.collection)
            self.onFilterChange?()
        }
        self.applySnapshot(animated: true)
        self.refreshFilterBar()
    }

    func updateBackgroundColor()
    {
        self.view.backgroundColor = .systemGroupedBackground
        self.collectionView.backgroundColor = .systemGroupedBackground
    }

    func setLayoutMode(_ layoutMode: HistoryLayout)
    {
        guard layoutMode != self.layoutMode else { return }

        Haptics.selection()
        self.layoutMode = layoutMode
        HistoryLayout.saved = layoutMode

        // Cells change type with the layout, so rebuild every item rather than morphing rows into cards.
        self.collectionView.setCollectionViewLayout(self.makeLayout(), animated: false)
        self.updateBackgroundColor()

        var snapshot = self.dataSource.snapshot()
        snapshot.reloadSections(snapshot.sectionIdentifiers)
        self.dataSource.apply(snapshot, animatingDifferences: false)

        self.updateNavigationItems()
        self.updateSelection()
    }

    func share(_ items: [PasteboardItem], from sourceView: UIView? = nil)
    {
        Task {
            let activityViewController = await UIActivityViewController.sharing(items)
            activityViewController.popoverPresentationController?.sourceView = sourceView ?? self.view
            activityViewController.popoverPresentationController?.sourceRect = sourceView?.bounds ?? CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 0, height: 0)
            self.present(activityViewController, animated: true, completion: nil)
        }
    }

    func startUpdating()
    {
        self.stopUpdating()

        // Ages read in minutes, so a refresh every half minute keeps them current without redrawing every second.
        self.updateTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] (timer) in
            self?.reconfigureVisibleItems()
        }
    }

    func stopUpdating()
    {
        self.updateTimer?.invalidate()
        self.updateTimer = nil
    }
}

// MARK: - Navigation

extension HistoryViewController
{
    /// Says in a note above the history when copies from other apps aren't being saved.
    func updateBackgroundSavingStatus()
    {
        // The Paste Stack comes first whatever the status is, and iOS can take a while to give that.
        if let note = self.makePasteStackNote() { return self.show(note) }

        Task { [weak self] in
            let status = await BackgroundSavingStatus.current()
            guard let self else { return }
            self.show(self.makePasteStackNote() ?? self.makeNote(for: status))
        }
    }

    private func show(_ note: HistoryNote?)
    {
        guard note?.title != self.note?.title || note?.detail != self.note?.detail else { return }
        self.note = note
        self.refreshFilterBar()
        self.setNeedsUpdateContentUnavailableConfiguration()
    }

    /// Leaves the room to the clippings being chosen.
    private var hasRoomForNote: Bool { UserDefaults.shared.hasCompletedOnboarding && !self.collectionView.isEditing }

    private func makePasteStackNote() -> HistoryNote?
    {
        guard self.hasRoomForNote, PasteStack.current.isActive else { return nil }

        let count = PasteStack.remaining(in: DatabaseManager.shared.persistentContainer.viewContext).count
        guard count > 0 || PasteStack.current.isCollecting else { return nil }

        let detail = count == 0 ? NSLocalizedString("Copy a few things, and they line up here to paste in order.", comment: "")
            : NSLocalizedString("The Clipboard keyboard pastes them in order. Or copy the next one here, and paste it anywhere.", comment: "")
        return HistoryNote(title: count == 0 ? NSLocalizedString("Collecting Copies", comment: "") : String(format: NSLocalizedString("Paste Stack: %d Left", comment: ""), count),
                           detail: detail,
                           symbolName: "square.stack.3d.up.fill",
                           actionTitle: count == 0 ? nil : NSLocalizedString("Copy Next", comment: ""),
                           action: { [weak self] in
                               guard let item = PasteStack.takeNext(in: DatabaseManager.shared.persistentContainer.viewContext) else { return }
                               self?.copy(item)
                           },
                           secondaryTitle: NSLocalizedString("Show All", comment: ""),
                           secondaryAction: count == 0 ? nil : { [weak self] in self?.present(UIHostingController(rootView: PasteStackView()), animated: true) },
                           onDismiss: { PasteStack.clear() })
    }

    /// The most pressing thing to say, if any.
    func makeNote(for status: BackgroundSavingStatus) -> HistoryNote?
    {
        let defaults = UserDefaults.shared

        func update() { NotificationCenter.default.post(name: .backgroundSavingDidChange, object: nil) }

        guard self.hasRoomForNote else { return nil }

        if ApplicationMonitor.shared.pasteboardMonitor.hasPossiblyPausedCopy
        {
            return HistoryNote(title: NSLocalizedString("Save the Current Copy?", comment: ""),
                               detail: NSLocalizedString("You may have copied it while saving was paused, so Clipboard left it out.", comment: ""),
                               actionTitle: NSLocalizedString("Save Copy", comment: ""),
                               action: { ApplicationMonitor.shared.pasteboardMonitor.savePossiblyPausedCopy(); update() },
                               onDismiss: { ApplicationMonitor.shared.pasteboardMonitor.discardPossiblyPausedCopy(); update() })
        }

        switch status
        {
        case .needsLocation:
            return HistoryNote(title: NSLocalizedString("Location Isn't Set to Always", comment: ""),
                               detail: NSLocalizedString("Copies from other apps aren't being saved. Location access is what keeps Clipboard running to notice them.", comment: ""),
                               symbolName: status.symbolName,
                               actionTitle: NSLocalizedString("Settings", comment: ""),
                               action: { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) },
                               secondaryAction: { [weak self] in self?.showHowItWorks() })

        case .needsNotifications, .needsBanners:
            return HistoryNote(title: status == .needsBanners ? NSLocalizedString("Banners Are Off", comment: "") : NSLocalizedString("Notifications Are Off", comment: ""),
                               detail: NSLocalizedString("Copies from other apps aren't being saved. iOS hides them from Clipboard, so it needs a notification for each one.", comment: ""),
                               symbolName: status.symbolName,
                               actionTitle: NSLocalizedString("Turn On", comment: ""),
                               action: { Task { await CopyNotifier.shared.turnOnNotifications(); update() } },
                               secondaryAction: { [weak self] in self?.showHowItWorks() })

        case .paused:
            return HistoryNote(title: status.title,
                               detail: NSLocalizedString("Nothing you copy is being saved.", comment: ""),
                               symbolName: status.symbolName,
                               actionTitle: NSLocalizedString("Resume Saving", comment: ""),
                               action: { defaults.resumeSaving(); DatabaseManager.shared.reloadWidget(); update() })

        case .missedLastCopy:
            return HistoryNote(title: status.title,
                               detail: NSLocalizedString("If it's still what you'd paste, copy it again to save it.", comment: ""),
                               symbolName: status.symbolName,
                               onDismiss: { defaults.lastMissedCopyDate = nil; update() })

        case .off, .on: break
        }

        if status != .off, let gap = SavingGap.current
        {
            return HistoryNote(title: NSLocalizedString("Saving Had Stopped", comment: ""),
                               detail: gap.message,
                               symbolName: "exclamationmark.triangle.fill",
                               onDismiss: { SavingGap.current = nil; update() })
        }

        guard defaults.needsOldShortcutNote else { return nil }
        return HistoryNote(title: NSLocalizedString("Images Need the New Shortcut", comment: ""),
                           detail: NSLocalizedString("Your shortcut saves links and text, but not images or formatting. Adding the new one takes five taps.", comment: ""),
                           actionTitle: NSLocalizedString("Set Up", comment: ""),
                           action: { [weak self] in self?.showShortcutSetup() },
                           onDismiss: { defaults.hidesOldShortcutNote = true; update() })
    }

    func showHowItWorks()
    {
        self.present(HowItWorksViewController(), animated: true)
    }

    func updateNavigationItems()
    {
        self.updateBackgroundSavingStatus()
        self.shownPauseEndDate = UserDefaults.shared.savingPauseEndDate

        if self.collectionView.isEditing
        {
            self.navigationItem.leftBarButtonItems = []
            self.navigationItem.rightBarButtonItems = [UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.setSelecting(false) })]
            return
        }

        // Each item has a title as well as a symbol: the title appears in the overflow menu when the bar runs out of
        // room, as on iPhone Duo's outer display, and VoiceOver reads it.
        let settingsButton = UIBarButtonItem(title: NSLocalizedString("Settings", comment: ""), image: UIImage(systemName: "gearshape"), target: self, action: #selector(HistoryViewController.showSettings(_:)), menu: nil)
        settingsButton.visibilityPriority = .low

        let layoutAction: UIAction
        switch self.layoutMode
        {
        case .list:
            layoutAction = UIAction(title: NSLocalizedString("View as Grid", comment: ""), image: UIImage(systemName: "square.grid.2x2")) { [weak self] _ in
                self?.setLayoutMode(.grid)
            }

        case .grid:
            layoutAction = UIAction(title: NSLocalizedString("View as List", comment: ""), image: UIImage(systemName: "list.bullet")) { [weak self] _ in
                self?.setLayoutMode(.list)
            }
        }

        // The sidebar has the collections and Settings, so a column only needs its own controls. A third button would leave
        // no room for the title.
        let moreMenu = UIMenu(children: [self.makeWriteMenu(includesLists: true), layoutAction])
        let moreButton = UIBarButtonItem(title: NSLocalizedString("More", comment: ""), image: UIImage(systemName: "ellipsis"), target: nil, action: nil, menu: moreMenu)
        self.navigationItem.rightBarButtonItems = (self.isColumn ? [moreButton] : [settingsButton, UIBarButtonItem(primaryAction: layoutAction)]) + [self.makePauseButton()]

        // The collection switcher leads, so where you are and how to go elsewhere sit together.
        let collectionsButton = UIBarButtonItem(title: NSLocalizedString("Collections", comment: ""), image: UIImage(systemName: "tray.2"), target: nil, action: nil, menu: self.makeCollectionsMenu())
        collectionsButton.visibilityPriority = .high

        var leftItems = self.isColumn ? [] : [collectionsButton]

        switch self.collection
        {
        case .history, .favorites:
            break

        case .trash, .expired:
            let emptyButton = UIBarButtonItem(title: self.collection == .trash ? NSLocalizedString("Empty Trash", comment: "") : NSLocalizedString("Delete All", comment: ""), image: UIImage(systemName: "trash.slash"), target: self, action: #selector(HistoryViewController.emptyTrashTapped(_:)), menu: nil)
            emptyButton.tintColor = .systemRed
            emptyButton.isEnabled = !(self.fetchedResultsController.fetchedObjects ?? []).isEmpty
            leftItems.append(emptyButton)

        case .list where self.isLocked:
            break

        case .list:
            let list = self.currentList()
            let lockActions = list?.isLocked == true ? [UIAction(title: NSLocalizedString("Lock Now", comment: ""), image: UIImage(systemName: "lock")) { _ in ListLock.shared.lock() }] : []
            let colorActions = ClippingList.Color.allCases.map { (color) in
                UIAction(title: color.title, image: UIImage(systemName: list?.color == color ? "checkmark.circle.fill" : "circle.fill")?.withTintColor(color.uiColor, renderingMode: .alwaysOriginal)) { [weak self] _ in
                    list?.color = (list?.color == color) ? nil : color
                    self?.saveChanges()
                    self?.updateNavigationItems()
                }
            }

            let colorMenu: [UIMenuElement] = [
                UIMenu(title: NSLocalizedString("Color", comment: ""), options: [.displayInline, .displayAsPalette], children: colorActions),
            ]
            // Not offered for every list, because a long one would mean writing all its files.
            let shelfActions = [
                UIAction(title: NSLocalizedString("Select All", comment: ""), image: UIImage(systemName: "checkmark.circle")) { [weak self] _ in self?.selectAll() },
                UIAction(title: NSLocalizedString("Share All…", comment: ""), image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
                    guard let self else { return }
                    let items = self.dataSource.snapshot().itemIdentifiers.compactMap(self.item(withObjectID:))
                    if !items.isEmpty { self.share(items) }
                }
            ]
            let shelfMenu = list?.emptiesWithUse == true ? [UIMenu(options: .displayInline, children: shelfActions)] : []

            // A locked list stays on this device.
            let exportActions = list?.isLocked == false ? [UIAction(title: NSLocalizedString("Export List…", comment: ""), image: UIImage(systemName: "square.and.arrow.up.on.square")) { [weak self] _ in self?.exportCurrentList() }] : []

            let listMenu = UIMenu(children: colorMenu + shelfMenu + lockActions + exportActions + [
                UIAction(title: NSLocalizedString("Edit List…", comment: ""), image: UIImage(systemName: "pencil")) { [weak self] _ in
                    if let list { self?.presentListEditor(for: list, isSmart: list.isSmart) }
                },
                UIAction(title: NSLocalizedString("Delete List…", comment: ""), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                    self?.deleteCurrentList()
                }
            ])

            // The ellipsis is reserved for the system overflow menu on iPhone Duo, so this menu gets its own symbol.
            let listButton = UIBarButtonItem(title: NSLocalizedString("List Options", comment: ""), image: UIImage(systemName: list?.symbolName ?? "list.bullet.rectangle"), target: nil, action: nil, menu: listMenu)
            listButton.tintColor = list?.color?.uiColor
            leftItems.append(listButton)
        }

        self.navigationItem.leftItemsSupplementBackButton = true
        self.navigationItem.leftBarButtonItems = leftItems
    }

    /// Stops saving for a while, such as before copying a password. Orange while saving is paused.
    func makePauseButton() -> UIBarButtonItem
    {
        func action(_ title: String, _ symbolName: String, _ change: @escaping () -> Void) -> UIAction
        {
            return UIAction(title: title, image: UIImage(systemName: symbolName)) { [weak self] _ in
                change()
                DatabaseManager.shared.reloadWidget()
                Haptics.selection()
                self?.updateNavigationItems()
            }
        }

        let isPaused = UserDefaults.shared.isSavingPaused
        let button = UIBarButtonItem(title: isPaused ? NSLocalizedString("Saving Is Paused", comment: "") : NSLocalizedString("Pause Saving", comment: ""),
                                     image: UIImage(systemName: isPaused ? "pause.circle.fill" : "pause.circle"), target: nil, action: nil, menu: nil)

        if isPaused
        {
            button.tintColor = .systemOrange
            button.visibilityPriority = .high
            button.menu = UIMenu(title: button.title ?? "", children: [action(NSLocalizedString("Resume Saving", comment: ""), "play.circle", { UserDefaults.shared.resumeSaving() })])

            // Show when the pause ends by itself.
            if let endDate = UserDefaults.shared.savingPauseEndDate, endDate < .distantFuture
            {
                DispatchQueue.main.asyncAfter(deadline: .now() + endDate.timeIntervalSinceNow + 0.5) { [weak self] in
                    guard UserDefaults.shared.savingPauseEndDate == endDate else { return }
                    self?.updateNavigationItems()
                }
            }
        }
        else
        {
            button.visibilityPriority = .low
            button.menu = UIMenu(title: button.title ?? "", children: [
                action(NSLocalizedString("For 10 Minutes", comment: ""), "timer", { UserDefaults.shared.pauseSaving(until: Date().addingTimeInterval(UserDefaults.shortPause)) }),
                action(NSLocalizedString("Until I Resume", comment: ""), "pause", { UserDefaults.shared.pauseSaving(until: .distantFuture) })
            ])
        }

        return button
    }

    func symbolName(for collection: HistoryCollection) -> String
    {
        switch collection
        {
        case .history: return "tray.full"
        case .favorites: return "star"
        case .trash: return "trash"
        case .expired: return "clock.arrow.circlepath"
        case .list(let objectID):
            let list = try? DatabaseManager.shared.persistentContainer.viewContext.existingObject(with: objectID) as? ClippingList
            return list?.symbolName ?? "list.bullet.rectangle"
        }
    }

    /// Ways to add clippings, and to work with several.
    func makeWriteMenu(includesLists: Bool = false) -> UIMenu
    {
        // Worked out as the menu opens, because copies can stop being collected from the note or the keyboard.
        UIMenu(options: .displayInline, children: [UIDeferredMenuElement.uncached { [weak self] in $0(self?.makeWriteActions(includesLists: includesLists) ?? []) }])
    }

    private func makeWriteActions(includesLists: Bool) -> [UIMenuElement]
    {
        let isCollecting = PasteStack.current.isCollecting
        var actions = [
            UIAction(title: NSLocalizedString("New Clipping…", comment: ""), image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in self?.presentNewClipping() },
            UIAction(title: NSLocalizedString("Select Clippings", comment: ""), image: UIImage(systemName: "checkmark.circle"), attributes: self.collection.isForRecovery ? .disabled : []) { [weak self] _ in self?.setSelecting(true) },
            UIAction(title: NSLocalizedString("Collect Copies in Order", comment: ""), subtitle: NSLocalizedString("Then paste them one by one.", comment: ""), image: UIImage(systemName: "square.stack.3d.up"), state: isCollecting ? .on : .off) { [weak self] _ in
                PasteStack.setCollecting(!isCollecting)
                Haptics.selection()
                self?.updateNavigationItems()
            }
        ]

        if includesLists
        {
            actions += [
                UIAction(title: NSLocalizedString("New List…", comment: ""), image: UIImage(systemName: "list.bullet.rectangle")) { [weak self] _ in self?.presentNewList(adding: nil) },
                UIAction(title: NSLocalizedString("New Smart List…", comment: ""), image: UIImage(systemName: "gearshape")) { [weak self] _ in self?.presentListEditor(for: nil, isSmart: true) }
            ]
        }

        return actions
    }

    func makeCollectionsMenu() -> UIMenu
    {
        let collections: [(collection: HistoryCollection, title: String)] = [
            (.history, NSLocalizedString("All Clippings", comment: "")),
            (.favorites, NSLocalizedString("Favorites", comment: ""))
        ]

        let collectionActions: [UIMenuElement] = collections.map { (collection, title) in
            UIAction(title: title, image: UIImage(systemName: self.symbolName(for: collection)), state: self.collection == collection ? .on : .off) { [weak self] _ in
                self?.select(collection: collection)
            }
        }

        let listsMenu = UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self = self else { return completion([]) }

            var listActions: [UIMenuElement] = self.fetchLists().map { list in
                // Counting a smart list would read every clipping each time the menu opens.
                let count = list.items.filter { $0.trashedDate == nil && !$0.isMarkedForDeletion && !$0.isLocked }.count
                let subtitle = list.isLocked ? NSLocalizedString("Locked", comment: "") : list.isSmart ? NSLocalizedString("Smart List", comment: "") : String.localizedStringWithFormat(NSLocalizedString(count == 1 ? "%d clipping" : "%d clippings", comment: ""), count)
                return UIAction(title: list.name, subtitle: subtitle, image: list.menuImage, state: self.collection == .list(list.objectID) ? .on : .off) { [weak self] _ in
                    self?.select(collection: .list(list.objectID))
                }
            }

            listActions.append(UIAction(title: NSLocalizedString("New List…", comment: ""), image: UIImage(systemName: "plus")) { [weak self] _ in
                self?.presentNewList(adding: nil)
            })

            listActions.append(UIAction(title: NSLocalizedString("New Smart List…", comment: ""), image: UIImage(systemName: "gearshape")) { [weak self] _ in
                self?.presentListEditor(for: nil, isSmart: true)
            })

            completion([UIMenu(title: NSLocalizedString("Lists", comment: ""), options: .displayInline, children: listActions)])
        }

        let expiredAction = UIAction(title: NSLocalizedString("Older Clippings", comment: ""), image: UIImage(systemName: self.symbolName(for: .expired)), state: self.collection == .expired ? .on : .off) { [weak self] _ in
            self?.select(collection: .expired)
        }

        let trashAction = UIAction(title: NSLocalizedString("Trash", comment: ""), image: UIImage(systemName: "trash"), state: self.collection == .trash ? .on : .off) { [weak self] _ in
            self?.select(collection: .trash)
        }

        return UIMenu(title: NSLocalizedString("Collections", comment: ""), children: [
            self.makeWriteMenu(),
            UIMenu(options: .displayInline, children: collectionActions),
            listsMenu,
            UIMenu(options: .displayInline, children: [expiredAction, trashAction])
        ])
    }

    func select(collection: HistoryCollection)
    {
        self.setSelecting(false)

        if collection != self.collection
        {
            Haptics.selection()
        }

        self.collection = collection
        self.navigationItem.title = self.title(for: collection)
        self.updateFetchedResultsController()
        self.collectionView.setContentOffset(CGPoint(x: 0, y: -self.collectionView.adjustedContentInset.top), animated: false)

        if self.isLocked { Task { await ListLock.shared.unlock() } }
    }

    /// Whether the collection is a locked list that hasn't been opened.
    var isLocked: Bool { !ListLock.shared.isUnlocked && self.currentList()?.isLocked == true }

    func title(for collection: HistoryCollection) -> String?
    {
        if self.isColumn, let category = self.category
        {
            return category.title
        }

        switch collection
        {
        case .history: return self.defaultTitle
        case .favorites: return NSLocalizedString("Favorites", comment: "")
        case .trash: return NSLocalizedString("Trash", comment: "")
        case .expired: return NSLocalizedString("Older Clippings", comment: "")
        case .list: return self.currentList()?.name
        }
    }

    func currentList() -> ClippingList?
    {
        guard case .list(let objectID) = self.collection else { return nil }
        return try? DatabaseManager.shared.persistentContainer.viewContext.existingObject(with: objectID) as? ClippingList
    }

    func fetchLists() -> [ClippingList]
    {
        let fetchRequest = ClippingList.fetchRequest()
        fetchRequest.sortDescriptors = [NSSortDescriptor(key: #keyPath(ClippingList.name), ascending: true, selector: #selector(NSString.localizedStandardCompare(_:)))]
        return (try? DatabaseManager.shared.persistentContainer.viewContext.fetch(fetchRequest)) ?? []
    }

    func presentNewList(adding item: PasteboardItem?)
    {
        self.presentListEditor(for: nil, isSmart: false, adding: item)
    }

    /// Makes a list, or changes one.
    func presentListEditor(for list: ClippingList?, isSmart: Bool, adding item: PasteboardItem? = nil)
    {
        let view = EditListView(isNew: list == nil, isSmart: isSmart, onSave: { [weak self] (name, icon, color, rule, isLocked, isShelf) in
            let savedList = list ?? ClippingList(name: name, context: DatabaseManager.shared.persistentContainer.viewContext)
            guard !savedList.isDeleted, savedList.managedObjectContext != nil else { return }

            savedList.name = name
            savedList.icon = icon
            savedList.color = color
            if isSmart { savedList.rule = rule }
            if let item, !item.isGone { item.mutableSetValue(forKey: "lists").add(savedList) }

            let changesLock = (savedList.isLocked != isLocked)
            savedList.isLocked = isLocked
            savedList.isShelf = isShelf && !isLocked

            // Save before showing the list, so the list has the permanent object ID its collection needs.
            // Undo mustn't open a lock.
            self?.saveChanges(canUndo: !changesLock && !isLocked)
            if isLocked { PasteStack.removeMissing(in: DatabaseManager.shared.persistentContainer.viewContext) }
            if changesLock { NotificationCenter.default.post(name: .listLockDidChange, object: nil) }

            if item != nil
            {
                self?.confirm(String(format: NSLocalizedString("Added to %@", comment: ""), name), systemImage: "text.badge.plus")
            }
            else if list == nil
            {
                self?.select(collection: .list(savedList.objectID))
            }
            else
            {
                self?.applySnapshot(animated: true)
                self?.navigationItem.title = name
                self?.updateNavigationItems()
            }
        }, name: list?.name ?? "", icon: list?.icon, color: list?.color, rule: list?.rule ?? ListRule(), isLocked: list?.isLocked ?? false, isShelf: list?.isShelf ?? false)
        self.present(UIHostingController(rootView: view), animated: true)
    }

    func exportCurrentList()
    {
        guard let list = self.currentList(), !list.isLocked else { return }
        let clippings = (self.fetchedResultsController.fetchedObjects ?? []).map(\.objectID)

        Task {
            do
            {
                let url = try await HistoryFiles.export(listID: list.objectID, named: list.name, clippings: clippings)
                let activityViewController = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                activityViewController.completionWithItemsHandler = { (_, _, _, _) in HistoryFiles.deleteExports() }
                activityViewController.popoverPresentationController?.sourceItem = self.navigationItem.leftBarButtonItems?.last
                self.present(activityViewController, animated: true)
            }
            catch
            {
                Diagnostics.shared.log("Failed to export a list: \((error as NSError).domain) \((error as NSError).code)")
                let alertController = UIAlertController(title: NSLocalizedString("Couldn't Export the List", comment: ""), message: error.localizedDescription, preferredStyle: .alert)
                alertController.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: ""), style: .default))
                self.present(alertController, animated: true)
            }
        }
    }

    func deleteCurrentList()
    {
        guard let list = self.currentList() else { return }

        self.confirm(title: String(format: NSLocalizedString("Delete “%@”?", comment: ""), list.name),
                     message: list.isLocked ? NSLocalizedString("The clippings in this list go back to your history, where they aren't locked.", comment: "") : NSLocalizedString("The clippings in this list stay in your history.", comment: ""),
                     actionTitle: NSLocalizedString("Delete List", comment: ""))
        { [weak self] in
            self?.select(collection: .history)

            DatabaseManager.shared.persistentContainer.viewContext.delete(list)
            self?.saveChanges()
            Haptics.warning()
        }
    }

    func confirm(title: String, message: String, actionTitle: String, handler: @escaping () -> Void)
    {
        let alertController = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alertController.addAction(.cancel)
        alertController.addAction(UIAlertAction(title: actionTitle, style: .destructive) { _ in handler() })
        self.present(alertController, animated: true)
    }

    @objc func showSettings(_ sender: UIBarButtonItem)
    {
        self.showSettings(from: sender)
    }

    func showSettings(from sender: UIBarButtonItem, page: SettingsPage? = nil)
    {
        let settingsViewController = SettingsViewController(page: page)
        settingsViewController.onShowSetupGuide = { [weak self] in
            self?.dismiss(animated: true) {
                self?.presentOnboarding()
            }
        }

        // A sheet on iPhone; a popover from the button on iPad.
        settingsViewController.modalPresentationStyle = self.traitCollection.horizontalSizeClass == .regular ? .popover : .pageSheet
        settingsViewController.popoverPresentationController?.sourceItem = sender
        settingsViewController.preferredContentSize = CGSize(width: 400, height: 640)
        settingsViewController.sheetPresentationController?.prefersGrabberVisible = true
        self.present(settingsViewController, animated: true)
    }

    func showShortcutSetup()
    {
        let setupViewController = ShortcutSetupViewController()
        setupViewController.modalPresentationStyle = .pageSheet
        setupViewController.sheetPresentationController?.prefersGrabberVisible = true
        self.present(setupViewController, animated: true)
    }
}

// MARK: - Item actions

extension HistoryViewController
{
    func saveChanges(canUndo: Bool = true)
    {
        do
        {
            try DatabaseManager.shared.saveViewContext(canUndo: canUndo)
        }
        catch
        {
            print("Failed to save view context.", error)

            let alertController = UIAlertController(title: NSLocalizedString("Couldn't Save Changes", comment: ""), message: error.localizedDescription, preferredStyle: .alert)
            alertController.addAction(.ok)
            self.present(alertController, animated: true)
        }
    }

    func copy(_ item: PasteboardItem)
    {
        UIPasteboard.general.copy(item)
        self.confirm(NSLocalizedString("Copied", comment: ""))
    }

    func moveToTrash(_ item: PasteboardItem)
    {
        item.trashedDate = Date()
        self.saveChanges()

        self.confirmTrash(in: self.view) { [weak self] in
            item.trashedDate = nil
            self?.saveChanges()
            if self?.isColumn == true { self?.choose(item) }
        }
    }

    func restore(_ item: PasteboardItem)
    {
        item.restore()
        self.saveChanges()
        self.confirm(NSLocalizedString("Restored", comment: ""), systemImage: "arrow.uturn.backward.circle.fill")
    }

    func confirmDeletion(of item: PasteboardItem)
    {
        let alertController = UIAlertController(title: NSLocalizedString("Delete Permanently?", comment: ""), message: NSLocalizedString("You can't undo this.", comment: ""), preferredStyle: .alert)
        alertController.addAction(.cancel)
        alertController.addAction(UIAlertAction(title: NSLocalizedString("Delete", comment: ""), style: .destructive) { [weak self] _ in
            self?.deletePermanently([item])
        })
        self.present(alertController, animated: true)
    }

    func deletePermanently(_ items: [PasteboardItem])
    {
        // Marked items are removed by purge(), which runs the same deletion as the history limit.
        DatabaseManager.shared.markForDeletion(items, in: DatabaseManager.shared.persistentContainer.viewContext)
        self.saveChanges(canUndo: false)
        DatabaseManager.shared.purge()
        Haptics.warning()
    }

    func toggleFavorite(_ item: PasteboardItem)
    {
        item.isFavorite.toggle()
        self.saveChanges()
        Haptics.selection()
    }

    func togglePin(_ item: PasteboardItem)
    {
        item.isPinned.toggle()
        self.saveChanges()
        Haptics.selection()
    }

    func toggleMembership(of item: PasteboardItem, in list: ClippingList)
    {
        if item.lists.contains(list)
        {
            item.mutableSetValue(forKey: "lists").remove(list)
        }
        else
        {
            item.mutableSetValue(forKey: "lists").add(list)
        }

        self.saveMembership(in: list)
        Haptics.selection()
    }

    /// Undo would take a clipping back out of a locked list, so there it isn't offered.
    func saveMembership(in list: ClippingList)
    {
        self.saveChanges(canUndo: !list.isLocked)
        if list.isLocked { PasteStack.removeMissing(in: DatabaseManager.shared.persistentContainer.viewContext) }
    }

    func makeAddToListMenu(for item: PasteboardItem) -> UIMenu
    {
        var actions: [UIMenuElement] = self.fetchLists().filter { !$0.isSmart }.map { list in
            UIAction(title: list.name, image: list.menuImage, state: item.lists.contains(list) ? .on : .off) { [weak self] _ in
                self?.toggleMembership(of: item, in: list)
            }
        }

        actions.append(UIAction(title: NSLocalizedString("New List…", comment: ""), image: UIImage(systemName: "plus")) { [weak self] _ in
            self?.presentNewList(adding: item)
        })

        return UIMenu(title: NSLocalizedString("Add to List", comment: ""), image: UIImage(systemName: "text.badge.plus"), children: actions)
    }

    /// Corrects a smart category. A clipping sorted by hand is never sorted again.
    func makeCategoryMenu(for item: PasteboardItem) -> UIMenu
    {
        func action(_ category: SmartCategory?) -> UIAction
        {
            UIAction(title: category?.title ?? NSLocalizedString("None", comment: ""),
                     image: category.flatMap { UIImage(systemName: $0.symbolName) },
                     state: item.category == category ? .on : .off) { [weak self] _ in
                item.category = category
                self?.saveChanges()
                Haptics.selection()
            }
        }

        return UIMenu(title: NSLocalizedString("Category", comment: ""), image: UIImage(systemName: "square.grid.2x2"), children: SmartCategory.allCases.map(action) + [action(nil)])
    }

    func makeMenuElements(for item: PasteboardItem, sourceView: UIView?) -> [UIMenuElement]
    {
        if self.collection.isForRecovery
        {
            return [
                UIAction(title: NSLocalizedString("Restore", comment: ""), image: UIImage(systemName: "arrow.uturn.backward")) { [weak self] _ in
                    self?.restore(item)
                },
                UIAction(title: NSLocalizedString("Copy", comment: ""), image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
                    self?.copy(item)
                },
                UIAction(title: NSLocalizedString("Delete Permanently", comment: ""), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                    self?.confirmDeletion(of: item)
                }
            ]
        }

        var copyActions: [UIMenuElement] = [
            UIAction(title: NSLocalizedString("Copy", comment: ""), image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
                self?.copy(item)
            }
        ]

        if let copyAsMenu = item.makeCopyAsMenu(onCopy: { [weak self] in self?.confirm() })
        {
            copyActions.append(copyAsMenu)
        }

        if let text = item.recognizedText, item.hasRecognizedText
        {
            copyActions.append(UIAction(title: NSLocalizedString("Copy Text from Image", comment: ""), image: UIImage(systemName: "text.viewfinder")) { [weak self] _ in
                UIPasteboard.general.copyResult(text)
                self?.confirm(NSLocalizedString("Text Copied", comment: ""))
            })
        }

        copyActions.append(UIAction(title: NSLocalizedString("Share…", comment: ""), image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
            self?.share([item], from: sourceView)
        })

        let favoriteAction = UIAction(title: item.isFavorite ? NSLocalizedString("Remove from Favorites", comment: "") : NSLocalizedString("Add to Favorites", comment: ""),
                                      image: UIImage(systemName: item.isFavorite ? "star.slash" : "star")) { [weak self] _ in
            self?.toggleFavorite(item)
        }

        let pinAction = UIAction(title: item.isPinned ? NSLocalizedString("Unpin", comment: "") : NSLocalizedString("Pin to Top", comment: ""),
                                 image: UIImage(systemName: item.isPinned ? "pin.slash" : "pin")) { [weak self] _ in
            self?.togglePin(item)
        }

        let editAction = UIAction(title: NSLocalizedString("Edit…", comment: ""), image: UIImage(systemName: "pencil")) { [weak self] _ in
            self?.presentEditor(for: item)
        }

        let selectAction = UIAction(title: NSLocalizedString("Select", comment: ""), image: UIImage(systemName: "checkmark.circle")) { [weak self] _ in
            self?.setSelecting(true, choosing: item)
        }

        let stackAction = UIAction(title: NSLocalizedString("Add to Paste Stack", comment: ""), image: UIImage(systemName: "square.stack.3d.up"), attributes: item.isLocked ? .disabled : []) { [weak self] _ in
            PasteStack.insert(item)
            self?.confirm(NSLocalizedString("Added to Paste Stack", comment: ""), systemImage: "square.stack.3d.up.fill")
        }

        var organizeActions: [UIMenuElement] = [editAction, favoriteAction, pinAction, self.makeAddToListMenu(for: item)]

        if UserDefaults.shared.usesSmartCategories
        {
            organizeActions.append(self.makeCategoryMenu(for: item))
        }

        if let list = self.currentList(), !list.isSmart
        {
            organizeActions.append(UIAction(title: String(format: NSLocalizedString("Remove from “%@”", comment: ""), list.name), image: UIImage(systemName: "minus.circle")) { [weak self] _ in
                item.mutableSetValue(forKey: "lists").remove(list)
                self?.saveChanges()
            })
        }

        let trashAction = UIAction(title: NSLocalizedString("Move to Trash", comment: ""), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
            self?.moveToTrash(item)
        }

        return [
            UIMenu(options: .displayInline, children: copyActions),
            UIMenu(options: .displayInline, children: organizeActions),
            UIMenu(options: .displayInline, children: [selectAction, stackAction]),
            trashAction
        ]
    }

    func accessibilityActions(for item: PasteboardItem) -> [UIAccessibilityCustomAction]
    {
        if self.collection.isForRecovery
        {
            return [
                UIAccessibilityCustomAction(name: NSLocalizedString("Restore", comment: ""), image: UIImage(systemName: "arrow.uturn.backward")) { [weak self] _ in
                    self?.restore(item)
                    return true
                },
                UIAccessibilityCustomAction(name: NSLocalizedString("Delete Permanently", comment: ""), image: UIImage(systemName: "trash")) { [weak self] _ in
                    self?.confirmDeletion(of: item)
                    return true
                }
            ]
        }

        return [
            UIAccessibilityCustomAction(name: NSLocalizedString("Copy", comment: ""), image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
                self?.copy(item)
                return true
            },
            UIAccessibilityCustomAction(name: item.isFavorite ? NSLocalizedString("Remove from Favorites", comment: "") : NSLocalizedString("Add to Favorites", comment: ""), image: UIImage(systemName: "star")) { [weak self] _ in
                self?.toggleFavorite(item)
                return true
            },
            UIAccessibilityCustomAction(name: item.isPinned ? NSLocalizedString("Unpin", comment: "") : NSLocalizedString("Pin to Top", comment: ""), image: UIImage(systemName: "pin")) { [weak self] _ in
                self?.togglePin(item)
                return true
            },
            UIAccessibilityCustomAction(name: NSLocalizedString("Move to Trash", comment: ""), image: UIImage(systemName: "trash")) { [weak self] _ in
                self?.moveToTrash(item)
                return true
            }
        ]
    }

    func leadingSwipeActions(for indexPath: IndexPath) -> UISwipeActionsConfiguration?
    {
        guard !self.collection.isForRecovery, let item = self.item(at: indexPath) else { return nil }

        let copyAction = UIContextualAction(style: .normal, title: NSLocalizedString("Copy", comment: "")) { [weak self] _, _, completion in
            self?.copy(item)
            completion(true)
        }
        copyAction.image = UIImage(systemName: "doc.on.doc")
        copyAction.backgroundColor = .systemBlue

        let configuration = UISwipeActionsConfiguration(actions: [copyAction])
        configuration.performsFirstActionWithFullSwipe = true
        return configuration
    }

    func trailingSwipeActions(for indexPath: IndexPath) -> UISwipeActionsConfiguration?
    {
        guard let item = self.item(at: indexPath) else { return nil }

        if self.collection.isForRecovery
        {
            let restoreAction = UIContextualAction(style: .normal, title: NSLocalizedString("Restore", comment: "")) { [weak self] _, _, completion in
                self?.restore(item)
                completion(true)
            }
            restoreAction.image = UIImage(systemName: "arrow.uturn.backward")
            restoreAction.backgroundColor = .systemGreen

            let deleteAction = UIContextualAction(style: .destructive, title: NSLocalizedString("Delete", comment: "")) { [weak self] _, _, completion in
                self?.confirmDeletion(of: item)
                completion(false)
            }
            deleteAction.image = UIImage(systemName: "trash")

            return UISwipeActionsConfiguration(actions: [deleteAction, restoreAction])
        }

        let trashAction = UIContextualAction(style: .destructive, title: NSLocalizedString("Trash", comment: "")) { [weak self] _, _, completion in
            self?.moveToTrash(item)
            completion(true)
        }
        trashAction.image = UIImage(systemName: "trash")

        let pinAction = UIContextualAction(style: .normal, title: item.isPinned ? NSLocalizedString("Unpin", comment: "") : NSLocalizedString("Pin", comment: "")) { [weak self] _, _, completion in
            self?.togglePin(item)
            completion(true)
        }
        pinAction.image = UIImage(systemName: item.isPinned ? "pin.slash.fill" : "pin.fill")
        pinAction.backgroundColor = .systemOrange

        let favoriteAction = UIContextualAction(style: .normal, title: item.isFavorite ? NSLocalizedString("Unfavorite", comment: "") : NSLocalizedString("Favorite", comment: "")) { [weak self] _, _, completion in
            self?.toggleFavorite(item)
            completion(true)
        }
        favoriteAction.image = UIImage(systemName: item.isFavorite ? "star.slash.fill" : "star.fill")
        favoriteAction.backgroundColor = .systemYellow

        return UISwipeActionsConfiguration(actions: [trashAction, pinAction, favoriteAction])
    }

    @objc func emptyTrashTapped(_ sender: UIBarButtonItem)
    {
        let items = self.fetchedResultsController.fetchedObjects ?? []
        guard !items.isEmpty else { return }

        let isTrash = self.collection == .trash
        let alertController = UIAlertController(title: isTrash ? NSLocalizedString("Empty Trash?", comment: "") : NSLocalizedString("Delete All Older Clippings?", comment: ""),
                                                message: String.localizedStringWithFormat(NSLocalizedString(items.count == 1 ? "%d clipping will be deleted permanently. You can't undo this." : "%d clippings will be deleted permanently. You can't undo this.", comment: ""), items.count),
                                                preferredStyle: .actionSheet)
        alertController.addAction(.cancel)
        alertController.addAction(UIAlertAction(title: isTrash ? NSLocalizedString("Empty Trash", comment: "") : NSLocalizedString("Delete All", comment: ""), style: .destructive) { [weak self] _ in
            self?.deletePermanently(items)
        })
        alertController.popoverPresentationController?.sourceItem = sender
        self.present(alertController, animated: true)
    }

    @objc func didEnterBackground(_ notification: Notification)
    {
        // Save any pending changes to disk.
        self.saveChanges()

        self.undoManager?.removeAllActions()

        self.stopUpdating()
    }

    @objc func willEnterForeground(_ notification: Notification)
    {
        self.startUpdating()

        // A sign-in code may have come due meanwhile.
        self.applySnapshot(animated: false, reconfiguresAll: true)

        // The widget can pause saving too.
        self.updateNavigationItems()
    }

    @objc func listLockDidChange(_ notification: Notification)
    {
        if self.isLocked { self.setSelecting(false) }
        self.undoManager?.removeAllActions()
        self.updateFetchedResultsController()
        SpotlightIndexer.shared.update()
    }

    @objc func backgroundSavingDidChange(_ notification: Notification)
    {
        // New buttons close an open menu, so they only change along with the pause.
        guard UserDefaults.shared.savingPauseEndDate == self.shownPauseEndDate else { return self.updateNavigationItems() }
        self.updateBackgroundSavingStatus()
    }

    @objc func settingsDidChange(_ notification: Notification)
    {
        // With smart categories off, nothing would show that one still filters the history.
        if self.category != nil, !UserDefaults.shared.usesSmartCategories
        {
            self.category = nil
            self.navigationItem.title = self.title(for: self.collection)
            self.onFilterChange?()
        }

        self.applySnapshot(animated: false, reconfiguresAll: true)
    }

    @IBAction func unwindToHistoryViewController(_ segue: UIStoryboardSegue)
    {
    }
}

// MARK: - UICollectionViewDelegate

extension HistoryViewController: UICollectionViewDelegate
{
    func collectionView(_ collectionView: UICollectionView, shouldBeginMultipleSelectionInteractionAt indexPath: IndexPath) -> Bool
    {
        return !self.collection.isForRecovery
    }

    func collectionView(_ collectionView: UICollectionView, didBeginMultipleSelectionInteractionAt indexPath: IndexPath)
    {
        self.setSelecting(true)
    }

    func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath)
    {
        if collectionView.isEditing { self.didChangeChosenItems() }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath)
    {
        guard !collectionView.isEditing else { return self.didChangeChosenItems() }

        if self.isColumn
        {
            guard let item = self.item(at: indexPath) else { return }
            self.choose(item)
            return
        }

        collectionView.deselectItem(at: indexPath, animated: true)

        guard let item = self.item(at: indexPath) else { return }

        let detailViewController = ClippingDetailViewController(pasteboardItem: item)
        self.navigationController?.pushViewController(detailViewController, animated: true)
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration?
    {
        guard indexPaths.count == 1, let indexPath = indexPaths.first, let item = self.item(at: indexPath) else { return nil }

        let sourceView = collectionView.cellForItem(at: indexPath)

        return UIContextMenuConfiguration(identifier: item.objectID, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            return UIMenu(children: self.makeMenuElements(for: item, sourceView: sourceView))
        }
    }
}

extension HistoryViewController: NSFetchedResultsControllerDelegate
{
    func controller(_ controller: NSFetchedResultsController<NSFetchRequestResult>, didChange anObject: Any, at indexPath: IndexPath?, for type: NSFetchedResultsChangeType, newIndexPath: IndexPath?)
    {
        guard let objectID = (anObject as? NSManagedObject)?.objectID else { return }
        self.changedObjectIDs.insert(objectID)
        if self.searchTexts[objectID] != nil || self.isLoadingSearchTexts { self.staleSearchTexts.insert(objectID) }
    }

    func controllerDidChangeContent(_ controller: NSFetchedResultsController<NSFetchRequestResult>)
    {
        self.applySnapshot(animated: true)
        SmartCategorizer.shared.run()
        SpotlightIndexer.shared.update()

        // One of its clippings may have gone.
        if PasteStack.current.isActive { self.updateBackgroundSavingStatus() }

        if self.collection.isForRecovery
        {
            self.updateNavigationItems()
        }
    }
}

extension HistoryViewController: UISearchResultsUpdating
{
    func updateSearchResults(for searchController: UISearchController)
    {
        let searchBar = searchController.searchBar
        self.searchText = searchBar.text
        self.searchTokens = searchBar.searchTextField.tokens.compactMap { $0.representedObject as? SearchToken }

        self.searchSuggestions = searchController.isActive ? SearchToken.suggestions(for: searchBar.text ?? "", excluding: self.searchTokens) : []
        self.applySnapshot(animated: false)
        self.refreshFilterBar()
    }

    /// Puts a suggestion in the search field, in place of the words that brought it up.
    func addSearchToken(_ token: SearchToken)
    {
        guard let searchController = self.navigationItem.searchController else { return }

        let textField = searchController.searchBar.searchTextField
        let searchToken = UISearchToken(icon: UIImage(systemName: token.symbolName), text: token.title)
        searchToken.representedObject = token

        let text = token.removed(from: textField.text ?? "")
        textField.tokens = textField.tokens.filter { ($0.representedObject as? SearchToken).map(token.replaces) != true } + [searchToken]
        searchController.searchBar.text = text
        Haptics.selection()
        self.updateSearchResults(for: searchController)
    }
}

private extension HistoryViewController
{
    func presentOnboardingIfNeeded()
    {
        guard !UserDefaults.shared.hasCompletedOnboarding, self.presentedViewController == nil else { return }
        self.presentOnboarding()
    }

    func presentOnboarding()
    {
        let onboardingViewController = OnboardingViewController()
        onboardingViewController.isModalInPresentation = !UserDefaults.shared.hasCompletedOnboarding
        onboardingViewController.onFinish = { [weak self] in
            UserDefaults.shared.hasCompletedOnboarding = true
            self?.dismiss(animated: true)
        }

        self.present(onboardingViewController, animated: true)
    }
}

#if DEBUG
// MARK: - Demo screens

private extension HistoryViewController
{
    /// Opens the screen named by the -ClipboardDemoScreen launch argument, for simulator screenshots.
    /// Values: grid, grid-favorites, favorites, trash, expired, list, filter-code, search, detail-text, detail-image,
    /// detail-images, detail-document, detail-link, detail-code, detail-color, select, edit, new, stack, settings, shortcut, onboarding, diagnostics, category, keyboard.
    func showDemoScreenIfRequested()
    {
        guard let screen = UserDefaults.standard.string(forKey: "ClipboardDemoScreen"), !self.hasShownDemoScreen else { return }
        self.hasShownDemoScreen = true

        // Give the seeded clippings a moment to arrive from the background context.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            // Every run starts from the list, whatever layout the last run left behind.
            if !screen.hasPrefix("grid") { self.setLayoutMode(.list) }
            self.showDemoScreen(screen)
        }
    }

    var hasShownDemoScreen: Bool {
        get { objc_getAssociatedObject(self, &demoScreenKey) as? Bool ?? false }
        set { objc_setAssociatedObject(self, &demoScreenKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }

    func showDemoScreen(_ screen: String)
    {
        let items = self.fetchedResultsController.fetchedObjects ?? []

        func showDetail(where predicate: (PasteboardItem) -> Bool)
        {
            guard let item = items.first(where: predicate) else { return }

            if self.isColumn { return self.choose(item) }
            self.navigationController?.pushViewController(ClippingDetailViewController(pasteboardItem: item), animated: false)
        }

        switch screen
        {
        case "favorites": self.select(collection: .favorites)
        case "trash": self.select(collection: .trash)
        case "list":
            if let list = self.fetchLists().first(where: { $0.name == "Snippets" }) { self.select(collection: .list(list.objectID)) }
        case "filter-code": self.setContentFilter(.code)
        case "filter-documents": self.setContentFilter(.document)
        case "how-it-works": self.showHowItWorks()
        case "filters": self.present(UIHostingController(rootView: NavigationStack { CustomFiltersView() }), animated: true)
        case "smart-list": self.presentListEditor(for: nil, isSmart: true)
        case "grid": self.setLayoutMode(.grid)
        case "grid-favorites":
            self.setLayoutMode(.grid)
            self.select(collection: .favorites)
        case "search":
            self.navigationItem.searchController?.isActive = true
            self.navigationItem.searchController?.searchBar.text = UserDefaults.standard.string(forKey: "ClipboardDemoSearch") ?? "brown"
        case "detail-text": showDetail { $0.contentText?.hasPrefix("Here's") == true }
        case "detail-image": showDetail { $0.preferredRepresentation?.type == .image }
        case "detail-screenshot": showDetail { $0.hasRecognizedText }
        case "detail-link": showDetail { $0.linkURL != nil }
        case "detail-code": showDetail { $0.contentText?.hasPrefix("func") == true }
        case "detail-document": showDetail { $0.preferredRepresentation?.type == .document }
        case "detail-color": showDetail { $0.color != nil }
        case "select":
            self.setSelecting(true, choosing: items.first)
            if items.count > 1, let indexPath = self.dataSource.indexPath(for: items[1].objectID)
            {
                self.collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
                self.didChangeChosenItems()
            }
        case "edit": self.presentEditor(for: items.first { $0.isTextEditable })
        case "new": self.presentNewClipping()
        case "stack": PasteStack.load(Array(items.prefix(3)))
        case "stack-items":
            PasteStack.load(Array(items.prefix(5)))
            self.present(UIHostingController(rootView: PasteStackView()), animated: true)
        case "locked-list":
            let list = self.fetchLists().first { !$0.isSmart }
            list?.isLocked = true
            self.saveChanges(canUndo: false)
            if let list { self.select(collection: .list(list.objectID)) }
        case "shelf":
            let list = self.fetchLists().first { !$0.isSmart }
            list?.isShelf = true
            self.saveChanges(canUndo: false)
            if let list { self.select(collection: .list(list.objectID)) }
        case "new-list": self.presentNewList(adding: nil)
        case "detail-images": showDetail { $0.files.count > 1 }
        case "expired":
            items.suffix(3).forEach { $0.setValue(Date(), forKey: #keyPath(PasteboardItem.expiredDate)) }
            try? self.fetchedResultsController.managedObjectContext.save()
            self.select(collection: .expired)
        case "settings": self.showSettings(self.navigationItem.rightBarButtonItems![0])
        case "shortcut": self.showShortcutSetup()
        case "onboarding": self.presentOnboarding()
        case "diagnostics":
            let hostingController = ReservedRegionHostingController(rootView: NavigationStack { DiagnosticsView() })
            self.present(hostingController, animated: false)
        case "category":
            guard let category = self.availableCategories.first else { return }
            if self.isColumn { (self.splitViewController as? LibrarySplitViewController)?.select(.category(category)) }
            else { self.toggleCategory(category) }
        case "keyboard":
            let keyboard = Keyboard(inputViewController: nil, needsInputModeSwitchKey: true)
                .environment(\.managedObjectContext, DatabaseManager.shared.persistentContainer.viewContext)
            let hostingController = UIHostingController(rootView: keyboard)
            hostingController.view.backgroundColor = .systemGray5 // About the color of a keyboard.
            hostingController.sheetPresentationController?.detents = [.medium()]
            self.present(hostingController, animated: false)
        default:
            // settings-saving, settings-iCloud and so on.
            guard let page = SettingsPage(rawValue: screen.replacingOccurrences(of: "settings-", with: "")) else { return }
            self.showSettings(from: self.navigationItem.rightBarButtonItems![0], page: page)
        }
    }
}

private var demoScreenKey = 0
#endif
