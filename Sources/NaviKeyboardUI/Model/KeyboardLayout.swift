import CoreGraphics
import Foundation
import NaviCore

public enum KeyboardMode: Hashable, Sendable {
    case letters
    case numbers
    case symbols
}

public enum ShiftState: Hashable, Sendable {
    case off
    case once
    case locked
}

public enum FlickDirection: Equatable, Hashable, Sendable {
    case center
    case left
    case up
    case right
    case down
}

/// 九鍵／日語風格三向或四向十字滑動（Flick）與長按十字氣泡配置：
/// - 標點鍵 `，。?!`：短按 `，`、左 `，`、上 `。`、右 `？`、下 `！`；
/// - 字母鍵 `ABC`–`WXYZ`：短按執行原九鍵數字組字（`center == nil`），左／上／右（及 4 字母鍵的下）滑動直接輸出對應小寫英文字母，氣泡顯示大寫字母。
public struct FlickCrossSpec: Equatable, Hashable, Sendable {
    public let center: String?
    public let left: String
    public let up: String
    public let right: String
    public let down: String?
    public let centerLabel: String
    public let displaysUppercase: Bool

    public init(
        center: String?,
        left: String,
        up: String,
        right: String,
        down: String?,
        centerLabel: String,
        displaysUppercase: Bool = false
    ) {
        self.center = center
        self.left = left
        self.up = up
        self.right = right
        self.down = down
        self.centerLabel = centerLabel
        self.displaysUppercase = displaysUppercase
    }

    public static func t9Letters(_ letters: String) -> FlickCrossSpec? {
        let chars = Array(letters.lowercased())
        guard chars.count >= 3 else { return nil }
        return FlickCrossSpec(
            center: nil,
            left: String(chars[0]),
            up: String(chars[1]),
            right: String(chars[2]),
            down: chars.count >= 4 ? String(chars[3]) : nil,
            centerLabel: letters.uppercased(),
            displaysUppercase: true
        )
    }

    public func symbol(for direction: FlickDirection) -> String? {
        switch direction {
        case .center: center
        case .left: left
        case .up: up
        case .right: right
        case .down: down
        }
    }

    public func displaySymbol(for direction: FlickDirection) -> String? {
        guard let sym = symbol(for: direction) else { return nil }
        return displaysUppercase ? sym.uppercased() : sym
    }
}

public enum KeyAction: Hashable, Sendable {
    case character(String)
    case t9Key(digit: String, letters: String)
    case t9Separator
    case t9SeparatorOrKaomoji
    case t9SelectSyllable
    case t9EnglishMode
    case exitEnglishMode
    case emojiKeyboard
    case tallReturnBottom
    case shift
    case kaomoji
    case delete
    case space
    case returnKey
    case nextKeyboard
    case dismissKeyboard
    case mode(KeyboardMode)
    case spacer
}

public enum KeyWidth: Hashable, Sendable {
    case units(CGFloat)
    /// 視覺寬度嚴格等於 `theme.keyHeight` 的 1:1 正方形按鍵（如緊湊佈局底列左側的 `123` 與 `😀` 鍵）。
    case square
    case flexible
}

public struct KeySpec: Identifiable, Hashable, Sendable {
    public let id: String
    public let action: KeyAction
    public let width: KeyWidth
    /// 長按二級選單的選項（首項為按鍵本身的符號）；空表示沒有長按選單，按下即上屏。
    public let variants: [String]
    /// iPad 全寬鍵盤向下輕掃（Flick Down）輸出的快捷符號／數字；`nil` 表示無下滑快捷。
    public let flickDown: String?
    /// 自訂鍵帽顯示文字（如九鍵標點鍵顯示 `"，。?!"`、符號模式鍵顯示 `"#@$"`）。
    public let labelOverride: String?
    /// 四向十字滑動（Flick）與長按十字選單配置（用於原生九鍵標點鍵 `，。?!` 與字母鍵）。
    public let flickCross: FlickCrossSpec?
    /// 是否縱向跨越兩行（如原生九鍵右側縱向跨第 3、4 行的「確認」回車鍵）。
    public let spansTwoRows: Bool
    /// 是否維持恆定對稱觸發區且徹底排除於鄰鍵糾錯與滑指修正之外（如 Dvorak 首行 `p` 左側的獨立逗號鍵）。
    public let constantHitArea: Bool

    public init(
        _ action: KeyAction,
        width: KeyWidth = .units(1),
        id: String? = nil,
        variants: [String] = [],
        flickDown: String? = nil,
        labelOverride: String? = nil,
        flickCross: FlickCrossSpec? = nil,
        spansTwoRows: Bool = false,
        constantHitArea: Bool = false
    ) {
        self.action = action
        self.width = width
        self.id = id ?? String(describing: action)
        self.variants = variants
        self.flickDown = flickDown
        self.labelOverride = labelOverride
        self.flickCross = flickCross
        self.spansTwoRows = spansTwoRows
        self.constantHitArea = constantHitArea
    }

    static func chars(_ string: String) -> [KeySpec] {
        string.map { KeySpec(.character(String($0))) }
    }

