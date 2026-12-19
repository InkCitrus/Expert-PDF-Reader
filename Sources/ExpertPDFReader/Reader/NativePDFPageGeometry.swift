import AppKit
import PDFKit

/// PDFKit's extracted text ranges and drawing glyph indices are different coordinate systems.
/// Map visible glyphs through point selections; never index page.string with characterBounds indices.
@MainActor
final class NativePDFPageGeometry {
    struct Glyph {
        let bounds: CGRect
        let ranges: [NSRange]
        let isWhitespace: Bool
    }
    struct Row {
        var bounds: CGRect
        var glyphs: [Glyph]
    }
    private static let cache = NSMapTable<PDFPage, NativePDFPageGeometry>(keyOptions: .weakMemory, valueOptions: .strongMemory)
    let cropBox: CGRect
    let rows: [Row]
    let selectionRows: [Row]
    let selectionColumns: [Range<Int>]
    let verticalSpans: [CGRect]
    let excludedIndices: IndexSet
    var needsDirectSelection: Bool { textDocument != nil || hasComplexLayout }
    private let hasComplexLayout: Bool
    private let indexedText: String
    private var textDocument: PDFDocument?

    // Keep extraction and glyph ranges in the same index space. The on-screen page
    // remains the owner of coordinates, links and highlights.
    func textPage(for displayedPage: PDFPage) -> PDFPage {
        textDocument?.page(at: 0) ?? displayedPage
    }

    static func geometry(for page: PDFPage) -> NativePDFPageGeometry {
        let box = page.bounds(for: .cropBox)
        // PDFKit can reorder text after background analysis without changing the
        // character count or crop box. Ranges built before that change are stale.
        let saved = cache.object(forKey: page)
        if let saved, saved.cropBox == box,
           saved.textDocument != nil || saved.indexedText == (page.string ?? "") { return saved }
        let snapshot = independentTextDocumentIfNeeded(for: page)
        let source = snapshot?.page(at: 0) ?? page
        // After reindexing, an independent page can still match the original index
        // exactly. Reuse its mapped glyphs instead of rebuilding them mid-drag.
        if let snapshot, let saved, saved.cropBox == box, saved.indexedText == source.string {
            saved.textDocument = snapshot
            return saved
        }
        let result = NativePDFPageGeometry(page: source, textDocument: snapshot)
        cache.setObject(result, forKey: page)
        return result
    }

    /// Some analyzed pages still expose drawing glyphs, but PDFKit returns no
    /// selection bounds for entire blocks. Only keep the independent page when
    /// it recovers more text at the same physical coordinates.
    private static func independentTextDocumentIfNeeded(for page: PDFPage) -> PDFDocument? {
        // Probe text ranges directly. Drawing-glyph indices do not necessarily
        // correspond to the same offsets in the extracted text.
        func missingBounds(_ page: PDFPage) -> Int {
            let text = (page.string ?? "") as NSString
            var missing = 0
            for i in stride(from: 0, to: text.length, by: max(1, text.length / 32)) {
                guard let scalar = UnicodeScalar(text.character(at: i)),
                      CharacterSet.alphanumerics.contains(scalar) else { continue }
                let range = NSRange(location: i, length: 1)
                if page.selection(for: range)?.bounds(for: page).isEmpty != false { missing += 1 }
            }
            return missing
        }
        guard page.rotation % 360 == 0, page.document?.allowsCopying == true else { return nil }
        let missing = missingBounds(page)
        guard missing >= 3,
              let data = page.dataRepresentation, let document = PDFDocument(data: data),
              let copy = document.page(at: 0), copy.rotation == page.rotation,
              copy.bounds(for: .mediaBox) == page.bounds(for: .mediaBox),
              copy.numberOfCharacters > 0, missingBounds(copy) < missing else { return nil }
        let cropBox = page.bounds(for: .cropBox)
        if copy.bounds(for: .cropBox) != cropBox { copy.setBounds(cropBox, for: .cropBox) }
        return document
    }

