import NaviCore
import SwiftUI

/// 單個按鍵視覺視圖（仿 iOS 26/27 原生系統鍵盤：連續圓角 8.5pt、45pt 鍵高、統一鍵帽底色、藍色動作回車鍵）。
/// - iOS 觸控由外層單一原生 `KeyboardTouchSurface` 統一接管；此視圖純粹負責無狀態渲染與 VoiceOver 無障礙導航。
/// - 按壓視覺狀態（`pressState`）與按鍵標籤分離：按下或放開某顆鍵時僅更新該顆按鍵的 `KeyCapBackground` 底色，不重繪文字且不牽動其他按鍵。
struct KeyButton: View {
    let spec: KeySpec
    let column: KeyHitColumn
    let rowIndex: Int
    let rowCount: Int
    let model: KeyboardViewModel
    let pressState: KeyPressState

    @Environment(\.naviKeyboardTheme) private var theme

    private var width: CGFloat { column.visualWidth }

    /// 每個按鍵實際佔據的完整觸發領地內邊距（將行間縫隙、鍵間縫隙與邊距 100% 劃入按鍵 frame 內，無任何 0pt 死區）。
    private var territoryInsets: EdgeInsets {
        let halfRow = theme.rowSpacing * 0.5
        return EdgeInsets(
            top: rowIndex == 0 ? 0 : halfRow,
            leading: column.leadingInset,
            bottom: rowIndex == rowCount - 1 ? 0 : halfRow,
            trailing: column.trailingInset
        )
    }

    private var rowTerritoryHeight: CGFloat {
        let insets = territoryInsets
        return theme.keyHeight + insets.top + insets.bottom
    }

    private var keyVisual: some View {
        KeyLabelView(spec: spec, model: model, isFlickingDown: pressState.isFlickingDown)
            .transaction { $0.animation = nil }
            .frame(width: width, height: theme.keyHeight)
            .background {
                KeyCapBackground(spec: spec, model: model, pressState: pressState)
            }
            .overlay(alignment: .bottom) {
                if case .character(let c) = spec.action {
                    KeyCalloutOverlay(character: c, keyWidth: width, model: model, pressState: pressState)
                }
            }
            .padding(territoryInsets)
            .frame(width: column.hitWidth, height: rowTerritoryHeight)
    }

    var body: some View {
        if spec.action == .spacer {
            Color.clear
                .frame(width: column.hitWidth, height: rowTerritoryHeight)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else {
            #if canImport(UIKit)
            keyVisual
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityLabel)
                .accessibilityAddTraits(.isKeyboardKey)
                .accessibilityAction { model.handle(spec.action) }
            #else
            Button {
                model.handle(spec.action)
            } label: {
                keyVisual.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityAddTraits(.isKeyboardKey)
            #endif
        }
    }

    private var accessibilityLabel: String {
        switch spec.action {
        case .character(let c): model.displayText(for: c)
        case .kaomoji: "顏文字"
        case .shift: model.isSeparatorKeyActive ? NaviI18n.text("分詞", script: model.uiScript) : "Shift"
        case .delete: NaviI18n.text("揩脫", script: model.uiScript)
        case .space: model.spaceTitle
        case .returnKey: model.returnTitle
        case .nextKeyboard: NaviI18n.text("下隻鍵盤", script: model.uiScript)
        case .dismissKeyboard: NaviI18n.text("收起鍵盤", script: model.uiScript)
        case .mode(let m): m == .letters ? "ABC" : m == .numbers ? "123" : "#+="
        case .spacer: ""
        }
    }
}

/// 獨立觀察 `pressState.isPressed` 的鍵帽背景：按壓／放開時僅此子視圖更新填色，無任何回彈動畫。
private struct KeyCapBackground: View {
    let spec: KeySpec
    let model: KeyboardViewModel
    let pressState: KeyPressState

    @Environment(\.naviKeyboardTheme) private var theme

    private var isProminentReturnKey: Bool {
        spec.action == .returnKey && model.isReturnKeyProminent
    }

    private var isFunctionKey: Bool {
        switch spec.action {
        case .character, .kaomoji, .space: false
        case .shift: model.isSeparatorKeyActive ? true : model.shift == .off
        default: true
        }
    }