    static func charsWithFlicks(_ string: String, flicks: [String]) -> [KeySpec] {
        let chars = Array(string)
        return chars.enumerated().map { index, ch in
            let flick = index < flicks.count ? flicks[index] : nil
            return KeySpec(.character(String(ch)), flickDown: flick)
        }
    }

    /// 帶長按變體的符號鍵；首個變體即按鍵上屏的符號。
    static func punct(_ variants: String...) -> KeySpec {
        KeySpec(.character(variants[0]), variants: variants)
    }
}

/// 中文標點及其長按變體（首項為按鍵本身）。
public enum PunctuationVariants {
    public static let openQuote = ["「", "『", "“", "‘", "\""]
    public static let closeQuote = ["」", "』", "”", "’", "\""]
    public static let currency = ["£", "¢", "¥", "$", "₽", "€", "﷼", "₩", "฿", "\u{20C1}"]
}

public struct KeyboardLayout: Sendable {
    public var rows: [[KeySpec]]

    public static func make(
        mode: KeyboardMode,
        showsNextKeyboardKey: Bool,
        letters: LetterLayout = .qwerty,
        isEnglish: Bool = false,
        showsToneKey: Bool = false,
        isMandarinReverseLookup: Bool = false,
        isInlineDictionarySearch: Bool = false,
        currency: String = Locale.current.currencySymbol ?? "$",
        layoutClass: KeyboardLayoutClass = .compact
    ) -> KeyboardLayout {
        if layoutClass.isPadFull {
            return makePadFullLayout(
                mode: mode,
                showsNextKeyboardKey: showsNextKeyboardKey,
                letters: letters == .t9 ? .qwerty : letters,
                isEnglish: isEnglish,
                showsToneKey: showsToneKey,
                currency: currency
            )
        }

        if mode == .letters, letters == .t9, !isEnglish, !isInlineDictionarySearch {
            return makeCompactT9Layout(
                showsNextKeyboardKey: showsNextKeyboardKey,
                showsToneKey: showsToneKey
            )
        }

        var bottom: [KeySpec] = [
            KeySpec(.mode(mode == .letters ? .numbers : .letters), width: .square, id: "bottom.mode"),
        ]
        if showsNextKeyboardKey {
            bottom.append(KeySpec(.nextKeyboard, width: .square))
        }
        if letters == .t9 && isEnglish && mode == .letters {
            bottom.append(KeySpec(.exitEnglishMode, width: .square, id: "bottom.exitEnglish"))
        }
        bottom += [
            KeySpec(.emojiKeyboard, width: .square, id: "bottom.emoji"),
            KeySpec(.space, width: .flexible),
        ]
        if showsToneKey && mode == .letters && !isEnglish {
            bottom.append(KeySpec(.character("´"), width: .units(1.0), id: "bottom.tone"))
        }
        bottom.append(KeySpec(.returnKey, width: .units(2.3)))

        switch mode {
        case .letters where letters == .dvorak:
            // Dvorak 26 鍵錯落佈局（10.30 單位網格，三行字母鍵等寬且不對齊）：
            // 第一行：左側留白 + 獨立逗號鍵（恆定觸發區，不參與鄰鍵糾錯） + p y f g c r l（7 鍵）+ 右側刪除鍵（右齊）
            // 第二行：左齊 a o e u i d h t n s（10 鍵）+ 右側 0.30 單位留白（不貼右邊）
            // 第三行：左齊 1.30 單位 Shift + q j k x b m w v z（9 鍵，右齊）
            let dvorakComma: KeySpec = isEnglish
                ? KeySpec(.character(","), id: "dvorak.r1.comma", constantHitArea: true)
                : KeySpec(.character("，"), id: "dvorak.r1.comma", variants: ["，", ","], constantHitArea: true)
            return KeyboardLayout(rows: [
                [KeySpec(.spacer, width: .units(0.80), id: "dvorak.r1.left"), dvorakComma]
                    + KeySpec.chars("pyfgcrl")
                    + [KeySpec(.delete, width: .units(1.30))],
                KeySpec.chars("aoeuidhtns")
                    + [KeySpec(.spacer, width: .units(0.30), id: "dvorak.r2.right")],
                [KeySpec(.shift, width: .units(1.30))]
                    + KeySpec.chars("qjkxbmwvz"),
                bottom,
            ])
        case .letters:
            return KeyboardLayout(rows: [
                KeySpec.chars("qwertyuiop"),
                KeySpec.chars("asdfghjkl"),
                [KeySpec(.shift, width: .units(1.30))]
                    + KeySpec.chars("zxcvbnm")
                    + [KeySpec(.delete, width: .units(1.30))],
                bottom,
            ])
        case .numbers:
            return KeyboardLayout(rows: [
                KeySpec.chars("1234567890"),
                KeySpec.chars("-/") + [.punct("：", ":"), .punct("；", ";"), .punct("（", "("), .punct("）", ")")]
                    + [KeySpec(.character(currency), id: "currency", variants: [currency] + PunctuationVariants.currency)]
                    + KeySpec.chars("@")
                    + [KeySpec(.character("「"), variants: PunctuationVariants.openQuote),
                       KeySpec(.character("」"), variants: PunctuationVariants.closeQuote)],
                [KeySpec(.mode(.symbols), width: .units(1.30))]
                    + [.punct("。", "."), .punct("，", ","), KeySpec(.character("、")), .punct("？", "?"), .punct("！", "!"), KeySpec(.character("."))]
                    + [KeySpec(.delete, width: .units(1.30))],
                bottom,
            ])
        case .symbols:
            return KeyboardLayout(rows: [
                [.punct("【", "〖", "["), .punct("】", "〗", "]")] + KeySpec.chars("{}#%^*+="),
                KeySpec.chars("_") + [.punct("—", "——")] + KeySpec.chars("\\|~")
                    + [.punct("《", "〈", "<"), .punct("》", "〉", ">")] + KeySpec.chars("€&·"),
                [KeySpec(.mode(.numbers), width: .units(1.30))]
                    + [.punct("…", "……"), .punct("，", ","), KeySpec(.kaomoji), .punct("？", "?"), .punct("！", "!"), KeySpec(.character("’"))]
                    + [KeySpec(.delete, width: .units(1.30))],
                bottom,
            ])
        }
    }