    private init(page: PDFPage, textDocument: PDFDocument? = nil) {
        self.textDocument = textDocument
        cropBox = page.bounds(for: .cropBox)
        indexedText = page.string ?? ""
        let pageText = indexedText as NSString
        let textLength = pageText.length

        struct CharInfo {
            let bounds: CGRect
            let isWhitespace: Bool
            let isNewline: Bool
            let isNonBase: Bool
            let isPunctuation: Bool
            let isExtensibleMath: Bool
            let isBracketDelim: Bool
        }
        struct Candidate {
            var bounds: CGRect
            let ranges: [NSRange]
            let nonWhitespaceLocs: [Int]
            let singleNonWhitespaceBounds: CGRect?
            let isExtensibleMath: Bool
            let isBracketDelim: Bool
            let isPurePunctuation: Bool
            var isPureWhitespace: Bool { nonWhitespaceLocs.isEmpty }
        }

        let punctuation = CharacterSet.punctuationCharacters.union(.whitespaces)
        let bracketSet = CharacterSet(charactersIn: "()[]{}|‖⟨⟩⌈⌉⌊⌋")
        var charCache: [Int: CharInfo] = [:]
        func info(at loc: Int) -> CharInfo {
            if let cached = charCache[loc] { return cached }
            let unit = pageText.character(at: loc)
            let scalars: [UnicodeScalar]
            if let scalar = UnicodeScalar(unit) {
                scalars = [scalar]
            } else {
                let composed = pageText.rangeOfComposedCharacterSequence(at: loc)
                scalars = Array(pageText.substring(with: composed).unicodeScalars)
            }
            let isNewline = unit == 0x000A || unit == 0x000D || (!scalars.isEmpty && scalars.allSatisfy(CharacterSet.newlines.contains))
            let isWhitespace = !scalars.isEmpty && scalars.allSatisfy(CharacterSet.whitespacesAndNewlines.contains)
            let isNonBase = !scalars.isEmpty && scalars.allSatisfy(CharacterSet.nonBaseCharacters.contains)
            let isPunct = !scalars.isEmpty && scalars.allSatisfy(punctuation.contains)
            let isExtensible = !scalars.isEmpty && scalars.allSatisfy {
                (0x239B...0x23B3).contains($0.value)
                    || (0x2320...0x2321).contains($0.value)
                    || (0xF8E5...0xF8FE).contains($0.value)
            }
            let isBracket = !scalars.isEmpty && scalars.allSatisfy(bracketSet.contains)
            let bounds = isNewline ? .null : (page.selection(for: NSRange(location: loc, length: 1))?.bounds(for: page) ?? .null)
            let entry = CharInfo(bounds: bounds, isWhitespace: isWhitespace, isNewline: isNewline,
                                 isNonBase: isNonBase, isPunctuation: isPunct,
                                 isExtensibleMath: isExtensible, isBracketDelim: isBracket)
            charCache[loc] = entry
            return entry
        }

        let pageCropBox = cropBox
        let verticalRotated: (locs: IndexSet, boxes: [CGRect]) = {
            guard textLength >= 4 else { return (IndexSet(), []) }
            struct GlyphSample {
                let loc: Int
                let rect: CGRect
                let isASCII: Bool
            }
            var nonSpace: [GlyphSample] = []
            nonSpace.reserveCapacity(min(textLength, 4096))
            for loc in 0..<textLength {
                let cInfo = info(at: loc)
                if cInfo.isWhitespace || cInfo.isNewline { continue }
                let rect = cInfo.bounds.standardized
                guard !rect.isNull, !rect.isInfinite, rect.width > 0.5, rect.height > 0.5 else { continue }
                let cu = pageText.character(at: loc)
                nonSpace.append(GlyphSample(loc: loc, rect: rect, isASCII: cu < 0x80))
            }
            guard nonSpace.count >= 4 else { return (IndexSet(), []) }

            var seedRuns: [[GlyphSample]] = []
            var idx = 0
            while idx < nonSpace.count {
                var run = [nonSpace[idx]]
                var direction: CGFloat = 0
                var j = idx + 1
                while j < nonSpace.count {
                    let prev = run[run.count - 1]
                    let curr = nonSpace[j]
                    if curr.loc - prev.loc > 3 { break }
                    let dx = abs(curr.rect.midX - prev.rect.midX)
                    let dySigned = curr.rect.midY - prev.rect.midY
                    let dy = abs(dySigned)
                    let bandWidth = max(4.0, min(prev.rect.width, curr.rect.width))
                    let yGap = max(0, max(curr.rect.minY - prev.rect.maxY, prev.rect.minY - curr.rect.maxY))
                    guard dx <= max(4.5, bandWidth * 0.55),
                          dy >= 1.5,
                          dy > dx * 2.0,
                          yGap <= max(8.0, bandWidth * 1.15) else {
                        break
                    }
                    let stepDir: CGFloat = dySigned > 0 ? 1 : -1
                    if direction == 0 {
                        direction = stepDir
                    } else if direction != stepDir {
                        break
                    }
                    run.append(curr)
                    j += 1
                }
                if run.count >= 4 {
                    let asciiCount = run.reduce(0) { $0 + ($1.isASCII ? 1 : 0) }
                    let xs = run.map(\.rect.midX)
                    let ys = run.map(\.rect.midY)
                    let widths = run.map(\.rect.width).sorted()
                    let medianW = widths[widths.count / 2]
                    let xSpread = (xs.max() ?? 0) - (xs.min() ?? 0)
                    let ySpan = (ys.max() ?? 0) - (ys.min() ?? 0)
                    let anchorX = xs.reduce(0, +) / CGFloat(xs.count)
                    let inSideMargin = anchorX < pageCropBox.minX + pageCropBox.width * 0.28
                        || anchorX > pageCropBox.maxX - pageCropBox.width * 0.28
                    if (asciiCount * 4 >= run.count * 3 || inSideMargin),
                       xSpread <= max(6.0, medianW * 0.75),
                       ySpan >= medianW * 2.2 {
                        seedRuns.append(run)
                    }
                    idx = j
                } else {
                    idx += 1
                }
            }

            guard !seedRuns.isEmpty else { return (IndexSet(), []) }
            var result = IndexSet()
            var stripBoxes: [CGRect] = []
            for run in seedRuns {
                var stripUnion = run[0].rect
                for g in run {
                    result.insert(g.loc)
                    stripUnion = stripUnion.union(g.rect)
                }
                let xs = run.map(\.rect.midX)
                let widths = run.map(\.rect.width).sorted()
                let medianW = widths[widths.count / 2]
                let stripX = xs.reduce(0, +) / CGFloat(xs.count)
                let minLoc = (run.first?.loc ?? 0) - 24
                let maxLoc = (run.last?.loc ?? 0) + 24
                let minY = (run.map(\.rect.minY).min() ?? 0) - medianW * 8.0
                let maxY = (run.map(\.rect.maxY).max() ?? 0) + medianW * 8.0
                for g in nonSpace where g.loc >= minLoc && g.loc <= maxLoc {
                    if abs(g.rect.midX - stripX) <= max(5.0, medianW * 0.75),
                       g.rect.width <= medianW * 1.85,
                       g.rect.maxY >= minY,
                       g.rect.minY <= maxY {
                        result.insert(g.loc)
                        stripUnion = stripUnion.union(g.rect)
                    }
                }
                stripBoxes.append(stripUnion.insetBy(dx: -2, dy: -2))
            }
            return (result, stripBoxes)
        }()
        let verticalRotatedLocs = verticalRotated.locs
        let verticalRotatedBoxes = verticalRotated.boxes

        var candidates: [Candidate] = []
        var rawStructuralPieces: [CGRect] = []
        var unmappedPieces: [CGRect] = []
        var tallRejectedPieces: [CGRect] = []
        var coveredLocs = verticalRotatedLocs
        if textLength > 0 {
            for index in 0..<page.numberOfCharacters {
                let box = page.characterBounds(at: index).standardized
                guard !box.isNull, !box.isInfinite, box.height > 0, box.intersects(cropBox) else { continue }
                if verticalRotatedBoxes.contains(where: { $0.contains(CGPoint(x: box.midX, y: box.midY)) }) { continue }
                if box.width <= 0.4 {
                    if box.height >= 2.0 && box.height < cropBox.height * 0.55 {
                        rawStructuralPieces.append(CGRect(x: box.minX, y: box.minY,
                                                          width: max(box.width, 0.5), height: box.height))
                    }
                    if box.width <= 0 { continue }
                }
                guard let selection = page.selection(from: CGPoint(x: box.minX, y: box.midY),
                                                     to: CGPoint(x: box.maxX, y: box.midY)) else {
                    if box.height < cropBox.height * 0.55 && box.width <= cropBox.width * 0.15 {
                        unmappedPieces.append(box)
                    }
                    continue
                }
                let rawRanges = (0..<selection.numberOfTextRanges(on: page)).map { selection.range(at: $0, on: page) }
                    .filter { $0.location != NSNotFound && $0.length > 0 }
                if rawRanges.isEmpty {
                    if box.height < cropBox.height * 0.55 && box.width <= cropBox.width * 0.15 {
                        unmappedPieces.append(box)
                    }
                    continue
                }
                var keptSet = IndexSet()
                var validatedBases: [(Int, CharInfo)] = []
                for range in rawRanges {
                    let lo = max(0, range.location), hi = min(textLength, NSMaxRange(range))
                    guard lo < hi else { continue }
                    for loc in lo..<hi {
                        guard !verticalRotatedLocs.contains(loc) else { continue }
                        let cInfo = info(at: loc)
                        guard !cInfo.isNewline, !cInfo.bounds.isNull, !cInfo.bounds.isInfinite,
                              cInfo.bounds.width > 0 || cInfo.bounds.height > 0,
                              cInfo.bounds.insetBy(dx: -0.5, dy: 0).intersects(box) else { continue }
                        if keptSet.insert(loc).inserted {
                            validatedBases.append((loc, cInfo))
                        }
                    }
                }
                // Point selections snap to caret stops. Preserve adjacent punctuation or combining
                // marks (e.g. U+0338 in ̸=) whose bounds belong to the same visible glyph.
                for (loc, baseInfo) in validatedBases {
                    for neighbor in max(0, loc - 1)...min(textLength - 1, loc + 1)
                    where !keptSet.contains(neighbor) && !verticalRotatedLocs.contains(neighbor) {
                        let nInfo = info(at: neighbor)
                        guard !nInfo.isNewline, !nInfo.bounds.isNull, !nInfo.bounds.isInfinite else { continue }
                        if nInfo.isNonBase {
                            let nearBase = nInfo.bounds.insetBy(dx: -1, dy: -1).intersects(baseInfo.bounds)
                            let nearGlyph = nInfo.bounds.insetBy(dx: -max(box.height * 2, 4), dy: -1).intersects(box)
                            if nearBase || nearGlyph { keptSet.insert(neighbor) }
                        } else if nInfo.isPunctuation && nInfo.bounds.intersects(box) {
                            keptSet.insert(neighbor)
                        }
                    }
                }
                guard !keptSet.isEmpty else {
                    let hasNonWhitespaceRaw = rawRanges.contains { range in
                        let lo = max(0, range.location), hi = min(textLength, NSMaxRange(range))
                        return lo < hi && (lo..<hi).contains { loc in
                            let cInfo = info(at: loc)
                            return !cInfo.isNewline && !cInfo.isWhitespace
                        }
                    }
                    if hasNonWhitespaceRaw && box.height < cropBox.height * 0.55 {
                        tallRejectedPieces.append(box)
                    }
                    continue
                }
                for loc in keptSet { coveredLocs.insert(loc) }
                let coalesced = keptSet.rangeView.map { NSRange(location: $0.lowerBound, length: $0.count) }
                let nonWS = keptSet.filter { !info(at: $0).isWhitespace }
                let singleBounds = nonWS.count == 1 ? info(at: nonWS[0]).bounds : nil
                let isExtensible = !nonWS.isEmpty && nonWS.allSatisfy { info(at: $0).isExtensibleMath }
                let isBracket = !nonWS.isEmpty && nonWS.allSatisfy { info(at: $0).isBracketDelim }
                let isPunct = !nonWS.isEmpty && nonWS.allSatisfy { info(at: $0).isPunctuation }
                candidates.append(Candidate(bounds: box, ranges: coalesced, nonWhitespaceLocs: nonWS,
                                            singleNonWhitespaceBounds: singleBounds,
                                            isExtensibleMath: isExtensible, isBracketDelim: isBracket,
                                            isPurePunctuation: isPunct))
            }
        }

        // Recover text characters missed when PDFKit's drawing glyph table terminates early.
        if textLength > 0 {
            var loc = 0
            while loc < textLength {
                guard !coveredLocs.contains(loc) else { loc += 1; continue }
                let cInfo = info(at: loc)
                guard !cInfo.isNewline, !cInfo.isWhitespace,
                      !cInfo.bounds.isNull, !cInfo.bounds.isInfinite,
                      cInfo.bounds.width > 0, cInfo.bounds.height > 0,
                      cInfo.bounds.intersects(cropBox),
                      cInfo.bounds.height < cropBox.height * 0.55 else {
                    loc += 1
                    continue
                }
                let midPt = CGPoint(x: cInfo.bounds.midX, y: cInfo.bounds.midY)
                let coveredByExisting = candidates.contains {
                    !$0.isPureWhitespace
                        && $0.bounds.insetBy(dx: -1, dy: -1).contains(midPt)
                        && min($0.bounds.maxY, cInfo.bounds.maxY) > max($0.bounds.minY, cInfo.bounds.minY)
                }
                guard !coveredByExisting else {
                    loc += 1
                    continue
                }
                var endLoc = loc + 1
                var locs = [loc]
                while endLoc < textLength && !coveredLocs.contains(endLoc) {
                    let nInfo = info(at: endLoc)
                    guard !nInfo.isNewline, !nInfo.isWhitespace, nInfo.bounds == cInfo.bounds else { break }
                    locs.append(endLoc)
                    endLoc += 1
                }
                let isExtensible = locs.allSatisfy { info(at: $0).isExtensibleMath }
                let isBracket = locs.allSatisfy { info(at: $0).isBracketDelim }
                let isPunct = locs.allSatisfy { info(at: $0).isPunctuation }
                candidates.append(Candidate(
                    bounds: cInfo.bounds,
                    ranges: [NSRange(location: loc, length: endLoc - loc)],
                    nonWhitespaceLocs: locs,
                    singleNonWhitespaceBounds: locs.count == 1 ? cInfo.bounds : nil,
                    isExtensibleMath: isExtensible,
                    isBracketDelim: isBracket,
                    isPurePunctuation: isPunct
                ))
                loc = endLoc
            }
        }

        let contentHeights = candidates.filter { !$0.isPureWhitespace && !$0.isPurePunctuation }.map { $0.bounds.height }.sorted()
        let nonWSHeights = candidates.filter { !$0.isPureWhitespace }.map { $0.bounds.height }.sorted()
        let fallbackHeights = candidates.map { $0.bounds.height }.sorted()
        let heights = contentHeights.isEmpty ? (nonWSHeights.isEmpty ? fallbackHeights : nonWSHeights) : contentHeights
        let typicalHeight = heights.isEmpty ? 1 : heights[heights.count / 2]

        // Drop phantom wide/tall pure-whitespace boxes emitted around matrix gaps or line breaks.
        candidates.removeAll { candidate in
            candidate.isPureWhitespace && (candidate.bounds.width > max(candidate.bounds.height * 2, typicalHeight * 2)
                                           || candidate.bounds.height > typicalHeight * 2.5)
        }

        // Deduplicate glyphs claiming the exact same single non-whitespace native index,
        // keeping the one whose bounds match that character's single-character stop best.
        var bestBySingleLoc: [Int: Int] = [:]
        var droppedDuplicates = IndexSet()
        for (idx, candidate) in candidates.enumerated() where candidate.nonWhitespaceLocs.count == 1 {
            let loc = candidate.nonWhitespaceLocs[0]
            if let existing = bestBySingleLoc[loc], let cb = candidate.singleNonWhitespaceBounds {
                let old = candidates[existing]
                let oldScore = abs(old.bounds.minX - cb.minX) + abs(old.bounds.height - typicalHeight) * 2
                let newScore = abs(candidate.bounds.minX - cb.minX) + abs(candidate.bounds.height - typicalHeight) * 2
                if newScore < oldScore {
                    droppedDuplicates.insert(existing)
                    bestBySingleLoc[loc] = idx
                } else {
                    droppedDuplicates.insert(idx)
                }
            } else {
                bestBySingleLoc[loc] = idx
            }
        }

        // Also drop tall mis-attributed delimiter glyphs (e.g. a matrix right parenthesis that picked up
        // trailing punctuation or a phrase word already claimed by normal-height glyphs).
        var coveredByNormal = IndexSet()
        for (idx, candidate) in candidates.enumerated()
        where !droppedDuplicates.contains(idx) && !candidate.isPureWhitespace
           && !candidate.isExtensibleMath && !candidate.isBracketDelim
           && candidate.bounds.height <= typicalHeight * 2.0 {
            for loc in candidate.nonWhitespaceLocs { coveredByNormal.insert(loc) }
        }
        for (idx, candidate) in candidates.enumerated()
        where !droppedDuplicates.contains(idx) && !candidate.isPureWhitespace
           && !candidate.isExtensibleMath && !candidate.isBracketDelim
           && !candidate.nonWhitespaceLocs.isEmpty
           && candidate.bounds.height > typicalHeight * 2.5
           && (candidate.nonWhitespaceLocs.allSatisfy({ coveredByNormal.contains($0) })
               || (candidate.bounds.width > max(candidate.bounds.height * 1.2, typicalHeight * 4.5)
                   && candidate.nonWhitespaceLocs.contains(where: { coveredByNormal.contains($0) }))) {
            droppedDuplicates.insert(idx)
        }

        var excluded = verticalRotatedLocs
        var glyphs: [Glyph] = []
        for (idx, candidate) in candidates.enumerated() {
            let box = candidate.bounds
            if droppedDuplicates.contains(idx) {
                if !candidate.isPureWhitespace
                    && (candidate.isExtensibleMath || box.height > typicalHeight * 2.5)
                    && box.height < cropBox.height * 0.55 {
                    rawStructuralPieces.append(box)
                }
                continue
            }
            var isTallIsolatedDelimiter = false
            let narrowBracket = box.width < box.height * 0.65
                || (candidate.nonWhitespaceLocs.count == 1
                    && (candidate.singleNonWhitespaceBounds?.width ?? box.width) < box.height * 0.65)
            if candidate.isBracketDelim && box.height > typicalHeight * 2.5 && narrowBracket {
                let hasLargeNeighbor = candidates.indices.contains { otherIdx in
                    guard !droppedDuplicates.contains(otherIdx) else { return false }
                    let other = candidates[otherIdx]
                    guard !other.isPureWhitespace, !other.isExtensibleMath, !other.isBracketDelim else { return false }
                    let ob = other.bounds
                    guard ob.height >= box.height * 0.72,
                          min(ob.maxY, box.maxY) > max(ob.minY, box.minY) else { return false }
                    let hGap = max(0, max(ob.minX - box.maxX, box.minX - ob.maxX))
                    return hGap <= box.height * 1.5
                }
                isTallIsolatedDelimiter = !hasLargeNeighbor
            }
            if candidate.isExtensibleMath || isTallIsolatedDelimiter {
                if box.height < cropBox.height * 0.55 {
                    rawStructuralPieces.append(box)
                }
                if candidate.nonWhitespaceLocs.isEmpty {
                    for range in candidate.ranges { excluded.insert(integersIn: range.location..<NSMaxRange(range)) }
                } else {
                    for loc in candidate.nonWhitespaceLocs { excluded.insert(loc) }
                }
                continue
            }
            glyphs.append(Glyph(bounds: box, ranges: candidate.ranges, isWhitespace: candidate.isPureWhitespace))
        }

        var rows: [Row] = []
        var rowMaxGlyphHeight: [CGFloat] = []
        // Tall delimiters belong to equations, not to the neighboring body-text baseline.
        for glyph in glyphs.sorted(by: { $0.bounds.midY > $1.bounds.midY }) {
            if let row = rows.indices.last(where: {
                let rh = rows[$0].bounds.height, gh = glyph.bounds.height, mg = rowMaxGlyphHeight[$0]
                return abs(rows[$0].bounds.midY - glyph.bounds.midY) <= max(typicalHeight, min(rh, gh) * 0.6)
                    && (max(mg, gh) <= typicalHeight * 3 || max(mg, gh) <= min(mg, gh) * 2.2)
            }) {
                rows[row].glyphs.append(glyph)
                rows[row].bounds = rows[row].bounds.union(glyph.bounds)
                rowMaxGlyphHeight[row] = max(rowMaxGlyphHeight[row], glyph.bounds.height)
            } else {
                rows.append(Row(bounds: glyph.bounds, glyphs: [glyph]))
                rowMaxGlyphHeight.append(glyph.bounds.height)
            }
        }

        // Clamp stretched single-glyph advance boxes (e.g. a colon before a displayed equation)
        // toward whichever horizontal neighbor the visible glyph actually sits beside.
        let clampedRows: [Row] = rows.sorted { $0.bounds.midY > $1.bounds.midY }.map { row in
            var sorted = row.glyphs.sorted { $0.bounds.minX < $1.bounds.minX }
            for i in sorted.indices {
                let g = sorted[i]
                let nonWSCount = g.ranges.reduce(0) { acc, r in
                    acc + (r.location..<min(textLength, NSMaxRange(r))).filter { !info(at: $0).isWhitespace }.count
                }
                guard nonWSCount == 1, g.bounds.width > max(g.bounds.height * 4, typicalHeight * 4.5) else { continue }
                let clampedWidth = min(g.bounds.width, max(g.bounds.height, typicalHeight))
                let prevMaxX = sorted[..<i].reversed().first { prev in
                    prev.ranges.contains { r in (r.location..<min(textLength, NSMaxRange(r))).contains { !info(at: $0).isWhitespace } }
                }?.bounds.maxX
                let nextMinX = sorted[(i + 1)...].first { next in
                    next.ranges.contains { r in (r.location..<min(textLength, NSMaxRange(r))).contains { !info(at: $0).isWhitespace } }
                }?.bounds.minX
                let leftGap = prevMaxX.map { g.bounds.minX - $0 } ?? .infinity
                let rightGap = nextMinX.map { $0 - g.bounds.maxX } ?? .infinity
                let anchorRight = rightGap < typicalHeight * 2.5 && leftGap > rightGap * 2
                let clampedX = anchorRight ? (g.bounds.maxX - clampedWidth) : g.bounds.minX
                sorted[i] = Glyph(bounds: CGRect(x: clampedX, y: g.bounds.minY, width: clampedWidth, height: g.bounds.height),
                                  ranges: g.ranges, isWhitespace: g.isWhitespace)
            }
            let bounds = sorted.dropFirst().reduce(sorted[0].bounds) { $0.union($1.bounds) }
            return Row(bounds: bounds, glyphs: sorted)
        }

        let pageCropWidth = cropBox.width
        let substantiveRowHeights = clampedRows.filter { $0.bounds.width >= pageCropWidth * 0.15 }.map { $0.bounds.height }.sorted()
        let fallbackRowHeights = clampedRows.map { $0.bounds.height }.sorted()
        let rowHeightBasis = substantiveRowHeights.isEmpty ? fallbackRowHeights : substantiveRowHeights
        let rowHeight = rowHeightBasis.isEmpty ? max(1, typicalHeight * 1.5) : max(1, rowHeightBasis[rowHeightBasis.count / 2])

        for piece in unmappedPieces where piece.width <= rowHeight * 1.5 {
            rawStructuralPieces.append(piece)
        }
        for piece in tallRejectedPieces where piece.height >= rowHeight * 1.55 && piece.height < cropBox.height * 0.55 {
            rawStructuralPieces.append(piece)
        }

        // Clamp horizontally stretched tall delimiter boxes toward whichever neighbor glyph holds their visible edge.
        let nonWhitespaceGlyphs = clampedRows.flatMap { row in
            row.glyphs.filter { g in
                g.ranges.contains { r in
                    (r.location..<min(textLength, NSMaxRange(r))).contains { !info(at: $0).isWhitespace }
                }
            }
        }
        var clampedPieces: [CGRect] = []
        for piece in rawStructuralPieces {
            guard piece.width > max(rowHeight * 1.5, piece.height * 0.45) && piece.height >= rowHeight * 1.55 else {
                clampedPieces.append(piece)
                continue
            }
            let overlapping = nonWhitespaceGlyphs.filter {
                min($0.bounds.maxY, piece.maxY) > max($0.bounds.minY, piece.minY)
            }
            let clampedW = min(piece.width, rowHeight * 0.85)
            let inside = overlapping.filter {
                max($0.bounds.minX, piece.minX) < min($0.bounds.maxX, piece.maxX)
            }
            let anchorRight: Bool
            if !inside.isEmpty {
                let leftMargin = (inside.map(\.bounds.minX).min() ?? piece.minX) - piece.minX
                let rightMargin = piece.maxX - (inside.map(\.bounds.maxX).max() ?? piece.maxX)
                anchorRight = rightMargin < leftMargin
            } else {
                let leftMaxX = overlapping.filter { $0.bounds.maxX <= piece.minX + 1 }.map(\.bounds.maxX).max()
                let rightMinX = overlapping.filter { $0.bounds.minX >= piece.maxX - 1 }.map(\.bounds.minX).min()
                let leftGap = leftMaxX.map { piece.minX - $0 } ?? .infinity
                let rightGap = rightMinX.map { $0 - piece.maxX } ?? .infinity
                guard min(leftGap, rightGap) <= rowHeight * 4 else { continue }
                anchorRight = rightGap < leftGap
            }
            let clampedX = anchorRight ? (piece.maxX - clampedW) : piece.minX
            clampedPieces.append(CGRect(x: clampedX, y: piece.minY, width: clampedW, height: piece.height))
        }

        let nativeLines = page.selection(for: cropBox)?.selectionsByLine() ?? []
        let oversized = nativeLines.contains { $0.bounds(for: page).height > typicalHeight * 4 }
        let interleaved = clampedRows.contains { row in
            let order = row.glyphs.sorted { $0.bounds.minX < $1.bounds.minX }.compactMap { $0.ranges.first?.location }
            return zip(order, order.dropFirst()).contains { $0 > $1 }
        }
        let layout = Self.arrangeSelectionRows(clampedRows, fontHeight: typicalHeight, pageWidth: cropBox.width)
        self.excludedIndices = excluded
        self.hasComplexLayout = oversized || interleaved || !excluded.isEmpty || !layout.columns.isEmpty
        self.rows = clampedRows
        self.selectionRows = layout.rows
        self.selectionColumns = layout.columns
        self.verticalSpans = Self.coalesceVerticalSpans(clampedPieces, rowHeight: rowHeight, cropBox: cropBox, rows: clampedRows)
    }

