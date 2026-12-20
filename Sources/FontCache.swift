//
//  FontCache.swift
//  swift-woff2
//
//  Created by Simon Whitty on 8/2/26.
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

import Foundation

#if canImport(CoreText)
import CoreText
#endif

/// The fonts loaded by `FontFace` and by the SwiftUI, UIKit and AppKit extensions, shared so that each font is read
/// and decoded once.
///
/// Loading has two stages. The first, on every platform, reads the font and decodes WOFF or WOFF2 to TrueType or
/// OpenType bytes; `FontFace` is parsed from those bytes when it's first asked for. The second, only where CoreText
/// is available, registers the bytes with CoreText when SwiftUI, UIKit or AppKit needs a font by name.
///
/// Memory the system can't purge counts against `budget`, and the least recently used fonts are dropped to keep
/// within it:
/// - A TrueType or OpenType file loaded from a URL costs nothing and is never dropped: its bytes are the
///   memory-mapped file, which the system can purge under memory pressure and read again.
/// - A WOFF or WOFF2 file loaded from a URL costs its decoded bytes, which are on the heap. The mapped file is
///   released once it's decoded.
/// - A font passed as `Data` costs that data and any decoded bytes.
///
/// Registered fonts may be dropped too, since CoreText keeps the bytes of a font it has registered. A dropped font
/// stays registered, and loading it again doesn't register it a second time.
final class FontCache: @unchecked Sendable {

    static let shared = FontCache()

    enum Key: Hashable, Sendable {
        /// A font file, read memory-mapped
        case url(URL)
        /// Font data passed in directly
        case data(Data)
    }

    /// The bytes the cache keeps that the system can't purge, before it drops the least recently used fonts
    let budget: Int

    private let lock = NSLock()
    private var entries = [Key: Entry]()
    /// The bytes counted against `budget`
    private var size = 0
    private var clock = 0
    /// PostScript names of the fonts registered with CoreText, kept after their entries are dropped
    private var registeredNames = Set<String>()

    init(budget: Int = 32 * 1024 * 1024) {
        self.budget = budget
    }

    struct Entry {
        /// The TrueType or OpenType bytes
        let sfnt: Data
        /// The bytes the entry holds that the system can't purge, counted against the budget
        let size: Int
        /// The `FontFace` read from `sfnt`, once it's asked for
        var face: Result<FontFace, FontFaceError>?
        /// Whether the font is registered with CoreText
        var isRegistered = false
        /// CoreText's PostScript name for the font, once it's registered
        var postScriptName: String?
        /// When the entry was last used, to drop the least recently used
        var lastUse = 0
    }

    // MARK: - Stage 1: load and decode

    /// The `FontFace` for a font, loading and decoding it the first time
    func face(for key: Key) throws(FontFaceError) -> FontFace {
        lock.lock()
        defer { lock.unlock() }
        var entry = try loadEntry(for: key)
        let face: Result<FontFace, FontFaceError>
        if let cached = entry.face {
            face = cached
        } else {
            do throws(FontFaceError) {
                face = .success(try FontFace(sfnt: entry.sfnt))
            } catch {
                face = .failure(error)
            }
            entry.face = face
            entries[key] = entry
        }
        return try face.get()
    }

    /// The entry for a font, loading and decoding it the first time. Call with the lock held.
    private func loadEntry(for key: Key) throws(FontFaceError) -> Entry {
        clock += 1
        if var entry = entries[key] {
            entry.lastUse = clock
            entries[key] = entry
            return entry
        }

        let sfnt: Data
        let size: Int
        switch key {
        case .url(let url):
            let data: Data
            do {
                data = try Data(contentsOf: url, options: .mappedIfSafe)
            } catch {
                throw .resourceNotFound(url.lastPathComponent)
            }
            sfnt = try FontFace.decodeSFNT(data)
            // a TrueType or OpenType file stays mapped, while decoded WOFF or WOFF2 bytes are on the heap
            size = sfnt.count == data.count ? 0 : sfnt.count
        case .data(let data):
            sfnt = try FontFace.decodeSFNT(data)
            // a TrueType font is kept as given, so its bytes are counted once
            size = data.count + (sfnt.count == data.count ? 0 : sfnt.count)
        }

        let entry = Entry(sfnt: sfnt, size: size, lastUse: clock)
        entries[key] = entry
        self.size += size
        dropLeastRecentlyUsed(keeping: key)
        return entry
    }

    /// Drops the least recently used fonts that count against the budget until the rest fit, except `key`, which
    /// is kept even when it doesn't fit alone. Call with the lock held.
    private func dropLeastRecentlyUsed(keeping key: Key) {
        while size > budget {
            let oldest = entries.filter { $0.value.size > 0 && $0.key != key }.min {
                $0.value.lastUse < $1.value.lastUse
            }
            guard let oldest else { return }
            entries[oldest.key] = nil
            size -= oldest.value.size
        }
    }

    // MARK: - Inspection

    /// Whether the cache holds a font
    func contains(_ key: Key) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return entries[key] != nil
    }

    /// Whether a font in the cache is registered with CoreText
    func isRegistered(_ key: Key) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return entries[key]?.isRegistered ?? false
    }
}

extension FontCache.Key {

    /// The key of a font file in a bundle, or nil when the bundle doesn't have it
    static func resource(_ name: String, in bundle: Bundle) -> Self? {
        bundle.url(forResource: name, withExtension: nil).map { .url($0.standardizedFileURL) }
    }
}

// MARK: - Stage 2: register with CoreText

#if canImport(CoreText)
extension FontCache {

    /// The PostScript name to ask CoreText for a font by, loading the font and registering it the first time;
    /// nil when it can't be loaded or CoreText can't read it
    func registeredPostScriptName(for key: Key) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard var entry = try? loadEntry(for: key) else { return nil }
        if entry.isRegistered {
            return entry.postScriptName
        }
        guard let provider = CGDataProvider(data: entry.sfnt as CFData),
            let cgFont = CGFont(provider),
            let postScriptName = cgFont.postScriptName as String?
        else {
            return nil
        }
        // another key may have registered the same font
        if registeredNames.insert(postScriptName).inserted {
            CTFontManagerRegisterGraphicsFont(cgFont, nil)
        }
        entry.isRegistered = true
        entry.postScriptName = postScriptName
        entries[key] = entry
        return postScriptName
    }
}
#endif
