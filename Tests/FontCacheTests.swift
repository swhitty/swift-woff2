//
//  FontCacheTests.swift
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

import Foundation
import Testing
@testable import WOFF2

struct FontCacheTests {

    @Test
    func `loads a font file once`() throws {
        let cache = FontCache()
        let key = try FontCache.Key.url(Bundle.test.url(forResource: "Roboto-Regular.woff2"))
        let first = try cache.face(for: key)
        let second = try cache.face(for: key)
        #expect(first.storage === second.storage)
    }

    @Test
    func `FontFace reads bundle files through the shared cache`() throws {
        let first = try FontFace(filename: "Roboto-Regular.woff2", in: .test)
        let second = try FontFace(filename: "Roboto-Regular.woff2", in: .test)
        let url = try FontFace(contentsOf: Bundle.test.url(forResource: "Roboto-Regular.woff2"))
        #expect(first.postScriptName == "RobotoRegular")
        #expect(first.storage === second.storage)
        #expect(first.storage === url.storage)
    }

    @Test
    func `FontFace reads data through the shared cache`() throws {
        let data = try Data(contentsOf: Bundle.test.url(forResource: "Silkscreen-Regular.woff2"))
        let first = try FontFace(data: data)
        let second = try FontFace(data: data)
        #expect(first.storage === second.storage)
    }