    /// Find repeated gaps between substantial lines. A spanning line ends a column section,
    /// so captions and headings can coexist with columns on the same page.
    private static func arrangeSelectionRows(
        _ rows: [Row], fontHeight: CGFloat, pageWidth: CGFloat
    ) -> (rows: [Row], columns: [Range<Int>]) {
        let minimumGap = max(fontHeight * 1.5, pageWidth * 0.018)
        let minimumLineWidth = max(fontHeight * 5, pageWidth * 0.12)
        let minimumLabelWidth = fontHeight * 1.25
        var gaps: [(row: Int, span: ClosedRange<CGFloat>)] = []
        var labelGaps: [(row: Int, span: ClosedRange<CGFloat>, start: CGFloat)] = []
        for (index, row) in rows.enumerated() {
            let ink = row.glyphs.filter { !$0.isWhitespace }
            guard let first = ink.first, let last = ink.last else { continue }
            var rightEdge = first.bounds.maxX
            for glyph in ink.dropFirst() {
                let next = glyph.bounds.minX
                if next - rightEdge >= minimumGap, last.bounds.maxX - next >= minimumLineWidth {
                    let width = rightEdge - first.bounds.minX
                    if width >= minimumLineWidth {
                        gaps.append((index, rightEdge...next))
                    } else if width >= minimumLabelWidth {
                        labelGaps.append((index, rightEdge...next, first.bounds.minX))
                    }
                }
                rightEdge = max(rightEdge, glyph.bounds.maxX)
            }
            guard row.bounds.width >= minimumLineWidth else { continue }
            // Staggered columns can have separate rows even though their baselines are nearby.
            for other in rows[(index + 1)...] {
                if row.bounds.midY - other.bounds.midY > fontHeight * 1.4 { break }
                guard other.bounds.width >= minimumLineWidth else { continue }
                let left = min(row.bounds.maxX, other.bounds.maxX)
                let right = max(row.bounds.minX, other.bounds.minX)
                if right - left >= minimumGap {
                    gaps.append((index, left...right))
                }
            }
        }

        // Margin labels can be much narrower than prose. Require repeated alignment
        // on both sides of their gutter so a single indent isn't a column.
        for gap in labelGaps where labelGaps.contains(where: {
            $0.row != gap.row && abs($0.start - gap.start) < fontHeight
                && abs($0.span.upperBound - gap.span.upperBound) < fontHeight
        }) {
            gaps.append((gap.row, gap.span))
        }
        var splitX: CGFloat?
        var support = 1
        var narrowestGap = CGFloat.infinity
        for gap in gaps {
            let width = gap.span.upperBound - gap.span.lowerBound
            let midpoint = gap.span.lowerBound + width / 2
            let matching = Set(gaps.lazy.filter { $0.span.contains(midpoint) }.map(\.row)).count
            if matching > support || (matching == support && matching >= 2 && width < narrowestGap) {
                splitX = midpoint
                support = matching
                narrowestGap = width
            }
        }
        guard let splitX else { return (rows, []) }

        var ordered: [Row] = []
        var columns: [Range<Int>] = []
        var originalSection: [Row] = []
        var leftColumn: [Row] = []
        var rightColumn: [Row] = []

        func finishSection() {
            defer {
                originalSection.removeAll(keepingCapacity: true)
                leftColumn.removeAll(keepingCapacity: true)
                rightColumn.removeAll(keepingCapacity: true)
            }
            guard leftColumn.filter({ $0.bounds.width >= minimumLabelWidth }).count >= 2,
                  rightColumn.filter({ $0.bounds.width >= minimumLineWidth }).count >= 2,
                  let leftFirst = leftColumn.first, let leftLast = leftColumn.last,
                  let rightFirst = rightColumn.first, let rightLast = rightColumn.last,
                  min(leftFirst.bounds.maxY, rightFirst.bounds.maxY)
                    - max(leftLast.bounds.minY, rightLast.bounds.minY) >= fontHeight else {
                ordered.append(contentsOf: originalSection)
                return
            }
            for column in [leftColumn, rightColumn] {
                let start = ordered.count
                ordered.append(contentsOf: column.sorted { $0.bounds.midY > $1.bounds.midY })
                columns.append(start..<ordered.count)
            }
        }

        for row in rows {
            let left = row.glyphs.filter { $0.bounds.midX < splitX }
            let right = row.glyphs.filter { $0.bounds.midX >= splitX }
            let leftEdge = left.lazy.filter { !$0.isWhitespace }.map(\.bounds.maxX).max()
            let rightEdge = right.lazy.filter { !$0.isWhitespace }.map(\.bounds.minX).min()
            if let leftEdge, let rightEdge, rightEdge - leftEdge < minimumGap {
                finishSection()
                ordered.append(row)
                continue
            }
            originalSection.append(row)
            if leftEdge != nil {
                let bounds = left.reduce(CGRect.null) { $0.union($1.bounds) }
                leftColumn.append(Row(bounds: bounds, glyphs: left))
            }
            if rightEdge != nil {
                let bounds = right.reduce(CGRect.null) { $0.union($1.bounds) }
                rightColumn.append(Row(bounds: bounds, glyphs: right))
            }
        }
        finishSection()
        return columns.isEmpty ? (rows, []) : (ordered, columns)
    }

