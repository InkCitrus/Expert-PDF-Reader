import AppKit
import SwiftUI

/// Reading theme applied to the PDF pages (see `MetalShaderRenderer` for the color matrices).
public enum PDFViewTheme: Int, CaseIterable, Identifiable, Codable, Sendable {
    case day = 0
    case sepia = 2
    case night = 1

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .day:   return L10n.tr("日间", "Day")
        case .sepia: return L10n.tr("纸质", "Sepia")
        case .night: return L10n.tr("夜间", "Night")
        }
    }

    public var englishTitle: String {
        switch self {
        case .day:   return "Day"
        case .sepia: return "Sepia"
        case .night: return "Night"
        }
    }

    public var iconName: String {
        switch self {
        case .day:   return "sun.max.fill"
        case .sepia: return "book.pages.fill"
        case .night: return "moon.stars.fill"
        }
    }

    /// Outline glyph used by the reader toolbar's theme switcher and the theme cards
    public var toolbarIconName: String {
        switch self {
        case .day:   return "sun.max"
        case .sepia: return "scroll"
        case .night: return "moon"
        }
    }

    /// Canvas color behind the pages:
    /// - Day: `AppPalette.systemBackground` (`#DCDCDE` Light / `#131314` Dark)
    /// - Sepia: `RGB(0.90, 0.87, 0.81)` = `#E5DECF`
    /// - Night: `RGB(0.125490, 0.133333, 0.137255)` = `#202223`
    public func documentBackgroundNSColor(isDarkUI: Bool) -> NSColor {
        switch self {
        case .day:
            return isDarkUI
                ? NSColor(srgbRed: 0x13 / 255.0, green: 0x13 / 255.0, blue: 0x14 / 255.0, alpha: 1.0)
                : NSColor(srgbRed: 0xDC / 255.0, green: 0xDC / 255.0, blue: 0xDE / 255.0, alpha: 1.0)
        case .sepia:
            return NSColor(srgbRed: 0.90, green: 0.87, blue: 0.81, alpha: 1.0) // #E5DECF
        case .night:
            return NSColor(srgbRed: 32.0 / 255.0, green: 34.0 / 255.0, blue: 35.0 / 255.0, alpha: 1.0) // #202223
        }
    }

    public func documentBackgroundColor(isDarkUI: Bool) -> Color {
        Color(nsColor: documentBackgroundNSColor(isDarkUI: isDarkUI))
    }

    /// Page paper color (white `(1, 1, 1)` after the theme's color matrix):
    /// - Day: `#FFFFFF` `(1.0, 1.0, 1.0)`
    /// - Sepia: `#F5EFDC` `(0.961, 0.938, 0.863)`
    /// - Night: `#000000` `(0.0, 0.0, 0.0)`
    public var pagePaperNSColor: NSColor {
        switch self {
        case .day:
            return NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        case .sepia:
            return NSColor(srgbRed: 0.961, green: 0.938, blue: 0.863, alpha: 1.0) // #F5EFDC
        case .night:
            return NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 1.0) // #000000
        }
    }

    public var pagePaperColor: Color {
        Color(nsColor: pagePaperNSColor)
    }

    /// Page ink color (black `(0, 0, 0)` after the theme's color matrix):
    /// - Day: `#000000` `(0.0, 0.0, 0.0)`
    /// - Sepia: `#3F2A18` `(0.247, 0.165, 0.094)`
    /// - Night: `#BFBFBF` `(0.75, 0.75, 0.75)`
    public var pageInkNSColor: NSColor {
        switch self {
        case .day:
            return NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 1.0)
        case .sepia:
            return NSColor(srgbRed: 0.247, green: 0.165, blue: 0.094, alpha: 1.0) // #3F2A18
        case .night:
            return NSColor(srgbRed: 0.750, green: 0.750, blue: 0.750, alpha: 1.0) // #BFBFBF
        }
    }

    public var pageInkColor: Color {
        Color(nsColor: pageInkNSColor)
    }
}