    /// 原生 iOS 26/27 風格 5 等寬欄 × 4 列九鍵（九宮格）佈局：
    /// - 全部 5 欄嚴格等寬（`10.00` 單位網格下每欄 `2.00u`）；
    /// - 第 4 列中央「選定」空白鍵精確橫跨第 3、4 兩欄加中間縫隙（`4.00u`），右側「確認」鍵縱向跨越第 3、4 兩列高。
    private static func makeCompactT9Layout(
        showsNextKeyboardKey: Bool,
        showsToneKey: Bool
    ) -> KeyboardLayout {
        let col: CGFloat = 2.00
        let doubleCol: CGFloat = 4.00

        let row0: [KeySpec] = [
            KeySpec(.mode(.numbers), width: .units(col), id: "t9.mode.num"),
            KeySpec(
                .character("，"),
                width: .units(col),
                id: "t9.1.punct",
                labelOverride: "，。?!",
                flickCross: FlickCrossSpec(
                    center: "，",
                    left: "，",
                    up: "。",
                    right: "？",
                    down: "！",
                    centerLabel: "，。?!"
                )
            ),
            KeySpec(.t9Key(digit: "2", letters: "ABC"), width: .units(col), id: "t9.2", flickCross: .t9Letters("ABC")),
            KeySpec(.t9Key(digit: "3", letters: "DEF"), width: .units(col), id: "t9.3", flickCross: .t9Letters("DEF")),
            KeySpec(.delete, width: .units(col), id: "t9.delete"),
        ]

        let row1: [KeySpec] = [
            KeySpec(.mode(.symbols), width: .units(col), id: "t9.mode.sym", labelOverride: "#@$"),
            KeySpec(.t9Key(digit: "4", letters: "GHI"), width: .units(col), id: "t9.4", flickCross: .t9Letters("GHI")),
            KeySpec(.t9Key(digit: "5", letters: "JKL"), width: .units(col), id: "t9.5", flickCross: .t9Letters("JKL")),
            KeySpec(.t9Key(digit: "6", letters: "MNO"), width: .units(col), id: "t9.6", flickCross: .t9Letters("MNO")),
            KeySpec(.t9SeparatorOrKaomoji, width: .units(col), id: "t9.separator"),
        ]

        let row2: [KeySpec] = [
            KeySpec(.t9EnglishMode, width: .units(col), id: "t9.abc"),
            KeySpec(.t9Key(digit: "7", letters: "PQRS"), width: .units(col), id: "t9.7", flickCross: .t9Letters("PQRS")),
            KeySpec(.t9Key(digit: "8", letters: "TUV"), width: .units(col), id: "t9.8", flickCross: .t9Letters("TUV")),
            KeySpec(.t9Key(digit: "9", letters: "WXYZ"), width: .units(col), id: "t9.9", flickCross: .t9Letters("WXYZ")),
            KeySpec(.returnKey, width: .units(col), id: "t9.return", spansTwoRows: true),
        ]

        let bottomLeading: KeySpec = showsNextKeyboardKey
            ? KeySpec(.nextKeyboard, width: .units(col), id: "t9.globe")
            : KeySpec(.emojiKeyboard, width: .units(col), id: "t9.emoji")

        var row3: [KeySpec] = [
            bottomLeading,
            KeySpec(.t9SelectSyllable, width: .units(col), id: "t9.selectSyllable"),
        ]
        if showsToneKey {
            row3.append(KeySpec(.space, width: .units(2.60), id: "t9.space"))
            row3.append(KeySpec(.character("´"), width: .units(1.40), id: "t9.tone"))
        } else {
            row3.append(KeySpec(.space, width: .units(doubleCol), id: "t9.space"))
        }
        row3.append(KeySpec(.tallReturnBottom, width: .units(col), id: "t9.return.bottom"))

        return KeyboardLayout(rows: [row0, row1, row2, row3])
    }

