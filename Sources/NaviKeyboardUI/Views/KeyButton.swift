import NaviCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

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

    private var capVisualHeight: CGFloat {
        spec.spansTwoRows ? (theme.keyHeight * 2 + theme.rowSpacing) : theme.keyHeight
    }

    private var keyVisual: some View {
        KeyLabelView(spec: spec, model: model, isFlickingDown: pressState.isFlickingDown)
            .transaction { $0.animation = nil }
            .frame(width: width, height: capVisualHeight)
            .background {
                KeyCapBackground(spec: spec, model: model, pressState: pressState)
            }
            .overlay(alignment: .bottom) {
                if case .character(let c) = spec.action, spec.labelOverride == nil {
                    KeyCalloutOverlay(character: c, keyWidth: width, model: model, pressState: pressState)
                }
            }
            .frame(width: width, height: theme.keyHeight, alignment: .top)
            .padding(territoryInsets)
            .frame(width: column.hitWidth, height: rowTerritoryHeight)
    }

    var body: some View {
        if spec.action == .spacer || spec.action == .tallReturnBottom {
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
        case .character(let c): spec.labelOverride ?? model.displayText(for: c)
        case .t9Key(let digit, let letters): "\(letters)（\(digit)）"
        case .t9Separator: NaviI18n.text("分隔", script: model.uiScript)
        case .t9SeparatorOrKaomoji:
            model.session.isComposing
                ? NaviI18n.text("分隔", script: model.uiScript)
                : NaviI18n.text("顏文字", script: model.uiScript)
        case .t9SelectSyllable:
            (model.session.isComposing && model.session.hasSyllableOptions)
                ? NaviI18n.text("選拼音", script: model.uiScript)
                : "。"
        case .t9EnglishMode: "ABC"
        case .exitEnglishMode: NaviI18n.text(model.isMandarinMode ? "普通話" : "上海閑話", script: model.uiScript)
        case .emojiKeyboard: NaviI18n.text("表情", script: model.uiScript)
        case .tallReturnBottom: ""
        case .kaomoji: "顏文字"
        case .shift: model.isSeparatorKeyActive ? NaviI18n.text("分詞", script: model.uiScript) : "Shift"
        case .delete: NaviI18n.text("揩脫", script: model.uiScript)
        case .space: model.spaceTitle
        case .returnKey: model.returnTitle
        case .nextKeyboard: NaviI18n.text("下隻鍵盤", script: model.uiScript)
        case .dismissKeyboard: NaviI18n.text("收起鍵盤", script: model.uiScript)
        case .mode(let m): spec.labelOverride ?? (m == .letters ? "ABC" : m == .numbers ? "123" : "#+=")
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
        case .character, .t9Key, .kaomoji, .space: false
        case .t9SeparatorOrKaomoji: model.session.isComposing
        case .t9SelectSyllable: model.session.isComposing && model.session.hasSyllableOptions
        case .shift: model.isSeparatorKeyActive ? true : model.shift == .off
        default: true
        }
    }

    private var visualPressed: Bool {
        #if canImport(UIKit)
        // iOS 下鍵帽底板維持純靜態繪製，按壓變暗改由外層 `KeyboardTouchSurfaceView` 的原生 UIKit 圖層直接開關，
        // 徹底消除 SwiftUI `@Observable` + `CGDrawingLayer` 在擴展視窗跨進程提交時偶發漏掉 `false` 重繪導致按鍵永遠變灰的問題。
        return false
        #else
        return pressState.isPressed
        #endif
    }

    private var fill: Color {
        let pressed = visualPressed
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
        let pressed = visualPressed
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
        case .character, .t9Key, .kaomoji, .space: true
        case .t9SeparatorOrKaomoji: !model.session.isComposing
        case .t9SelectSyllable: !(model.session.isComposing && model.session.hasSyllableOptions)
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
                if let labelOverride = spec.labelOverride {
                    if spec.id == "t9.1.punct" {
                        HStack(spacing: 1.5) {
                            Text(",")
                            Text("。").frame(width: 8, alignment: .leading)
                            Text("?!")
                        }
                        .font(.system(size: 16.5, weight: .regular))
                    } else {
                        Text(labelOverride)
                            .font(.system(size: 16.5, weight: .regular))
                            .tracking(0.5)
                    }
                } else {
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
                }
            case .t9Key(_, let letters):
                Text(letters)
                    .font(.system(size: 16.5, weight: .regular))
                    .tracking(letters.count >= 4 ? 1.8 : 2.2)
            case .t9Separator:
                Text(NaviI18n.text("分隔", script: model.uiScript))
                    .font(.system(size: 16.5, weight: .regular))
                    .opacity(model.session.isComposing ? 1.0 : 0.38)
            case .t9SeparatorOrKaomoji:
                if model.session.isComposing {
                    Text(NaviI18n.text("分隔", script: model.uiScript))
                        .font(.system(size: 16.5, weight: .regular))
                } else {
                    Image("Kaomoji", bundle: .module)
                        .renderingMode(.template)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 28, height: 32)
                }
            case .t9SelectSyllable:
                if model.session.isComposing && model.session.hasSyllableOptions {
                    Text(NaviI18n.text("選拼音", script: model.uiScript))
                        .font(.system(size: 16.5, weight: model.session.isSelectingSyllable ? .semibold : .regular))
                } else {
                    Text("。")
                        .font(theme.characterFont)
                }
            case .t9EnglishMode:
                Text("ABC")
                    .font(.system(size: 16.5, weight: .regular))
            case .exitEnglishMode:
                Text(model.isMandarinMode ? "普" : (model.script == .traditional ? "滬" : "沪"))
                    .font(theme.functionFont)
            case .emojiKeyboard:
                let emojiIconSize: CGFloat = theme.layoutClass == .padLandscape ? 23.0 : (theme.layoutClass == .padPortrait ? 21.5 : 20.0)
                AdaptiveEmojiKeySymbol(size: emojiIconSize)
            case .tallReturnBottom:
                EmptyView()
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
                ZStack {
                    if model.usesT9Grid && model.session.isComposing {
                        Text(model.spaceTitle)
                            .font(.system(size: 16.5, weight: .regular))
                    } else {
                        Color.clear.overlay(alignment: .bottomTrailing) {
                            Text(model.spaceModeBadgeText)
                                .font(.system(size: 15))
                                .foregroundStyle(Color.primary.opacity(0.24))
                                .padding(.trailing, 10)
                                .padding(.bottom, 5)
                                .opacity(model.usesT9Grid && model.spaceModeFlashText != nil ? 0 : 1)
                        }
                    }
                    if !(model.usesT9Grid && model.session.isComposing) {
                        SpaceModeFlashOverlay(
                            text: model.spaceModeFlashText,
                            opacity: model.spaceModeFlashOpacity,
                            token: model.spaceModeFlashToken,
                            textColor: theme.characterTextColor
                        )
                        .allowsHitTesting(false)
                    }
                }
            case .returnKey:
                if spec.spansTwoRows && model.session.isComposing && !model.isForcingNewlineReturn {
                    Text(model.returnTitle)
                        .font(.system(size: 16.5, weight: isProminentReturnKey ? .medium : .regular))
                } else {
                    Image(systemName: model.returnSymbolName)
                        .font(.system(size: theme.layoutClass == .padLandscape ? 21.5 : 19.5, weight: isProminentReturnKey ? .medium : .regular))
                }
            case .nextKeyboard:
                Image(systemName: "globe")
                    .font(theme.symbolFont)
            case .dismissKeyboard:
                Image(systemName: "keyboard.chevron.compact.down")
                    .font(theme.symbolFont)
            case .mode(let m):
                if let labelOverride = spec.labelOverride {
                    Text(labelOverride)
                        .font(theme.functionFont)
                } else if m == .symbols {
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

/// 空白鍵中央模式切換閃現文字（以原生 UIKit `UILabel` 淡出，不受外層 SwiftUI `.transaction { $0.animation = nil }` 抹除，且完全不攔截觸控）。
private struct SpaceModeFlashOverlay: View {
    let text: String?
    let opacity: Double
    let token: Int
    let textColor: Color?

    var body: some View {
        #if canImport(UIKit)
        NativeSpaceModeFlashLabel(text: text, opacity: opacity, token: token, textColor: textColor)
            .allowsHitTesting(false)
        #else
        if let text, opacity > 0 {
            Text(text)
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle((textColor ?? .primary).opacity(0.72))
                .opacity(opacity)
                .allowsHitTesting(false)
        }
        #endif
    }
}

#if canImport(UIKit)
private struct NativeSpaceModeFlashLabel: UIViewRepresentable {
    let text: String?
    let opacity: Double
    let token: Int
    let textColor: Color?

    func makeUIView(context: Context) -> SpaceModeFlashContainerView {
        SpaceModeFlashContainerView()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: SpaceModeFlashContainerView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 120, height: proposal.height ?? 42)
    }

    func updateUIView(_ view: SpaceModeFlashContainerView, context: Context) {
        let resolvedColor = (textColor.map { UIColor($0) } ?? .label).withAlphaComponent(0.72)
        view.update(text: text, opacity: opacity, token: token, textColor: resolvedColor)
    }
}

