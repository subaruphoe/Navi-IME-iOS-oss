import NaviCore
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

/// 鍵帽立體與材質造型（不改變外層觸控幾何尺寸）。
public enum KeyCapStyle: Sendable, Equatable {
    /// 系統原生平面鍵帽
    case flat
    /// 古卷雙欄線羊皮紙鍵帽＋朱砂雙線框印章確認鍵（致敬塔納赫手抄卷與 Navi 印章 Logo）
    case manuscriptSeal
}

/// 鍵盤佈局形態：依裝置類型（iPhone vs iPad）與實際容器寬度動態決定，
/// 同時兼容 iPhone 全機型、iPad 雙指捏合浮動小鍵盤（~320pt）、iPad 豎屏與橫屏全寬鍵盤。
public enum KeyboardLayoutClass: String, Sendable, Equatable, CaseIterable {
    /// iPhone 各方向，以及 iPad 浮動小鍵盤（寬度 `< 600pt`）：10 鍵緊湊佈局。
    case compact
    /// iPad 豎屏全寬鍵盤（`600..<980pt`）：11.5 單位原生 iPad 11 鍵佈局（中鍵高）。
    case padPortrait
    /// iPad 橫屏／13" 大屏全寬鍵盤（`>= 980pt`）：11.5 單位原生 iPad 11 鍵佈局（大鍵高）。
    case padLandscape

    public var isPadFull: Bool { self != .compact }
    public var gridUnits: CGFloat { isPadFull ? 11.5 : 10.0 }

    public var candidatePanelColumns: Int {
        switch self {
        case .compact: 5
        case .padPortrait: 8
        case .padLandscape: 10
        }
    }

    public var candidatePanelRowHeight: CGFloat {
        switch self {
        case .compact: 48
        case .padPortrait: 52
        case .padLandscape: 56
        }
    }

    public var secondaryMenuPreferredSlotWidth: CGFloat {
        switch self {
        case .compact: 44
        case .padPortrait: 52
        case .padLandscape: 58
        }
    }

    public var secondaryMenuSlotHeight: CGFloat {
        switch self {
        case .compact: 42
        case .padPortrait: 46
        case .padLandscape: 50
        }
    }
}

/// 鍵盤視覺參數。外觀幾何對齊 iOS/iPadOS 26/27 原生系統鍵盤，支援系統原生皮膚與塔納赫皮膚。
public struct NaviKeyboardTheme: Sendable {
    public var skinID: KeyboardSkinID = .system
    public var capStyle: KeyCapStyle = .flat
    public var layoutClass: KeyboardLayoutClass = .compact

    // MARK: - 固定觸控與排版幾何（同一 layoutClass 下所有皮膚共用，保證零死區觸控與鄰鍵容錯一致）
    public var keyHeight: CGFloat = 45
    public var keySpacing: CGFloat = 5.0
    public var rowSpacing: CGFloat = 8.5
    public var horizontalPadding: CGFloat = 3.5
    public var keyCornerRadius: CGFloat = 8.5
    public var topBarHeight: CGFloat = 46
    /// 九鍵組字時頂部橫向「選讀音列」高度。
    public var t9SyllableBarHeight: CGFloat = 26
    /// 鍵位區底部留白（系統原生 6pt；自訂皮膚抬高 5pt 為 11pt，為底部漸變融入系統毛玻璃騰出過渡空間）。
    public var bottomPadding: CGFloat = 6
    public var dictionaryPopupHeight: CGFloat = 148
    /// 常規詞典框頂部全寬度「反查」按鈕高度（開啟反查後收起，恢復 `dictionaryPopupHeight` 高度）。
    public var dictionaryReverseButtonHeight: CGFloat = 34
    /// 詞典框底部與鍵位區之間的額外間距。
    public var dictionaryPopupBottomPadding: CGFloat = 6

