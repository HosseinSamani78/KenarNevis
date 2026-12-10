import AppKit
import CoreText
import Foundation
import SwiftUI
import KenarNevisCoreBindings

/// Manages bundled `Dastkhat`, `Dastkhat Mono`, and `Vazirmatn` registration, local macOS font
/// discovery, SwiftUI interface typography, and CoreText `kCTFontCascadeListAttribute` descriptors.
@MainActor
public final class FontCascadeManager {
    public static let shared = FontCascadeManager()
    public static let defaultFamily = "Dastkhat"
    public static let defaultMonoFamily = "Dastkhat Mono"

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

        for bundledResource in ["Dastkhat-Variable", "DastkhatMono-Variable", "Vazirmatn-Variable"] {
            if let directMain = Bundle.main.url(
                forResource: bundledResource,
                withExtension: "ttf"
            ) {
                candidateURLs.append(directMain)
            }
        }

        for url in candidateURLs where ["ttf", "otf", "ttc"].contains(url.pathExtension.lowercased()) {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        cachedFamilies = nil
    }

    /// Resolves a bundled `Dastkhat` (or `Dastkhat Mono`) `NSFont` at an exact named variable weight
    /// instance so SwiftUI and AppKit chrome never silently fall back to system fonts.
    public func interfaceNSFont(
        size: CGFloat,
        weight: NSFont.Weight = .regular,
        monospaced: Bool = false
    ) -> NSFont {
        registerBundledFonts()
        let postScriptName: String = if monospaced {
            switch weight {
            case .bold, .heavy, .black:
                "DastkhatMono-Regular_Bold"
            case .semibold:
                "DastkhatMono-Regular_SemiBold"
            case .medium:
                "DastkhatMono-Regular_Medium"
            default:
                "DastkhatMono-Regular"
            }
        } else {
            switch weight {
            case .bold, .heavy, .black:
                "Dastkhat-Regular_Bold"
            case .semibold:
                "Dastkhat-Regular_SemiBold"
            case .medium:
                "Dastkhat-Regular_Medium"
            default:
                "Dastkhat-Regular"
            }
        }

        if let exact = NSFont(name: postScriptName, size: size) {
            return exact
        }
        let family = monospaced ? Self.defaultMonoFamily : Self.defaultFamily
        let desc = CTFontDescriptorCreateWithAttributes(
            [kCTFontFamilyNameAttribute: family] as CFDictionary
        )
        let ctFont = CTFontCreateWithFontDescriptor(desc, size, nil) as NSFont
        if ctFont.familyName == family {
            return ctFont
        }
        return monospaced
            ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
            : NSFont.systemFont(ofSize: size, weight: weight)
    }

    /// Returns all font families installed locally on macOS plus bundled `Dastkhat`, `Dastkhat Mono`,
    /// and `Vazirmatn`, surfacing common Persian families at the top for fast selection.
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
        familySet.insert("Dastkhat")
        familySet.insert("Dastkhat Mono")
        familySet.insert("Vazirmatn")

        let preferredPersianOrder = [
            "Dastkhat",
            "Dastkhat Mono",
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
            let monoLatin = interfaceNSFont(size: pointSize, weight: weight, monospaced: true)
            let persianName = blockOverride?.persianFamily ?? pairing.persianFamily
            let persianFallback = CTFontDescriptorCreateWithAttributes(
                [kCTFontFamilyNameAttribute: persianName] as CFDictionary
            )
            let systemMonoFallback = NSFont.monospacedSystemFont(
                ofSize: pointSize,
                weight: weight
            ).fontDescriptor as CTFontDescriptor
            let cascadedDesc = CTFontDescriptorCreateCopyWithAttributes(
                monoLatin.fontDescriptor as CTFontDescriptor,
                [kCTFontCascadeListAttribute: [persianFallback, systemMonoFallback]] as CFDictionary
            )
            return CTFontCreateWithFontDescriptor(cascadedDesc, pointSize, nil) as NSFont
        }

        let primaryFamily = blockOverride?.persianFamily ?? pairing.persianFamily
        let fallbackFamily = blockOverride?.latinFamily ?? pairing.latinFamily

        var traits: [CFString: Any] = [:]
        if bold {
            traits[kCTFontWeightTrait] = 0.3 // Crisp Semibold for titles and emphasis
        }
        if italic {
            traits[kCTFontSlantTrait] = 0.16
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

        if primaryFamily == Self.defaultFamily && !italic {
            let baseDastkhat = interfaceNSFont(
                size: pointSize,
                weight: bold ? .semibold : .regular,
                monospaced: false
            )
            let cascadedDesc = CTFontDescriptorCreateCopyWithAttributes(
                baseDastkhat.fontDescriptor as CTFontDescriptor,
                [kCTFontCascadeListAttribute: [fallbackDesc, systemFallback]] as CFDictionary
            )
            return CTFontCreateWithFontDescriptor(cascadedDesc, pointSize, nil) as NSFont
        }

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

public extension Font {
    /// Interface font backed by bundled `Dastkhat` across all SwiftUI chrome.
    @MainActor
    static func kenar(size: CGFloat, weight: NSFont.Weight = .regular) -> Font {
        Font(FontCascadeManager.shared.interfaceNSFont(size: size, weight: weight, monospaced: false))
    }

    /// Monospaced interface font backed by bundled `Dastkhat Mono` for keycaps, paths, and figures.
    @MainActor
    static func kenarMono(size: CGFloat, weight: NSFont.Weight = .regular) -> Font {
        Font(FontCascadeManager.shared.interfaceNSFont(size: size, weight: weight, monospaced: true))
    }
}