    /// 原生 iPadOS 11 鍵全寬佈局（11.50 單位網格，含首行右側 Delete、第二行右側 Return、第三行雙 Shift 與獨立逗句號、底列收起鍵盤鍵，以及全字母鍵向下輕掃 Flick-Down 數字／符號）。
    private static func makePadFullLayout(
        mode: KeyboardMode,
        showsNextKeyboardKey: Bool,
        letters: LetterLayout,
        isEnglish: Bool,
        showsToneKey: Bool,
        currency: String
    ) -> KeyboardLayout {
        let nextMode: KeyboardMode = mode == .letters ? .numbers : .letters
        var bottom: [KeySpec] = [
            KeySpec(.mode(nextMode), width: .units(1.25), id: "pad.mode.left"),
        ]
        if showsNextKeyboardKey {
            bottom.append(KeySpec(.nextKeyboard, width: .units(1.15)))
        }
        bottom.append(KeySpec(.space, width: .flexible))
        if showsToneKey && mode == .letters && !isEnglish {
            bottom.append(KeySpec(.character("´"), width: .units(1.0), id: "pad.bottom.tone"))
        }
        bottom += [
            KeySpec(.mode(nextMode), width: .units(1.25), id: "pad.mode.right"),
            KeySpec(.dismissKeyboard, width: .units(1.25)),
        ]

        let commaKey: KeySpec = isEnglish
            ? KeySpec(.character(","), id: "pad.comma", flickDown: "!")
            : KeySpec(.character("，"), id: "pad.comma", variants: ["，", ",", "！", "!"], flickDown: "！")
        let periodKey: KeySpec = isEnglish
            ? KeySpec(.character("."), id: "pad.period", flickDown: "?")
            : KeySpec(.character("。"), id: "pad.period", variants: ["。", ".", "？", "?"], flickDown: "？")

        switch mode {
        case .letters where letters == .dvorak:
            let r1Flicks = ["1", "2", "3", "4", "5", "6", "7"]
            let r2Flicks = isEnglish
                ? ["8", "9", "0", "@", "#", "$", "(", ")", ";", ":"]
                : ["8", "9", "0", "@", "#", "¥", "（", "）", "；", "："]
            let r3Flicks = isEnglish
                ? ["\"", "'", "%", "-", "+", "=", "/", "&", "*"]
                : ["「", "」", "%", "—", "～", "、", "/", "&", "*"]
            return KeyboardLayout(rows: [
                [KeySpec(.spacer, width: .units(1.00), id: "pad.dvorak.r1.left")]
                    + KeySpec.charsWithFlicks("pyfgcrl", flicks: r1Flicks)
                    + [commaKey, periodKey, KeySpec(.delete, width: .units(1.50))],
                KeySpec.charsWithFlicks("aoeuidhtns", flicks: r2Flicks)
                    + [KeySpec(.returnKey, width: .units(1.50))],
                [KeySpec(.shift, width: .units(1.25), id: "pad.shift.left")]
                    + KeySpec.charsWithFlicks("qjkxbmwvz", flicks: r3Flicks)
                    + [KeySpec(.shift, width: .units(1.25), id: "pad.shift.right")],
                bottom,
            ])

        case .letters:
            let r1Flicks = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]
            let r2Flicks = isEnglish
                ? ["@", "#", "$", "&", "*", "(", ")", "\"", "'"]
                : ["@", "#", "¥", "&", "*", "（", "）", "「", "」"]
            let r3Flicks = isEnglish
                ? ["%", "-", "+", "=", "/", ";", ":"]
                : ["%", "—", "～", "、", "/", "；", "："]
            return KeyboardLayout(rows: [
                KeySpec.charsWithFlicks("qwertyuiop", flicks: r1Flicks)
                    + [KeySpec(.delete, width: .units(1.50))],
                [KeySpec(.spacer, width: .units(0.45), id: "pad.qwerty.r2.left")]
                    + KeySpec.charsWithFlicks("asdfghjkl", flicks: r2Flicks)
                    + [KeySpec(.returnKey, width: .units(2.05))],
                [KeySpec(.shift, width: .units(1.25), id: "pad.shift.left")]
                    + KeySpec.charsWithFlicks("zxcvbnm", flicks: r3Flicks)
                    + [commaKey, periodKey, KeySpec(.shift, width: .units(1.25), id: "pad.shift.right")],
                bottom,
            ])

        case .numbers:
            return KeyboardLayout(rows: [
                KeySpec.chars("1234567890")
                    + [KeySpec(.delete, width: .units(1.50))],
                [KeySpec(.spacer, width: .units(0.45), id: "pad.num.r2.left")]
                    + KeySpec.chars("-/")
                    + [.punct("：", ":"), .punct("；", ";"), .punct("（", "("), .punct("）", ")")]
                    + [KeySpec(.character(currency), id: "currency", variants: [currency] + PunctuationVariants.currency)]
                    + KeySpec.chars("&@")
                    + [KeySpec(.returnKey, width: .units(2.05))],
                [KeySpec(.mode(.symbols), width: .units(1.25), id: "pad.num.sym.left")]
                    + [.punct("。", "."), .punct("，", ","), KeySpec(.character("、")), .punct("？", "?"), .punct("！", "!")]
                    + [KeySpec(.character("「"), variants: PunctuationVariants.openQuote),
                       KeySpec(.character("」"), variants: PunctuationVariants.closeQuote)]
                    + [KeySpec(.character(".")), KeySpec(.kaomoji)]
                    + [KeySpec(.mode(.symbols), width: .units(1.25), id: "pad.num.sym.right")],
                bottom,
            ])

        case .symbols:
            return KeyboardLayout(rows: [
                [.punct("【", "〖", "["), .punct("】", "〗", "]")] + KeySpec.chars("{}#%^*+=")
                    + [KeySpec(.delete, width: .units(1.50))],
                [KeySpec(.spacer, width: .units(0.45), id: "pad.sym.r2.left")]
                    + KeySpec.chars("_") + [.punct("—", "——")] + KeySpec.chars("\\|~")
                    + [.punct("《", "〈", "<"), .punct("》", "〉", ">")] + KeySpec.chars("€·")
                    + [KeySpec(.returnKey, width: .units(2.05))],
                [KeySpec(.mode(.numbers), width: .units(1.25), id: "pad.sym.num.left")]
                    + [.punct("…", "……"), .punct("，", ","), KeySpec(.character("&")), KeySpec(.kaomoji)]
                    + [.punct("？", "?"), .punct("！", "!"), KeySpec(.character("’")), KeySpec(.character("\"")), KeySpec(.character("°"))]
                    + [KeySpec(.mode(.numbers), width: .units(1.25), id: "pad.sym.num.right")],
                bottom,
            ])
        }
    }
}

