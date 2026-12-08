import AppKit
import CoreText
import Foundation
import KenarNevisCoreBindings

/// Manages bundled `Vazirmatn` registration, local macOS font discovery, and CoreText
/// `kCTFontCascadeListAttribute` descriptors pairing a Persian primary font with a Latin fallback.
@MainActor
public final class FontCascadeManager {
    public static let shared = FontCascadeManager()

    private var didRegisterBundled = false
    private var cachedFamilies: [String]?

    private init() {}

    public func registerBundledFonts() {
        guard !didRegisterBundled else { return }
        didRegisterBundled = true

        var candidateURLs: [URL] = []

        #if SWIFT_PACKAGE
        if let moduleFontsDir = Bundle.module.url(forResource: "Fonts", withExtension: nil),
           let items = try? FileManager.default.contentsOfDirectory(
               at: moduleFontsDir,
               includingPropertiesForKeys: nil
           )
        {
            candidateURLs.append(contentsOf: items)
        }
        #endif

        if let mainFontsDir = Bundle.main.resourceURL?.appendingPathComponent("Fonts"),
           let items = try? FileManager.default.contentsOfDirectory(
               at: mainFontsDir,
               includingPropertiesForKeys: nil
           )
        {
            candidateURLs.append(contentsOf: items)
        }

        if let directMain = Bundle.main.url(
            forResource: "Vazirmatn-Variable",
            withExtension: "ttf"
        ) {
            candidateURLs.append(directMain)
        }

        for url in candidateURLs where ["ttf", "otf", "ttc"].contains(url.pathExtension.lowercased()) {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        cachedFamilies = nil
    }

    /// Returns all font families installed locally on macOS plus bundled `Vazirmatn`,
    /// surfacing common Persian families at the top for fast selection.
    public func availableFontFamilies() -> [String] {
        registerBundledFonts()
        if let cachedFamilies {
            return cachedFamilies
        }

        var familySet = Set<String>()
        if let cfNames = CTFontManagerCopyAvailableFontFamilyNames() as? [String] {
            for name in cfNames where !name.hasPrefix(".") {
                familySet.insert(name)
            }
        }
        for name in NSFontManager.shared.availableFontFamilies where !name.hasPrefix(".") {
            familySet.insert(name)
        }
        familySet.insert("Vazirmatn")

        let preferredPersianOrder = [
            "Vazirmatn",
            "Dana",
            "IRANSansX",
            "IRANSans",
            "Yekan Bakh",
            "Kalameh",
            "Estedad",
            "Sahel",
            "Shabnam",
            "Samim",
            "Parastoo",
            "Geeza Pro",
            "SF Pro Text",
        ]

        var ordered: [String] = []
        for preferred in preferredPersianOrder where familySet.contains(preferred) {
            ordered.append(preferred)
            familySet.remove(preferred)
        }
        ordered.append(contentsOf: familySet.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
        cachedFamilies = ordered
        return ordered
    }

    /// Build a CoreText-cascaded `NSFont` pairing the primary Persian family with the Latin fallback.
    public func cascadedFont(
        pairing: FontPairing,
        blockOverride: BlockFontOverride? = nil,
        sizeScale: CGFloat = 1.0,
        bold: Bool = false,
        italic: Bool = false,
        monospaced: Bool = false
    ) -> NSFont {
        registerBundledFonts()

        let baseSize = CGFloat(blockOverride?.fontSize ?? pairing.fontSize)
        let pointSize = max(9.0, baseSize * sizeScale)

        if monospaced {
            let weight: NSFont.Weight = bold ? .semibold : .regular
            let monoLatin = NSFont.monospacedSystemFont(ofSize: pointSize, weight: weight)
            let persianName = blockOverride?.persianFamily ?? pairing.persianFamily
            let persianFallback = CTFontDescriptorCreateWithAttributes(
                [kCTFontFamilyNameAttribute: persianName] as CFDictionary
            )
            let cascadedDesc = CTFontDescriptorCreateCopyWithAttributes(
                monoLatin.fontDescriptor as CTFontDescriptor,
                [kCTFontCascadeListAttribute: [persianFallback]] as CFDictionary
            )
            return CTFontCreateWithFontDescriptor(cascadedDesc, pointSize, nil) as NSFont
        }

        let primaryFamily = blockOverride?.persianFamily ?? pairing.persianFamily
        let fallbackFamily = blockOverride?.latinFamily ?? pairing.latinFamily

        var traits: [CFString: Any] = [:]
        if bold {
            traits[kCTFontWeightTrait] = 0.4 // Semibold/Bold
        }
        if italic {
            traits[kCTFontSlantTrait] = 0.18
        }

        let fallbackAttrs: [CFString: Any] = [
            kCTFontFamilyNameAttribute: fallbackFamily,
            kCTFontTraitsAttribute: traits,
        ]
        let fallbackDesc = CTFontDescriptorCreateWithAttributes(fallbackAttrs as CFDictionary)

        let systemFallback = NSFont.systemFont(
            ofSize: pointSize,
            weight: bold ? .semibold : .regular
        ).fontDescriptor as CTFontDescriptor

        let primaryAttrs: [CFString: Any] = [
            kCTFontFamilyNameAttribute: primaryFamily,
            kCTFontTraitsAttribute: traits,
            kCTFontCascadeListAttribute: [fallbackDesc, systemFallback],
        ]
        let primaryDesc = CTFontDescriptorCreateWithAttributes(primaryAttrs as CFDictionary)
        let ctFont = CTFontCreateWithFontDescriptor(primaryDesc, pointSize, nil)
        return ctFont as NSFont
    }
}