    /// Coalesce vertically stacked delimiter or rule fragments into continuous vertical spans.
    static func coalesceVerticalSpans(
        _ pieces: [CGRect],
        rowHeight: CGFloat,
        cropBox: CGRect,
        rows: [Row]
    ) -> [CGRect] {
        guard !pieces.isEmpty else { return [] }
        func canMerge(_ a: CGRect, _ b: CGRect) -> Bool {
            let vGap = max(0, max(a.minY - b.maxY, b.minY - a.maxY))
            let maxVGap = min(a.height, b.height) >= rowHeight * 2.2 ? rowHeight * 0.12 : rowHeight * 0.45
            guard vGap <= maxVGap else { return false }
            let hGap = max(0, max(a.minX - b.maxX, b.minX - a.maxX))
            guard hGap <= rowHeight * 0.35 else { return false }
            let vOverlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
            let sideBySide = (b.minX >= a.maxX - 0.5 || a.minX >= b.maxX - 0.5)
                && vOverlap >= min(a.height, b.height) * 0.5
            let u = a.union(b)
            return !sideBySide
                && abs(a.midX - b.midX) <= rowHeight * 0.75
                && u.width <= max(rowHeight * 1.5, u.height * 0.45)
        }
        var spans = pieces
        var merged = true
        while merged {
            merged = false
            spans.sort { a, b in
                if a.maxY != b.maxY { return a.maxY > b.maxY }
                return a.minX < b.minX
            }
            var next: [CGRect] = []
            var used = Array(repeating: false, count: spans.count)
            for i in spans.indices where !used[i] {
                var current = spans[i]
                used[i] = true
                var grew = true
                while grew {
                    grew = false
                    for j in spans.indices where !used[j] && canMerge(current, spans[j]) {
                        current = current.union(spans[j])
                        used[j] = true
                        grew = true
                        merged = true
                    }
                }
                next.append(current)
            }
            spans = next
        }
        return spans.filter { span in
            guard span.height >= rowHeight * 1.55,
                  span.height < cropBox.height * 0.55,
                  span.width <= max(rowHeight * 1.5, span.height * 0.45) else { return false }
            let vLo = span.minY - rowHeight * 0.25, vHi = span.maxY + rowHeight * 0.25
            return rows.contains { row in
                row.glyphs.contains { g in
                    g.bounds.maxY >= vLo && g.bounds.minY <= vHi
                        && max(0, max(g.bounds.minX - span.maxX, span.minX - g.bounds.maxX)) <= rowHeight * 4
                }
            }
        }
    }