/// 根據可用寬度計算每個按鍵的實際寬度。
struct KeyMetrics {
    let unit: CGFloat
    let keyHeight: CGFloat
    let spacing: CGFloat
    let available: CGFloat
    let isPadFull: Bool
    let gridUnits: CGFloat

    init(totalWidth: CGFloat, theme: NaviKeyboardTheme) {
        keyHeight = theme.keyHeight
        spacing = theme.keySpacing
        available = max(0, totalWidth - theme.horizontalPadding * 2)
        isPadFull = theme.layoutClass.isPadFull
        gridUnits = theme.layoutClass.gridUnits
        unit = max(0, (available + spacing) / gridUnits - spacing)
    }

    func widths(for row: [KeySpec]) -> [CGFloat] {
        let functionWidth = width(units: 1.30)
        if !isPadFull {
            // 數字／符號頁第三行：兩側功能鍵為 1.30 單位寬，中間符號平分剩餘空間，並留較大的兩端間距。
            if row.count == 8, case .mode = row[0].action, row.last?.action == .delete {
                let symbolWidth = max(0, (available - 2 * functionWidth - spacing * 9) / 6)
                return [functionWidth] + Array(repeating: symbolWidth, count: 6) + [functionWidth]
            }
            // QWERTY 第三行保留標準字母鍵寬，額外空間放到 Shift／Delete 內側。
            if row.count == 9, row.first?.action == .shift, row.last?.action == .delete {
                return [functionWidth] + Array(repeating: unit, count: 7) + [functionWidth]
            }
            // Dvorak 第三行九個字母平分剩餘空間，Shift 左對齊。
            if row.count == 10, row.first?.action == .shift, row.last?.action != .delete {
                let letterWidth = max(0, (available - functionWidth - spacing * 9) / 9)
                return [functionWidth] + Array(repeating: letterWidth, count: 9)
            }
            // Dvorak 第一行：左側留白 + p 左側獨立逗號鍵 + p y f g c r l（共 8 個等寬鍵）+ 右側刪除鍵（右齊）。
            if row.count == 10, row.first?.id == "dvorak.r1.left", row.last?.action == .delete {
                let letterWidth = max(0, (available + spacing) / 10.30 - spacing)
                let leading = max(0, available - 8 * letterWidth - functionWidth - spacing * 9)
                return [leading] + Array(repeating: letterWidth, count: 8) + [functionWidth]
            }
        }
        let hasSquare = row.contains { $0.width == .square }
        let totalUnits = row.reduce(CGFloat(0)) { sum, key in
            if case .units(let u) = key.width { return sum + u }
            return sum
        }
        let flexCount = row.filter { $0.width == .flexible }.count
        // 對於如 Dvorak（每行總計 10.30 單位）這樣超過標準網格單位的固定行，按統一 pitch 計算，確保三行每個 1.0 單位字母鍵完全等寬且精確錯落
        if !hasSquare, flexCount == 0, totalUnits > gridUnits + 0.001 {
            let rowPitch = (available + spacing) / totalUnits
            return row.map { key in
                if case .units(let u) = key.width {
                    return max(0, u * rowPitch - spacing)
                }
                return 0
            }
        }
        let fixed = row.reduce(CGFloat(0)) { sum, key in
            switch key.width {
            case .units(let u): return sum + width(units: u)
            case .square: return sum + keyHeight
            case .flexible: return sum
            }
        }
        let gaps = spacing * CGFloat(max(0, row.count - 1))
        let remaining = available - fixed - gaps
        let flexWidth = flexCount > 0 ? max(unit, remaining / CGFloat(flexCount)) : 0
        let scale = flexCount == 0 && fixed + gaps > available ? (available - gaps) / fixed : 1
        return row.map { key in
            switch key.width {
            case .units(let u): width(units: u) * scale
            case .square: keyHeight * scale
            case .flexible: flexWidth
            }
        }
    }

