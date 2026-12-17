import SwiftUI
import Observation
import ServiceManagement
import Security
import LyricsXServices
import LyricsXCore

@Observable @MainActor
final class Preferences {
    @ObservationIgnored private let defaults: UserDefaults
    let globalHotkeys: HotkeyPreferences
    @ObservationIgnored nonisolated let sourceConfigurationReader: SourceConfigurationReader
    var showRomanization: Bool { didSet { save("showRomanization", showRomanization) } }
    var showCountdown: Bool { didSet { save("showCountdown", showCountdown) } }
    var musicReactive: Bool { didSet { save("musicReactive", musicReactive) } }
    var stageFollowsCover: Bool { didSet { save("stageFollowsCover", stageFollowsCover) } }
    var flowBackground: Bool { didSet { save("flowBackground", flowBackground) } }
    var stageStyle: StageStyle { didSet { save("stageStyle", stageStyle.rawValue) } }
    var spectrumBars: Bool { didSet { save("spectrumBars", spectrumBars) } }
    var compactOverlay: Bool { didSet { save("compactOverlay", compactOverlay) } }
    var appTheme: InterfaceTheme { didSet { save("appTheme", appTheme.rawValue) } }
    private var savedGlobalOffsetMilliseconds: Int
    var globalOffsetMilliseconds: Int {
        get { savedGlobalOffsetMilliseconds }
        set {
            let value = LyricsOffset.normalized(newValue)
            guard value != savedGlobalOffsetMilliseconds else { return }
            savedGlobalOffsetMilliseconds = value
            save("globalOffsetMilliseconds", value)
        }
    }
    var overlayTheme: InterfaceTheme { didSet { save("overlayTheme", overlayTheme.rawValue) } }
    var overlayVisible: Bool { didSet { save("overlayVisible", overlayVisible) } }
    var overlayLocked: Bool { didSet { save("overlayLocked", overlayLocked) } }
    var overlayClickThrough: Bool { didSet { save("overlayClickThrough", overlayClickThrough) } }
    var overlayHidesOnHover: Bool { overlayLocked && hideOverlayOnHover }
    var hideOverlayOnHover: Bool { didSet { save("hideOverlayOnHover", hideOverlayOnHover) } }
    var overlayAppearance: OverlayAppearance { didSet { save("overlayAppearance", overlayAppearance.rawValue) } }
    /// Derived from the active palette; legacy saved switch values are ignored.
    var glassColorOptimization: Bool {
        !followArtworkColors && !separateWordColors
            && lyricPrimaryColor == "FFFFFF" && lyricSecondaryColor == "FFFFFF"
    }
    var overlayTransparency: Double { didSet { save("overlayTransparency", overlayTransparency) } }
    var overlayGlassTintTransparency: Double { didSet { save("overlayGlassTintTransparency", overlayGlassTintTransparency) } }
    var overlayMaterialTransparency: Double {
        get { overlayAppearance == .glass ? overlayGlassTintTransparency : overlayTransparency }
        set {
            let value = overlayAppearance.clampedMaterialTransparency(newValue)
            if overlayAppearance == .glass { overlayGlassTintTransparency = value }
            else { overlayTransparency = value }
        }
    }
    var overlayGlassFrostAmount: Double { didSet { save("overlayGlassFrostAmount", overlayGlassFrostAmount) } }
    var overlayReadingFrostAmount: Double { didSet { save("overlayReadingFrostAmount", overlayReadingFrostAmount) } }
    var overlayFrostAmount: Double {
        get {
            switch overlayAppearance {
            case .frosted: overlayReadingFrostAmount
            case .glass: OverlayAppearance.glass.defaultFrost
            }
        }
        set {
            let amount = overlayAppearance.clampedFrost(newValue)
            switch overlayAppearance {
            case .frosted: overlayReadingFrostAmount = amount
            case .glass: break // Native regular glass owns its blur strength.
            }
        }
    }
    var overlayWidth: Double { didSet { save("overlayWidth", overlayWidth) } }
    var overlayAdaptiveSize: Bool { didSet { save("overlayAdaptiveSize", overlayAdaptiveSize) } }
    var overlayFrameRate: OverlayFrameRate { didSet { save("overlayFrameRate", overlayFrameRate.rawValue) } }
    var overlayShowSongInfo: Bool { didSet { save("overlayShowSongInfo", overlayShowSongInfo) } }
    var overlayWaveformEnabled: Bool { didSet { save("overlayWaveformEnabled", overlayWaveformEnabled) } }
    var overlayWaveformStyle: OverlayWaveformStyle { didSet { save("overlayWaveformStyle", overlayWaveformStyle.rawValue) } }
    var overlayWaveformStatus = ""
    var fontSize: Double { didSet { save("fontSize", fontSize) } }
    var lyricFontName: String { didSet { save("lyricFontName", lyricFontName) } }
    var lyricPrimaryColor: String { didSet { save("lyricPrimaryColor", lyricPrimaryColor) } }
    var lyricSecondaryColor: String { didSet { save("lyricSecondaryColor", lyricSecondaryColor) } }
    var followArtworkColors: Bool { didSet { save("followArtworkColors", followArtworkColors) } }
    // Derived display state only. Never overwrite the user's saved palette.
    var artworkTheme: ArtworkTheme?
    var separateWordColors: Bool { didSet { save("separateWordColors", separateWordColors) } }
    var sungWordColor: String { didSet { save("sungWordColor", sungWordColor) } }
    var unsungWordColor: String { didSet { save("unsungWordColor", unsungWordColor) } }
    private struct TypographyKey: Equatable {
        let font: String
        let primary: String
        let secondary: String
        var sung: String?
        var unsung: String?
        var value: LyricTypography {
            .init(fontName: font, primaryHex: primary, secondaryHex: secondary,
                wordColors: sung.flatMap { sung in unsung.map {
                    .init(sung: LyricTypography.color(sung), unsung: LyricTypography.color($0), plain: LyricTypography.color(primary))
                } })
        }
    }
    @ObservationIgnored private var typographyCache: (key: TypographyKey, value: LyricTypography)?
    @ObservationIgnored private var lightTypographyCache: (key: TypographyKey, value: LyricTypography)?
    @ObservationIgnored private var darkTypographyCache: (key: TypographyKey, value: LyricTypography)?
    private var typographyKey: TypographyKey {
        if followArtworkColors {
            let theme = artworkTheme ?? .neutral
            return .init(font: lyricFontName, primary: theme.sung, secondary: theme.secondary, sung: theme.sung, unsung: theme.unsung)
        }
        return .init(font: lyricFontName, primary: lyricPrimaryColor, secondary: lyricSecondaryColor,
            sung: separateWordColors ? sungWordColor : nil, unsung: separateWordColors ? unsungWordColor : nil)
    }
    var typography: LyricTypography {
        let key = typographyKey
        if let cache = typographyCache, cache.key == key { return cache.value }
        let value = key.value
        typographyCache = (key, value)
        return value
    }
    func mainTypography(colorScheme: ColorScheme) -> LyricTypography {
        colorScheme == .dark ? typography : adaptiveTypography(colorScheme: colorScheme)
    }
    var overlayEffectiveTheme: InterfaceTheme { overlayAppearance == .glass ? .dark : overlayTheme }
    func overlayTypography(colorScheme: ColorScheme) -> LyricTypography {
        if overlayAppearance == .glass {
            return glassColorOptimization ? adaptiveTypography(colorScheme: .dark) : typography
        }
        guard colorScheme == .light else { return typography }
        return adaptiveTypography(colorScheme: colorScheme)
    }
    private func adaptiveTypography(colorScheme: ColorScheme) -> LyricTypography {
        // The source accent has more hue than the pastel ink prepared for the
        // dark main window. Generate glass ink from that accent directly.
        let key: TypographyKey
        if followArtworkColors {
            let theme = artworkTheme ?? .neutral
            key = .init(font: lyricFontName, primary: theme.accent, secondary: theme.secondaryAccent)
        } else { key = typographyKey }
        let dark = colorScheme == .dark
        if let cache = dark ? darkTypographyCache : lightTypographyCache, cache.key == key { return cache.value }
        let adapted = key.value.adaptedForGlass(dark: dark)
        if dark { darkTypographyCache = (key, adapted) }
        else { lightTypographyCache = (key, adapted) }
        return adapted
    }
    var translationFontSize: Double { didSet { save("translationFontSize", translationFontSize) } }
    var nextLineFontSize: Double { didSet { save("nextLineFontSize", nextLineFontSize) } }
    var overlaySecondaryMode: OverlaySecondaryMode { didSet { save("overlaySecondaryMode", overlaySecondaryMode.rawValue) } }
    private var savedOverlayTextSpacing: OverlayTextSpacing
    var overlayTextSpacing: OverlayTextSpacing {
        get { savedOverlayTextSpacing }
        set {
            let value = newValue.normalized()
            guard value != savedOverlayTextSpacing else { return }
            savedOverlayTextSpacing = value
            if let data = try? JSONEncoder().encode(value) { save("overlayTextSpacing", data) }
        }
    }
    var mainLyricFontSize: Double { didSet { save("mainLyricFontSize", mainLyricFontSize) } }
    var mainTranslationFontSize: Double { didSet { save("mainTranslationFontSize", mainTranslationFontSize) } }
    var mainLyricPosition: MainLyricPosition { didSet { save("mainLyricPosition", mainLyricPosition.rawValue) } }
    private var savedMainLyricCustomPercent: Double
    var mainLyricCustomPercent: Double {
        get { savedMainLyricCustomPercent }
        set {
            let value = MainLyricPosition.normalizedPercent(newValue)
            guard value != savedMainLyricCustomPercent else { return }
            savedMainLyricCustomPercent = value
            save("mainLyricCustomPercent", value)
        }
    }
    var mainLyricPlacement: MainLyricPlacement { mainLyricPosition.placement(customPercent: mainLyricCustomPercent) }
    var showTranslation: Bool { didSet { save("showTranslation", showTranslation) } }
    var flexbarEnabled: Bool { didSet { save("flexbarEnabled", flexbarEnabled) } }
    var touchBarEnabled: Bool { didSet { save("touchBarEnabled", touchBarEnabled) } }
    var touchBarBackgroundEnabled: Bool { didSet { save("touchBarBackgroundEnabled", touchBarBackgroundEnabled) } }
    var showMenubarLyrics: Bool { didSet { save("showMenubarLyrics", showMenubarLyrics) } }
    var showMenuBarIcon: Bool { didSet { save("showMenuBarIcon", showMenuBarIcon) } }
    var showDockIcon: Bool { didSet { save("showDockIcon", showDockIcon) } }
    var combinedMenubarLyrics: Bool { didSet { save("combinedMenubarLyrics", combinedMenubarLyrics) } }
    var blockedTracks: [String] { didSet { save("blockedTracks", blockedTracks) } }
    var blockedAlbums: [String] { didSet { save("blockedAlbums", blockedAlbums) } }
    var manualLyricOverrides: [String: String] { didSet { save("manualLyricOverrides", manualLyricOverrides) } }
    var hideWhenPaused: Bool { didSet { save("hideWhenPaused", hideWhenPaused) } }
    var reduceMotion: Bool { didSet { save("reduceMotion", reduceMotion) } }
    var lyricWordLift: Bool { didSet { save("lyricWordLift", lyricWordLift) } }
    var lyricGlow: Bool { didSet { save("lyricGlow", lyricGlow) } }
    var lyricHDR: Bool { didSet { save("lyricHDR", lyricHDR) } }
    var lyricHDRBrightness: Double { didSet { save("lyricHDRBrightness", lyricHDRBrightness) } }
    var lyricEmphasis: LyricEmphasisOptions { .init(lift: lyricWordLift, glow: lyricGlow, hdr: lyricHDR,
        hdrBrightness: lyricHDRBrightness, reduced: reduceMotion) }
    var conversion: String { didSet { save("conversion", conversion) } }
    var playerMode: PlayerMode { didSet { save("playerMode", playerMode.rawValue) } }
    var disabledSources: [String] { didSet { save("disabledSources", disabledSources) } }
    var appleMusicCloudEnabled: Bool { didSet { save("appleMusicCloudEnabled", appleMusicCloudEnabled) } }
    var sourceOrder: [String] { didSet { save("sourceOrder", sourceOrder) } }
    var preferBilingual: Bool { didSet { save("preferBilingual", preferBilingual) } }
    var preferWordTiming: Bool { didSet { save("preferWordTiming", preferWordTiming) } }
    var strictLyricsMatching: Bool { didSet { save("strictLyricsMatching", strictLyricsMatching) } }
    var directory: URL
    var launchAtLogin = SMAppService.mainApp.status == .enabled
    var overlayLayoutWidth: Double { min(1000, max(320, overlayWidth)) }
    var overlayPrimarySpacing: Double { overlayTextSpacing.automaticGaps ? max(10, fontSize * 0.44) : overlayTextSpacing.primaryGap }
    var overlaySecondarySpacing: Double { overlayTextSpacing.automaticGaps ? max(8, max(translationFontSize, nextLineFontSize) * 0.6) : overlayTextSpacing.secondaryGap }
    init(defaults d: UserDefaults = .standard) {
        defaults = d
        showRomanization = d.object(forKey: "showRomanization") as? Bool ?? false
        showCountdown = d.object(forKey: "showCountdown") as? Bool ?? true
        musicReactive = d.object(forKey: "musicReactive") as? Bool ?? true
        stageFollowsCover = d.bool(forKey: "stageFollowsCover")
        flowBackground = d.object(forKey: "flowBackground") as? Bool ?? false
        stageStyle = StageStyle(rawValue: d.string(forKey: "stageStyle") ?? "") ?? .aurora
        spectrumBars = d.object(forKey: "spectrumBars") as? Bool ?? false
        compactOverlay = d.object(forKey: "compactOverlay") as? Bool ?? false
        savedGlobalOffsetMilliseconds = LyricsOffset.normalized(d.object(forKey: "globalOffsetMilliseconds") as? Int ?? 0)
        globalHotkeys = HotkeyPreferences(defaults: d)
        sourceConfigurationReader = SourceConfigurationReader(defaults: d)
        appTheme = InterfaceTheme(rawValue: d.string(forKey: "appTheme") ?? "system") ?? .system
        overlayTheme = InterfaceTheme(rawValue: d.string(forKey: "overlayTheme") ?? "system") ?? .system
        overlayVisible = d.object(forKey: "overlayVisible") as? Bool ?? true
        overlayLocked = d.bool(forKey: "overlayLocked")
        overlayClickThrough = d.bool(forKey: "overlayClickThrough")
        hideOverlayOnHover = d.object(forKey: "hideOverlayOnHover") as? Bool ?? true
        overlayAppearance = OverlayAppearance(savedValue: d.string(forKey: "overlayAppearance"))
        let savedTransparency = d.object(forKey: "overlayTransparency") as? Double
        let legacyStrength = d.object(forKey: "overlayBackgroundStrength") as? Double
        let transparency = OverlayAppearance.clampedTransparency(
            savedTransparency ?? legacyStrength.map { 1 - $0 } ?? OverlayAppearance.defaultTransparency)
        overlayTransparency = transparency
        overlayGlassTintTransparency = OverlayAppearance.glass.clampedMaterialTransparency(
            d.object(forKey: "overlayGlassTintTransparency") as? Double ??
                ((savedTransparency != nil || legacyStrength != nil)
                    ? OverlayAppearance.migratedGlassTint(transparency) : OverlayAppearance.defaultGlassTintTransparency))
        func frost(_ style: OverlayAppearance, key: String) -> Double {
            if let saved = d.object(forKey: key) as? Double { return style.clampedFrost(saved) }
            return savedTransparency != nil || legacyStrength != nil
                ? style.migratedFrost(transparency: transparency) : style.defaultFrost
        }
        overlayGlassFrostAmount = frost(.glass, key: "overlayGlassFrostAmount")
        overlayReadingFrostAmount = frost(.frosted, key: "overlayReadingFrostAmount")
        if d.integer(forKey: "compactOverlayVersion") < 1 {
            if d.object(forKey: "overlayWidth") == nil || d.double(forKey: "overlayWidth") == 640 { d.set(520.0, forKey: "overlayWidth") }
            d.set(1, forKey: "compactOverlayVersion")
        }
        if d.integer(forKey: "fixedOverlayWidthVersion") < 1 {
            if d.object(forKey: "overlayWidth") == nil || d.double(forKey: "overlayWidth") == 520 { d.set(620.0, forKey: "overlayWidth") }
            d.set(1, forKey: "fixedOverlayWidthVersion")
        }
        func number(_ key: String, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
            guard let value = d.object(forKey: key) as? Double, value.isFinite else { return fallback }
            return min(range.upperBound, max(range.lowerBound, value))
        }
        overlayWidth = number("overlayWidth", 620, 320...1000)
        overlayAdaptiveSize = d.object(forKey: "overlayAdaptiveSize") as? Bool ?? true
        overlayFrameRate = OverlayFrameRate(rawValue: d.string(forKey: "overlayFrameRate") ?? "display") ?? .display
        overlayShowSongInfo = d.object(forKey: "overlayShowSongInfo") as? Bool ?? true
        overlayWaveformEnabled = d.bool(forKey: "overlayWaveformEnabled")
        overlayWaveformStyle = OverlayWaveformStyle(rawValue: d.string(forKey: "overlayWaveformStyle") ?? "monochrome") ?? .monochrome
        fontSize = number("fontSize", 26, 18...42)
        lyricFontName = d.string(forKey: "lyricFontName") ?? ""
        lyricPrimaryColor = LyricTypography.normalizedHex(d.string(forKey: "lyricPrimaryColor") ?? "FFFFFF")
        lyricSecondaryColor = LyricTypography.normalizedHex(d.string(forKey: "lyricSecondaryColor") ?? "FFFFFF")
        followArtworkColors = d.bool(forKey: "followArtworkColors")
        separateWordColors = d.object(forKey: "separateWordColors") as? Bool ?? false
        sungWordColor = LyricTypography.normalizedHex(d.string(forKey: "sungWordColor") ?? d.string(forKey: "lyricPrimaryColor") ?? "FFFFFF")
        unsungWordColor = LyricTypography.normalizedHex(d.string(forKey: "unsungWordColor") ?? "757575")
        translationFontSize = number("translationFontSize", 13, 10...24)
        nextLineFontSize = number("nextLineFontSize", 12, 10...24)
        overlaySecondaryMode = OverlaySecondaryMode(rawValue: d.string(forKey: "overlaySecondaryMode") ?? "translation") ?? .translation
        savedOverlayTextSpacing = OverlayTextSpacing.load(d.data(forKey: "overlayTextSpacing"))
        mainLyricFontSize = number("mainLyricFontSize", 30, 20...42)
        mainTranslationFontSize = number("mainTranslationFontSize", 14, 11...24)
        mainLyricPosition = MainLyricPosition(savedValue: d.string(forKey: "mainLyricPosition"))
        savedMainLyricCustomPercent = MainLyricPosition.normalizedPercent(
            number("mainLyricCustomPercent", MainLyricPosition.defaultCustomPercent, MainLyricPosition.customRange))
        showTranslation = d.object(forKey: "showTranslation") as? Bool ?? true
        flexbarEnabled = d.bool(forKey: "flexbarEnabled")
        touchBarEnabled = d.bool(forKey: "touchBarEnabled")
        touchBarBackgroundEnabled = d.bool(forKey: "touchBarBackgroundEnabled")
        showMenubarLyrics = d.bool(forKey: "showMenubarLyrics")
        showMenuBarIcon = d.object(forKey: "showMenuBarIcon") as? Bool ?? true
        showDockIcon = d.object(forKey: "showDockIcon") as? Bool ?? true
        combinedMenubarLyrics = d.object(forKey: "combinedMenubarLyrics") as? Bool ?? true
        blockedTracks = d.stringArray(forKey: "blockedTracks") ?? []
        blockedAlbums = d.stringArray(forKey: "blockedAlbums") ?? []
        manualLyricOverrides = d.dictionary(forKey: "manualLyricOverrides") as? [String: String] ?? [:]
        hideWhenPaused = d.bool(forKey: "hideWhenPaused")
        reduceMotion = d.bool(forKey: "reduceMotion")
        lyricWordLift = d.object(forKey: "lyricWordLift") as? Bool ?? true
        lyricGlow = d.object(forKey: "lyricGlow") as? Bool ?? true
        // Request enhancement by default; each window's display policy gates it.
        // A saved false is an explicit opt-out and must survive reconnects.
        lyricHDR = d.object(forKey: "lyricHDR") as? Bool ?? true
        lyricHDRBrightness = number("lyricHDRBrightness", 1.6, 1...4)
        conversion = ["原文", "简体", "繁體"].first { $0 == d.string(forKey: "conversion") } ?? "原文"
        playerMode = PlayerMode(rawValue: d.string(forKey: "playerMode") ?? "automatic") ?? .automatic
        var migratedDisabledSources = d.stringArray(forKey: "disabledSources") ?? []
        var cloudEnabled = d.bool(forKey: "appleMusicCloudEnabled")
        // Migrate the first local preview's separate switch into the shared
        // source list once; subsequent source toggles own this preference.
        if let oldMusicSwitch = d.object(forKey: "appleMusicLyricsEnabled") as? Bool {
            if !oldMusicSwitch && !migratedDisabledSources.contains("Apple Music") { migratedDisabledSources.append("Apple Music") }
            d.set(migratedDisabledSources, forKey: "disabledSources")
            d.removeObject(forKey: "appleMusicLyricsEnabled")
        }
        if d.integer(forKey: "appleMusicUnifiedSourceVersion") < 1 {
            // Either old enabled reader keeps the combined source enabled.
            // Never opt an existing installation into cloud access.
            cloudEnabled = cloudEnabled && !migratedDisabledSources.contains(where: AppleMusicCloudLyricsSource.isCloudSource)
            if cloudEnabled { migratedDisabledSources.removeAll { $0 == AppleMusicLyricsSource.name } }
            migratedDisabledSources.removeAll(where: AppleMusicCloudLyricsSource.isCloudSource)
            d.set(migratedDisabledSources, forKey: "disabledSources")
            d.set(cloudEnabled, forKey: "appleMusicCloudEnabled")
            if let savedOrder = d.stringArray(forKey: "sourceOrder"), savedOrder.contains(where: AppleMusicCloudLyricsSource.isCloudSource) {
                var mergedOrder: [String] = []
                for source in savedOrder.map(SourceConfiguration.sourceKey) where !mergedOrder.contains(source) {
                    mergedOrder.append(source)
                }
                d.set(mergedOrder, forKey: "sourceOrder")
            }
            d.set(1, forKey: "appleMusicUnifiedSourceVersion")
        }
        appleMusicCloudEnabled = cloudEnabled
        disabledSources = migratedDisabledSources
        sourceOrder = SourceConfiguration.normalizedOrder(d.stringArray(forKey: "sourceOrder") ?? [])
        preferBilingual = d.object(forKey: "preferBilingual") as? Bool ?? true
        preferWordTiming = d.object(forKey: "preferWordTiming") as? Bool ?? true
        strictLyricsMatching = d.object(forKey: "strictLyricsMatching") as? Bool ?? true
        directory = CacheLocation.resolve(modern: d)
        // Migrate once. Future launches must prefer the user's new setting.
        if d.string(forKey: "overlayAppearance") != overlayAppearance.rawValue {
            d.set(overlayAppearance.rawValue, forKey: "overlayAppearance")
        }
        if savedTransparency != overlayTransparency {
            d.set(overlayTransparency, forKey: "overlayTransparency")
        }
        d.set(overlayGlassTintTransparency, forKey: "overlayGlassTintTransparency")
        d.set(overlayGlassFrostAmount, forKey: "overlayGlassFrostAmount")
        d.set(overlayReadingFrostAmount, forKey: "overlayReadingFrostAmount")
    }
    private func save(_ key: String, _ value: Any) { defaults.set(value, forKey: key) }
    func setSource(_ name: String, enabled: Bool) {
        if AppleMusicCloudLyricsSource.isCloudSource(name) { setAppleMusicCloudEnabled(enabled); return }
        disabledSources.removeAll { $0 == name }
        if !enabled { disabledSources.append(name) }
    }
    func setAppleMusicCloudEnabled(_ enabled: Bool) { appleMusicCloudEnabled = enabled }
    var sourceSelectionKey: String {
        var config = SourceConfiguration()
        config.enabled = Set(SourceConfiguration.defaultOrder).subtracting(disabledSources)
        config.sourceOrder = sourceOrder; config.appleMusicCloudEnabled = appleMusicCloudEnabled
        config.preferBilingual = preferBilingual; config.preferWordTiming = preferWordTiming
        config.strictMatching = strictLyricsMatching
        return config.selectionKey
    }
    func moveSource(_ source: String, by delta: Int) {
        guard let index = sourceOrder.firstIndex(of: source) else { return }
        let destination = min(sourceOrder.count - 1, max(0, index + delta))
        guard destination != index else { return }
        var order = sourceOrder
        order.remove(at: index)
        order.insert(source, at: destination)
        sourceOrder = order
    }
    func moveSource(_ source: String, before destination: String) -> Bool {
        guard source != destination, sourceOrder.contains(source), sourceOrder.contains(destination) else { return false }
        var order = sourceOrder.filter { $0 != source }
        guard let index = order.firstIndex(of: destination) else { return false }
        order.insert(source, at: index)
        sourceOrder = order
        return true
    }
    func chooseDirectory(_ url: URL) {
        directory = url
        defaults.set(url.path, forKey: "ModernLyricsDirectory")
        if let bookmark = try? url.bookmarkData(options: [.withSecurityScope]) {
            defaults.set(bookmark, forKey: "ModernLyricsDirectoryBookmark")
        }
    }
    private static let convertedText: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 512
        cache.totalCostLimit = 1_000_000
        return cache
    }()
    func text(_ text: String) -> String {
        guard conversion != "原文", !text.isEmpty else { return text }
        let key = (conversion + "\u{0}" + text) as NSString
        if let cached = Self.convertedText.object(forKey: key) { return cached as String }
        let transform = conversion == "简体" ? "Traditional-Simplified" : "Simplified-Traditional"
        let result = text.applyingTransform(StringTransform(transform), reverse: false) ?? text
        Self.convertedText.setObject(result as NSString, forKey: key, cost: (text.utf8.count + result.utf8.count))
        return result
    }
}