    private var fill: Color {
        let pressed = pressState.isPressed
        if isProminentReturnKey {
            return pressed ? theme.prominentReturnKeyPressedFill : theme.prominentReturnKeyFill
        }
        if pressed {
            return theme.pressedKeyFill
        }
        return isFunctionKey ? theme.functionKeyFill : theme.characterKeyFill
    }

    private var lipColor: Color {
        isProminentReturnKey ? theme.prominentReturnBottomLipColor : theme.keyBottomLipColor
    }

    private var borderColor: Color {
        isProminentReturnKey ? .clear : theme.keyBorderColor
    }

    @ViewBuilder
    private var capBody: some View {
        let pressed = pressState.isPressed
        let shape = RoundedRectangle(cornerRadius: theme.keyCornerRadius, style: .continuous)
        switch theme.capStyle {
        case .flat:
            shape.fill(fill)

        case .manuscriptSeal:
            let innerRadius = max(theme.keyCornerRadius - 2.3, 4.0)
            let innerShape = RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
            ZStack {
                if !pressed {
                    shape.fill(lipColor)
                }
                shape
                    .fill(fill)
                    .overlay {
                        if isProminentReturnKey {
                            // 還原 Navi Logo 右下角朱砂印章的內嵌象牙細白框線
                            innerShape
                                .strokeBorder(
                                    Color(red: 0.992, green: 0.976, blue: 0.945).opacity(0.55),
                                    lineWidth: 0.8
                                )
                                .padding(2.3)
                        } else {
                            shape.strokeBorder(borderColor, lineWidth: 0.75)
                            innerShape
                                .strokeBorder(borderColor.opacity(0.22), lineWidth: 0.5)
                                .padding(2.3)
                        }
                    }
                    .padding(.top, pressed ? 0.9 : 0)
                    .padding(.bottom, pressed ? 0 : 1.0)
            }
        }
    }

    var body: some View {
        capBody
            .transaction { $0.animation = nil }
    }
}

/// 按鍵文字／圖標：不訂閱 `pressState.isPressed`，且 26 顆字母鍵在小寫狀態下不訂閱 `session.isComposing`。
private struct KeyLabelView: View {
    let spec: KeySpec
    let model: KeyboardViewModel
    var isFlickingDown: Bool = false

    @Environment(\.naviKeyboardTheme) private var theme

    private var isProminentReturnKey: Bool {
        spec.action == .returnKey && model.isReturnKeyProminent
    }

    private var isCharacterOrSpaceKey: Bool {
        switch spec.action {
        case .character, .kaomoji, .space: true
        default: false
        }
    }

    private var foregroundColor: Color {
        if isProminentReturnKey {
            return theme.prominentReturnTextColor
        }
        if isCharacterOrSpaceKey {
            return theme.characterTextColor ?? .primary
        }
        return theme.functionTextColor ?? theme.characterTextColor ?? .primary
    }

    private var shiftSymbol: String {
        switch model.shift {
        case .off: "shift"
        case .once: "shift.fill"
        case .locked: "capslock.fill"
        }
    }