/// Reading Theme Selection Mode (`system` / `day` / `sepia` / `night`).
/// When `.system` is active, Light mode uses `.day` (or `.sepia` if `useSepiaInLight` is enabled)
/// and Dark mode uses `.night`.
public enum PDFReadingThemeMode: String, CaseIterable, Identifiable, Codable {
    case system = "system"
    case day = "day"
    case sepia = "sepia"
    case night = "night"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return L10n.tr("跟随系统", "Follow System")
        case .day:    return PDFViewTheme.day.title
        case .sepia:  return PDFViewTheme.sepia.title
        case .night:  return PDFViewTheme.night.title
        }
    }

    public var toolbarIconName: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .day:    return PDFViewTheme.day.toolbarIconName
        case .sepia:  return PDFViewTheme.sepia.toolbarIconName
        case .night:  return PDFViewTheme.night.toolbarIconName
        }
    }

    public func resolvedTheme(isDark: Bool, useSepiaInLight: Bool) -> PDFViewTheme {
        switch self {
        case .system:
            return isDark ? .night : (useSepiaInLight ? .sepia : .day)
        case .day:
            return .day
        case .sepia:
            return .sepia
        case .night:
            return .night
        }
    }
}

/// App UI Appearance Mode (System / Light / Dark)
public enum AppAppearanceMode: String, CaseIterable, Identifiable, Codable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return L10n.tr("跟随系统", "Follow System")
        case .light:  return L10n.tr("浅色外观", "Light")
        case .dark:   return L10n.tr("深色外观", "Dark")
        }
    }

    public var iconName: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light:  return "sun.max"
        case .dark:   return "moon"
        }
    }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light:  return .light
        case .dark:   return .dark
        }
    }
}

/// User-selectable UI accent (selection, links, active rows, search highlights). Each preset is a single
/// sRGB color tuned to read on both light and dark chrome, mirroring the system accent-color choices.
public enum AppAccentColor: String, CaseIterable, Identifiable, Codable {
    case blue = "blue"
    case purple = "purple"
    case pink = "pink"
    case red = "red"
    case orange = "orange"
    case yellow = "yellow"
    case green = "green"
    case teal = "teal"
    case graphite = "graphite"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .blue:     return L10n.tr("蓝色", "Blue")
        case .purple:   return L10n.tr("紫色", "Purple")
        case .pink:     return L10n.tr("粉色", "Pink")
        case .red:      return L10n.tr("红色", "Red")
        case .orange:   return L10n.tr("橙色", "Orange")
        case .yellow:   return L10n.tr("黄色", "Yellow")
        case .green:    return L10n.tr("绿色", "Green")
        case .teal:     return L10n.tr("青色", "Teal")
        case .graphite: return L10n.tr("石墨色", "Graphite")
        }
    }

    public var color: Color {
        switch self {
        case .blue:     return Color(hex: 0x3A82F7)
        case .purple:   return Color(hex: 0x9135D7)
        case .pink:     return Color(hex: 0xD6336C)
        case .red:      return Color(hex: 0xDE1427)
        case .orange:   return Color(hex: 0xF0801A)
        case .yellow:   return Color(hex: 0xE8A400)
        case .green:    return Color(hex: 0x1B802E)
        case .teal:     return Color(hex: 0x007E87)
        case .graphite: return Color(hex: 0x646970)
        }
    }

    public func color(isDark: Bool) -> Color {
        guard isDark else { return color }
        switch self {
        case .blue:     return Color(hex: 0x4D94FF)
        case .purple:   return Color(hex: 0xB462F5)
        case .pink:     return Color(hex: 0xF2578D)
        case .red:      return Color(hex: 0xFF4557)
        case .orange:   return Color(hex: 0xFF9B3D)
        case .yellow:   return Color(hex: 0xF5BD2E)
        case .green:    return Color(hex: 0x34C759)
        case .teal:     return Color(hex: 0x2BB8C2)
        case .graphite: return Color(hex: 0x989DA6)
        }
    }

    public func nsColor(isDark: Bool) -> NSColor {
        NSColor(color(isDark: isDark))
    }

    public func selectionNSColor(isDark: Bool) -> NSColor {
        nsColor(isDark: isDark).withAlphaComponent(isDark ? 0.34 : 0.26)
    }

    /// Selection fill passed to `PDFSelection.color`. In Night mode the `CIColorMatrix` filter inverts
    /// light colors blended onto white paper into dark tinted bands behind `#BFBFBF` text.
    public func pdfSelectionNSColor(for theme: PDFViewTheme) -> NSColor {
        let base = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(color)
        guard theme == .night else { return base.withAlphaComponent(0.28) }
        let strength: CGFloat = 0.45
        let r = 1 - strength * (1 - base.redComponent)
        let g = 1 - strength * (1 - base.greenComponent)
        let b = 1 - strength * (1 - base.blueComponent)
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }
}