    // MARK: - 字體
    public var characterFont: Font = .system(size: 25.5, weight: .regular)
    public var uppercaseCharacterFont: Font = .system(size: 23.5, weight: .regular)
    public var functionFont: Font = .system(size: 17, weight: .regular)
    public var symbolFont: Font = .system(size: 20, weight: .regular)
    public var flickHintFont: Font = .system(size: 12, weight: .medium)

    // MARK: - 色彩系統
    public var boardBackground: Color? = nil

    public var characterKeyFill: Color = .dynamic(
        light: Color.white.opacity(0.92),
        dark: Color.white.opacity(0.24)
    )
    public var functionKeyFill: Color = .dynamic(
        light: Color.white.opacity(0.92),
        dark: Color.white.opacity(0.24)
    )
    public var pressedKeyFill: Color = .dynamic(
        light: Color(red: 0.76, green: 0.78, blue: 0.84),
        dark: Color.white.opacity(0.50)
    )
    public var prominentReturnKeyFill: Color = Color(red: 0.0, green: 0.478, blue: 1.0)
    public var prominentReturnKeyPressedFill: Color = Color(red: 0.0, green: 0.35, blue: 0.78)

    public var keyBorderColor: Color = .clear
    public var keyBottomLipColor: Color = .clear
    public var prominentReturnBottomLipColor: Color = .clear

    public var characterTextColor: Color? = nil
    public var functionTextColor: Color? = nil
    public var prominentReturnTextColor: Color = .white
    public var toolbarTintColor: Color? = nil

    public var secondaryMenuFill: Color = .dynamic(
        light: .white,
        dark: Color(red: 0.23, green: 0.23, blue: 0.24)
    )
    public var secondaryMenuSelectionFill: Color = .dynamic(
        light: Color(red: 0.90, green: 0.90, blue: 0.91),
        dark: Color(red: 0.38, green: 0.38, blue: 0.40)
    )
    public var keyShadowColor: Color = .dynamic(
        light: Color.black.opacity(0.14),
        dark: Color.black.opacity(0.28)
    )
    public var capsuleFill: Color = .dynamic(
        light: Color.black.opacity(0.08),
        dark: Color.white.opacity(0.14)
    )
    public var capsuleBorderColor: Color = .clear
    public var primaryCandidateTextColor: Color? = nil

    public init() {}

    public static let standard = NaviKeyboardTheme()

    public var keysAreaHeight: CGFloat { keyHeight * 4 + rowSpacing * 3 }
    /// 頂部內距 7 + VStack 間距 2 + 底部內距 `bottomPadding`。
    public var totalHeight: CGFloat { topBarHeight + keysAreaHeight + 9 + bottomPadding }

    public func dictionaryHeight(isReverseLookup: Bool) -> CGFloat {
        isReverseLookup ? dictionaryPopupHeight : (dictionaryPopupHeight + dictionaryReverseButtonHeight + 6)
    }

    /// 九鍵選讀音欄（候選欄上方）或詞典速查彈窗彈出時的鍵盤總高度。
    public func height(
        showingDictionaryPopup: Bool = false,
        isReverseLookup: Bool = false,
        showingT9Syllables: Bool = false
    ) -> CGFloat {
        totalHeight
            + (showingT9Syllables ? t9SyllableBarHeight + 2 : 0)
            + (showingDictionaryPopup ? dictionaryHeight(isReverseLookup: isReverseLookup) + dictionaryPopupBottomPadding + 2 : 0)
    }

    // MARK: - 佈局形態與皮膚工廠

    public static func resolveLayoutClass(isPadIdiom: Bool, containerWidth: CGFloat) -> KeyboardLayoutClass {
        guard isPadIdiom, containerWidth >= 600 else { return .compact }
        return containerWidth >= 980 ? .padLandscape : .padPortrait
    }

    public static func theme(for skin: KeyboardSkinID, layoutClass: KeyboardLayoutClass = .compact) -> NaviKeyboardTheme {
        baseTheme(for: skin).applying(layoutClass: layoutClass)
    }

