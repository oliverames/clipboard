//
//  ClippingDetailViewController.swift
//  Clipboard
//
//  One clipping, full size, with its metadata, in the spirit of Pastebot's detail window.
//  Copy leads the bottom toolbar; favorite and pin toggle from the navigation bar.
//

import UIKit
import SwiftUI
import QuickLook
import VisionKit
import Combine
import CoreData

import ClipboardKit

class ClippingDetailViewController: UIViewController
{
    let pasteboardItem: PasteboardItem

    /// Called after Undo brings the clipping back from the Trash.
    var onUndoTrash: ((PasteboardItem) -> Void)?

    /// What the bar buttons show now.
    private var barState: [Bool]?
    private var changeObservation: AnyCancellable?

    init(pasteboardItem: PasteboardItem)
    {
        self.pasteboardItem = pasteboardItem
        super.init(nibName: nil, bundle: nil)

        self.hidesBottomBarWhenPushed = true
    }

    required init?(coder: NSCoder)
    {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad()
    {
        super.viewDidLoad()

        self.view.backgroundColor = .systemGroupedBackground
        self.navigationItem.largeTitleDisplayMode = .never

        // The SwiftUI content is a child, so the hosting controller doesn't take over this screen's UIKit toolbar.
        let hostingController = ReservedRegionHostingController(rootView: ClippingDetailView(item: self.pasteboardItem))
        hostingController.view.backgroundColor = .clear
        self.addChild(hostingController)
        hostingController.view.frame = self.view.bounds
        hostingController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        self.view.addSubview(hostingController.view)
        hostingController.didMove(toParent: self)

        self.updateBarItems()

        // The list beside this screen can change the clipping too.
        self.changeObservation = NotificationCenter.default.publisher(for: .NSManagedObjectContextObjectsDidChange, object: self.pasteboardItem.managedObjectContext)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateBarItems() }
    }

    override func viewWillAppear(_ animated: Bool)
    {
        super.viewWillAppear(animated)
        self.navigationController?.setToolbarHidden(false, animated: animated)
    }

    override func viewWillDisappear(_ animated: Bool)
    {
        super.viewWillDisappear(animated)
        self.navigationController?.setToolbarHidden(true, animated: animated)
    }
}

private extension ClippingDetailViewController
{
    /// Whether the clipping is in the Trash or past the history limit.
    var isTrashed: Bool { self.pasteboardItem.trashedDate != nil || self.pasteboardItem.expiredDate != nil }