/// The accent color flows through the SwiftUI environment so leaf views that don't observe the store
/// (outline rows, search results, Home buttons) still repaint when the user picks a new accent.
private struct AppAccentColorKey: EnvironmentKey {
    static let defaultValue: Color = AppPalette.accentBlue
}

extension EnvironmentValues {
    var appAccentColor: Color {
        get { self[AppAccentColorKey.self] }
        set { self[AppAccentColorKey.self] = newValue }
    }
}

/// The app's color tokens; most are light / dark pairs.
public enum AppPalette {
    /// The user's chosen accent; AppStore keeps this in sync with the persisted setting. SwiftUI views
    /// read the accent from the environment (see `appAccentColor`); AppKit reads `accentBlue` directly.
    public static var accent: AppAccentColor = .blue

    // Primary Brand & Tint Colors
    public static let primaryTint = Color(hex: 0x2FA5FF)
    public static let brightPrimaryTint = Color(hex: 0x7BC6FF)
    public static let systemDarkBlue = Color(hex: 0x0D72FF)

    // Semantic Backgrounds (Light / Dark pairs)
    public static func systemBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x131314 : 0xDCDCDE)
    }

    public static func secondarySystemBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x2A2A2E : 0xEEEEF0)
    }

    public static func tertiarySystemBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x343438 : 0xF4F4F7)
    }

    public static func quaternarySystemBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x3D3D42 : 0xFCFCFF)
    }

    public static func elevatedBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x2A2A2E : 0xDCDCDE)
    }

    public static func secondaryElevatedBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x131314 : 0xEEEEF0)
    }

    // Semantic Labels
    public static func labelPrimary(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0xE3E3E5 : 0x17171A)
    }

    public static func labelSecondary(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0xB1B1B2 : 0x46464D)
    }

    public static func labelTertiary(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x87878C : 0x7A7A80)
    }

    public static func labelQuaternary(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x757580 : 0x969699)
    }

    public static func separator(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x3B3B40 : 0xCACACC)
    }

    public static func cardBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x232326 : 0xF8F8FB)
    }

    // Primary action accent (prominent buttons, links, selection rings); follows the user's accent choice
    public static var accentBlue: Color { accent.color }
    public static func accentColor(_ isDark: Bool) -> Color { accent.color(isDark: isDark) }

    public static func tabGroupFill(_ color: TabGroupColor, _ isDark: Bool) -> Color {
        switch color {
        case .blue: Color(hex: isDark ? 0x3A63C4 : 0x436BD4)
        case .purple: Color(hex: isDark ? 0x8530C8 : 0x9135D7)
        case .pink: Color(hex: isDark ? 0xAC008C : 0xBC0097)
        case .red: Color(hex: isDark ? 0xCB1528 : 0xDE1427)
        case .orange: Color(hex: isDark ? 0xF0A04B : 0xFF942F)
        case .yellow: Color(hex: isDark ? 0xE8C640 : 0xFFD32D)
        case .green: Color(hex: isDark ? 0x207A37 : 0x1B802E)
        case .teal: Color(hex: isDark ? 0x00727C : 0x007E87)
        case .gray: Color(hex: isDark ? 0x5E626A : 0x646970)
        }
    }

    public static func tabGroupLabel(_ color: TabGroupColor) -> Color {
        color == .orange || color == .yellow ? Color(hex: 0x262218) : .white
    }

    public static func tabOutline(_ group: TabGroupColor, _ isDark: Bool) -> Color {
        let base = NSColor(tabGroupFill(group, isDark))
        return Color(nsColor: base.blended(withFraction: isDark ? 0.35 : 0, of: .white) ?? base)
    }

    public static func tabSelectedBorder(_ isDark: Bool) -> Color {
        isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.08)
    }

    // Window chrome uses neighboring neutral surfaces. The selected tab stays distinct without a
    // near-black strip above the toolbar or a bright gray block in dark appearance.
    public static func tabStripBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x242427 : 0xE9E9ED)
    }

    public static func tabSelectedBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x424247 : 0xFAFAFC)
    }

    public static func tabHoverBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x303035 : 0xDFDFE5)
    }

    public static func tabSeparator(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x36363C : 0xD0D0D6)
    }

    public static func toolbarBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x343438 : 0xF6F6F8)
    }

    public static func toolbarControlFill(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x45454A : 0xE8E8EB)
    }

    public static func toolbarHover(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x45454A : 0xE6E6EA)
    }

    public static func toolbarActive(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x56565C : 0xDCDCE1)
    }

    public static func toolbarIcon(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0xD8D8DC : 0x3C3C42)
    }

    public static func chromeHairline(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x0E0E10 : 0xD6D6DB)
    }

    static func sidebarTabsBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x242426 : 0xE9E9EB)
    }

    static func sidebarTabSelectedBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x414144 : 0xFFFFFF)
    }

    static func sidebarTabHoverBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x323235 : 0xDEDEE1)
    }

    static func documentTabHighlight(isSelected: Bool, isSidebar: Bool, isDark: Bool) -> Color {
        if isSidebar {
            return isSelected ? sidebarTabSelectedBackground(isDark) : sidebarTabHoverBackground(isDark)
        }
        return isSelected ? tabSelectedBackground(isDark) : tabHoverBackground(isDark)
    }

    // Reader Panels (left Document Summary / View Settings dock, right Search dock)
    public static func panelBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x262629 : 0xF1F1F3)
    }

    public static func panelListBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x2C2C30 : 0xFFFFFF)
    }

    public static func panelSeparator(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x3A3A3F : 0xE6E6EA)
    }

    public static func panelHairline(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x121214 : 0xDADADF)
    }

    public static func segmentedTrack(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x1C1C1F : 0xE4E4E8)
    }

    public static func segmentedThumb(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x4A4A50 : 0xFFFFFF)
    }

    public static func rowHover(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x36363B : 0xF3F3F6)
    }

    // Unified Sidebar Row Highlights (Outline / Bookmarks / Search — matching Settings & Home sidebars)
    public static func sidebarRowSelected(_ isDark: Bool) -> Color {
        isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.07)
    }

    public static func sidebarRowSelectedBorder(_ isDark: Bool) -> Color {
        isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.035)
    }

    public static func sidebarRowHover(_ isDark: Bool) -> Color {
        isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.035)
    }

    // Unified Sheet & Settings Chrome
    public static func sheetBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x1D1D20 : 0xF5F5F7)
    }

    public static func sheetHeaderBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x242428 : 0xFFFFFF)
    }

    public static func sheetCardBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x27272B : 0xFFFFFF)
    }

    public static func sheetCardBorder(_ isDark: Bool) -> Color {
        isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
    }

    public static func sheetCardDivider(_ isDark: Bool) -> Color {
        isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.07)
    }

    // Home Tab (opaque sidebar + white page)
    public static func homeSidebarBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x1F1F22 : 0xF1F3F5)
    }

    public static func homeSidebarSelection(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x313136 : 0xE3E6EA)
    }

    public static func homeContentBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x161618 : 0xFFFFFF)
    }

    public static func homeCardBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x242427 : 0xF5F5F7)
    }

    public static func homeCardHover(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x2C2C30 : 0xEEEEF1)
    }

    // Accent Colors
    public static let systemGreen = Color(hex: 0x3CC83C)
    public static let systemYellow = Color(hex: 0xFFB72B)
    public static let systemOrange = Color(hex: 0xFF9128)
    public static let systemRed = Color(hex: 0xFA4655)
    public static let systemPurple = Color(hex: 0x5B6AE5)

    // Floating Tooltip / Popover Card
    public static func floatingTooltipBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x26262A : 0xFFFFFF, alpha: 0.96)
    }

    public static func floatingTooltipBorder(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x45454B : 0xD4D4DA)
    }

    // Tactile Keycap Badges (Shortcuts & Tips Guide)
    public static func keycapBackground(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x35353C : 0xF5F5F8)
    }

    public static func keycapBorder(_ isDark: Bool) -> Color {
        Color(hex: isDark ? 0x4C4C54 : 0xD2D2D8)
    }

    public static func keycapShadow(_ isDark: Bool) -> Color {
        Color.black.opacity(isDark ? 0.35 : 0.08)
    }

    /// Floating bottom-right page counter pill: stays legible over both bright Day/Sepia paper
    /// and pure-black Night pages or dark canvas margins.
    public static func pageIndicatorBackground(pdfTheme: PDFViewTheme, isDarkUI: Bool, isHovered: Bool) -> Color {
        if pdfTheme == .night || isDarkUI {
            return Color(hex: 0x3A3C42, alpha: isHovered ? 0.96 : 0.90)
        }
        return Color(hex: 0x1E1F22, alpha: isHovered ? 0.88 : 0.80)
    }

    public static func pageIndicatorBorder(pdfTheme: PDFViewTheme, isDarkUI: Bool, isHovered: Bool) -> Color {
        if pdfTheme == .night || isDarkUI {
            return Color.white.opacity(isHovered ? 0.30 : 0.20)
        }
        return Color.white.opacity(isHovered ? 0.20 : 0.12)
    }

    public static func pageIndicatorForeground(pdfTheme: PDFViewTheme, isDarkUI: Bool) -> Color {
        (pdfTheme == .night || isDarkUI) ? Color(hex: 0xF5F5F7) : .white
    }
}