/// 填滿空白鍵鍵帽並直接透過 Core Animation `CABasicAnimation` 執行淡出的容器視圖：
/// - 絕不依賴 `UIView.animate`（外層 `KeyLabelView`／`KeyboardKeysView` 設有 `.transaction { $0.animation = nil }`，
///   在無隱式動畫的更新週期內 `UIView.animate` 會忽略 `delay` 與 `duration` 並於第 0 幀同步將 `alpha` 歸零）；
/// - 即使切換模式同時改變 `showsToneKey` 導致空白鍵列下標搬移並重建視圖，在 `opacity > 0` 停留期內亦保證 100% 恆亮顯示。
@MainActor
private final class SpaceModeFlashContainerView: UIView {
    private static let fadeAnimationKey = "navi.spaceModeFlash.fade"

    private let label = UILabel()
    private var displayedToken: Int = 0
    private var isFadingOut: Bool = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear

        label.isUserInteractionEnabled = false
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 16, weight: .regular)
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.72
        label.isHidden = true
        label.layer.opacity = 0
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds.insetBy(dx: 8, dy: 0)
    }

    func update(text: String?, opacity: Double, token: Int, textColor: UIColor) {
        label.textColor = textColor

        guard let text, !text.isEmpty else {
            label.layer.removeAnimation(forKey: Self.fadeAnimationKey)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            label.layer.opacity = 0
            label.isHidden = true
            label.text = nil
            CATransaction.commit()
            displayedToken = token
            isFadingOut = false
            return
        }

        if opacity > 0 {
            label.layer.removeAnimation(forKey: Self.fadeAnimationKey)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if label.text != text {
                label.text = text
            }
            label.isHidden = false
            label.layer.opacity = Float(opacity)
            CATransaction.commit()
            displayedToken = token
            isFadingOut = false
            return
        }

        // opacity <= 0 且 text 仍存在：700ms 停留期結束，啟動獨立於 SwiftUI Transaction 的 Core Animation 淡出
        if !isFadingOut, !label.isHidden {
            isFadingOut = true
            let startOpacity = label.layer.presentation()?.opacity ?? label.layer.opacity
            label.layer.removeAnimation(forKey: Self.fadeAnimationKey)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            label.layer.opacity = 0
            CATransaction.commit()

            if startOpacity > 0.01 {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = startOpacity
                fade.toValue = Float(0)
                fade.duration = 0.32
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                label.layer.add(fade, forKey: Self.fadeAnimationKey)
            }
        }
    }
}
#endif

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

/// 隨鍵盤淺／深色模式自適應切換原生線框款（`EmojiKeyLight`）與反白實心款（`EmojiKeyDark`）的 Emoji 按鍵圖標。
private struct AdaptiveEmojiKeySymbol: View {
    let size: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(colorScheme == .dark ? "EmojiKeyDark" : "EmojiKeyLight", bundle: .module)
            .renderingMode(.template)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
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
