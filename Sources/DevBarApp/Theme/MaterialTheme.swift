import AppKit
import SwiftUI

// MARK: - Material Design 3 Color Tokens

enum M3Color {
    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        let nsColor = NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return nsColorFromHex(isDark ? dark : light)
        }
        return Color(nsColor: nsColor)
    }

    private static func nsColorFromHex(_ hex: UInt32) -> NSColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }

    // Primary (M3 Indigo-Blue)
    static let primary = dynamic(light: 0x3F5AA9, dark: 0xB4C5FF)
    static let onPrimary = dynamic(light: 0xFFFFFF, dark: 0x072978)
    static let primaryContainer = dynamic(light: 0xDBE1FF, dark: 0x25418F)
    static let onPrimaryContainer = dynamic(light: 0x00174B, dark: 0xDBE1FF)

    // Secondary (Slate)
    static let secondary = dynamic(light: 0x575E71, dark: 0xC0C6DC)
    static let onSecondary = dynamic(light: 0xFFFFFF, dark: 0x293041)
    static let secondaryContainer = dynamic(light: 0xDBE2F9, dark: 0x3F4659)
    static let onSecondaryContainer = dynamic(light: 0x141B2C, dark: 0xDBE2F9)

    // Tertiary (Docker / Container Teal)
    static let tertiary = dynamic(light: 0x006874, dark: 0x4FD8EB)
    static let onTertiary = dynamic(light: 0xFFFFFF, dark: 0x00363D)
    static let tertiaryContainer = dynamic(light: 0x97F0FF, dark: 0x004F58)
    static let onTertiaryContainer = dynamic(light: 0x001F24, dark: 0x97F0FF)

    // Error / Destructive
    static let error = dynamic(light: 0xBA1A1A, dark: 0xFFB4AB)
    static let onError = dynamic(light: 0xFFFFFF, dark: 0x690005)
    static let errorContainer = dynamic(light: 0xFFDAD6, dark: 0x93000A)
    static let onErrorContainer = dynamic(light: 0x410002, dark: 0xFFDAD6)

    // Semantic Status Tones
    static let success = dynamic(light: 0x1B6D3D, dark: 0x7DDA9F)
    static let successContainer = dynamic(light: 0xC8F7D6, dark: 0x00522A)
    static let onSuccessContainer = dynamic(light: 0x00210E, dark: 0xC8F7D6)

    static let warning = dynamic(light: 0x855300, dark: 0xFFB951)
    static let warningContainer = dynamic(light: 0xFFDDB3, dark: 0x653E00)
    static let onWarningContainer = dynamic(light: 0x2A1700, dark: 0xFFDDB3)

    static let unifiedLog = dynamic(light: 0x6750A4, dark: 0xD0BCFF)
    static let unifiedLogContainer = dynamic(light: 0xEADDFF, dark: 0x4F378B)
    static let onUnifiedLogContainer = dynamic(light: 0x21005D, dark: 0xEADDFF)

    // Surface Hierarchy (Tonal Elevation)
    static let surface = dynamic(light: 0xFAF8FD, dark: 0x111318)
    static let surfaceContainerLowest = dynamic(light: 0xFFFFFF, dark: 0x0C0E13)
    static let surfaceContainerLow = dynamic(light: 0xF4F3F8, dark: 0x191C22)
    static let surfaceContainer = dynamic(light: 0xEEEDF4, dark: 0x1D2026)
    static let surfaceContainerHigh = dynamic(light: 0xE8E7EF, dark: 0x272A31)
    static let surfaceContainerHighest = dynamic(light: 0xE2E2E9, dark: 0x32353D)

    static let onSurface = dynamic(light: 0x1B1B21, dark: 0xE3E2E9)
    static let onSurfaceVariant = dynamic(light: 0x45464F, dark: 0xC5C6D0)
    static let outline = dynamic(light: 0x757780, dark: 0x8F909A)
    static let outlineVariant = dynamic(light: 0xC5C6D0, dark: 0x44474F)
}

// MARK: - Shape & Spacing

enum M3Shape {
    static let extraSmall: CGFloat = 6
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let large: CGFloat = 16
}

enum M3Spacing {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 6
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 20
}

// MARK: - Typography

enum M3Typography {
    static let titleLarge: Font = .system(size: 16, weight: .semibold, design: .default)
    static let titleMedium: Font = .system(size: 14, weight: .semibold, design: .default)
    static let titleSmall: Font = .system(size: 13, weight: .semibold, design: .default)

    static let bodyMedium: Font = .system(size: 12.5, weight: .regular, design: .default)
    static let bodySmall: Font = .system(size: 11.5, weight: .regular, design: .default)

    static let labelLarge: Font = .system(size: 12, weight: .medium, design: .default)
    static let labelMedium: Font = .system(size: 11, weight: .medium, design: .default)
    static let labelSmall: Font = .system(size: 10, weight: .semibold, design: .default)

    static let monoBody: Font = .system(size: 11.5, weight: .regular, design: .monospaced)
    static let monoCaption: Font = .system(size: 10.5, weight: .regular, design: .monospaced)
    static let monoBadge: Font = .system(size: 10, weight: .medium, design: .monospaced)
}

// MARK: - Semantic Tone

enum M3Tone {
    case primary
    case secondary
    case tertiary
    case success
    case warning
    case error
    case unifiedLog
    case neutral

    var foreground: Color {
        switch self {
        case .primary: return M3Color.primary
        case .secondary: return M3Color.secondary
        case .tertiary: return M3Color.tertiary
        case .success: return M3Color.success
        case .warning: return M3Color.warning
        case .error: return M3Color.error
        case .unifiedLog: return M3Color.unifiedLog
        case .neutral: return M3Color.onSurfaceVariant
        }
    }

    var container: Color {
        switch self {
        case .primary: return M3Color.primaryContainer
        case .secondary: return M3Color.secondaryContainer
        case .tertiary: return M3Color.tertiaryContainer
        case .success: return M3Color.successContainer
        case .warning: return M3Color.warningContainer
        case .error: return M3Color.errorContainer
        case .unifiedLog: return M3Color.unifiedLogContainer
        case .neutral: return M3Color.surfaceContainerHighest
        }
    }

    var onContainer: Color {
        switch self {
        case .primary: return M3Color.onPrimaryContainer
        case .secondary: return M3Color.onSecondaryContainer
        case .tertiary: return M3Color.onTertiaryContainer
        case .success: return M3Color.onSuccessContainer
        case .warning: return M3Color.onWarningContainer
        case .error: return M3Color.onErrorContainer
        case .unifiedLog: return M3Color.onUnifiedLogContainer
        case .neutral: return M3Color.onSurfaceVariant
        }
    }
}