    /// 套用 iOS 26/27 原生九鍵（5 等寬欄 × 4 列）緊湊幾何參數：
    /// - 左右外邊距 `7.0pt`、欄間距 `6.0pt`、行間距 `6.5pt`、單行鍵高 `46.5pt`、連續圓角 `>= 10.0pt`；
    /// - 鍵位區總高 `46.5 * 4 + 6.5 * 3 = 205.5pt` 與 26 鍵（`45 * 4 + 8.5 * 3 = 205.5pt`）完全相等，切換 `123`／`#@$`／`ABC` 時鍵盤高度零跳動。
    public func applyingT9CompactMetrics() -> NaviKeyboardTheme {
        guard layoutClass == .compact else { return self }
        var t = self
        t.keyHeight = 46.5
        t.rowSpacing = 6.5
        t.keySpacing = 6.0
        t.horizontalPadding = 7.0
        t.keyCornerRadius = max(keyCornerRadius, 10.0)
        return t
    }

    private func applying(layoutClass target: KeyboardLayoutClass) -> NaviKeyboardTheme {
        guard target != .compact else { return self }
        var t = self
        t.layoutClass = target
        let isCustomSkin = skinID != .system
        let design: Font.Design = skinID == .tanakh ? .serif : .default

        switch target {
        case .compact:
            break
        case .padPortrait:
            t.keyHeight = 54
            t.keySpacing = 7.0
            t.rowSpacing = 9.0
            t.horizontalPadding = 6.0
            t.keyCornerRadius = max(keyCornerRadius + 1.0, 9.5)
            t.topBarHeight = 50
            t.bottomPadding = isCustomSkin ? 12 : 7
            t.dictionaryPopupHeight = 168
            t.dictionaryReverseButtonHeight = 38
            t.characterFont = .system(size: 26.5, weight: .regular, design: design)
            t.uppercaseCharacterFont = .system(size: 24.5, weight: .regular, design: design)
            t.functionFont = .system(size: 18.0, weight: .regular, design: design)
            t.symbolFont = .system(size: 21.5, weight: .regular, design: design)
            t.flickHintFont = .system(size: 12.5, weight: .medium, design: design)
        case .padLandscape:
            t.keyHeight = 64
            t.keySpacing = 9.0
            t.rowSpacing = 10.5
            t.horizontalPadding = 8.0
            t.keyCornerRadius = max(keyCornerRadius + 2.0, 10.5)
            t.topBarHeight = 54
            t.bottomPadding = isCustomSkin ? 13 : 8
            t.dictionaryPopupHeight = 188
            t.dictionaryReverseButtonHeight = 42
            t.characterFont = .system(size: 28.5, weight: .regular, design: design)
            t.uppercaseCharacterFont = .system(size: 26.0, weight: .regular, design: design)
            t.functionFont = .system(size: 19.0, weight: .regular, design: design)
            t.symbolFont = .system(size: 23.0, weight: .regular, design: design)
            t.flickHintFont = .system(size: 13.5, weight: .medium, design: design)
        }
        return t
    }