/// UserDefaults is thread-safe. Keep the exact settings store used by the UI,
/// including test/profile suites, instead of rereading a separate global store.
final class SourceConfigurationReader: @unchecked Sendable {
    private let defaults: UserDefaults
    init(defaults: UserDefaults) { self.defaults = defaults }
    func read() -> SourceConfiguration {
        var config = SourceConfiguration()
        let disabled = defaults.stringArray(forKey: "disabledSources") ?? []
        config.enabled = Set(SourceConfiguration.defaultOrder).subtracting(disabled)
        config.appleMusicCloudEnabled = defaults.bool(forKey: "appleMusicCloudEnabled")
        config.sourceOrder = SourceConfiguration.normalizedOrder(defaults.stringArray(forKey: "sourceOrder") ?? [])
        config.preferBilingual = defaults.object(forKey: "preferBilingual") as? Bool ?? true
        config.preferWordTiming = defaults.object(forKey: "preferWordTiming") as? Bool ?? true
        config.strictMatching = defaults.object(forKey: "strictLyricsMatching") as? Bool ?? true
        config.musixmatchToken = TokenStore.read()
        return config
    }
}

enum TokenStore {
    private static let service = "com.lyricsx.modern.musixmatch"
    static func read() -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: "usertoken", kSecReturnData as String: true]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func save(_ token: String) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "usertoken"]
        if token.isEmpty { SecItemDelete(query as CFDictionary); return }
        let data = Data(token.utf8)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var new = query; new[kSecValueData as String] = data
            status = SecItemAdd(new as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
