//
//  HistoryLayoutTests.swift
//  ClipboardKitTests
//

import UIKit
import XCTest

/// On a closed iPhone Duo the whole history could be dragged sideways, off the left edge of the screen.
@MainActor
final class HistoryLayoutTests: XCTestCase
{
    /// Stands in for a screen with a column of controls along one side.
    private final class CollectionView: UICollectionView
    {
        var column = UIEdgeInsets.zero { didSet { self.safeAreaInsetsDidChange(); self.collectionViewLayout.invalidateLayout() } }
        override var safeAreaInsets: UIEdgeInsets { self.column }
    }

    func testContentIsNeverWiderThanWhatShows()
    {
        // Closed with the column on each side, open, then closed again while scrolled.
        let screens: [(width: CGFloat, column: UIEdgeInsets)] = [
            (466, UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 92)),
            (466, UIEdgeInsets(top: 0, left: 92, bottom: 34, right: 0)),
            (948, UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0)),
            (466, UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 92)),
        ]

        for layout in HistoryLayout.allCases
        {
            let collectionView = CollectionView(frame: .zero, collectionViewLayout: layout.makeCollectionViewLayout())
            collectionView.register(UICollectionViewListCell.self, forCellWithReuseIdentifier: "Cell")
            collectionView.register(UICollectionViewListCell.self, forSupplementaryViewOfKind: HistoryLayout.filterBarKind, withReuseIdentifier: "Header")
            collectionView.dataSource = self.items

            for screen in screens
            {
                collectionView.frame = CGRect(x: 0, y: 0, width: screen.width, height: 678)
                collectionView.column = screen.column
                collectionView.layoutIfNeeded()

                let insets = collectionView.adjustedContentInset
                XCTAssertGreaterThan(collectionView.contentSize.height, 678, "\(layout)")
                XCTAssertLessThanOrEqual(collectionView.contentSize.width, screen.width - insets.left - insets.right, "\(layout)")
                XCTAssertEqual(collectionView.contentOffset.x, 0, "\(layout)")

                // Cards and the filter bar stay clear of the column. A row can run under it, since a list insets what's inside.
                let clear = (screen.column.left ... screen.width - screen.column.right)
                for attributes in collectionView.collectionViewLayout.layoutAttributesForElements(in: collectionView.bounds) ?? []
                {
                    guard attributes.representedElementKind == HistoryLayout.filterBarKind || (layout == .grid && attributes.representedElementCategory == .cell) else { continue }
                    XCTAssertGreaterThanOrEqual(attributes.frame.minX, clear.lowerBound, "\(layout) \(attributes)")
                    XCTAssertLessThanOrEqual(attributes.frame.maxX, clear.upperBound, "\(layout) \(attributes)")
                }

                collectionView.contentOffset.y = 400
            }
        }
    }

    private let items = Items()

    private final class Items: NSObject, UICollectionViewDataSource
    {
        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { 60 }

        func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell
        {
            return collectionView.dequeueReusableCell(withReuseIdentifier: "Cell", for: indexPath)
        }

        func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String, at indexPath: IndexPath) -> UICollectionReusableView
        {
            return collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: "Header", for: indexPath)
        }
    }
}