    private static func baseTheme(for skin: KeyboardSkinID) -> NaviKeyboardTheme {
        switch skin {
        case .system:
            return .standard

        case .tanakh:
            var t = NaviKeyboardTheme()
            t.skinID = .tanakh
            t.capStyle = .manuscriptSeal
            t.bottomPadding = 11
            t.keyCornerRadius = 9.0
            t.characterFont = .system(size: 25.0, weight: .regular, design: .serif)
            t.uppercaseCharacterFont = .system(size: 23.0, weight: .regular, design: .serif)
            t.functionFont = .system(size: 16.5, weight: .regular, design: .serif)
            t.symbolFont = .system(size: 19.5, weight: .regular, design: .serif)

            t.boardBackground = .dynamic(
                light: Color(red: 0.961, green: 0.937, blue: 0.890).opacity(0.88),
                dark: Color(red: 0.110, green: 0.102, blue: 0.092).opacity(0.90)
            )
            t.characterKeyFill = .dynamic(
                light: Color(red: 0.994, green: 0.984, blue: 0.961).opacity(0.96),
                dark: Color(red: 0.173, green: 0.161, blue: 0.145).opacity(0.95)
            )
            t.functionKeyFill = .dynamic(
                light: Color(red: 0.929, green: 0.898, blue: 0.839).opacity(0.93),
                dark: Color(red: 0.137, green: 0.125, blue: 0.114).opacity(0.95)
            )
            t.pressedKeyFill = .dynamic(
                light: Color(red: 0.855, green: 0.808, blue: 0.729),
                dark: Color(red: 0.267, green: 0.243, blue: 0.216)
            )
            t.keyBorderColor = .dynamic(
                light: Color(red: 0.867, green: 0.827, blue: 0.757),
                dark: Color(red: 0.267, green: 0.243, blue: 0.212)
            )
            t.keyBottomLipColor = .dynamic(
                light: Color(red: 0.835, green: 0.788, blue: 0.706),
                dark: Color(red: 0.075, green: 0.067, blue: 0.059)
            )
            t.prominentReturnKeyFill = .dynamic(
                light: Color(red: 0.647, green: 0.255, blue: 0.212),
                dark: Color(red: 0.686, green: 0.298, blue: 0.251)
            )
            t.prominentReturnKeyPressedFill = .dynamic(
                light: Color(red: 0.525, green: 0.196, blue: 0.161),
                dark: Color(red: 0.561, green: 0.227, blue: 0.188)
            )
            t.prominentReturnBottomLipColor = .dynamic(
                light: Color(red: 0.486, green: 0.176, blue: 0.141),
                dark: Color(red: 0.345, green: 0.118, blue: 0.094)
            )
            t.prominentReturnTextColor = Color(red: 0.992, green: 0.976, blue: 0.945)

            t.characterTextColor = .dynamic(
                light: Color(red: 0.180, green: 0.157, blue: 0.133),
                dark: Color(red: 0.937, green: 0.914, blue: 0.871)
            )
            t.functionTextColor = .dynamic(
                light: Color(red: 0.396, green: 0.349, blue: 0.294),
                dark: Color(red: 0.765, green: 0.725, blue: 0.667)
            )
            t.toolbarTintColor = .dynamic(
                light: Color(red: 0.420, green: 0.369, blue: 0.310),
                dark: Color(red: 0.784, green: 0.741, blue: 0.678)
            )
            t.secondaryMenuFill = .dynamic(
                light: Color(red: 0.992, green: 0.980, blue: 0.957),
                dark: Color(red: 0.176, green: 0.161, blue: 0.145)
            )
            t.secondaryMenuSelectionFill = .dynamic(
                light: Color(red: 0.922, green: 0.886, blue: 0.824),
                dark: Color(red: 0.267, green: 0.239, blue: 0.208)
            )
            t.capsuleFill = .dynamic(
                light: Color(red: 0.925, green: 0.890, blue: 0.831),
                dark: Color(red: 0.216, green: 0.192, blue: 0.169)
            )
            t.capsuleBorderColor = .dynamic(
                light: Color(red: 0.824, green: 0.765, blue: 0.682),
                dark: Color(red: 0.345, green: 0.302, blue: 0.259)
            )
            t.primaryCandidateTextColor = .dynamic(
                light: Color(red: 0.576, green: 0.216, blue: 0.176),
                dark: Color(red: 0.910, green: 0.769, blue: 0.655)
            )
            return t
        }
    }
}

extension Color {
    nonisolated static func dynamic(light: Color, dark: Color) -> Color {
        #if canImport(UIKit)
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light) })
        #else
        light
        #endif
    }
}

extension EnvironmentValues {
    @Entry public var naviKeyboardTheme: NaviKeyboardTheme = .standard
}

extension View {
    public func naviKeyboardTheme(_ theme: NaviKeyboardTheme) -> some View {
        environment(\.naviKeyboardTheme, theme)
    }
}