    var body: some View {
        Group {
            switch spec.action {
            case .character(let c):
                let displayed = model.displayText(for: c)
                let isLowercaseLetter = displayed.first?.isLowercase == true
                if let hint = spec.flickDown {
                    if isFlickingDown {
                        Text(hint)
                            .font(theme.uppercaseCharacterFont)
                    } else {
                        ZStack {
                            Text(displayed)
                                .font(isLowercaseLetter ? theme.characterFont : theme.uppercaseCharacterFont)
                                .offset(y: theme.layoutClass == .padLandscape ? 6 : 5)
                            Color.clear.overlay(alignment: .top) {
                                Text(hint)
                                    .font(theme.flickHintFont)
                                    .foregroundStyle((theme.functionTextColor ?? .secondary).opacity(0.66))
                                    .padding(.top, theme.layoutClass == .padLandscape ? 5.5 : 4.0)
                            }
                        }
                    }
                } else {
                    Text(displayed)
                        .font(isLowercaseLetter ? theme.characterFont : theme.uppercaseCharacterFont)
                        .offset(y: isLowercaseLetter ? -1 : 0)
                }
            case .kaomoji:
                Image("Kaomoji", bundle: .module)
                    .renderingMode(.template)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 33, height: 37)
            case .shift:
                if model.isSeparatorKeyActive {
                    PersianZWNJSymbol()
                } else {
                    Image(systemName: shiftSymbol)
                        .font(theme.symbolFont)
                }
            case .delete:
                Image(systemName: "delete.left")
                    .font(theme.symbolFont)
            case .space:
                Color.clear.overlay(alignment: .bottomTrailing) {
                    Text(model.isEnglish ? "ABC" : model.script == .traditional ? "滬" : "沪")
                        .font(.system(size: 15))
                        .foregroundStyle(Color.primary.opacity(0.24))
                        .padding(.trailing, 10)
                        .padding(.bottom, 5)
                }
            case .returnKey:
                Image(systemName: model.returnSymbolName)
                    .font(.system(size: theme.layoutClass == .padLandscape ? 21.5 : 19.5, weight: isProminentReturnKey ? .medium : .regular))
            case .nextKeyboard:
                Image(systemName: "globe")
                    .font(theme.symbolFont)
            case .dismissKeyboard:
                Image(systemName: "keyboard.chevron.compact.down")
                    .font(theme.symbolFont)
            case .mode(let m):
                if m == .symbols {
                    Image("SymbolsMode", bundle: .module)
                        .renderingMode(.template)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 31, height: 17)
                } else {
                    Text(m == .letters ? "ABC" : "123")
                        .font(theme.functionFont)
                }
            case .spacer:
                EmptyView()
            }
        }
        .foregroundStyle(foregroundColor)
        .opacity(model.isTrackpadMode ? 0 : 1)
    }
}

/// 僅在緊湊模式開啟放大氣泡且該字符鍵處於按壓狀態時顯示（iPad 全寬鍵盤不彈放大氣泡）。
private struct KeyCalloutOverlay: View {
    let character: String
    let keyWidth: CGFloat
    let model: KeyboardViewModel
    let pressState: KeyPressState

    var body: some View {
        if !model.layoutClass.isPadFull && model.showsKeyCallouts && pressState.isPressed && !model.showsSecondaryMenu {
            KeyCallout(text: model.displayText(for: character), keyWidth: keyWidth)
                .allowsHitTesting(false)
        }
    }
}

/// Apple 波斯語鍵盤原版分隔符（`ZWNJ_portrait_skinny`：上方倒三角 + 下方 5 顆垂直圓點，8×19pt 向量重繪）。
struct PersianZWNJSymbol: View {
    var body: some View {
        PersianZWNJShape()
            .fill(.foreground)
            .frame(width: 8, height: 19)
            .accessibilityHidden(true)
    }
}

/// 分隔符向量路徑（以 8×19pt 為基準，按實際尺寸縮放）。
struct PersianZWNJShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 8
        let sy = rect.height / 19
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }
        var path = Path()
        // 上方倒三角
        path.move(to: pt(0, 0))
        path.addLine(to: pt(8, 0))
        path.addLine(to: pt(8, 0.67))
        path.addLine(to: pt(4, 3.85))
        path.addLine(to: pt(0, 0.67))
        path.closeSubpath()
        // 下方 5 顆垂直圓點
        let r: CGFloat = 0.835
        for cy in [6.0, 9.0, 12.0, 15.0, 18.0] as [CGFloat] {
            let c = pt(4, cy)
            path.addEllipse(in: CGRect(x: c.x - r * sx, y: c.y - r * sy, width: 2 * r * sx, height: 2 * r * sy))
        }
        return path
    }
}

/// 按下字符鍵時彈出的放大氣泡（默認關閉）。
struct KeyCallout: View {
    let text: String
    let keyWidth: CGFloat

    @Environment(\.naviKeyboardTheme) private var theme

    var body: some View {
        Text(text)
            .font(.system(size: 30, weight: .regular))
            .frame(width: keyWidth + 16, height: theme.keyHeight + 6)
            .background(
                theme.characterKeyFill,
                in: .rect(cornerRadius: theme.keyCornerRadius + 3, style: .continuous)
            )
            .shadow(color: theme.keyShadowColor, radius: 3, x: 0, y: 1)
            .offset(y: -(theme.keyHeight + 7))
    }
}