    private func width(units u: CGFloat) -> CGFloat {
        max(0, u * (unit + spacing) - spacing)
    }

    /// 一行中每個按鍵的視覺位置與觸發範圍（水平方向）。
    /// 將相鄰按鍵之間的整個分隔縫隙按相對位置（中線 50/50）完整分配為按鍵觸發地盤，並將行首／行尾邊距納入邊緣按鍵，
    /// 做到全行無死區（0pt 空隙），避免快速打字時按偏落在縫隙中導致吞字。
    func hitColumns(for row: [KeySpec], widths: [CGFloat], totalWidth: CGFloat, padding: CGFloat) -> [KeyHitColumn] {
        let n = row.count
        guard n > 0 else { return [] }
        let rowWidth = widths.reduce(0, +) + spacing * CGFloat(n - 1)
        var x = padding + max(0, (available - rowWidth) / 2)
        var visualX: [CGFloat] = []
        if !isPadFull, n == 9, row.first?.action == .shift, row.last?.action == .delete {
            // QWERTY：兩端貼齊 padding，七個字母置中，兩側額外留白不影響觸控範圍。
            let innerWidth = widths[1..<8].reduce(0, +) + spacing * 6
            visualX = [padding]
            var middleX = padding + (available - innerWidth) / 2
            for i in 1..<8 {
                visualX.append(middleX)
                middleX += widths[i] + spacing
            }
            visualX.append(padding + available - widths[8])
        } else if !isPadFull, n == 8, case .mode = row[0].action, row.last?.action == .delete {
            // 符號列：左右功能鍵外緣對齊，其內側各多留一個標準間距。
            x = padding
            for (index, w) in widths.enumerated() {
                visualX.append(x)
                x += w + spacing + ((index == 0 || index == n - 2) ? spacing : 0)
            }
        } else {
            for w in widths {
                visualX.append(x)
                x += w + spacing
            }
        }
        var columns = row.indices.map {
            KeyHitColumn(
                visualMinX: visualX[$0],
                visualWidth: widths[$0],
                hitMinX: visualX[$0],
                hitMaxX: visualX[$0] + widths[$0]
            )
        }

        for i in row.indices where row[i].action != .spacer {
            // 左界：若左側是有效按鍵，取兩鍵視覺邊界的中點；若本鍵為恆定觸發區（如 Dvorak 首行 p 左側逗號鍵），固定取半個標準間距而不吞併左側留白；否則延伸至 0
            if i > 0, row[i - 1].action != .spacer {
                let prevVisualMax = visualX[i - 1] + widths[i - 1]
                columns[i].hitMinX = (prevVisualMax + visualX[i]) * 0.5
            } else if row[i].constantHitArea {
                let fixedMinX = max(0, visualX[i] - spacing * 0.5)
                columns[i].hitMinX = fixedMinX
                if i > 0, row[i - 1].action == .spacer {
                    columns[i - 1].hitMinX = 0
                    columns[i - 1].hitMaxX = fixedMinX
                }
            } else {
                columns[i].hitMinX = 0
                if i > 0 {
                    columns[i - 1].hitMinX = 0
                    columns[i - 1].hitMaxX = 0
                }
            }

            // 右界：若右側是有效按鍵，取兩鍵視覺邊界的中點；若本鍵為恆定觸發區且右側為留白，固定取半個標準間距；否則延伸至 totalWidth
            if i + 1 < n, row[i + 1].action != .spacer {
                let currVisualMax = visualX[i] + widths[i]
                columns[i].hitMaxX = (currVisualMax + visualX[i + 1]) * 0.5
            } else if row[i].constantHitArea {
                let fixedMaxX = min(totalWidth, visualX[i] + widths[i] + spacing * 0.5)
                columns[i].hitMaxX = fixedMaxX
                if i + 1 < n, row[i + 1].action == .spacer {
                    columns[i + 1].hitMinX = fixedMaxX
                    columns[i + 1].hitMaxX = totalWidth
                }
            } else {
                columns[i].hitMaxX = totalWidth
                if i + 1 < n {
                    columns[i + 1].hitMinX = totalWidth
                    columns[i + 1].hitMaxX = totalWidth
                }
            }
        }
        return columns
    }
}

/// 按鍵在水平方向的視覺範圍與觸發範圍。
struct KeyHitColumn: Equatable {
    var visualMinX: CGFloat
    var visualWidth: CGFloat
    var hitMinX: CGFloat
    var hitMaxX: CGFloat

    var hitWidth: CGFloat { max(0, hitMaxX - hitMinX) }
    var leadingInset: CGFloat { visualMinX - hitMinX }
    var trailingInset: CGFloat { hitMaxX - (visualMinX + visualWidth) }
}