    func nearestSelectionRow(to point: CGPoint) -> Int? {
        func distance(_ index: Int) -> CGFloat {
            let box = selectionRows[index].bounds
            let dy = max(0, max(box.minY - point.y, point.y - box.maxY))
            let dx = max(0, max(box.minX - point.x, point.x - box.maxX))
            return dy * dy + dx * dx
        }
        guard let nearest = selectionRows.indices.min(by: { distance($0) < distance($1) }) else { return nil }
        // A drag past the end of a short line should stay on that baseline, even when
        // the longer line above is closer. Don't jump across a column gutter.
        let column = selectionColumns.first { $0.contains(nearest) }
        let onLine = selectionRows.indices.filter { index in
            let box = selectionRows[index].bounds
            return box.minY <= point.y && point.y <= box.maxY && point.x >= box.minX
                && selectionColumns.first(where: { $0.contains(index) }) == column
        }
        return onLine.min(by: { distance($0) < distance($1) }) ?? nearest
    }

    /// Row labels must come from the mapped native ranges. Selecting the row by its two endpoints
    /// can jump to another baseline at whitespace and reintroduce unrelated text into accessibility.
    func text(for row: Row, on displayedPage: PDFPage) -> String {
        let page = textPage(for: displayedPage)
        var seen = IndexSet(), runs: [(Range<Int>, CGRect)] = []
        for glyph in row.glyphs {
            for range in glyph.ranges {
                let fresh = IndexSet(integersIn: range.location..<NSMaxRange(range)).subtracting(seen)
                for part in fresh.rangeView {
                    if let previous = runs.last, previous.0.upperBound == part.lowerBound {
                        runs[runs.count - 1] = (previous.0.lowerBound..<part.upperBound, previous.1.union(glyph.bounds))
                    } else { runs.append((part, glyph.bounds)) }
                }
                seen.formUnion(fresh)
            }
        }
        var result = "", previous: CGRect?
        for (range, bounds) in runs {
            guard let text = page.selection(for: NSRange(location: range.lowerBound, length: range.count))?.string else { continue }
            let clean = text.trimmingCharacters(in: .newlines)
            if let previous, let last = result.last, !last.isWhitespace,
               let first = clean.first, !first.isWhitespace,
               bounds.minX - previous.maxX > min(bounds.height, previous.height) * 0.25 { result += " " }
            result += clean
            previous = bounds
        }
        return PDFTextCleanup.normalize(result).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
