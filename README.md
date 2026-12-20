[![Build](https://github.com/swhitty/swift-woff2/actions/workflows/build.yml/badge.svg)](https://github.com/swhitty/swift-woff2/actions/workflows/build.yml)
[![Codecov](https://codecov.io/gh/swhitty/swift-woff2/graphs/badge.svg)](https://codecov.io/gh/swhitty/swift-woff2)
[![Platforms](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fswhitty%2Fswift-woff2%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/swhitty/swift-woff2)
[![Swift 6.2](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fswhitty%2Fswift-woff2%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/swhitty/swift-woff2)


# swift-woff2

A native Swift library for decoding WOFF2, WOFF, TTF, and OTF font files.

## Features

- Extensions for `UIFont`, `NSFont`, and SwiftUI `Font` to load WOFF2, WOFF, TTF, and OTF fonts
- Dynamically load fonts from your app bundle or downloaded `Data`
- Supports Dynamic Type scaling with `relativeTo:` parameter
- Read glyph outlines, metrics and names, and lay out simple text, on any platform including Linux
- Pure Swift, with no package dependencies. On Linux it links the system zlib and Brotli libraries (`zlib1g-dev`, `libbrotli-dev`)

## Installation

Requires Swift 6.2 or later (Xcode 26 or later).

### Swift Package Manager

Add the following to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/swhitty/swift-woff2.git", from: "0.2.0")
]
```

### Linux

On Linux the package decodes with the system zlib and Brotli libraries, so install the Brotli headers before building:

```bash
apt-get install -y libbrotli-dev
```

The `UIFont`, `NSFont` and SwiftUI `Font` extensions need CoreGraphics and CoreText, so they are available on Apple platforms only.

## Usage

The font format is auto-detected from the file contents, so the same API works for WOFF2, WOFF, TTF, and OTF files.

### SwiftUI

Load fonts directly from your app bundle:

```swift
import SwiftUI
import WOFF2

struct ContentView: View {
    var body: some View {
        Text("Hello, World!")
            .font(.custom(filename: "Silkscreen-Regular.woff2", size: 16))
    }
}
```

Load a font from `Data` (e.g., downloaded from a server):

```swift
let (data, _) = try await URLSession.shared.data(from: fontURL)

Text("Hello, World!")
    .font(.custom(data: data, size: 24))

// With a fixed size (does not scale with Dynamic Type)
Text("Hello, World!")
    .font(.custom(data: data, fixedSize: 24))
```

### UIKit

```swift
import UIKit
import WOFF2

label.font = UIFont(filename: "Silkscreen-Regular.woff2", size: 16)

// With Dynamic Type scaling
label.font = .scaledFont(filename: "Silkscreen-Regular.woff2", size: 17, relativeTo: .body)

// From Data
label.font = UIFont(data: fontData, size: 16)
label.font = .scaledFont(data: fontData, size: 17, relativeTo: .body)
```

### AppKit

```swift
import AppKit
import WOFF2

textField.font = NSFont(filename: "Silkscreen-Regular.woff2", size: 16)

// From Data
textField.font = NSFont(data: fontData, size: 16)
```

### Glyph Outlines and Layout

`FontFace` reads a font's metrics, names, glyphs and outlines straight from its tables. It uses no CoreText, CoreGraphics or Compression, so it works on Linux too.

```swift
import WOFF2

let font = try FontFace(filename: "Roboto-Regular.woff2")  // or FontFace(data:), FontFace(contentsOf:)
font.fullName    // "Roboto"
font.unitsPerEm  // 2048

// Metrics are in font units, with y up
font.ascender             // 1900, from hhea
font.descender            // -500
font.lineGap              // 0
font.typographicAscender  // 1536, from OS/2; nil without an OS/2 table
font.typographicDescender // -512
font.typographicLineGap   // 102
font.capHeight            // 1456, from OS/2 version 2 and later; else nil
font.xHeight              // 1082

// Outlines are in font units, with y up
if let glyph = font.glyph(for: "A") {
    for segment in font.outline(of: glyph) {
        switch segment {
        case .move(let point): print("move", point.x, point.y)
        case .line(let point): print("line", point.x, point.y)
        case .quadratic(let control, let point): print("quad", control, point)
        case .close: print("close")
        }
    }
}
```

Fonts are cached, and `FontFace` shares its cache with `Font.custom(filename:)`, `UIFont` and `NSFont`, so a font both drawn by SwiftUI and read as a `FontFace` is loaded and decoded once. TrueType and OpenType files are memory-mapped and kept, since the system can purge their pages. Decoded WOFF and WOFF2 files, and fonts passed as `Data`, are kept up to 32 MB, dropping the least recently used; a dropped font stays registered with CoreText. A font is registered only when no font has its PostScript name yet: when one is already registered or installed under the name, that original registration is kept and its name returned.

Lay out a string on one line, scaled to a font size:

```swift
let layout = font.layout("Hello", size: 24)
for glyph in layout.glyphs {
    let outline = font.outline(of: glyph.id)
    // draw outline scaled by 24 / font.unitsPerEm, offset by glyph.x
}
layout.width    // total advance
layout.missing  // scalars the font has no glyph for, drawn as .notdef
```

Limits:

- Outlines come from TrueType `glyf` tables only. Fonts with CFF or CFF2 (PostScript) outlines, or only bitmaps (`sbix`, `CBDT`), still read their metrics, names, glyphs and layout, but `outline(of:)` is empty for them. `font.outlineFormat` is `.trueType`, `.cff` or `.none`.
- TrueType collections (`.ttc`) are not supported.
- Layout is one glyph per Unicode scalar from `cmap`, placed by advance width. There is no kerning, no ligatures or other GSUB/GPOS features, no mark positioning and no bidirectional text.
- WOFF and WOFF2 fonts are decoded on Apple platforms and on Linux, where `libbrotli-dev` must be installed. Other platforms can read TTF and OTF only.

## Supported Formats

| Format | Extension | Description |
|--------|-----------|-------------|
| WOFF2 | `.woff2` | Web Open Font Format 2.0 (Brotli compressed) |
| WOFF | `.woff` | Web Open Font Format 1.0 (zlib compressed) |
| TTF | `.ttf` | TrueType Font |
| OTF | `.otf` | OpenType Font |

## Limitations

- WOFF2 glyf/loca transform is implemented for TrueType outlines only
- CFF/CFF2 (PostScript) outline transforms are not yet supported

## Credits

Primarily the work of Simon Whitty, leaning heavily on [Claude Opus 4.5](https://www.anthropic.com/claude/opus), [google/woff2](https://github.com/google/woff2), and [fontkit](https://github.com/foliojs/fontkit).

## License

swift-woff2 is available under the zlib license. See the LICENSE file for more info.