/// 雙層空間觸控解析器：
/// - Layer 1（無形動態寬容區）：在兩鍵交界窄過渡帶內，若本鍵無法延續當前音節前綴而緊鄰鍵能合法續接，直接吸附為緊鄰鍵（不重排視圖，同時將原鍵存入 `KeyTouchSample` 供後文反悔）；
/// - Layer 2（連續觸點取樣）：為鍵帽中～外圈觸點計算 Top-2 鄰鍵與對數似然距離罰分。
struct KeyAmbiguityResolver {
    struct LetterKey {
        let character: Character
        let center: CGPoint
        let row: Int
        let col: Int
        let isEdgeOrCorner: Bool

        init(character: Character, center: CGPoint, row: Int = 0, col: Int = 0, isEdgeOrCorner: Bool = false) {
            self.character = character
            self.center = center
            self.row = row
            self.col = col
            self.isEdgeOrCorner = isEdgeOrCorner
        }
    }

    struct ResolvedKeyTouch {
        let character: Character
        let row: Int
        let col: Int
        let touchSample: KeyTouchSample?
    }

    let keys: [LetterKey]
    /// 歸一化用的鍵距（鍵寬＋縫隙、鍵高＋行距）。
    let pitch: CGSize
    /// 每個 `keys` 下標預先算好的鄰近鍵下標列表（歸一化中心距 <= 1.45），避免每次觸控掃描全部 26 鍵。
    private let neighborIndices: [[Int]]
    /// 保守模式下觸點到兩鍵中心的歸一化距離差閾值。
    var threshold: CGFloat = 0.24

    /// 由當前鍵位的每行按鍵與觸發範圍建立（座標系與鍵位區一致：左上為原點）。
    init?(rows: [[KeySpec]], columns: [[KeyHitColumn]], keyHeight: CGFloat, rowSpacing: CGFloat, keySpacing: CGFloat) {
        var keys: [LetterKey] = []
        var unitWidth: CGFloat = 0
        for (r, row) in rows.enumerated() where r < columns.count {
            let centerY = CGFloat(r) * (keyHeight + rowSpacing) + keyHeight / 2
            let letterCols = row.indices.filter { idx in
                idx < columns[r].count && !row[idx].constantHitArea && {
                    if case .character(let s) = row[idx].action, s.count == 1, let c = s.first { return c.isLetter }
                    return false
                }()
            }
            let firstLetterCol = letterCols.first
            let lastLetterCol = letterCols.last
            for i in letterCols {
                guard case .character(let s) = row[i].action, let c = s.first else { continue }
                let col = columns[r][i]
                let isEdge = (i == firstLetterCol || i == lastLetterCol)
                keys.append(LetterKey(
                    character: c,
                    center: CGPoint(x: col.visualMinX + col.visualWidth / 2, y: centerY),
                    row: r,
                    col: i,
                    isEdgeOrCorner: isEdge
                ))
                unitWidth = max(unitWidth, col.visualWidth)
            }
        }
        guard !keys.isEmpty else { return nil }
        self.init(keys: keys, pitch: CGSize(width: unitWidth + keySpacing, height: keyHeight + rowSpacing))
    }

    init(keys: [LetterKey], pitch: CGSize, threshold: CGFloat = 0.24) {
        self.keys = keys
        self.pitch = pitch
        self.threshold = threshold
        var nbs = Array(repeating: [Int](), count: keys.count)
        if pitch.width > 0, pitch.height > 0 {
            for i in keys.indices {
                var pairs: [(Int, CGFloat)] = []
                for j in keys.indices where i != j {
                    let dx = (keys[i].center.x - keys[j].center.x) / pitch.width
                    let dy = (keys[i].center.y - keys[j].center.y) / pitch.height
                    let d = (dx * dx + dy * dy).squareRoot()
                    if d <= 1.48 {
                        pairs.append((j, d))
                    }
                }
                pairs.sort { $0.1 < $1.1 }
                nbs[i] = pairs.prefix(6).map(\.0)
            }
        }
        self.neighborIndices = nbs
    }

    func center(of character: Character) -> CGPoint? {
        keys.first { $0.character == character }?.center
    }

    func alternative(for own: Character, at point: CGPoint) -> Character? {
        guard pitch.width > 0, pitch.height > 0 else { return nil }
        func distance(_ k: LetterKey) -> CGFloat {
            let dx = (point.x - k.center.x) / pitch.width
            let dy = (point.y - k.center.y) / pitch.height
            return (dx * dx + dy * dy).squareRoot()
        }
        guard let ownIdx = keys.firstIndex(where: { $0.character == own }) else { return nil }
        let d1 = distance(keys[ownIdx])
        var best: (Character, CGFloat)?
        let candidates = neighborIndices[ownIdx].isEmpty ? Array(keys.indices.filter { $0 != ownIdx }) : neighborIndices[ownIdx]
        for j in candidates {
            let d = distance(keys[j])
            if best == nil || d < best!.1 { best = (keys[j].character, d) }
        }
        guard let (c, d2) = best, d2 - d1 < threshold else { return nil }
        return c
    }