    @Test
    func `missing bundle file is not found`() {
        #expect(throws: FontFaceError.resourceNotFound("Missing.woff2")) {
            try FontFace(filename: "Missing.woff2", in: .test)
        }
    }

    @Test
    func `missing file is not found`() {
        let url = URL(fileURLWithPath: "/missing/Missing.ttf")
        #expect(throws: FontFaceError.resourceNotFound("Missing.ttf")) {
            try FontFace(contentsOf: url)
        }
    }

    @Test
    func `keeps a CFF font`() throws {
        let cache = FontCache()
        let key = try FontCache.Key.url(Bundle.test.url(forResource: "SourceCodePro-Regular.otf"))
        #expect(try cache.face(for: key).outlineFormat == .cff)
        #expect(cache.contains(key))
    }

    @Test
    func `drops the least recently used data over budget`() throws {
        let cache = FontCache(budget: 200_000)
        let roboto = try FontCache.Key.data(Data(contentsOf: Bundle.test.url(forResource: "Roboto-Regular.ttf")))
        let silkscreen = try FontCache.Key.data(
            Data(contentsOf: Bundle.test.url(forResource: "Silkscreen-Regular.ttf"))
        )
        let woff2 = try FontCache.Key.data(Data(contentsOf: Bundle.test.url(forResource: "Silkscreen-Regular.woff2")))

        _ = try cache.face(for: roboto)
        _ = try cache.face(for: silkscreen)
        #expect(cache.contains(roboto))
        #expect(cache.contains(silkscreen))

        // over budget: Roboto is the least recently used
        _ = try cache.face(for: woff2)
        #expect(!cache.contains(roboto))
        #expect(cache.contains(silkscreen))
        #expect(cache.contains(woff2))
    }

    @Test
    func `keeps the newest font even over budget`() throws {
        let cache = FontCache(budget: 0)
        let url = try FontCache.Key.url(Bundle.test.url(forResource: "Roboto-Regular.ttf"))
        let first = try FontCache.Key.data(Data(contentsOf: Bundle.test.url(forResource: "Silkscreen-Regular.ttf")))
        let second = try FontCache.Key.data(Data(contentsOf: Bundle.test.url(forResource: "Roboto-Regular.ttf")))

        _ = try cache.face(for: url)
        _ = try cache.face(for: first)
        // the newest font is kept even over budget
        #expect(cache.contains(first))

        _ = try cache.face(for: second)
        #expect(!cache.contains(first))
        #expect(cache.contains(second))
        #expect(cache.contains(url))
    }

    @Test
    func `drops a WOFF2 file over budget`() throws {
        let cache = FontCache(budget: 0)
        let roboto = try FontCache.Key.url(Bundle.test.url(forResource: "Roboto-Regular.woff2"))
        let silkscreen = try FontCache.Key.url(Bundle.test.url(forResource: "Silkscreen-Regular.woff2"))

        _ = try cache.face(for: roboto)
        #expect(cache.contains(roboto))
        _ = try cache.face(for: silkscreen)
        #expect(!cache.contains(roboto))
        #expect(cache.contains(silkscreen))
    }

    @Test(arguments: ["Roboto-Regular.ttf", "SourceCodePro-Regular.otf"])
    func `never drops a TrueType or OpenType file`(name: String) throws {
        let cache = FontCache(budget: 0)
        let file = try FontCache.Key.url(Bundle.test.url(forResource: name))
        _ = try cache.face(for: file)
        for other in ["Roboto-Regular.woff2", "Silkscreen-Regular.woff2"] {
            _ = try cache.face(for: .url(Bundle.test.url(forResource: other)))
        }
        _ = try cache.face(for: .data(Data(contentsOf: Bundle.test.url(forResource: "Silkscreen-Regular.ttf"))))
        #expect(cache.contains(file))
    }

    #if canImport(CoreText)
    @Test
    func `dropped registered file is not registered again`() throws {
        let cache = FontCache(budget: 0)
        let roboto = try FontCache.Key.url(Bundle.test.url(forResource: "Roboto-Medium-Latin.woff2"))
        let silkscreen = try FontCache.Key.url(Bundle.test.url(forResource: "Silkscreen-Regular.woff2"))
        let name = try #require(cache.registeredPostScriptName(for: roboto))

        _ = try cache.face(for: silkscreen)
        #expect(!cache.contains(roboto))

        #expect(cache.registeredPostScriptName(for: roboto) == name)
        #expect(cache.isRegistered(roboto))
    }

    @Test
    func `registers a font FontFace already loaded`() throws {
        let cache = FontCache()
        let key = try FontCache.Key.url(Bundle.test.url(forResource: "Roboto-Regular.woff2"))
        let face = try cache.face(for: key)
        #expect(!cache.isRegistered(key))

        #expect(cache.registeredPostScriptName(for: key) == "RobotoRegular")
        #expect(cache.isRegistered(key))
        #expect(try cache.face(for: key).storage === face.storage)
    }

    @Test
    func `FontFace reads a font already registered`() throws {
        let cache = FontCache()
        let key = try FontCache.Key.url(Bundle.test.url(forResource: "Silkscreen-Regular.woff2"))
        let name = try #require(cache.registeredPostScriptName(for: key))
        #expect(cache.isRegistered(key))

        let face = try cache.face(for: key)
        #expect(face.postScriptName == name)
        #expect(cache.registeredPostScriptName(for: key) == name)
    }

    @Test
    func `registers a CFF font`() throws {
        let cache = FontCache()
        let key = try FontCache.Key.url(Bundle.test.url(forResource: "SourceCodePro-Regular.otf"))
        #expect(cache.registeredPostScriptName(for: key) == "SourceCodePro-Regular")
        #expect(cache.isRegistered(key))
        #expect(try cache.face(for: key).outlineFormat == .cff)
    }

    @Test
    func `keeps the font registered first under a name`() throws {
        // a different font with the name registered outside the cache, as another file would be
        let other = try Data.roboto(postScriptName: "WOFF2TestTake", unitsPerEm: 1000)
        let cgFont = try #require(CGDataProvider(data: other as CFData).flatMap { CGFont($0) })
        #expect(CTFontManagerRegisterGraphicsFont(cgFont, nil))

        let cache = FontCache()
        let key = try FontCache.Key.data(Data.roboto(postScriptName: "WOFF2TestTake"))
        #expect(cache.registeredPostScriptName(for: key) == "WOFF2TestTake")
        #expect(cache.registration(key) == .alreadyRegistered(postScriptName: "WOFF2TestTake"))
        #expect(cache.isRegistered(key))
        // the name finds the original font
        #expect(CTFontGetUnitsPerEm(CTFontCreateWithName("WOFF2TestTake" as CFString, 0, nil)) == 1000)
    }

    @Test
    func `keeps the font this process registered under a name`() throws {
        let first = try FontCache.Key.data(Data.roboto(postScriptName: "WOFF2TestSame"))
        let second = try FontCache.Key.data(Data.roboto(postScriptName: "WOFF2TestSame", unitsPerEm: 1000))
        let firstCache = FontCache()
        #expect(firstCache.registeredPostScriptName(for: first) == "WOFF2TestSame")
        #expect(firstCache.registration(first) == .registered(postScriptName: "WOFF2TestSame"))

        let cache = FontCache()
        #expect(cache.registeredPostScriptName(for: second) == "WOFF2TestSame")
        #expect(cache.registration(second) == .alreadyRegistered(postScriptName: "WOFF2TestSame"))
        #expect(CTFontGetUnitsPerEm(CTFontCreateWithName("WOFF2TestSame" as CFString, 0, nil)) == 2048)
    }

    @Test
    func `keeps an installed font with the name`() throws {
        let cache = FontCache()
        let key = try FontCache.Key.data(Data.roboto(postScriptName: "Menlo-Regular"))
        #expect(cache.registeredPostScriptName(for: key) == "Menlo-Regular")
        #expect(cache.registration(key) == .alreadyRegistered(postScriptName: "Menlo-Regular"))
        // Menlo, not Roboto with its name
        #expect(CTFontGetGlyphCount(CTFontCreateWithName("Menlo-Regular" as CFString, 0, nil)) != 1250)
    }

    @Test
    func `fails to register a font CoreText can't read`() {
        let cache = FontCache()
        let key = FontCache.Key.data(Data("true".utf8) + Data(count: 12))
        #expect(cache.registeredPostScriptName(for: key) == nil)
        #expect(cache.registration(key) == .failed)
        #expect(!cache.isRegistered(key))
    }

    @Test
    func `finds a font by PostScript name only`() throws {
        #expect(FontCache.isAvailable("Helvetica"))
        #expect(!FontCache.isAvailable("WOFF2TestNone"))
        // a family name finds Menlo-Regular, which is not this name
        #expect(!FontCache.isAvailable("Menlo"))

        let data = try Data.roboto(postScriptName: "WOFF2TestFind")
        let cgFont = try #require(CGDataProvider(data: data as CFData).flatMap { CGFont($0) })
        #expect(!FontCache.isAvailable("WOFF2TestFind"))
        #expect(CTFontManagerRegisterGraphicsFont(cgFont, nil))
        #expect(FontCache.isAvailable("WOFF2TestFind"))
    }

    @Test
    func `dropped data font is still registered`() throws {
        let cache = FontCache(budget: 0)
        let silkscreen = try FontCache.Key.data(
            Data(contentsOf: Bundle.test.url(forResource: "Silkscreen-Regular.ttf"))
        )
        let roboto = try FontCache.Key.data(Data(contentsOf: Bundle.test.url(forResource: "Roboto-Regular.ttf")))
        let name = try #require(cache.registeredPostScriptName(for: silkscreen))

        _ = try cache.face(for: roboto)
        #expect(!cache.contains(silkscreen))

        #expect(cache.registeredPostScriptName(for: silkscreen) == name)
        #expect(cache.isRegistered(silkscreen))
    }
    #endif
}

#if canImport(CoreText)
import CoreText

private extension Data {

    /// Roboto-Regular.ttf with its PostScript name replaced by `name`, which has the same length, and optionally a
    /// different `unitsPerEm` so that it's a different font
    static func roboto(postScriptName name: String, unitsPerEm: UInt16 = 2048) throws -> Data {
        let original = "RobotoRegular"
        precondition(name.utf8.count == original.utf8.count)
        var data = try Data(contentsOf: Bundle.test.url(forResource: "Roboto-Regular.ttf"))
        // the name table holds it as ASCII for Macintosh and as UTF-16BE for Windows
        for (from, to) in [(Data(original.utf8), Data(name.utf8)), (original.utf16BE, name.utf16BE)] {
            while let range = data.firstRange(of: from) {
                data.replaceSubrange(range, with: to)
            }
        }
        let head = try #require(FontFace.readTableDirectory(data)["head"])
        data[head.lowerBound + 18] = UInt8(unitsPerEm >> 8)
        data[head.lowerBound + 19] = UInt8(unitsPerEm & 0xFF)
        return data
    }
}

private extension String {
    var utf16BE: Data {
        Data(utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] })
    }
}
#endif