    func updateBarItems()
    {
        let item = self.pasteboardItem
        guard !item.isGone else
        {
            // A sign-in code deletes itself, even while it's on screen.
            if self.navigationController?.topViewController === self { self.navigationController?.popViewController(animated: true) }
            return
        }

        // Replacing the buttons closes an open menu, so only do it for a reason.
        let barState = [item.isFavorite, item.isPinned, self.isTrashed, item.hasRecognizedText]
        guard barState != self.barState else { return }
        self.barState = barState

        // Every item has a title: it shows in the overflow menu when the bar runs out of room, as on iPhone Duo.
        if self.isTrashed
        {
            self.navigationItem.rightBarButtonItems = []
        }
        else
        {
            let favoriteButton = UIBarButtonItem(title: item.isFavorite ? NSLocalizedString("Remove from Favorites", comment: "") : NSLocalizedString("Add to Favorites", comment: ""),
                                                 image: UIImage(systemName: item.isFavorite ? "star.fill" : "star"),
                                                 primaryAction: UIAction { [weak self] _ in self?.toggleFavorite() })
            favoriteButton.tintColor = item.isFavorite ? .systemYellow : nil

            let pinButton = UIBarButtonItem(title: item.isPinned ? NSLocalizedString("Unpin", comment: "") : NSLocalizedString("Pin to Top", comment: ""),
                                            image: UIImage(systemName: item.isPinned ? "pin.fill" : "pin"),
                                            primaryAction: UIAction { [weak self] _ in self?.togglePin() })
            pinButton.tintColor = item.isPinned ? .systemOrange : nil

            self.navigationItem.rightBarButtonItems = [favoriteButton, pinButton]
        }

        // No symbol, so it says Copy. It's what most people open a clipping to do.
        let copyButton = UIBarButtonItem(primaryAction: UIAction(title: NSLocalizedString("Copy", comment: "")) { [weak self] _ in
            self?.copyItem()
        })
        copyButton.style = .prominent
        copyButton.visibilityPriority = .high

        let shareButton = UIBarButtonItem(title: NSLocalizedString("Share", comment: ""), image: UIImage(systemName: "square.and.arrow.up"), target: self, action: #selector(ClippingDetailViewController.shareItem(_:)), menu: nil)

        var items = [UIBarButtonItem]()

        if self.isTrashed
        {
            let restoreButton = UIBarButtonItem(title: NSLocalizedString("Restore", comment: ""), image: UIImage(systemName: "arrow.uturn.backward"), primaryAction: UIAction { [weak self] _ in
                self?.restoreItem()
            })
            items = [restoreButton, .flexibleSpace(), shareButton, copyButton]
        }
        else
        {
            let trashButton = UIBarButtonItem(title: NSLocalizedString("Move to Trash", comment: ""), image: UIImage(systemName: "trash"), primaryAction: UIAction { [weak self] _ in
                self?.trashItem()
            })
            trashButton.visibilityPriority = .low

            items = [trashButton, .flexibleSpace(), shareButton]

            if let copyAsMenu = item.makeCopyAsMenu(onCopy: { [weak self] in self?.confirm() })
            {
                let copyAsButton = UIBarButtonItem(title: NSLocalizedString("Copy As", comment: ""), image: UIImage(systemName: "wand.and.sparkles"), target: nil, action: nil, menu: copyAsMenu)
                items.append(copyAsButton)
            }

            if item.hasRecognizedText
            {
                items.append(UIBarButtonItem(title: NSLocalizedString("Copy Text from Image", comment: ""), image: UIImage(systemName: "text.viewfinder"), primaryAction: UIAction { [weak self] _ in
                    guard let self, let text = self.pasteboardItem.recognizedText else { return }
                    UIPasteboard.general.copyResult(text)
                    self.confirm(NSLocalizedString("Text Copied", comment: ""))
                }))
            }

            items.append(copyButton)
        }

        self.setToolbarItems(items, animated: false)
    }

    func save()
    {
        do
        {
            try DatabaseManager.shared.saveViewContext()
        }
        catch
        {
            let alertController = UIAlertController(title: NSLocalizedString("Couldn't Save Changes", comment: ""), message: error.localizedDescription, preferredStyle: .alert)
            alertController.addAction(.ok)
            self.present(alertController, animated: true)
        }
    }

    func copyItem()
    {
        UIPasteboard.general.copy(self.pasteboardItem)
        self.confirm()
    }

    func toggleFavorite()
    {
        self.pasteboardItem.isFavorite.toggle()
        self.save()
        Haptics.selection()
        self.updateBarItems()
    }

    func togglePin()
    {
        self.pasteboardItem.isPinned.toggle()
        self.save()
        Haptics.selection()
        self.updateBarItems()
    }

    func trashItem()
    {
        let item = self.pasteboardItem
        let onUndoTrash = self.onUndoTrash

        // Saving can replace this screen with the next clipping, so find the host first.
        let hostView = self.navigationController?.view

        item.trashedDate = Date()
        self.save()
        self.confirmTrash(in: hostView) {
            item.trashedDate = nil
            try? DatabaseManager.shared.saveViewContext()
            onUndoTrash?(item)
        }
        self.navigationController?.popViewController(animated: true)
    }

    func restoreItem()
    {
        self.pasteboardItem.restore()
        self.save()
        Haptics.success()
        self.navigationController?.popViewController(animated: true)
    }

    @objc func shareItem(_ sender: UIBarButtonItem)
    {
        Task {
            let activityViewController = UIActivityViewController(activityItems: await self.pasteboardItem.activityItems(), applicationActivities: nil)
            activityViewController.popoverPresentationController?.sourceItem = sender
            self.present(activityViewController, animated: true)
        }
    }
}

// MARK: - Content

struct ClippingDetailView: View
{
    @ObservedObject var item: PasteboardItem
    @ObservedObject private var linkPreviews = LinkPreviewStore.shared

