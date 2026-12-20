//
//  FontFace.swift
//  swift-woff2
//
//  Created by Simon Whitty on 20/12/26.
//  Copyright 2026 Simon Whitty
//
//  Distributed under the permissive zlib license
//  Get the latest version from here:
//
//  https://github.com/swhitty/swift-woff2
//
//  This software is provided 'as-is', without any express or implied
//  warranty.  In no event will the authors be held liable for any damages
//  arising from the use of this software.
//
//  Permission is granted to anyone to use this software for any purpose,
//  including commercial applications, and to alter it and redistribute it
//  freely, subject to the following restrictions:
//
//  1. The origin of this software must not be misrepresented; you must not
//  claim that you wrote the original software. If you use this software
//  in a product, an acknowledgment in the product documentation would be
//  appreciated but is not required.
//
//  2. Altered source versions must be plainly marked as such, and must not be
//  misrepresented as being the original software.
//
//  3. This notice may not be removed or altered from any source distribution.
//

public import Foundation

/// The metrics, names, glyphs and outlines of a font, read straight from its tables.
///
/// It needs no CoreText, CoreGraphics or Compression, so it works on Linux too. It reads TrueType and OpenType
/// fonts, and WOFF and WOFF2 fonts where they can be decompressed. Outlines come from the TrueType `glyf` table;
/// fonts with CFF or CFF2 outlines throw ``FontFaceError/unsupportedOutlines``. There is no hinting.
public struct FontFace: Sendable {

    /// The font units in one em
    public let unitsPerEm: Int
    /// The `hhea` ascender, in font units above the baseline
    public let ascender: Int
    /// The `hhea` descender, in font units; negative below the baseline
    public let descender: Int
    /// The `OS/2` weight class, from 100 (thin) to 900 (black); 400 when the font has no `OS/2` table
    public let weight: Int
    /// Whether `OS/2` marks the font italic or oblique, or `head` marks it italic when there is no `OS/2`
    public let isItalic: Bool
    /// The typographic family name (name ID 16), or else the family name (name ID 1)
    public let familyName: String?
    /// The full name (name ID 4)
    public let fullName: String?
    /// The PostScript name (name ID 6)
    public let postScriptName: String?
    /// The number of glyphs in the font, from `maxp`
    public let glyphCount: Int

    /// The font's bytes and where its tables are, in a class so that describing a font doesn't list every byte
    final class Storage: Sendable {
        let bytes: [UInt8]
        let glyf: Range<Int>
        let loca: Range<Int>
        let hmtx: Range<Int>
        let characterMap: CharacterMap?
        let numberOfHMetrics: Int
        let isLongLoca: Bool

        init(
            bytes: [UInt8],
            glyf: Range<Int>,
            loca: Range<Int>,
            hmtx: Range<Int>,
            characterMap: CharacterMap?,
            numberOfHMetrics: Int,
            isLongLoca: Bool
        ) {
            self.bytes = bytes
            self.glyf = glyf
            self.loca = loca
            self.hmtx = hmtx
            self.characterMap = characterMap
            self.numberOfHMetrics = numberOfHMetrics
            self.isLongLoca = isLongLoca
        }
    }

    let storage: Storage

    var bytes: [UInt8] { storage.bytes }
    var glyf: Range<Int> { storage.glyf }
    var loca: Range<Int> { storage.loca }
    var hmtx: Range<Int> { storage.hmtx }
    var characterMap: CharacterMap? { storage.characterMap }
    var numberOfHMetrics: Int { storage.numberOfHMetrics }
    var isLongLoca: Bool { storage.isLongLoca }

    /// Reads a TrueType (`.ttf`), OpenType (`.otf`), WOFF or WOFF2 font.
    /// - Throws: ``FontFaceError`` when the data is not a font this can read.
    public init(data: Data) throws(FontFaceError) {
        let bytes = try Self.decodeSFNT(data)
        let tables = try Self.readTableDirectory(bytes)
        func table(_ tag: String, minimum: Int = 0) throws(FontFaceError) -> Range<Int> {
            guard let range = tables[tag], range.count >= minimum else { throw .missingTable(tag) }
            return range
        }

        guard tables["glyf"] != nil else {
            throw tables["CFF "] != nil || tables["CFF2"] != nil ? .unsupportedOutlines : .missingTable("glyf")
        }
        let head = try table("head", minimum: 54)
        let hhea = try table("hhea", minimum: 36)
        let maxp = try table("maxp", minimum: 6)
        let reader = SFNTReader(bytes: bytes)

        let numberOfHMetrics = reader.uint16(at: hhea.lowerBound + 34)
        self.storage = try Storage(
            bytes: bytes,
            glyf: table("glyf"),
            loca: table("loca"),
            hmtx: table("hmtx"),
            characterMap: tables["cmap"].flatMap { Self.findCharacterMap(in: $0, reader: reader) },
            numberOfHMetrics: numberOfHMetrics,
            isLongLoca: reader.int16(at: head.lowerBound + 50) == 1
        )
        self.unitsPerEm = reader.uint16(at: head.lowerBound + 18)
        self.ascender = reader.int16(at: hhea.lowerBound + 4)
        self.descender = reader.int16(at: hhea.lowerBound + 6)
        self.glyphCount = reader.uint16(at: maxp.lowerBound + 4)
        guard unitsPerEm > 0, glyphCount > 0, numberOfHMetrics > 0 else { throw .invalidData }

        if let os2 = tables["OS/2"], os2.count >= 64 {
            self.weight = reader.uint16(at: os2.lowerBound + 4)
            // fsSelection bit 0 ITALIC, bit 9 OBLIQUE
            self.isItalic = reader.uint16(at: os2.lowerBound + 62) & 0x201 != 0
        } else {
            self.weight = 400
            // macStyle bit 1
            self.isItalic = reader.uint16(at: head.lowerBound + 44) & 0x2 != 0
        }

        let names = tables["name"].map { Self.readNames(in: $0, reader: reader) } ?? [:]
        self.familyName = names[16] ?? names[1]
        self.fullName = names[4]
        self.postScriptName = names[6]
    }