    func resolveTouch(
        for own: Character,
        row: Int,
        col: Int,
        at point: CGPoint,
        rawInput: String,
        enhanced: Bool,
        engine: any InputEngine
    ) -> ResolvedKeyTouch {
        guard pitch.width > 0, pitch.height > 0,
              let ownIdx = keys.firstIndex(where: { $0.character == own }) else {
            return ResolvedKeyTouch(character: own, row: row, col: col, touchSample: nil)
        }

        @inline(__always)
        func normDist(_ k: LetterKey) -> CGFloat {
            let dx = (point.x - k.center.x) / pitch.width
            let dy = (point.y - k.center.y) / pitch.height
            return (dx * dx + dy * dy).squareRoot()
        }

        let ownKey = keys[ownIdx]
        let dOwn = normDist(ownKey)
        var scored: [(key: LetterKey, dist: CGFloat)] = []
        scored.reserveCapacity(6)
        for j in neighborIndices[ownIdx] {
            scored.append((keys[j], normDist(keys[j])))
        }
        scored.sort { $0.dist < $1.dist }

        // Layer 1：兩鍵交界窄過渡帶動態構詞吸附（僅在開啟「增強糾錯」且「本鍵死胡同、緊鄰鍵合法續接」時生效）
        if enhanced, !rawInput.isEmpty, let best = scored.first {
            let gap = best.dist - dOwn
            let snapLimit: CGFloat = best.key.isEdgeOrCorner ? 0.30 : 0.24
            let dirDot = (point.x - ownKey.center.x) * (best.key.center.x - ownKey.center.x)
                + (point.y - ownKey.center.y) * (best.key.center.y - ownKey.center.y)
            if gap < snapLimit, best.dist < 0.78, dirDot > 0 {
                let ownPlausible = engine.isPlausibleContinuation(after: rawInput, next: own)
                if !ownPlausible, engine.isPlausibleContinuation(after: rawInput, next: best.key.character) {
                    let secondAlt = scored.dropFirst().first.flatMap { ($0.dist - dOwn) < 0.45 ? $0.key.character : nil }
                    let sample = KeyTouchSample(alt1: own, penalty1: 950, alt2: secondAlt, penalty2: 2200)
                    return ResolvedKeyTouch(
                        character: best.key.character,
                        row: best.key.row,
                        col: best.key.col,
                        touchSample: sample
                    )
                }
            }
        }

        // Layer 2 連續距離樣本記錄
        var alt1: Character?
        var pen1: Int16 = 1200
        var alt2: Character?
        var pen2: Int16 = 2200
        if let first = scored.first {
            let gap1 = first.dist - dOwn
            if gap1 < 0.56, first.dist < 1.18 {
                alt1 = first.key.character
                let rawPen = 1050 + Int(max(0, gap1) * 2800)
                pen1 = Int16(min(2750, max(1050, rawPen)))
            }
        }
        if alt1 != nil, let second = scored.dropFirst().first {
            let gap2 = second.dist - dOwn
            if gap2 < 0.44, second.dist < 1.18 {
                alt2 = second.key.character
                let rawPen2 = 1350 + Int(max(0, gap2) * 3000)
                pen2 = Int16(min(2950, max(1350, rawPen2)))
            }
        }
        let sample = alt1 != nil ? KeyTouchSample(alt1: alt1, penalty1: pen1, alt2: alt2, penalty2: pen2) : nil
        return ResolvedKeyTouch(character: own, row: row, col: col, touchSample: sample)
    }
}


/// 長按二級選單的水平排列：選項一律由左至右，主符號格儘量對準按鍵；超出邊界時整體平移，選項多時縮窄格寬。
public struct SecondaryMenuLayout: Equatable, Sendable {
    /// 選單外框內距（與 `SecondaryKeyPicker` 一致）。
    public static let inset: CGFloat = 6
    public static let slotHeight: CGFloat = 42
    public static let preferredSlotWidth: CGFloat = 44
    /// 選單外框總高（緊湊模式預設值）。
    public static var height: CGFloat { slotHeight + 2 * inset }

    /// 選單外框左緣（鍵位區座標）。
    public var minX: CGFloat
    public var slotWidth: CGFloat
    public var slotHeight: CGFloat
    public var count: Int

    public var width: CGFloat { slotWidth * CGFloat(count) + 2 * Self.inset }
    public var height: CGFloat { slotHeight + 2 * Self.inset }

    public init(
        count: Int,
        keyCenterX: CGFloat,
        keyboardWidth: CGFloat,
        margin: CGFloat,
        preferredSlotWidth: CGFloat = Self.preferredSlotWidth,
        slotHeight: CGFloat = Self.slotHeight
    ) {
        let n = max(1, count)
        let available = max(1, keyboardWidth - 2 * margin - 2 * Self.inset)
        self.count = n
        self.slotHeight = slotHeight
        slotWidth = min(preferredSlotWidth, available / CGFloat(n))
        let width = slotWidth * CGFloat(n) + 2 * Self.inset
        let x = keyCenterX - Self.inset - slotWidth / 2
        minX = min(max(x, margin), max(margin, keyboardWidth - margin - width))
    }

    /// 手指 x 座標對應的選項下標（0 為主符號）。
    public func index(atX x: CGFloat) -> Int {
        let slot = Int(((x - minX - Self.inset) / slotWidth).rounded(.down))
        return min(count - 1, max(0, slot))
    }
}
