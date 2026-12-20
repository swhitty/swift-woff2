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
///
/// Registration fails when CoreText refuses the font, or when looking the font up by its PostScript name afterwards
/// finds a different font, such as another file registered first with the same name, because SwiftUI, UIKit and
/// AppKit would then draw that font instead. A font this process registered from another URL or `Data` is the
/// exception: its name is returned, as the same font.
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
        /// Whether the font was registered with CoreText, once that's been tried
        var registration: Registration?
        /// When the entry was last used, to drop the least recently used
        var lastUse = 0
    }

    /// What happened when a font was registered with CoreText
    enum Registration: Hashable {
        /// Registered, or already registered by this process, under CoreText's PostScript name for the font
        case registered(postScriptName: String)
        /// CoreText can't read the font, or another font has its PostScript name
        case failed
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

    /// What happened when a font in the cache was registered with CoreText, or nil before it's tried
    func registration(_ key: Key) -> Registration? {
        lock.lock()
        defer { lock.unlock() }
        return entries[key]?.registration
    }

    /// Whether a font in the cache is registered with CoreText
    func isRegistered(_ key: Key) -> Bool {
        if case .registered = registration(key) { true } else { false }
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
    /// nil when it can't be loaded or registered
    func registeredPostScriptName(for key: Key) -> String? {
        registeredPostScriptName(for: key, verify: Self.isFound)
    }

    /// As `registeredPostScriptName(for:)`, checking that a registered font is found by its name with `verify`
    func registeredPostScriptName(
        for key: Key,
        verify: (_ cgFont: CGFont, _ postScriptName: String) -> Bool
    ) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard var entry = try? loadEntry(for: key) else { return nil }
        if entry.registration == nil {
            entry.registration = Self.register(entry.sfnt, verify: verify)
            entries[key] = entry
        }
        guard case .registered(let postScriptName) = entry.registration else { return nil }
        return postScriptName
    }

    /// Registers a font with CoreText, unless this process already registered a font with its PostScript name
    private static func register(_ sfnt: Data, verify: (CGFont, String) -> Bool) -> Registration {
        guard let provider = CGDataProvider(data: sfnt as CFData),
            let cgFont = CGFont(provider),
            let postScriptName = cgFont.postScriptName as String?
        else {
            return .failed
        }
        return registeredNames.withLock { names in
            if names.contains(postScriptName) {
                return .registered(postScriptName: postScriptName)
            }
            guard CTFontManagerRegisterGraphicsFont(cgFont, nil) else { return .failed }
            // CoreText accepts a font whose name is taken, and the name may then find the other font
            guard verify(cgFont, postScriptName) else {
                CTFontManagerUnregisterGraphicsFont(cgFont, nil)
                return .failed
            }
            names.insert(postScriptName)
            return .registered(postScriptName: postScriptName)
        }
    }

    /// Whether looking up `postScriptName` finds `cgFont`, compared by `head` table, which holds the checksum of the
    /// whole font
    static func isFound(_ cgFont: CGFont, byName postScriptName: String) -> Bool {
        let tag = CTFontTableTag(kCTFontTableHead)
        let found = CTFontCreateWithName(postScriptName as CFString, 12, nil)
        guard let head = cgFont.table(for: tag) as Data?,
            let foundHead = CTFontCopyTable(found, tag, []) as Data?
        else {
            return false
        }
        return head == foundHead
    }

    /// The PostScript names this process registered with CoreText. Registration is for the whole process, so these
    /// are shared by every cache and kept after their entries are dropped.
    private static let registeredNames = RegisteredNames()

    private final class RegisteredNames: @unchecked Sendable {
        private let lock = NSLock()
        private var names = Set<String>()

        func withLock<Result>(_ body: (inout Set<String>) -> Result) -> Result {
            lock.lock()
            defer { lock.unlock() }
            return body(&names)
        }
    }
}
#endif