/// Shared motion presets tuned for native macOS responsiveness; falls back to subtle fades when Reduce Motion is on.
public enum AppAnimation {
    public static var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// Hover states, micro-highlights, active indicators
    public static var micro: Animation {
        reduceMotion ? .linear(duration: 0.08) : .easeOut(duration: 0.14)
    }

    /// Segmented controls, toolbar state changes, card hover lift
    public static var snappy: Animation {
        reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.24, dampingFraction: 0.84)
    }

    /// Tab insertion, removal & drag-to-reorder
    public static var tab: Animation {
        reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.26, dampingFraction: 0.86)
    }

    /// Crisp, bounce-free tab selection highlight transition synchronized with separators and close buttons.
    public static var tabSelection: Animation {
        reduceMotion ? .linear(duration: 0.08) : .easeOut(duration: 0.14)
    }

    /// Horizontal tab strip & tab group collapse/expand without spring overshoot.
    public static var tabGroup: Animation {
        reduceMotion ? .easeOut(duration: 0.12) : .spring(duration: 0.24, bounce: 0)
    }

    /// Left/right docks, Page Overview grid, Split View & Home page transitions
    public static var panel: Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.28, dampingFraction: 0.88)
    }

    public static var sidebarRevealDuration: Double { reduceMotion ? 0 : 0.22 }

    /// Reveal fixed-width contents without spring overshoot or text reflow.
    public static var sidebarReveal: Animation { .easeInOut(duration: sidebarRevealDuration) }

    /// Critically-damped, zero-overshoot drawer motion for toggling left/right sidebars and tab layout.
    public static var sidebarToggle: Animation {
        reduceMotion ? .linear(duration: 0.01) : .spring(duration: 0.24, bounce: 0)
    }

    /// Dynamic height & accessory expansion transitions in native sheets.
    public static var sheetMorphDuration: Double { reduceMotion ? 0 : 0.20 }

    /// Left sidebar panel tab switching (Thumbnails / Outline / Bookmarks).
    public static var sidebarSwitch: Animation {
        reduceMotion ? .easeOut(duration: 0.10) : .spring(duration: 0.22, bounce: 0)
    }

    /// Bottom floating export progress / completion HUD toast.
    public static var toast: Animation {
        reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.30, dampingFraction: 0.84)
    }
}

/// Subtle tactile press compression matching macOS native controls while honoring Reduce Motion.
public struct TactilePressButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !AppAnimation.reduceMotion ? 0.96 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(AppAnimation.micro, value: configuration.isPressed)
    }
}

/// Animates a panel's container width smoothly while keeping its inner content at fixed layout width,
/// preventing text reflow, blank layout gaps, and detached dividers when toggling sidebars.
public struct PanelWidthReveal<Content: View>: View, Animatable {
    public var width: CGFloat
    @ViewBuilder public let content: (CGFloat) -> Content

    public init(width: CGFloat, @ViewBuilder content: @escaping (CGFloat) -> Content) {
        self.width = width
        self.content = content
    }

    public var animatableData: CGFloat {
        get { width }
        set { width = newValue }
    }

    public var body: some View {
        content(width).transaction { $0.animation = nil }
    }
}

extension Color {
    public init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}
