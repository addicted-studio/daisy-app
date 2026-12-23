// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  DaisyBrandFont.swift
//  Daisy
//
//  Onest is Daisy’s brand typeface (SIL OFL 1.1, Onest-OFL.txt). It sets
//  screen titles and large numbers; everything smaller stays in the system
//  font, so the app still reads as a Mac app. The site and the adverts use
//  the same family, which Apple’s own fonts are not licensed for.
//

import CoreText
import SwiftUI

enum DaisyBrandFont {
    static let family = "Onest"

    /// Makes the bundled font available to this process. Call once, before
    /// the first view is drawn.
    static func register() {
        guard let url = Bundle.main.url(forResource: "Onest", withExtension: "ttf") else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }

    /// Onest is one variable file: the weight is set on its `wght` axis.
    static func font(size: CGFloat, weight: CGFloat = 600) -> Font {
        let wghtAxis = 2_003_265_652  // "wght"
        let attributes: [CFString: Any] = [
            kCTFontFamilyNameAttribute: family,
            kCTFontVariationAttribute: [wghtAxis: weight],
        ]
        let descriptor = CTFontDescriptorCreateWithAttributes(attributes as CFDictionary)
        return Font(CTFontCreateWithFontDescriptor(descriptor, size, nil))
    }
}

extension Font {
    /// Screen title or greeting: Onest at the Mac’s large-title size.
    static var daisyLargeTitle: Font { DaisyBrandFont.font(size: 28) }
    /// The heading of a sheet or a window, at the Mac’s title2 size.
    static var daisyTitle: Font { DaisyBrandFont.font(size: 17) }
    /// A large number on a stat tile.
    static var daisyStat: Font { DaisyBrandFont.font(size: 22) }
    /// Any other display size.
    static func daisyDisplay(size: CGFloat) -> Font { DaisyBrandFont.font(size: size) }
}