    /// The glyph the font draws for a scalar, or nil when it has none
    public func glyph(for scalar: Unicode.Scalar) -> GlyphID? {
        guard let characterMap else { return nil }
        let reader = SFNTReader(bytes: bytes)
        let glyph: Int
        switch characterMap.format {
        case .segmentMapping:
            glyph = Self.lookupFormat4(Int(scalar.value), at: characterMap.offset, reader: reader)
        case .segmentedCoverage:
            glyph = Self.lookupFormat12(Int(scalar.value), at: characterMap.offset, reader: reader)
        }
        guard glyph > 0, glyph < glyphCount else { return nil }
        return GlyphID(UInt16(glyph))
    }

    /// How far a glyph moves the pen, in font units; 0 for a glyph the font doesn't have
    public func advance(of glyph: GlyphID) -> Int {
        guard Int(glyph.rawValue) < glyphCount else { return 0 }
        // glyphs past the last metric share its advance
        let index = min(Int(glyph.rawValue), numberOfHMetrics - 1)
        let offset = hmtx.lowerBound + index * 4
        guard offset + 2 <= hmtx.upperBound else { return 0 }
        return SFNTReader(bytes: bytes).uint16(at: offset)
    }

    /// The outline of a glyph, in font units with y up. The components of a composite glyph are placed by their
    /// offsets and transforms. Empty for a glyph with no outline, like a space, or one the font doesn't have.
    public func outline(of glyph: GlyphID) -> GlyphOutline {
        var segments = [GlyphOutline.Segment]()
        var budget = OutlineBudget()
        appendOutline(of: Int(glyph.rawValue), transform: .identity, depth: 0, budget: &budget, to: &segments)
        return GlyphOutline(segments: segments)
    }

    /// Lays out `text` on one line: each Unicode scalar becomes the glyph `cmap` maps it to, placed after the last
    /// by its advance width. There is no kerning, no ligatures or other GSUB/GPOS features, no mark positioning and
    /// no bidirectional reordering.
    /// - Parameters:
    ///   - text: The text to lay out.
    ///   - size: The font size to scale positions and advances to, or nil to keep them in font units.
    public func layout(_ text: String, size: Double? = nil) -> TextLayout {
        let scale = size.map { $0 / Double(unitsPerEm) } ?? 1
        var glyphs = [TextLayout.Glyph]()
        var missing = [Unicode.Scalar]()
        var seen = Set<Unicode.Scalar>()
        var pen = 0
        for index in text.unicodeScalars.indices {
            let scalar = text.unicodeScalars[index]
            let glyph = self.glyph(for: scalar)
            if glyph == nil, seen.insert(scalar).inserted {
                missing.append(scalar)
            }
            let id = glyph ?? .notdef
            let advance = advance(of: id)
            glyphs.append(
                TextLayout.Glyph(id: id, x: Double(pen) * scale, advance: Double(advance) * scale, index: index)
            )
            pen += advance
        }
        return TextLayout(glyphs: glyphs, width: Double(pen) * scale, missing: missing)
    }
}

// MARK: - sfnt

extension FontFace {

    /// The bytes of the sfnt font in `data`, decompressing WOFF and WOFF2
    static func decodeSFNT(_ data: Data) throws(FontFaceError) -> [UInt8] {
        // the decoders read from index 0, which a slice of other data doesn't start at
        let bytes = [UInt8](data)
        guard bytes.count >= 4 else { throw .invalidData }
        let signature = UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16 | UInt32(bytes[2]) << 8 | UInt32(bytes[3])
        switch signature {
        case 0x0001_0000, 0x4F54_544F:  // TrueType, OpenType (OTTO)
            return bytes
        case 0x774F_4646:  // wOFF
            do { return try [UInt8](WOFF(data: Data(bytes)).fontData) } catch { throw .invalidData }
        case 0x774F_4632:  // wOF2
            do { return try [UInt8](WOFF2(data: Data(bytes)).fontData) } catch { throw .invalidData }
        default:  // including ttcf, a TrueType collection
            throw .unsupportedFormat
        }
    }

    /// The range of each table in `bytes` by tag, leaving out tables that don't lie inside it
    static func readTableDirectory(_ bytes: [UInt8]) throws(FontFaceError) -> [String: Range<Int>] {
        let data = Data(bytes)
        let ttf: TTF
        do { ttf = try TTF(data: data) } catch { throw .invalidData }
        var tables = [String: Range<Int>]()
        for table in ttf.tables {
            guard let range = data.byteRange(offset: table.offset, length: table.length) else { continue }
            tables[table.tag] = range
        }
        return tables
    }
}