    @Environment(\.dynamicTypeSize)
    private var dynamicTypeSize

    @Environment(\.displayScale)
    private var displayScale

    @ScaledMetric(relativeTo: .title2)
    private var tileSize = 52.0

    @State private var paneHeight = 600.0

    /// SwiftUI lays out all of a Text at once, so very long clippings show their start and say so.
    private static let displayLimit = 20_000

    var body: some View {
        // Its details are gone with it, while this screen is still closing.
        if !self.item.isGone { self.page }
    }

    @ViewBuilder
    private var page: some View {
        let kind = ClippingKind(self.item)

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                self.header(kind: kind)
                self.content(kind: kind)
                self.metadata(kind: kind)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            // Leaves room to scroll the end clear of the message that offers Undo.
            .padding(.bottom, 80)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .onGeometryChange(for: Double.self) { $0.size.height } action: { self.paneHeight = $0 }
    }

    // MARK: Header

    @ViewBuilder
    private func header(kind: ClippingKind) -> some View {
        let layout = self.dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 14))

        layout {
            ClippingTile(kind: kind, icon: self.item.linkURL.flatMap { self.linkPreviews.preview(for: $0)?.icon })
                .frame(width: self.tileSize, height: self.tileSize)

            VStack(alignment: .leading, spacing: 2) {
                Text(self.item.files.count > 1 ? self.item.filesTitle ?? kind.title : kind.title)
                    .font(.title2.bold())

                Text(self.item.date.formatted(date: .complete, time: .shortened))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Content

    @ViewBuilder
    private func content(kind: ClippingKind) -> some View {
        let files = self.item.files

        if self.item.filesTitle != nil
        {
            ClippingFiles(item: self.item, files: files)
        }
        else
        {
            self.mainContent(kind: kind)

            // Images and documents copied along with text.
            let otherFiles = files.filter { $0.itemIndex > 0 }
            if !otherFiles.isEmpty { ClippingFiles(item: self.item, files: otherFiles) }
        }
    }

    @ViewBuilder
    private func mainContent(kind: ClippingKind) -> some View {
        if let file = self.item.preferredRepresentation, let pixelSize = file.imagePixelSize
        {
            // A small image keeps its own size, since stretching blurs it. A tall one leaves room for the details below.
            FullImage(file: file, pixelSize: pixelSize)
                .frame(maxWidth: pixelSize.width / self.displayScale, maxHeight: min(pixelSize.height / self.displayScale, self.paneHeight * 0.6))
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Color(uiColor: .separator).opacity(0.5), lineWidth: 0.5)
                }
                .frame(maxWidth: .infinity)
                .accessibilityLabel(Text("Image"))
        }
        else if let link = self.item.linkURL
        {
            let preview = self.linkPreviews.preview(for: link)

            VStack(alignment: .leading, spacing: 12) {
                if let preview, preview.hasPhoto
                {
                    LinkPhoto(preview: preview)
                        .aspectRatio(1.91, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                if let title = preview?.title
                {
                    Text(title)
                        .font(.headline)
                }

                Text(link.absoluteString)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                Link(destination: link) {
                    Label("Open in Browser", systemImage: "safari")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        else
        {
            VStack(alignment: .leading, spacing: 10) {
                if kind.isCode
                {
                    // Code keeps its line structure; long lines scroll sideways instead of wrapping.
                    ScrollView(.horizontal) {
                        self.text(kind: kind)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .scrollIndicators(.automatic)
                }
                else
                {
                    self.text(kind: kind)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if (self.item.contentText?.count ?? 0) > Self.displayLimit
                {
                    Text("Showing the first 20,000 characters. Copy includes everything.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func text(kind: ClippingKind) -> Text
    {
        if kind == .richText, let attributedText = self.item.preferredRepresentation?.attributedStringValue,
           attributedText.length <= Self.displayLimit,
           var styled = try? AttributedString(attributedText, including: \.uiKit)
        {
            // Keep the clipping's own styling, but in colors that read in both light and dark mode.
            styled.uiKit.foregroundColor = nil
            styled.uiKit.backgroundColor = nil
            return Text(styled).foregroundColor(.primary)
        }

        let text = String((self.item.contentText ?? "").prefix(Self.displayLimit))
        return Text(text).font(kind.isCode ? .callout.monospaced() : .body)
    }

    // MARK: Metadata

    @ViewBuilder
    private func metadata(kind: ClippingKind) -> some View {
        let rows = self.details

        VStack(alignment: .leading, spacing: 12) {
            // A document's card says how large it is.
            if self.item.files.count != 1 || self.item.preferredRepresentation?.type != .document
            {
                Text(self.measurements)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            }

            if !rows.isEmpty
            {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { (index, row) in
                        MetadataRow(title: row.title, value: row.value)

                        if index < rows.count - 1
                        {
                            Divider().padding(.leading, 16)
                        }
                    }
                }
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        }
    }

    /// How large the clipping is, on one quiet line. The header already says what kind it is and when it was copied.
    private var measurements: String
    {
        func size(_ byteCount: Int) -> String { byteCount.formatted(.byteCount(style: .file)) }

        if let text = self.item.contentText
        {
            let words = text.split(whereSeparator: \.isWhitespace).count
            return [
                String(format: NSLocalizedString(text.count == 1 ? "%@ character" : "%@ characters", comment: ""), text.count.formatted()),
                String(format: NSLocalizedString(words == 1 ? "%@ word" : "%@ words", comment: ""), words.formatted()),
                size(text.utf8.count)
            ].joined(separator: " · ")
        }

        let files = self.item.files
        let pixelSize = files.count == 1 ? files.first?.imagePixelSize : nil
        return [
            pixelSize.map { "\(Int($0.width)) × \(Int($0.height))" },
            size(files.reduce(0) { $0 + ($1.dataValue?.count ?? 0) })
        ].compactMap { $0 }.joined(separator: " · ")
    }

    /// How the clipping is filed.
    private var details: [(title: String, value: String)]
    {
        var details = [(title: String, value: String)]()

        if let category = self.item.category
        {
            details.append((NSLocalizedString("Category", comment: ""), category.title))
        }

        if let deletionDate = self.item.scheduledDeletionDate
        {
            details.append((NSLocalizedString("Deleted At", comment: "When the clipping deletes itself"), deletionDate.formatted(date: .omitted, time: .shortened)))
        }

        if !self.item.lists.isEmpty
        {
            let names = self.item.lists.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            details.append((NSLocalizedString("Lists", comment: ""), names.formatted(.list(type: .and))))
        }

        if let expiredDate = self.item.expiredDate, self.item.trashedDate == nil
        {
            details.append((NSLocalizedString("Kept Until", comment: ""), expiredDate.addingTimeInterval(DatabaseManager.recoveryPeriod).formatted(date: .abbreviated, time: .omitted)))
        }

        return details
    }
}

/// A clipping's documents, or its images when there are several. A tap opens one in Quick Look.
private struct ClippingFiles: View
{
    var item: PasteboardItem
    var files: [PasteboardItemRepresentation]

    @State private var previewURLs = [URL]()
    @State private var previewURL: URL?

    @ScaledMetric(relativeTo: .body)
    private var minimumWidth = 140.0

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: self.minimumWidth), spacing: 12)], spacing: 12) {
            ForEach(self.files, id: \.objectID) { file in
                Button { self.preview(file) } label: {
                    if file.type == .document { self.document(file) } else { FileImage(file: file) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(file.documentName ?? file.type.localizedName))
                .accessibilityHint(Text("Opens a preview."))
            }
        }
        .quickLookPreview(self.$previewURL, in: self.previewURLs)
    }

    private func document(_ file: PasteboardItemRepresentation) -> some View
    {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "doc.fill")
                .font(.largeTitle)
                .foregroundStyle(ClippingKind.document.color)

            Text(file.documentName ?? "")
                .font(.subheadline.weight(.semibold))
                .lineLimit(3)

            Text([file.typeName, file.dataValue?.count.formatted(.byteCount(style: .file))].compactMap { $0 }.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contentShape(.rect)
    }

    private func preview(_ file: PasteboardItemRepresentation)
    {
        let index = self.item.files.firstIndex(of: file) ?? 0

        Task {
            let urls = await self.item.writeFiles()
            guard urls.indices.contains(index) else { return }

            self.previewURLs = urls
            self.previewURL = urls[index]
        }
    }
}

/// An image at its own proportions, decoded away from the main thread.
private struct FullImage: View
{
    var file: PasteboardItemRepresentation
    var pixelSize: CGSize

    @State private var image: UIImage?

    var body: some View {
        Color(uiColor: self.image == nil ? .tertiarySystemFill : .clear)
            .aspectRatio(self.pixelSize, contentMode: .fit)
            .overlay {
                if let image = self.image
                {
                    LiveTextImage(image: image)
                }
            }
            .task(id: self.file.objectID) {
                guard let data = self.file.dataValue, let image = UIImage(data: data) else { return }
                self.image = await image.byPreparingForDisplay() ?? image
            }
    }
}

/// An image whose text can be selected, and whose links, phone numbers and codes can be tapped.
private struct LiveTextImage: UIViewRepresentable
{
    var image: UIImage

    func makeUIView(context: Context) -> UIImageView
    {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        imageView.addInteraction(context.coordinator.interaction)
        return imageView
    }

    func updateUIView(_ imageView: UIImageView, context: Context)
    {
        guard imageView.image !== self.image else { return }
        imageView.image = self.image
        context.coordinator.analyze(self.image)
    }

    /// The view fills the space the image's proportions leave it, rather than asking for one point per pixel.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIImageView, context: Context) -> CGSize?
    {
        proposal.replacingUnspecifiedDimensions(by: self.image.size)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor final class Coordinator
    {
        let interaction = ImageAnalysisInteraction()

        private static let analyzer = ImageAnalyzer()
        private var task: Task<Void, Never>?

        func analyze(_ image: UIImage)
        {
            self.task?.cancel()
            self.interaction.analysis = nil
            guard ImageAnalyzer.isSupported else { return }

            self.task = Task { [interaction] in
                let analysis = try? await Self.analyzer.analyze(image, configuration: .init([.text, .machineReadableCode]))
                guard !Task.isCancelled, let analysis else { return }

                interaction.analysis = analysis
                interaction.preferredInteractionTypes = .automatic
            }
        }
    }
}

private struct FileImage: View
{
    var file: PasteboardItemRepresentation

    @State private var image: UIImage?

    var body: some View {
        Color(uiColor: .tertiarySystemFill)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = self.image
                {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(.rect)
            .task(id: self.file.objectID) {
                guard let data = self.file.dataValue else { return }
                self.image = await UIImage(data: data)?.byPreparingThumbnail(ofSize: CGSize(width: 800, height: 800))
            }
    }
}

private struct MetadataRow: View
{
    var title: String
    var value: String

    @Environment(\.dynamicTypeSize)
    private var dynamicTypeSize

    var body: some View {
        Group {
            if self.dynamicTypeSize.isAccessibilitySize
            {
                self.stacked
            }
            else
            {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        self.label
                        Spacer(minLength: 8)
                        self.content
                    }
                    .lineLimit(1)

                    self.stacked
                }
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 2) {
            self.label
            self.content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var label: some View {
        Text(self.title)
            .foregroundStyle(.secondary)
    }

    private var content: some View {
        Text(self.value)
            .textSelection(.enabled)
    }
}
