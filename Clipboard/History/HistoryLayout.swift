//
//  HistoryLayout.swift
//  Clipboard
//

import UIKit

/// How the history lays out clippings.
enum HistoryLayout: String, CaseIterable
{
    case list
    case grid

    static let filterBarKind = "FilterBar"

    private static let defaultsKey = "HistoryLayout"

    static var saved: HistoryLayout {
        get { UserDefaults.standard.string(forKey: self.defaultsKey).flatMap(HistoryLayout.init(rawValue:)) ?? .list }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: self.defaultsKey) }
    }

    /// Rows, cards and the filter bar all stay inside the safe area, so the collection view needs no side insets.
    func makeCollectionViewLayout(leadingSwipeActions: UICollectionLayoutListConfiguration.SwipeActionsConfigurationProvider? = nil,
                                  trailingSwipeActions: UICollectionLayoutListConfiguration.SwipeActionsConfigurationProvider? = nil) -> UICollectionViewLayout
    {
        let headerSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(52))
        let header = NSCollectionLayoutBoundarySupplementaryItem(layoutSize: headerSize, elementKind: Self.filterBarKind, alignment: .top)

        switch self
        {
        case .list:
            return UICollectionViewCompositionalLayout { (sectionIndex, environment) in
                var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
                configuration.showsSeparators = true
                configuration.leadingSwipeActionsConfigurationProvider = leadingSwipeActions
                configuration.trailingSwipeActionsConfigurationProvider = trailingSwipeActions

                let section = NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
                // A list only keeps its rows' content inside the safe area by itself, not the card they're on.
                section.contentInsetsReference = .safeArea
                section.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 16, bottom: 24, trailing: 16)
                section.supplementaryContentInsetsReference = .safeArea
                section.boundarySupplementaryItems = [header]
                return section
            }

        case .grid:
            return UICollectionViewCompositionalLayout { (sectionIndex, environment) in
                let traits = environment.traitCollection
                let width = environment.container.effectiveContentSize.width

                // Cards stay at least 160 points wide, wider as text grows, so a narrow column gets one wide card per row.
                let minimumWidth = UIFontMetrics(forTextStyle: .body).scaledValue(for: 160, compatibleWith: traits)
                let columns = traits.preferredContentSizeCategory.isAccessibilityCategory ? 1 : max(1, Int((width - 32 + 12) / (minimumWidth + 12)))
                let cardHeight = UIFontMetrics(forTextStyle: .subheadline).scaledValue(for: columns == 1 ? 124 : 168, compatibleWith: traits)

                let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0 / CGFloat(columns)), heightDimension: .fractionalHeight(1))
                let item = NSCollectionLayoutItem(layoutSize: itemSize)

                let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(cardHeight))
                let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, repeatingSubitem: item, count: columns)
                group.interItemSpacing = .fixed(12)

                let section = NSCollectionLayoutSection(group: group)
                section.interGroupSpacing = 12
                // The collection view's own margins are zero, so match the list rows and the title.
                section.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 16, bottom: 24, trailing: 16)
                section.contentInsetsReference = .safeArea
                section.supplementaryContentInsetsReference = .safeArea
                section.boundarySupplementaryItems = [header]
                return section
            }
        }
    }
}
