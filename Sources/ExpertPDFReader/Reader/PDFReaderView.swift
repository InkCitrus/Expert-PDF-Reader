import AppKit
import PDFKit
import SwiftUI

/// The workspace of one document tab:
/// the primary `PDFReaderCanvasView` with its page indicator / page overview,
/// the optional Split View comparison pane and the right search dock.
public struct PDFReaderView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var tab: DocumentTabState
    public let isActiveTab: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appAccentColor) private var accent
    @State private var draggedPaneLength: CGFloat?
    private var isDark: Bool { colorScheme == .dark }

    public init(store: AppStore, tab: DocumentTabState, isActiveTab: Bool = true) {
        self.store = store
        self.tab = tab
        self.isActiveTab = isActiveTab
    }

    public var body: some View {
        HStack(spacing: 0) {
            canvasArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityHidden(tab.isPageOverviewVisible)
                .allowsHitTesting(!tab.isPageOverviewVisible)
                // Overlay the live split so opening the grid never re-lays out its panes.
                .overlay {
                    if tab.isPageOverviewVisible {
                        PageOverviewGridView(store: store, tab: tab, isDark: isDark)
                            .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    }
                }
                .clipped()

            PanelWidthReveal(width: tab.isSearchVisible ? SearchResultsPanel.width : 0) { currentWidth in
                if currentWidth > 0.5 {
                    SearchResultsPanel(tab: tab, isDark: isDark)
                        .frame(width: currentWidth, alignment: .leading)
                        .clipped()
                }
            }
            .animation(AppAnimation.reduceMotion ? nil : AppAnimation.sidebarToggle, value: tab.isSearchVisible)
        }
        .animation(AppAnimation.panel, value: tab.isPageOverviewVisible)
        .animation(AppAnimation.panel, value: tab.splitMode)
        .background(store.resolvedPDFTheme(isDark: isDark).documentBackgroundColor(isDarkUI: isDark))
        .sheet(isPresented: Binding(
            get: { isActiveTab && tab.isDocumentInfoPresented },
            set: { tab.isDocumentInfoPresented = $0 }
        )) {
            DocumentInfoSheetView(store: store, tab: tab)
        }
        .task(id: isActiveTab ? tab.documentID : nil) {
            // Restoring background tabs must not compete with the first visible scan for CPU and OCR.
            guard isActiveTab else { return }
            tab.scanPagesIfNeeded()
        }
    }

    // MARK: - Split or Single Canvas Area

    @ViewBuilder
    private var canvasArea: some View {
        if tab.splitMode == .disabled {
            primaryCanvasPane
        } else {
            GeometryReader { geometry in
                splitCanvas(size: geometry.size)
            }
            .onChange(of: tab.splitMode) { _, _ in draggedPaneLength = nil }
        }
    }

    private enum SplitPart: Hashable { case primary, divider, comparison }

    private func splitCanvas(size: CGSize) -> some View {
        let mode = tab.splitMode
        let sideBySide = mode == .vertical
        let layout = sideBySide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        let extent = sideBySide ? size.width : size.height
        let grip = min(8, extent)
        let usable = extent - grip
        let minimum = min(170, usable / 2)
        func bounded(_ length: CGFloat) -> CGFloat {
            min(max(length, minimum), usable - minimum)
        }
        let saved = bounded(usable * (tab.splitDividerFractions[mode] ?? 0.5))
        let first = bounded(draggedPaneLength ?? saved)
        let parts: [SplitPart] = tab.isSplitSwapped ? [.comparison, .divider, .primary] : [.primary, .divider, .comparison]

        return layout {
            ForEach(parts, id: \.self) { part in
                let length = part == .divider ? grip : (part == parts.first ? first : usable - first)
                Group {
                    switch part {
                    case .primary:
                        primaryCanvasPane
                    case .comparison:
                        secondarySplitPane(width: sideBySide ? length : size.width)
                    case .divider:
                        ReaderResizeHandle(axis: sideBySide ? .horizontal : .vertical, length: first, isActive: isActiveTab) { length, ended in
                            if ended {
                                let newLength = bounded(length)
                                if usable > 0, abs(newLength - saved) > 0.5 {
                                    tab.splitDividerFractions[mode] = newLength / usable
                                }
                                draggedPaneLength = nil
                            } else {
                                draggedPaneLength = bounded(length)
                            }
                        }
                        .background(AppPalette.panelBackground(isDark))
                        .overlay {
                            Rectangle()
                                .fill(AppPalette.panelHairline(isDark))
                                .frame(width: sideBySide ? 1 : nil, height: sideBySide ? nil : 1)
                                .allowsHitTesting(false)
                        }
                    }
                }
                .frame(width: sideBySide ? length : size.width, height: sideBySide ? size.height : length)
                .clipped()
            }
        }
    }

    // MARK: - Primary PDF Canvas Pane

    private var primaryCanvasPane: some View {
        PDFReaderCanvasView(
            pdfDocument: tab.pdfDocument,
            isActiveTab: isActiveTab,
            currentPageIndex: $tab.currentPageIndex,
            zoomScale: $tab.zoomScale,
            layoutMode: tab.layoutMode,
            readsRightToLeft: tab.readsRightToLeft,
            isClearMarginsEnabled: tab.isClearMarginsEnabled,
            pdfTheme: store.resolvedPDFTheme(isDark: isDark),
            isDarkUI: isDark,
            accentColor: store.accentColor,
            searchMatches: tab.searchTargetIsSecondary ? [] : tab.searchMatches,
            selectedMatchIndex: tab.selectedMatchIndex,
            pageJumpToken: tab.pageJumpToken,
            pageJumpPoint: tab.pageJumpPoint,
            pageJumpScrollSpot: tab.pageJumpScrollSpot,
            bookmarkPulseToken: tab.bookmarkPulseToken,
            bookmarkPulseTarget: tab.bookmarkPulseTarget,
            highlights: store.highlights(for: tab.documentID),
            defaultHighlightColor: store.defaultHighlightColor,
            highlightRequestToken: tab.highlightSelectionRequestToken,
            zoomCommandToken: tab.zoomCommandToken,
            pendingZoomAction: tab.pendingZoomAction,
            isAutoScaling: tab.isAutoScaling,
            layoutToken: tab.clearMarginsLayoutToken,
            readingSpot: tab.readingSpotBeforeCropChange,
            initialReadingSpot: tab.readingSpot,
            handlesUnfocusedArrowKeys: isActiveTab,
            isInteractive: isActiveTab && (tab.splitMode == .disabled || !tab.isPageOverviewVisible),
            onPaneActivation: tab.splitMode == .disabled ? nil : { tab.activatePane(isSecondary: false) },
            onManualZoom: { tab.syncManualZoom($0, fromSecondaryPane: false) },
            onAutoScalesChange: { autoScales in
                tab.updateAutoScalingFromView(autoScales)
            },
            onStepPage: { delta in
                tab.stepPage(by: delta)
            },
            onReadingLocationChange: { pageIndex, readingLineY in
                tab.readingLocation.update(pageIndex: pageIndex, readingLineY: readingLineY)
            },
            onReadingSpotChange: { spot in
                tab.readingSpot = spot
            },
            onInternalLinkJump: { origin, destPage in
                tab.recordInternalLinkJump(from: origin, to: destPage)
            },
            onToggleBookmarkAtPoint: { pageIndex, point in
                if let existing = store.nearbyBookmark(pageIndex: pageIndex, point: point, tolerance: 60, in: tab.documentID) {
                    store.removeBookmark(id: existing.id, in: tab.documentID, undoManager: tab.undoManager)
                } else {
                    let title = tab.smartBookmarkTitle(at: pageIndex, point: point)
                    let created = store.addBookmark(
                        pageIndex: pageIndex,
                        title: title,
                        point: point,
                        in: tab.documentID,
                        undoManager: tab.undoManager
                    )
                    tab.activeBookmarkID = created.id
                }
            },
            nearbyBookmarkID: { pageIndex, point in
                store.nearbyBookmark(pageIndex: pageIndex, point: point, tolerance: 60, in: tab.documentID)?.id
            },
            onAddHighlights: { drafts, color in
                let created = store.addHighlights(
                    drafts: drafts,
                    color: color,
                    in: tab.documentID,
                    undoManager: tab.undoManager
                )
                tab.activeHighlightID = created.last?.id
            },
            onUpdateHighlightColor: { id, color in
                store.updateHighlightColor(id: id, color: color, in: tab.documentID, undoManager: tab.undoManager)
            },
            onUpdateHighlightNote: { id, note in
                store.updateHighlightNote(id: id, note: note, in: tab.documentID, undoManager: tab.undoManager)
            },
            onSelectHighlight: { id in
                tab.activeHighlightID = id
            },
            displayPageLabel: { pageIndex in
                tab.displayPageNumber(at: pageIndex)
            },
            onRemoveHighlight: { id in
                store.removeHighlight(id: id, in: tab.documentID, undoManager: tab.undoManager)
            }
        )
        .overlay(alignment: .bottomLeading) {
            if isActiveTab {
                JumpBackBanner(store: store, tab: tab)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if isActiveTab {
                PageIndicatorOverlay(store: store, tab: tab)
            }
        }
        .overlay { paneFocusIndicator(isSecondary: false) }
        .onChange(of: tab.currentPageIndex) { _, newPage in
            if tab.syncScrollAndZoom,
               let secDoc = tab.secondaryPDFDocument,
               newPage < secDoc.pageCount {
                tab.secondaryPageIndex = newPage
            }
        }
    }

    // MARK: - Secondary Split View Pane

    private func secondarySplitPane(width: CGFloat) -> some View {
        VStack(spacing: 0) {
            secondaryPaneHeader(showsTitle: width >= 220)

            // Secondary Split Content: the Home tab as a document picker, or the secondary PDF view
            if tab.showSplitDocumentPicker {
                HomeTabRootView(store: store, isStandaloneSplitPane: true) { chosenURL in
                    tab.setSecondaryDocument(url: chosenURL)
                }
            } else if let secDoc = tab.secondaryPDFDocument {
                let secondaryDocID = tab.secondaryDocumentURL.map { DocumentID(url: $0) }
                PDFReaderCanvasView(
                    pdfDocument: secDoc,
                    isActiveTab: isActiveTab,
                    currentPageIndex: Binding(
                        get: { tab.secondaryPageIndex },
                        set: { newIdx in
                            tab.secondaryPageIndex = newIdx
                            if tab.syncScrollAndZoom && newIdx < tab.pageCount {
                                tab.currentPageIndex = newIdx
                            }
                        }
                    ),
                    zoomScale: $tab.secondaryZoomScale,
                    layoutMode: tab.layoutMode,
                    // The other document of a comparison keeps its own direction (left to right)
                    readsRightToLeft: secDoc === tab.pdfDocument && tab.readsRightToLeft,
                    isClearMarginsEnabled: tab.isClearMarginsEnabled,
                    pdfTheme: store.resolvedPDFTheme(isDark: isDark),
                    isDarkUI: isDark,
                    accentColor: store.accentColor,
                    searchMatches: (tab.searchTargetIsSecondary && tab.searchTargetDocument === secDoc) ? tab.searchMatches : [],
                    selectedMatchIndex: tab.selectedMatchIndex,
                    pageJumpToken: tab.secondaryPageJumpToken,
                    pageJumpPoint: tab.secondaryPageJumpPoint,
                    bookmarkPulseToken: tab.secondaryBookmarkPulseToken,
                    bookmarkPulseTarget: tab.secondaryBookmarkPulseTarget,
                    highlights: secondaryDocID.map { store.highlights(for: $0) } ?? [],
                    defaultHighlightColor: store.defaultHighlightColor,
                    highlightRequestToken: tab.highlightSelectionRequestToken,
                    zoomCommandToken: tab.secondaryZoomCommandToken,
                    pendingZoomAction: tab.pendingSecondaryZoomAction,
                    isAutoScaling: tab.secondaryIsAutoScaling,
                    layoutToken: tab.clearMarginsLayoutToken,
                    readingSpot: tab.secondaryReadingSpotBeforeCropChange,
                    initialReadingSpot: tab.secondaryReadingSpot,
                    handlesUnfocusedArrowKeys: false,
                    isInteractive: isActiveTab && !tab.isPageOverviewVisible,
                    onPaneActivation: { tab.activatePane(isSecondary: true) },
                    onManualZoom: { tab.syncManualZoom($0, fromSecondaryPane: true) },
                    onAutoScalesChange: { autoScales in
                        if tab.secondaryIsAutoScaling != autoScales {
                            tab.secondaryIsAutoScaling = autoScales
                        }
                    },
                    onStepPage: { delta in
                        let target = tab.layoutMode.pageIndex(afterStepping: delta, from: tab.secondaryPageIndex,
                                                             pageCount: secDoc.pageCount)
                        tab.navigateSecondaryPane(to: target)
                    },
                    onReadingSpotChange: { spot in
                        tab.secondaryReadingSpot = spot
                    },
                    onToggleBookmarkAtPoint: secondaryDocID.map { secID in
                        { pageIndex, point in
                            if let existing = store.nearbyBookmark(pageIndex: pageIndex, point: point, tolerance: 60, in: secID) {
                                store.removeBookmark(id: existing.id, in: secID, undoManager: tab.undoManager)
                            } else {
                                let title = tab.smartBookmarkTitle(at: pageIndex, point: point, in: secDoc)
                                let created = store.addBookmark(
                                    pageIndex: pageIndex,
                                    title: title,
                                    point: point,
                                    in: secID,
                                    undoManager: tab.undoManager
                                )
                                tab.activeBookmarkID = created.id
                            }
                        }
                    },
                    nearbyBookmarkID: secondaryDocID.map { secID in
                        { pageIndex, point in
                            store.nearbyBookmark(pageIndex: pageIndex, point: point, tolerance: 60, in: secID)?.id
                        }
                    },
                    onAddHighlights: secondaryDocID.map { secID in
                        { drafts, color in
                            let created = store.addHighlights(
                                drafts: drafts,
                                color: color,
                                in: secID,
                                undoManager: tab.undoManager
                            )
                            tab.activeHighlightID = created.last?.id
                        }
                    },
                    onUpdateHighlightColor: secondaryDocID.map { secID in
                        { id, color in
                            store.updateHighlightColor(id: id, color: color, in: secID, undoManager: tab.undoManager)
                        }
                    },
                    onUpdateHighlightNote: secondaryDocID.map { secID in
                        { id, note in
                            store.updateHighlightNote(id: id, note: note, in: secID, undoManager: tab.undoManager)
                        }
                    },
                    onSelectHighlight: secondaryDocID.map { _ in
                        { id in
                            tab.activeHighlightID = id
                        }
                    },
                    displayPageLabel: secondaryDocID.map { secID in
                        { pageIndex in
                            secID == tab.documentID ? tab.displayPageNumber(at: pageIndex) : "\(pageIndex + 1)"
                        }
                    },
                    onRemoveHighlight: secondaryDocID.map { secID in
                        { id in
                            store.removeHighlight(id: id, in: secID, undoManager: tab.undoManager)
                        }
                    }
                )
                .id(ObjectIdentifier(secDoc))
                .overlay(alignment: .bottomTrailing) {
                    PageIndicatorOverlay(store: store, tab: tab, isSecondaryPane: true)
                }
            } else {
                HomeTabRootView(store: store, isStandaloneSplitPane: true) { chosenURL in
                    tab.setSecondaryDocument(url: chosenURL)
                }
            }
        }
        .overlay { paneFocusIndicator(isSecondary: true) }
        .overlay { ComparisonDropArea(tab: tab).allowsHitTesting(false).accessibilityHidden(true) }
    }

    @ViewBuilder
    private func paneFocusIndicator(isSecondary: Bool) -> some View {
        if tab.splitMode != .disabled && !tab.isPageOverviewVisible && tab.targetsSecondaryPane == isSecondary {
            Rectangle()
                .strokeBorder(accent.opacity(0.45), lineWidth: 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func secondaryPaneHeader(showsTitle: Bool) -> some View {
        let syncLabel = L10n.tr("同步滚动和缩放", "Sync Scroll & Zoom")
        let sync = Toggle(L10n.tr("同步", "Sync"), isOn: $tab.syncScrollAndZoom)
            .toggleStyle(.switch)
            .controlSize(.mini)
            .font(.system(size: 11))
            .foregroundColor(AppPalette.labelSecondary(isDark))
            .help(syncLabel)
            .accessibilityLabel(Text(syncLabel))
            .fixedSize()
        let actions = HStack(spacing: 2) {
            ToolbarIconButton(
                icon: tab.showSplitDocumentPicker ? "doc.text" : "folder",
                tooltip: tab.showSplitDocumentPicker ? L10n.tr("返回对比文档", "Back to Document") : L10n.tr("选择对比文档", "Select Document"),
                isActive: tab.showSplitDocumentPicker,
                activeTint: accent,
                iconWidth: 26,
                isDark: isDark
            ) {
                withAnimation(AppAnimation.snappy) {
                    tab.showSplitDocumentPicker.toggle()
                }
            }

            ToolbarIconButton(icon: "arrow.left.arrow.right", tooltip: L10n.tr("对调分屏位置", "Swap Split Position"),
                              iconWidth: 26, isDark: isDark) {
                withAnimation(AppAnimation.snappy) {
                    tab.isSplitSwapped.toggle()
                }
            }

            ToolbarIconButton(icon: "xmark", tooltip: L10n.tr("关闭分屏视图", "Close Split View"),
                              iconWidth: 26, isDark: isDark) {
                withAnimation(AppAnimation.panel) {
                    tab.splitMode = .disabled
                }
            }
        }
        .fixedSize()
        return Group {
            if showsTitle {
                HStack(spacing: 8) {
                    Text(tab.secondaryDocumentURL?.deletingPathExtension().lastPathComponent ?? tab.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(AppPalette.labelPrimary(isDark))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    sync
                    actions
                }
                .padding(.leading, 6)
                .frame(height: 34)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) { sync; actions }
                        .frame(height: 34)
                    VStack(spacing: 2) { sync; actions }
                        .padding(.vertical, 3)
                }
            }
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .background(AppPalette.toolbarBackground(isDark))
        .overlay(alignment: .bottom) {
            AppPalette.chromeHairline(isDark).frame(height: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(L10n.tr("分屏视图", "Split View")))
    }
}
