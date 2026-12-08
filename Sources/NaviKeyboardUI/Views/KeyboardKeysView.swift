import NaviCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 預先計算並快取的鍵位幾何與鄰鍵容錯表：避免每次按鍵或組字狀態變化時在 `GeometryReader` 內重算全鍵盤座標與鄰鍵。
@MainActor
struct KeyGridGeometry {
    struct CacheKey: Equatable {
        var totalWidth: CGFloat
        var layoutClass: KeyboardLayoutClass
        var mode: KeyboardMode
        var letterLayout: LetterLayout
        var isEnglish: Bool
        var isMandarinMode: Bool
        var isInlineDictionarySearch: Bool
        var showsNextKeyboardKey: Bool
        var showsToneKey: Bool
        var keyHeight: CGFloat
        var keySpacing: CGFloat
        var rowSpacing: CGFloat
    }

    struct NextKeyboardPlacement: Equatable {
        let row: Int
        let col: Int
        /// 鍵帽視覺實體矩形（供 `UIInputViewController.handleInputModeList` 將系統鍵盤選單精準錨定於地球鍵正上方）。
        let visualFrame: CGRect
        /// 相對於 `visualFrame` 原點的無死區觸發領地（含鍵間對分縫隙與底邊留白）。
        let hitBounds: CGRect
    }

    let key: CacheKey
    let theme: NaviKeyboardTheme
    let rows: [[KeySpec]]
    let columns: [[KeyHitColumn]]
    let rowMaxYs: [CGFloat]
    let keysAreaHeight: CGFloat
    let resolver: KeyAmbiguityResolver?
    let nextKeyboardPlacement: NextKeyboardPlacement?

    init(totalWidth: CGFloat, model: KeyboardViewModel, theme: NaviKeyboardTheme) {
        self.key = CacheKey(
            totalWidth: totalWidth,
            layoutClass: model.layoutClass,
            mode: model.mode,
            letterLayout: model.effectiveLetterLayout,
            isEnglish: model.isEnglish,
            isMandarinMode: model.isMandarinMode,
            isInlineDictionarySearch: model.isInlineDictionarySearchActive,
            showsNextKeyboardKey: model.showsNextKeyboardKey,
            showsToneKey: model.showsToneKey,
            keyHeight: theme.keyHeight,
            keySpacing: theme.keySpacing,
            rowSpacing: theme.rowSpacing
        )
        self.theme = theme
        let rows = model.layout.rows
        self.rows = rows
        let metrics = KeyMetrics(totalWidth: totalWidth, theme: theme)
        let rowWidths = rows.map { metrics.widths(for: $0) }
        let cols = rows.indices.map {
            metrics.hitColumns(for: rows[$0], widths: rowWidths[$0], totalWidth: totalWidth, padding: theme.horizontalPadding)
        }
        self.columns = cols
        let halfRow = theme.rowSpacing * 0.5
        var maxYs: [CGFloat] = []
        maxYs.reserveCapacity(rows.count)
        var accY: CGFloat = 0
        for r in rows.indices {
            let top = r == 0 ? 0 : halfRow
            let bottom = r == rows.count - 1 ? 0 : halfRow
            accY += theme.keyHeight + top + bottom
            maxYs.append(accY)
        }
        self.rowMaxYs = maxYs
        self.keysAreaHeight = theme.keysAreaHeight
        if model.mode == .letters && !model.usesT9Grid && model.effectiveLetterLayout != .t9 {
            self.resolver = KeyAmbiguityResolver(
                rows: rows,
                columns: cols,
                keyHeight: theme.keyHeight,
                rowSpacing: theme.rowSpacing,
                keySpacing: theme.keySpacing
            )
        } else {
            self.resolver = nil
        }
        var foundNextKeyboard: NextKeyboardPlacement?
        for r in rows.indices {
            if let c = rows[r].firstIndex(where: { $0.action == .nextKeyboard }) {
                let col = cols[r][c]
                let visualMinY = CGFloat(r) * (theme.keyHeight + theme.rowSpacing)
                let visualFrame = CGRect(
                    x: col.visualMinX,
                    y: visualMinY,
                    width: col.visualWidth,
                    height: theme.keyHeight
                )
                let hitMinY: CGFloat = r == 0 ? -14 : maxYs[r - 1]
                let hitMaxY: CGFloat = r == rows.count - 1 ? theme.keysAreaHeight + 16 : maxYs[r]
                let hitBounds = CGRect(
                    x: col.hitMinX - visualFrame.minX,
                    y: hitMinY - visualFrame.minY,
                    width: col.hitMaxX - col.hitMinX,
                    height: hitMaxY - hitMinY
                )
                foundNextKeyboard = NextKeyboardPlacement(
                    row: r,
                    col: c,
                    visualFrame: visualFrame,
                    hitBounds: hitBounds
                )
                break
            }
        }
        self.nextKeyboardPlacement = foundNextKeyboard
    }

    struct HitTarget {
        let row: Int
        let col: Int
        let spec: KeySpec
        let column: KeyHitColumn
    }

    /// O(1) 無死區觸發領地查詢（含行間與鍵間對分縫隙）。
    func hitTarget(at point: CGPoint) -> HitTarget? {
        guard !rows.isEmpty, point.y >= -14, point.y <= keysAreaHeight + 16 else { return nil }
        let clampedX = min(max(point.x, 0), key.totalWidth)
        var rowIndex = rows.count - 1
        for r in rowMaxYs.indices where point.y < rowMaxYs[r] {
            rowIndex = r
            break
        }
        let row = rows[rowIndex]
        let rowCols = columns[rowIndex]
        for c in row.indices where row[c].action != .spacer {
            let col = rowCols[c]
            if clampedX >= col.hitMinX && clampedX <= col.hitMaxX {
                if row[c].action == .tallReturnBottom,
                   rowIndex > 0,
                   let retCol = rows[rowIndex - 1].firstIndex(where: \.spansTwoRows) {
                    return HitTarget(
                        row: rowIndex - 1,
                        col: retCol,
                        spec: rows[rowIndex - 1][retCol],
                        column: columns[rowIndex - 1][retCol]
                    )
                }
                return HitTarget(row: rowIndex, col: c, spec: row[c], column: col)
            }
        }
        return nil
    }

    /// 嚴格落在鍵帽視覺實體矩形內的查詢（供單指按住滑向鄰鍵 Slide-to-Key 判定，避免輕微擦邊誤跳）。
    func visualTarget(at point: CGPoint) -> HitTarget? {
        guard !rows.isEmpty, point.y >= 0, point.y <= keysAreaHeight else { return nil }
        let rowStride = theme.keyHeight + theme.rowSpacing
        let approxRow = Int(point.y / max(rowStride, 1))
        guard approxRow >= 0, approxRow < rows.count else { return nil }
        let rowTop = CGFloat(approxRow) * rowStride
        let isInRowGap = point.y > rowTop + theme.keyHeight
        let row = rows[approxRow]
        let rowCols = columns[approxRow]
        for c in row.indices where row[c].action != .spacer {
            let col = rowCols[c]
            let insetX: CGFloat = min(2.5, col.visualWidth * 0.10)
            if point.x >= col.visualMinX + insetX && point.x <= col.visualMinX + col.visualWidth - insetX {
                if row[c].spansTwoRows {
                    return HitTarget(row: approxRow, col: c, spec: row[c], column: col)
                }
                if isInRowGap { return nil }
                if row[c].action == .tallReturnBottom,
                   approxRow > 0,
                   let retCol = rows[approxRow - 1].firstIndex(where: \.spansTwoRows) {
                    return HitTarget(
                        row: approxRow - 1,
                        col: retCol,
                        spec: rows[approxRow - 1][retCol],
                        column: columns[approxRow - 1][retCol]
                    )
                }
                return HitTarget(row: approxRow, col: c, spec: row[c], column: col)
            }
        }
        return nil
    }
}

/// 鍵位區。按鍵按位置（行、列下標）保持身份，幾何與鄰鍵容錯表快取於 `KeyGridGeometry`，
/// 避免每次按鍵或組字狀態變化時在 `GeometryReader` 內重算全鍵盤座標與鄰鍵。
struct KeyboardKeysView: View {
    let model: KeyboardViewModel

    @Environment(\.naviKeyboardTheme) private var theme
    @State private var cachedGeometry: KeyGridGeometry?

    private func geometry(for totalWidth: CGFloat) -> KeyGridGeometry {
        let targetKey = KeyGridGeometry.CacheKey(
            totalWidth: totalWidth,
            layoutClass: model.layoutClass,
            mode: model.mode,
            letterLayout: model.effectiveLetterLayout,
            isEnglish: model.isEnglish,
            isMandarinMode: model.isMandarinMode,
            isInlineDictionarySearch: model.isInlineDictionarySearchActive,
            showsNextKeyboardKey: model.showsNextKeyboardKey,
            showsToneKey: model.showsToneKey,
            keyHeight: theme.keyHeight,
            keySpacing: theme.keySpacing,
            rowSpacing: theme.rowSpacing
        )
        if let cached = cachedGeometry, cached.key == targetKey {
            return cached
        }
        return KeyGridGeometry(totalWidth: totalWidth, model: model, theme: theme)
    }

    /// 選單完全浮在觸發鍵上方（底邊貼鍵帽上緣），與系統長按選單一致；首行時疊在工具列上。
    private func secondaryMenuY(row: Int, menuHeight: CGFloat) -> CGFloat {
        CGFloat(row) * (theme.keyHeight + theme.rowSpacing) - menuHeight - 1
    }

    var body: some View {
        GeometryReader { proxy in
            let totalWidth = proxy.size.width
            let geo = geometry(for: totalWidth)
            let rows = geo.rows
            let columns = geo.columns

            // 每個 KeyButton 的實際佈局 frame 即為其完整觸發領地（含對分的鍵間縫隙、行間縫隙與邊距），
            // 因此以 VStack(spacing: 0) 與 HStack(spacing: 0) 無縫拼滿整塊鍵盤區域。
            VStack(spacing: 0) {
                ForEach(rows.indices, id: \.self) { rowIndex in
                    let row = rows[rowIndex]
                    let rowColumns = columns[rowIndex]
                    HStack(spacing: 0) {
                        ForEach(row.indices, id: \.self) { i in
                            KeyButton(
                                spec: row[i],
                                column: rowColumns[i],
                                rowIndex: rowIndex,
                                rowCount: rows.count,
                                model: model,
                                pressState: model.pressState(row: rowIndex, col: i)
                            )
                        }
                    }
                    .zIndex(row.contains(where: \.spansTwoRows) ? 2 : 0)
                }
            }
            .blur(radius: model.isVoiceFrostBlurred ? 1.7 : 0)
            .animation(.easeOut(duration: 0.20), value: model.isVoiceFrostBlurred)
            .frame(width: totalWidth, height: theme.keysAreaHeight, alignment: .top)
            #if canImport(UIKit)
            .overlay {
                KeyboardTouchSurface(geometry: geo, model: model)
                    .frame(width: totalWidth, height: theme.keysAreaHeight)
            }
            #endif
            .overlay(alignment: .top) {
                if model.showsSecondaryMenu, let layout = model.secondaryMenuLayout {
                    SecondaryKeyPicker(model: model, layout: layout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .offset(x: layout.minX, y: secondaryMenuY(row: model.secondaryMenuRow, menuHeight: layout.height))
                }
            }
            .overlay(alignment: .topLeading) {
                if let flickPopup = model.t9FlickPopup {
                    T9FlickCrossOverlay(popup: flickPopup)
                        .allowsHitTesting(false)
                }
            }
            // 整塊鍵位區強制清空 transaction 動畫：即使祖先掛有 .animation(_:value:)（如面板彈出的 spring）
            // 或按鍵動作在 withAnimation 區塊內觸發，按下變暗／放開還原永遠是 0ms 瞬時切換，與系統鍵盤一致。
            .transaction { $0.animation = nil }
            .onChange(of: geo.key, initial: true) { _, _ in
                if cachedGeometry?.key != geo.key {
                    cachedGeometry = geo
                }
            }
            .onDisappear {
                model.clearAllKeyPressStates()
            }
        }
        .frame(height: theme.keysAreaHeight)
    }
}

/// 鍵盤擴展不能呈現 UIAlertController；二級選單直接繪製在鍵位區內。
private struct SecondaryKeyPicker: View {
    let model: KeyboardViewModel
    let layout: SecondaryMenuLayout
    @Environment(\.naviKeyboardTheme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(model.secondaryMenuOptions.indices, id: \.self) { index in
                Text(model.secondaryMenuOptions[index])
                    .font(.system(size: 23))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(width: layout.slotWidth, height: layout.slotHeight)
                    .background(index == model.secondaryMenuIndex ? theme.secondaryMenuSelectionFill : .clear,
                                in: RoundedRectangle(cornerRadius: theme.keyCornerRadius, style: .continuous))
            }
        }
        .padding(SecondaryMenuLayout.inset)
        .foregroundStyle(.primary)
        .background(theme.secondaryMenuFill, in: RoundedRectangle(cornerRadius: theme.keyCornerRadius + 5, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("符號選擇")
    }
}

/// 原生 iOS／日語九鍵風格四向十字標點氣泡浮層：
/// - 長按靜止（`.cross`）：以觸發鍵為中心展開無縫 `+` 字形五格選單（左 `，`、上 `。`、中 `，。?!`、右 `？`、下 `！`）；
/// - 快速四向滑動（`.directional`）：在滑動方向一側彈出帶五邊形尖頂指向原鍵的放大符號氣泡。
private struct T9FlickCrossOverlay: View {
    let popup: T9FlickPopupState

    @Environment(\.naviKeyboardTheme) private var theme

    private var keyMinY: CGFloat {
        CGFloat(popup.row) * (theme.keyHeight + theme.rowSpacing)
    }

    private func opticalOffset(for symbol: String, fontSize: CGFloat) -> CGSize {
        let scale = fontSize / 26.0
        switch symbol {
        case "，":
            return CGSize(width: 5.5 * scale, height: -2.0 * scale)
        case "。":
            return CGSize(width: 5.5 * scale, height: -2.5 * scale)
        default:
            return .zero
        }
    }

    var body: some View {
        switch popup.mode {
        case .cross:
            let w = popup.visualWidth
            let h = theme.keyHeight
            let stepX = w + theme.keySpacing
            let stepY = h + theme.rowSpacing
            let hasBottom = (popup.spec.down != nil)
            let crossW = w + stepX * 2
            let crossH = hasBottom ? (h + stepY * 2) : (h + stepY)
            let originX = popup.visualMinX - stepX
            let originY = keyMinY - stepY
            let armFontSize: CGFloat = popup.spec.displaysUppercase ? 23 : 25

            ZStack(alignment: .topLeading) {
                T9PlusCrossShape(
                    armWidth: w,
                    armHeight: h,
                    hasBottomArm: hasBottom,
                    cornerRadius: theme.keyCornerRadius
                )
                .fill(theme.secondaryMenuFill)
                .shadow(color: theme.keyShadowColor, radius: 10, x: 0, y: 3)

                // 中心格淺高亮底色（對齊 iOS 原生九鍵長按選單視覺）
                RoundedRectangle(cornerRadius: theme.keyCornerRadius, style: .continuous)
                    .fill(theme.secondaryMenuSelectionFill)
                    .frame(width: w, height: h)
                    .offset(x: stepX, y: stepY)

                // 上
                if let upSym = popup.spec.displaySymbol(for: .up) {
                    symbolCell(upSym, fontSize: armFontSize)
                        .frame(width: w, height: stepY)
                        .offset(x: stepX, y: 0)
                }

                // 左
                if let leftSym = popup.spec.displaySymbol(for: .left) {
                    symbolCell(leftSym, fontSize: armFontSize)
                        .frame(width: stepX, height: h)
                        .offset(x: 0, y: stepY)
                }

                // 中
                if popup.spec.centerLabel == "，。?!" {
                    HStack(spacing: 1.5) {
                        Text(",")
                        Text("。").frame(width: 9, alignment: .leading)
                        Text("?!")
                    }
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(.primary)
                    .frame(width: w, height: h)
                    .offset(x: stepX, y: stepY)
                } else {
                    Text(popup.spec.centerLabel)
                        .font(.system(size: 18, weight: .regular))
                        .tracking(popup.spec.centerLabel.count >= 4 ? 1.5 : 2.0)
                        .foregroundStyle(.primary)
                        .frame(width: w, height: h)
                        .offset(x: stepX, y: stepY)
                }

                // 右
                if let rightSym = popup.spec.displaySymbol(for: .right) {
                    symbolCell(rightSym, fontSize: armFontSize)
                        .frame(width: stepX, height: h)
                        .offset(x: stepX + w, y: stepY)
                }

                // 下（僅 4 選項鍵如 `，。?!`、`PQRS`、`WXYZ` 顯示）
                if hasBottom, let downSym = popup.spec.displaySymbol(for: .down) {
                    symbolCell(downSym, fontSize: armFontSize)
                        .frame(width: w, height: stepY)
                        .offset(x: stepX, y: stepY + h)
                }
            }
            .frame(width: crossW, height: crossH)
            .offset(x: originX, y: originY)

        case .directional(let dir):
            let w = popup.visualWidth
            let h = theme.keyHeight
            let bubbleW = w + 8
            let bubbleBodyH = h + 10
            let tipDepth: CGFloat = 13
            let symbol = popup.spec.displaySymbol(for: dir) ?? ""
            let symSize: CGFloat = popup.spec.displaysUppercase ? 26 : 28
            let keyCenterX = popup.visualMinX + w * 0.5
            let keyCenterY = keyMinY + h * 0.5

            switch dir {
            case .down, .center:
                let totalH = bubbleBodyH + tipDepth
                ZStack {
                    T9DirectionalCalloutShape(direction: .down, tipDepth: tipDepth, cornerRadius: theme.keyCornerRadius + 2)
                        .fill(theme.secondaryMenuFill)
                        .shadow(color: theme.keyShadowColor, radius: 9, x: 0, y: 3)
                    symbolCell(symbol, fontSize: symSize)
                        .padding(.top, tipDepth * 0.68)
                }
                .frame(width: bubbleW, height: totalH)
                .offset(x: keyCenterX - bubbleW * 0.5, y: keyMinY + h - 4)

            case .up:
                let totalH = bubbleBodyH + tipDepth
                ZStack {
                    T9DirectionalCalloutShape(direction: .up, tipDepth: tipDepth, cornerRadius: theme.keyCornerRadius + 2)
                        .fill(theme.secondaryMenuFill)
                        .shadow(color: theme.keyShadowColor, radius: 9, x: 0, y: 3)
                    symbolCell(symbol, fontSize: symSize)
                        .padding(.bottom, tipDepth * 0.68)
                }
                .frame(width: bubbleW, height: totalH)
                .offset(x: keyCenterX - bubbleW * 0.5, y: keyMinY - totalH + 4)

            case .left:
                let totalW = bubbleW + tipDepth
                let boxH = h + 8
                ZStack {
                    T9DirectionalCalloutShape(direction: .left, tipDepth: tipDepth, cornerRadius: theme.keyCornerRadius + 2)
                        .fill(theme.secondaryMenuFill)
                        .shadow(color: theme.keyShadowColor, radius: 9, x: 0, y: 3)
                    symbolCell(symbol, fontSize: symSize)
                        .padding(.trailing, tipDepth * 0.68)
                }
                .frame(width: totalW, height: boxH)
                .offset(x: popup.visualMinX - totalW + 4, y: keyCenterY - boxH * 0.5)

            case .right:
                let totalW = bubbleW + tipDepth
                let boxH = h + 8
                ZStack {
                    T9DirectionalCalloutShape(direction: .right, tipDepth: tipDepth, cornerRadius: theme.keyCornerRadius + 2)
                        .fill(theme.secondaryMenuFill)
                        .shadow(color: theme.keyShadowColor, radius: 9, x: 0, y: 3)
                    symbolCell(symbol, fontSize: symSize)
                        .padding(.leading, tipDepth * 0.68)
                }
                .frame(width: totalW, height: boxH)
                .offset(x: popup.visualMinX + w - 4, y: keyCenterY - boxH * 0.5)
            }
        }
    }

    @ViewBuilder
    private func symbolCell(_ symbol: String, fontSize: CGFloat) -> some View {
        let off = opticalOffset(for: symbol, fontSize: fontSize)
        Text(symbol)
            .font(.system(size: fontSize, weight: .regular))
            .foregroundStyle(.primary)
            .offset(off)
    }
}

/// 一體化 `+` 十字或 `┴` 三向幾何外框（單一路徑繪製，無重疊雙層半透明接縫）。
private struct T9PlusCrossShape: Shape {
    let armWidth: CGFloat
    let armHeight: CGFloat
    var hasBottomArm: Bool = true
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let x1 = (w - armWidth) * 0.5
        let x2 = x1 + armWidth
        let r = min(cornerRadius, min(armWidth, armHeight) * 0.35)

        if hasBottomArm {
            let y1 = (h - armHeight) * 0.5
            let y2 = y1 + armHeight
            let vertices: [(pt: CGPoint, radius: CGFloat)] = [
                (CGPoint(x: x1, y: 0), r),
                (CGPoint(x: x2, y: 0), r),
                (CGPoint(x: x2, y: y1), 0),
                (CGPoint(x: w, y: y1), r),
                (CGPoint(x: w, y: y2), r),
                (CGPoint(x: x2, y: y2), 0),
                (CGPoint(x: x2, y: h), r),
                (CGPoint(x: x1, y: h), r),
                (CGPoint(x: x1, y: y2), 0),
                (CGPoint(x: 0, y: y2), r),
                (CGPoint(x: 0, y: y1), r),
                (CGPoint(x: x1, y: y1), 0),
            ]
            return roundedPolygonPath(vertices: vertices)
        } else {
            let y1 = h - armHeight
            let y2 = h
            let vertices: [(pt: CGPoint, radius: CGFloat)] = [
                (CGPoint(x: x1, y: 0), r),
                (CGPoint(x: x2, y: 0), r),
                (CGPoint(x: x2, y: y1), 0),
                (CGPoint(x: w, y: y1), r),
                (CGPoint(x: w, y: y2), r),
                (CGPoint(x: 0, y: y2), r),
                (CGPoint(x: 0, y: y1), r),
                (CGPoint(x: x1, y: y1), 0),
            ]
            return roundedPolygonPath(vertices: vertices)
        }
    }
}

/// 五邊形屋脊尖頂方向氣泡（仿 iOS 原生九鍵滑動氣泡：朝向原按鍵的一側呈平滑圓角尖頂）。
private struct T9DirectionalCalloutShape: Shape {
    let direction: FlickDirection
    let tipDepth: CGFloat
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let r = min(cornerRadius, min(w, h) * 0.24)
        let tipR: CGFloat = 5.0

        let vertices: [(pt: CGPoint, radius: CGFloat)] = switch direction {
        case .down, .center:
            [
                (CGPoint(x: w * 0.5, y: 0), tipR),
                (CGPoint(x: w, y: tipDepth), r),
                (CGPoint(x: w, y: h), r),
                (CGPoint(x: 0, y: h), r),
                (CGPoint(x: 0, y: tipDepth), r),
            ]
        case .up:
            [
                (CGPoint(x: 0, y: 0), r),
                (CGPoint(x: w, y: 0), r),
                (CGPoint(x: w, y: h - tipDepth), r),
                (CGPoint(x: w * 0.5, y: h), tipR),
                (CGPoint(x: 0, y: h - tipDepth), r),
            ]
        case .left:
            [
                (CGPoint(x: 0, y: 0), r),
                (CGPoint(x: w - tipDepth, y: 0), r),
                (CGPoint(x: w, y: h * 0.5), tipR),
                (CGPoint(x: w - tipDepth, y: h), r),
                (CGPoint(x: 0, y: h), r),
            ]
        case .right:
            [
                (CGPoint(x: tipDepth, y: 0), r),
                (CGPoint(x: w, y: 0), r),
                (CGPoint(x: w, y: h), r),
                (CGPoint(x: tipDepth, y: h), r),
                (CGPoint(x: 0, y: h * 0.5), tipR),
            ]
        }
        return roundedPolygonPath(vertices: vertices)
    }
}

private func roundedPolygonPath(vertices: [(pt: CGPoint, radius: CGFloat)]) -> Path {
    guard vertices.count >= 3 else { return Path() }
    var path = Path()
    let n = vertices.count
    let startMid = CGPoint(
        x: (vertices[n - 1].pt.x + vertices[0].pt.x) * 0.5,
        y: (vertices[n - 1].pt.y + vertices[0].pt.y) * 0.5
    )
    path.move(to: startMid)
    for i in 0..<n {
        let curr = vertices[i]
        let next = vertices[(i + 1) % n]
        if curr.radius > 0.01 {
            path.addArc(tangent1End: curr.pt, tangent2End: next.pt, radius: curr.radius)
        } else {
            path.addLine(to: curr.pt)
        }
    }
    path.closeSubpath()
    return path
}

#if canImport(UIKit)
/// 單一原生 UIKit 多點觸控表面：取代 30+ 個獨立 SwiftUI `DragGesture`，
/// 以 `touchesBegan` / `touchesMoved` / `touchesEnded` 零橋接延遲直達 Taptic Engine 與組字管線，
/// 天然隔離多指交替快打（Multi-touch Rollover），並支援按住滑指修正（Slide-to-Key）與滑出取消。
private struct KeyboardTouchSurface: UIViewRepresentable {
    let geometry: KeyGridGeometry
    let model: KeyboardViewModel

    func makeUIView(context: Context) -> KeyboardTouchSurfaceView {
        let view = KeyboardTouchSurfaceView()
        view.configure(geometry: geometry, model: model)
        return view
    }

    func updateUIView(_ view: KeyboardTouchSurfaceView, context: Context) {
        view.configure(geometry: geometry, model: model)
    }
}

@MainActor
private final class KeyboardTouchSurfaceView: UIView, UIInputViewAudioFeedback {
    /// 啟用系統鍵盤低延遲音訊硬體預熱。
    var enableInputClicksWhenVisible: Bool { true }

    private enum TouchKind {
        case standard(token: Int, spec: KeySpec, action: KeyAction)
        case variant(spec: KeySpec, column: KeyHitColumn, longPressed: Bool)
        case flickCross(spec: FlickCrossSpec, column: KeyHitColumn, longPressed: Bool, direction: FlickDirection)
        case deleteKey
        case spaceKey(lastTrackpadX: CGFloat)
        case returnLongPress
    }

    private final class ActiveTouch {
        weak var touch: UITouch?
        var kind: TouchKind
        let initialAction: KeyAction
        var pressedCoord: (row: Int, col: Int)
        let startLocation: CGPoint
        let beganUptime: TimeInterval
        var voiceAnchorLocation: CGPoint
        var maxSeenRadius: CGFloat
        var isFlickingDown = false
        var isOutsideCancelled = false
        var timerTask: Task<Void, Never>?
        var voiceAreaReached = false
        var voiceCancelledBySlide = false
        var voiceHoldTimer: Timer?

        init(
            touch: UITouch,
            kind: TouchKind,
            initialAction: KeyAction,
            pressedCoord: (row: Int, col: Int),
            startLocation: CGPoint,
            beganUptime: TimeInterval
        ) {
            self.touch = touch
            self.kind = kind
            self.initialAction = initialAction
            self.pressedCoord = pressedCoord
            self.startLocation = startLocation
            self.beganUptime = beganUptime
            self.voiceAnchorLocation = startLocation
            self.maxSeenRadius = touch.majorRadius
        }

        func cancelTimer() {
            timerTask?.cancel()
            timerTask = nil
        }

        func cancelVoiceHold() {
            voiceHoldTimer?.invalidate()
            voiceHoldTimer = nil
        }
    }

    private var geometry: KeyGridGeometry?
    private weak var model: KeyboardViewModel?
    private var activeTouches: [ObjectIdentifier: ActiveTouch] = [:]
    private weak var activeVoiceTouch: UITouch?
    private let voiceIgniteFeedback = UIImpactFeedbackGenerator(style: .medium)
    private let pressHighlightView = UIView()
    private var nextKeyboardHighlightedCoord: (row: Int, col: Int)?
    private let nextKeyboardControl = NextKeyboardTouchControl()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isExclusiveTouch = false
        // 極微透明度確保鍵盤擴展 100% 接收所有像素點擊；無障礙隱藏以讓 VoiceOver 穿透至底層各顆 KeyButton
        backgroundColor = UIColor(white: 1, alpha: 0.001)
        isAccessibilityElement = false
        accessibilityElementsHidden = true

        pressHighlightView.isHidden = true
        pressHighlightView.isUserInteractionEnabled = false
        pressHighlightView.layer.cornerCurve = .continuous
        pressHighlightView.backgroundColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(white: 1.0, alpha: 0.24)
                : UIColor(red: 0.14, green: 0.17, blue: 0.26, alpha: 0.19)
        }
        addSubview(pressHighlightView)

        nextKeyboardControl.isHidden = true
        nextKeyboardControl.isUserInteractionEnabled = false
        nextKeyboardControl.onPressDown = { [weak self] coord, timestamp in
            guard let self, let model = self.model else { return }
            self.nextKeyboardHighlightedCoord = coord
            model.setKeyPressed(row: coord.row, col: coord.col, at: timestamp)
            model.beginNextKeyboardPress()
            self.syncPressHighlightOverlay()
        }
        nextKeyboardControl.onInputModeListEvent = { [weak self] control, event in
            self?.model?.onHandleInputModeList?(control, event)
        }
        nextKeyboardControl.onFallbackTap = { [weak self] in
            guard let model = self?.model, model.onHandleInputModeList == nil else { return }
            model.handle(.nextKeyboard)
        }
        nextKeyboardControl.onRelease = { [weak self] coord, timestamp in
            guard let self else { return }
            self.nextKeyboardHighlightedCoord = nil
            self.model?.setKeyReleased(row: coord.row, col: coord.col, at: timestamp)
            self.syncPressHighlightOverlay()
        }
        addSubview(nextKeyboardControl)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(geometry: KeyGridGeometry, model: KeyboardViewModel) {
        self.geometry = geometry
        self.model = model
        if let placement = geometry.nextKeyboardPlacement {
            nextKeyboardControl.placementCoord = (placement.row, placement.col)
            if nextKeyboardControl.frame != placement.visualFrame {
                nextKeyboardControl.frame = placement.visualFrame
            }
            nextKeyboardControl.hitBounds = placement.hitBounds
            if nextKeyboardControl.isHidden {
                nextKeyboardControl.isHidden = false
            }
            if !nextKeyboardControl.isUserInteractionEnabled {
                nextKeyboardControl.isUserInteractionEnabled = true
            }
        } else {
            nextKeyboardHighlightedCoord = nil
            if !nextKeyboardControl.isHidden {
                nextKeyboardControl.isHidden = true
            }
            if nextKeyboardControl.isUserInteractionEnabled {
                nextKeyboardControl.isUserInteractionEnabled = false
            }
        }
        syncPressHighlightOverlay()
    }

    private func syncPressHighlightOverlay() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        guard let geo = geometry,
              model?.t9FlickPopup == nil,
              model?.showsSecondaryMenu != true else {
            pressHighlightView.isHidden = true
            return
        }
        let activeCoord: (row: Int, col: Int)? = if let latest = activeTouches.values
            .filter({ !$0.isOutsideCancelled })
            .max(by: { $0.beganUptime < $1.beganUptime }) {
            latest.pressedCoord
        } else {
            nextKeyboardHighlightedCoord
        }

        guard let coord = activeCoord,
              coord.row >= 0, coord.row < geo.rows.count,
              coord.col >= 0, coord.col < geo.rows[coord.row].count else {
            pressHighlightView.isHidden = true
            return
        }

        let spec = geo.rows[coord.row][coord.col]
        let col = geo.columns[coord.row][coord.col]
        let y = CGFloat(coord.row) * (geo.theme.keyHeight + geo.theme.rowSpacing)
        let h = spec.spansTwoRows ? (geo.theme.keyHeight * 2 + geo.theme.rowSpacing) : geo.theme.keyHeight
        pressHighlightView.frame = CGRect(x: col.visualMinX, y: y, width: col.visualWidth, height: h)
        pressHighlightView.layer.cornerRadius = geo.theme.keyCornerRadius
        pressHighlightView.isHidden = false
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            cancelAllActiveTouches()
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        disableAncestorGestureDelays()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        disableAncestorGestureDelays()
    }

    /// 清除所有祖先視圖（含鍵盤擴展 `_UIHostedWindow` 及主 App 皮膚展廳 `UIWindow`）上 `_UISystemGestureGateGestureRecognizer` 的觸控起點延遲，
    /// 杜絕連按三下按鍵時被系統手勢閘門扣留或合併丟失 `touchesEnded`。
    private func disableAncestorGestureDelays() {
        var current: UIView? = self
        while let node = current {
            for recognizer in node.gestureRecognizers ?? [] {
                if recognizer.delaysTouchesBegan {
                    recognizer.delaysTouchesBegan = false
                }
                if recognizer.delaysTouchesEnded {
                    recognizer.delaysTouchesEnded = false
                }
            }
            current = node.superview
        }
    }

    private func hardwareTouchDate(for touch: UITouch) -> Date {
        let delta = touch.timestamp - ProcessInfo.processInfo.systemUptime
        return Date(timeIntervalSinceNow: delta)
    }

    private func resolveLetterTouch(
        target: KeyGridGeometry.HitTarget,
        at location: CGPoint,
        geo: KeyGridGeometry,
        model: KeyboardViewModel
    ) -> (action: KeyAction, row: Int, col: Int, spec: KeySpec, touchSample: KeyTouchSample?) {
        guard case .character(let s) = target.spec.action, s.count == 1, let own = s.first, own.isLetter,
              model.mode == .letters, !model.isEnglish, model.shift == .off,
              (model.activePanel == nil || model.activePanel == .dictionary),
              let resolver = geo.resolver else {
            return (target.spec.action, target.row, target.col, target.spec, nil)
        }
        let resolved = resolver.resolveTouch(
            for: own,
            row: target.row,
            col: target.col,
            at: location,
            rawInput: model.session.rawInput,
            enhanced: model.effectiveEnhancedTypoCorrection,
            engine: model.session.engine
        )
        let resolvedSpec: KeySpec = if resolved.row < geo.rows.count, resolved.col < geo.rows[resolved.row].count {
            geo.rows[resolved.row][resolved.col]
        } else {
            KeySpec(.character(String(resolved.character)))
        }
        return (.character(String(resolved.character)), resolved.row, resolved.col, resolvedSpec, resolved.touchSample)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let geo = geometry, let model else { return }
        disableAncestorGestureDelays()
        if !activeTouches.isEmpty || activeVoiceTouch != nil {
            let fallbackUptime = touches.map(\.timestamp).min() ?? ProcessInfo.processInfo.systemUptime
            reconcileOrphanedTouches(event: event, at: fallbackUptime)
        }
        // 語音抬手「扗許識別...」毛玻璃期間不觸發底層隱藏鍵帽，防止在識別完成前盲按誤插字母
        if model.voiceBigBangState.phase == .recognizing {
            return
        }

        // 按硬體觸碰時間戳由早到晚處理同批次到達的多指觸點
        let ordered = touches.sorted { $0.timestamp < $1.timestamp }
        #if targetEnvironment(simulator)
        // Simulator 單光標點擊絕不誤觸發大面積語音；僅當按住 Option (⌥) 產生雙觸點模擬大面積指腹按壓時才排程 330ms 大爆炸
        if activeVoiceTouch == nil,
           activeTouches.isEmpty,
           ordered.count == 2,
           model.canTriggerVoiceBigBang,
           abs(ordered[0].timestamp - ordered[1].timestamp) < 0.008 {
            let p0 = ordered[0].location(in: self)
            let p1 = ordered[1].location(in: self)
            let mid = CGPoint(x: (p0.x + p1.x) * 0.5, y: (p0.y + p1.y) * 0.5)
            if hypot(p0.x - p1.x, p0.y - p1.y) <= 180,
               let midHit = geo.hitTarget(at: mid),
               Self.isMainVoiceZoneAction(midHit.spec.action) {
                let primary = ordered[0]
                let pid = ObjectIdentifier(primary)
                let state = ActiveTouch(
                    touch: primary,
                    kind: .deleteKey, // 純佔位，不送出任何單鍵字元
                    initialAction: midHit.spec.action,
                    pressedCoord: (row: midHit.row, col: midHit.col),
                    startLocation: p0,
                    beganUptime: primary.timestamp
                )
                state.voiceAreaReached = true
                activeTouches[pid] = state
                let delayMs = Int((model.voiceHoldDelaySeconds * 1000.0).rounded())
                scheduleVoiceHoldTask(for: state, id: pid, delayMs: delayMs, overridePoint: mid)
                syncPressHighlightOverlay()
                return
            }
        }
        #endif
        for touch in ordered {
            if activeVoiceTouch != nil { continue }
            let id = ObjectIdentifier(touch)
            if let stale = activeTouches.removeValue(forKey: id) {
                finishTouchState(stale, at: touch.timestamp)
            }
            let loc = touch.location(in: self)
            guard let hit = geo.hitTarget(at: loc) else { continue }
            let touchDate = hardwareTouchDate(for: touch)
            let beganUptime = touch.timestamp
            let spec = hit.spec

            // 若同一座標仍殘留上一次未收到 touchesEnded 的舊觸點（例如系統多連擊合併），先行結算移除，防止阻擋後續釋放
            let usesDirectHitCoord = spec.constantHitArea
                || spec.flickCross != nil
                || !spec.variants.isEmpty
                || spec.action == .delete
                || spec.action == .space
                || (spec.action == .returnKey && model.usesLongPressReturnForNewline)
            let resolvedForCoord = usesDirectHitCoord
                ? (action: spec.action, row: hit.row, col: hit.col, spec: spec, touchSample: nil as KeyTouchSample?)
                : resolveLetterTouch(target: hit, at: loc, geo: geo, model: model)
            let targetCoord = (row: resolvedForCoord.row, col: resolvedForCoord.col)
            let sameCoordIDs = activeTouches.compactMap { key, existing in
                (existing.pressedCoord.row == targetCoord.row && existing.pressedCoord.col == targetCoord.col) ? key : nil
            }
            for oldID in sameCoordIDs {
                if let oldState = activeTouches.removeValue(forKey: oldID) {
                    finishTouchState(oldState, at: beganUptime)
                }
            }

            let createdState: ActiveTouch
            if let cross = spec.flickCross {
                let coord = targetCoord
                model.beginFlickCrossKeyPress(
                    spec: cross,
                    primaryAction: spec.action,
                    row: hit.row,
                    col: hit.col,
                    visualMinX: hit.column.visualMinX,
                    visualWidth: hit.column.visualWidth,
                    time: touchDate
                )
                model.setKeyPressed(row: coord.row, col: coord.col, at: beganUptime)
                let state = ActiveTouch(
                    touch: touch,
                    kind: .flickCross(spec: cross, column: hit.column, longPressed: false, direction: .center),
                    initialAction: spec.action,
                    pressedCoord: coord,
                    startLocation: loc,
                    beganUptime: beganUptime
                )
                state.timerTask = Task { @MainActor [weak self, weak state] in
                    try? await Task.sleep(for: .milliseconds(220))
                    guard !Task.isCancelled, let self, let state, let model = self.model else { return }
                    // 若大面積指腹已達語音門檻，不閃現九鍵十字選單，等待 330ms 直接炸開語音流光
                    if state.voiceAreaReached && !state.voiceCancelledBySlide { return }
                    if case .flickCross(let s, let colInfo, _, let dir) = state.kind {
                        state.kind = .flickCross(spec: s, column: colInfo, longPressed: true, direction: dir)
                        if dir == .center {
                            model.showFlickCrossGuide()
                            self.syncPressHighlightOverlay()
                        }
                    }
                }
                createdState = state
            } else if !spec.variants.isEmpty {
                let coord = targetCoord
                model.beginVariantKeyPress(spec.action, time: touchDate)
                model.setKeyPressed(row: coord.row, col: coord.col, at: beganUptime)
                let state = ActiveTouch(
                    touch: touch,
                    kind: .variant(spec: spec, column: hit.column, longPressed: false),
                    initialAction: spec.action,
                    pressedCoord: coord,
                    startLocation: loc,
                    beganUptime: beganUptime
                )
                let row = hit.row
                let centerX = hit.column.visualMinX + hit.column.visualWidth * 0.5
                let totalWidth = geo.key.totalWidth
                let margin = geo.theme.horizontalPadding
                state.timerTask = Task { @MainActor [weak self, weak state] in
                    try? await Task.sleep(for: .milliseconds(360))
                    guard !Task.isCancelled, let self, let state, let model = self.model else { return }
                    state.kind = .variant(spec: spec, column: hit.column, longPressed: true)
                    if state.isFlickingDown {
                        state.isFlickingDown = false
                        model.setKeyFlickingDown(row: state.pressedCoord.row, col: state.pressedCoord.col, isFlicking: false)
                    }
                    model.beginSecondaryMenu(
                        options: spec.variants,
                        row: row,
                        keyCenterX: centerX,
                        keyboardWidth: totalWidth,
                        margin: margin
                    )
                    self.syncPressHighlightOverlay()
                }
                createdState = state
            } else if spec.action == .delete {
                let coord = targetCoord
                _ = model.pressBegan(.delete, time: touchDate)
                model.setKeyPressed(row: coord.row, col: coord.col, at: beganUptime)
                let state = ActiveTouch(touch: touch, kind: .deleteKey, initialAction: spec.action, pressedCoord: coord, startLocation: loc, beganUptime: beganUptime)
                state.timerTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(380))
                    while !Task.isCancelled {
                        guard let model = self?.model else { break }
                        model.performRepeatDelete()
                        try? await Task.sleep(for: .milliseconds(62))
                    }
                }
                createdState = state
            } else if spec.action == .space {
                let coord = targetCoord
                let committedComposing = model.beginSpacePress(time: touchDate)
                model.setKeyPressed(row: coord.row, col: coord.col, at: beganUptime)
                let state = ActiveTouch(
                    touch: touch,
                    kind: .spaceKey(lastTrackpadX: loc.x),
                    initialAction: spec.action,
                    pressedCoord: coord,
                    startLocation: loc,
                    beganUptime: beganUptime
                )
                if !committedComposing {
                    state.timerTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .milliseconds(300))
                        guard !Task.isCancelled, let model = self?.model else { return }
                        model.activateTrackpadMode()
                    }
                }
                createdState = state
            } else if spec.action == .returnKey && model.usesLongPressReturnForNewline {
                let coord = targetCoord
                model.beginReturnPress(time: touchDate)
                model.setKeyPressed(row: coord.row, col: coord.col, at: beganUptime)
                let state = ActiveTouch(touch: touch, kind: .returnLongPress, initialAction: spec.action, pressedCoord: coord, startLocation: loc, beganUptime: beganUptime)
                state.timerTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled, let model = self?.model else { return }
                    model.triggerLongPressReturnNewline()
                }
                createdState = state
            } else {
                let coord = targetCoord
                let token = model.pressBegan(resolvedForCoord.action, touchSample: resolvedForCoord.touchSample, time: touchDate)
                model.setKeyPressed(row: coord.row, col: coord.col, at: beganUptime)
                let state = ActiveTouch(
                    touch: touch,
                    kind: .standard(token: token, spec: resolvedForCoord.spec, action: resolvedForCoord.action),
                    initialAction: resolvedForCoord.action,
                    pressedCoord: coord,
                    startLocation: loc,
                    beganUptime: beganUptime
                )
                createdState = state
            }

            activeTouches[id] = createdState
            if activeTouches.count > 1 {
                // 雙指快打期間立即取消任何待命語音長按計時器，零干擾正常高速打字
                for existing in activeTouches.values {
                    existing.cancelVoiceHold()
                }
            } else {
                maybeScheduleVoiceBigBang(for: createdState, touch: touch, spec: spec, model: model)
            }
        }
        reconcileOrphanedTouches(event: event)
        syncPressHighlightOverlay()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let geo = geometry, let model else { return }
        let flickThreshold = max(18, geo.theme.keyHeight * 0.34)

        for touch in touches {
            if touch === activeVoiceTouch {
                model.updateVoiceBigBangFinger(at: touch.location(in: self))
                continue
            }
            let id = ObjectIdentifier(touch)
            guard let state = activeTouches[id] else { continue }
            let loc = touch.location(in: self)
            let rawDx = loc.x - state.startLocation.x
            let rawDy = loc.y - state.startLocation.y
            let currentRadius = touch.majorRadius
            let isRadiusExpanding = currentRadius >= state.maxSeenRadius - 1.5
            if currentRadius > state.maxSeenRadius {
                state.maxSeenRadius = currentRadius
            }

            if !state.voiceAreaReached,
               !state.voiceCancelledBySlide,
               activeTouches.count == 1,
               model.voiceInputEnabled,
               currentRadius >= model.voiceTouchRadiusThreshold,
               model.canTriggerVoiceBigBang,
               Self.isMainVoiceZoneAction(state.initialAction) {
                // 拇指由指尖壓平至大面積指腹時電容質心會自然平移 15–32pt：於達標瞬間重新錨定質心，避免滾動位移誤取消語音；
                // 注意：絕不在此刻提前建立 WKWebView，避免大拇指正常快速打字時觸發主線程 WebKit 初始化停頓！
                state.voiceAreaReached = true
                state.voiceAnchorLocation = loc
                voiceIgniteFeedback.prepare()
                let elapsed = max(0, touch.timestamp - state.beganUptime)
                let remMs = Int(max(0, (model.voiceHoldDelaySeconds - elapsed) * 1000.0).rounded())
                scheduleVoiceHoldTask(for: state, id: id, delayMs: remMs)
            } else if !state.voiceCancelledBySlide {
                if state.voiceAreaReached {
                    let anchorDist = hypot(loc.x - state.voiceAnchorLocation.x, loc.y - state.voiceAnchorLocation.y)
                    if anchorDist > 30 {
                        state.voiceCancelledBySlide = true
                        state.cancelVoiceHold()
                    }
                } else {
                    // 尚未達指腹面積門檻前：若觸點半徑正持續壓大則放寬至 38pt 滾動容差；純指尖滑動則維持 24pt 取消門檻
                    let slideLimit: CGFloat = isRadiusExpanding ? 38 : 24
                    if hypot(rawDx, rawDy) > slideLimit {
                        state.voiceCancelledBySlide = true
                        state.cancelVoiceHold()
                    }
                }
            }

            switch state.kind {
            case .flickCross(let cross, let column, let longPressed, let prevDirection):
                let dist = hypot(rawDx, rawDy)
                let activateDist: CGFloat = 13
                let cancelDist: CGFloat = 9
                let nextDirection: FlickDirection
                if dist >= activateDist {
                    state.cancelTimer()
                    let rawCandidate: FlickDirection
                    if abs(rawDx) >= abs(rawDy) {
                        rawCandidate = rawDx < 0 ? .left : .right
                    } else if rawDy < 0 {
                        rawCandidate = .up
                    } else if cross.down != nil {
                        rawCandidate = .down
                    } else if abs(rawDx) >= activateDist {
                        rawCandidate = rawDx < 0 ? .left : .right
                    } else {
                        rawCandidate = .center
                    }
                    nextDirection = rawCandidate
                } else if dist <= cancelDist {
                    nextDirection = .center
                } else {
                    nextDirection = prevDirection
                }
                if nextDirection != prevDirection {
                    state.kind = .flickCross(spec: cross, column: column, longPressed: longPressed, direction: nextDirection)
                    model.updateFlickCrossDirection(nextDirection, isLongPressed: longPressed)
                }

            case .variant(let spec, _, let longPressed):
                if longPressed {
                    model.updateSecondaryMenu(atX: loc.x)
                } else {
                    if abs(rawDx) > 14 || abs(rawDy) > 14 {
                        state.cancelTimer()
                    }
                    let shouldFlick = spec.flickDown != nil
                        && rawDy >= flickThreshold
                        && rawDy > abs(rawDx) * 1.15
                        && rawDy <= geo.theme.keyHeight * 3.2
                    if shouldFlick != state.isFlickingDown {
                        state.isFlickingDown = shouldFlick
                        model.setKeyFlickingDown(row: state.pressedCoord.row, col: state.pressedCoord.col, isFlicking: shouldFlick)
                        if shouldFlick {
                            model.feedback.secondaryMenuSelectionChanged()
                        }
                    }
                }

            case .spaceKey(var lastTrackpadX):
                let totalDx = abs(rawDx)
                if !model.isTrackpadMode && totalDx >= 9 {
                    state.cancelTimer()
                    model.activateTrackpadMode()
                    lastTrackpadX = state.startLocation.x
                }
                if model.isTrackpadMode {
                    let stepWidth: CGFloat = 9.0
                    let deltaX = loc.x - lastTrackpadX
                    let steps = Int(deltaX / stepWidth)
                    if steps != 0 {
                        lastTrackpadX += CGFloat(steps) * stepWidth
                        model.moveCursor(by: steps)
                    }
                }
                state.kind = .spaceKey(lastTrackpadX: lastTrackpadX)

            case .returnLongPress:
                if abs(rawDx) > 14 || abs(rawDy) > 14 {
                    state.cancelTimer()
                }

            case .deleteKey:
                break

            case .standard(let token, let currentSpec, _):
                // 1. iPad 向下輕掃（Flick-Down）檢測
                if currentSpec.flickDown != nil {
                    let shouldFlick = rawDy >= flickThreshold
                        && rawDy > abs(rawDx) * 1.15
                        && rawDy <= geo.theme.keyHeight * 3.2
                    if shouldFlick != state.isFlickingDown {
                        state.isFlickingDown = shouldFlick
                        model.setKeyFlickingDown(row: state.pressedCoord.row, col: state.pressedCoord.col, isFlicking: shouldFlick)
                        if shouldFlick {
                            model.feedback.secondaryMenuSelectionChanged()
                        }
                    }
                    if shouldFlick { continue }
                }

                // 僅當該鍵仍在待命未上屏佇列中時，才處理滑出取消或按住滑指修正
                guard model.hasPendingPress(token: token) else { continue }

                // 2. 滑出鍵位區外（如往上滑至候選列上方）：暫時熄滅高亮，若在外側鬆手則取消輸入
                let outside = loc.y < -24 || loc.y > geo.keysAreaHeight + 26
                if outside != state.isOutsideCancelled {
                    state.isOutsideCancelled = outside
                    if outside {
                        model.pressState(row: state.pressedCoord.row, col: state.pressedCoord.col).clearImmediately()
                    } else {
                        model.setKeyPressed(row: state.pressedCoord.row, col: state.pressedCoord.col)
                    }
                }
                guard !outside else { continue }

                // 3. 按住滑指修正（Slide-to-Key）：僅於 26 鍵模式啟用（九鍵模式停用觸點糾錯），且須滿足停留時間門檻
                guard !model.usesT9Grid && model.effectiveLetterLayout != .t9 else { continue }
                let dwell = touch.timestamp - state.beganUptime
                let minDwell: TimeInterval = model.showsKeyCallouts ? 0.065 : 0.095
                let moveDistSq = rawDx * rawDx + rawDy * rawDy
                let isSlideableCurrent: Bool = if !currentSpec.constantHitArea, case .character(let s) = currentSpec.action, s.count == 1, s.first?.isLetter == true { true } else { false }
                if dwell >= minDwell, moveDistSq >= 110,
                   isSlideableCurrent,
                   let visualHit = geo.visualTarget(at: loc),
                   (visualHit.row != state.pressedCoord.row || visualHit.col != state.pressedCoord.col),
                   ({
                       if !visualHit.spec.constantHitArea,
                          case .character(let s) = visualHit.spec.action,
                          s.count == 1,
                          s.first?.isLetter == true {
                           return visualHit.spec.variants.isEmpty
                       }
                       return false
                   })() {
                    let prevCoord = state.pressedCoord
                    let nextCoord = (row: visualHit.row, col: visualHit.col)
                    let nextAction = visualHit.spec.action
                    let sample: KeyTouchSample? = if case .character(let s) = nextAction, s.count == 1, let ch = s.first, ch.isLetter,
                                                     model.mode == .letters, !model.isEnglish, model.shift == .off,
                                                     (model.activePanel == nil || model.activePanel == .dictionary),
                                                     let resolver = geo.resolver {
                        resolver.resolveTouch(
                            for: ch,
                            row: visualHit.row,
                            col: visualHit.col,
                            at: loc,
                            rawInput: model.session.rawInput,
                            enhanced: false,
                            engine: model.session.engine
                        ).touchSample
                    } else {
                        nil
                    }
                    if model.retargetPendingPress(token: token, to: nextAction, touchSample: sample) {
                        model.pressState(row: prevCoord.row, col: prevCoord.col).clearImmediately()
                        state.pressedCoord = nextCoord
                        state.isFlickingDown = false
                        state.kind = .standard(token: token, spec: visualHit.spec, action: nextAction)
                        model.setKeyPressed(row: nextCoord.row, col: nextCoord.col)
                    }
                }
            }
        }
        reconcileOrphanedTouches(event: event)
        syncPressHighlightOverlay()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let ordered = touches.sorted { $0.timestamp < $1.timestamp }
        for touch in ordered {
            if touch === activeVoiceTouch {
                activeVoiceTouch = nil
                model?.endVoiceBigBang(commit: true)
                continue
            }
            let id = ObjectIdentifier(touch)
            guard let state = activeTouches.removeValue(forKey: id) else { continue }
            finishTouchState(state, at: touch.timestamp)
        }
        reconcileOrphanedTouches(event: event)
        syncPressHighlightOverlay()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            if touch === activeVoiceTouch {
                activeVoiceTouch = nil
                model?.endVoiceBigBang(commit: false)
                continue
            }
            let id = ObjectIdentifier(touch)
            guard let state = activeTouches.removeValue(forKey: id) else { continue }
            cancelTouchState(state, at: touch.timestamp)
        }
        reconcileOrphanedTouches(event: event)
        syncPressHighlightOverlay()
    }

    private func finishTouchState(_ state: ActiveTouch, at uptime: TimeInterval) {
        state.cancelTimer()
        state.cancelVoiceHold()
        guard let model else { return }
        let flicked = state.isFlickingDown
        if flicked {
            model.setKeyFlickingDown(row: state.pressedCoord.row, col: state.pressedCoord.col, isFlicking: false)
        }

        switch state.kind {
        case .flickCross:
            model.endFlickCrossKeyPress()
        case .variant(let spec, _, let longPressed):
            if longPressed {
                model.commitSecondaryMenu()
            } else if flicked, let flick = spec.flickDown {
                model.commitVariantFlickDown(flick)
            } else {
                model.endVariantKeyPress()
            }
        case .spaceKey:
            model.endSpacePress()
        case .returnLongPress:
            model.endReturnPress()
        case .deleteKey:
            break
        case .standard(let token, let spec, let action):
            if state.isOutsideCancelled {
                model.pressCancelled(token)
            } else if flicked, let flick = spec.flickDown {
                model.commitFlickDown(token: token, flick: flick)
            } else {
                model.pressEnded(token, action: action)
            }
        }
        syncCoordinateRelease(state.pressedCoord, at: uptime)
    }

    private func syncCoordinateRelease(_ coord: (row: Int, col: Int), at uptime: TimeInterval) {
        guard let model else { return }
        let stillHeldByAnotherTouch = activeTouches.values.contains {
            !$0.isOutsideCancelled && $0.pressedCoord.row == coord.row && $0.pressedCoord.col == coord.col
        }
        if !stillHeldByAnotherTouch {
            model.setKeyReleased(row: coord.row, col: coord.col, at: uptime)
        }
    }

    private func reconcileOrphanedTouches(event: UIEvent? = nil, at uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let liveViewTouches: Set<UITouch>? = if let event, event.type == .touches {
            event.touches(for: self)
        } else {
            nil
        }
        if let vt = activeVoiceTouch {
            let isOrphanedVoice: Bool = if vt.window == nil || vt.phase == .ended || vt.phase == .cancelled {
                true
            } else if let liveViewTouches, !liveViewTouches.contains(where: { $0 === vt }) {
                true
            } else {
                false
            }
            if isOrphanedVoice {
                activeVoiceTouch = nil
                model?.endVoiceBigBang(commit: vt.phase != .cancelled && self.window != nil)
            }
        }
        if !activeTouches.isEmpty {
            let viewStillAttached = self.window != nil
            var staleIDs: [(ObjectIdentifier, ActiveTouch, Bool)] = []
            for (id, state) in activeTouches {
                guard let t = state.touch, t.window != nil else {
                    let shouldCancel = !viewStillAttached || state.isOutsideCancelled
                    staleIDs.append((id, state, shouldCancel))
                    continue
                }
                if t.phase == .ended {
                    staleIDs.append((id, state, false))
                } else if t.phase == .cancelled {
                    staleIDs.append((id, state, true))
                } else if let liveViewTouches, !liveViewTouches.contains(where: { $0 === t }) {
                    staleIDs.append((id, state, false))
                }
            }
            for (id, state, isCancelled) in staleIDs {
                activeTouches.removeValue(forKey: id)
                if isCancelled {
                    cancelTouchState(state, at: uptime)
                } else {
                    finishTouchState(state, at: uptime)
                }
            }
        }
        if activeTouches.isEmpty && !nextKeyboardControl.isTracking {
            model?.releaseAllNonPendingKeyPressStates(at: uptime)
        }
    }

    private func cancelAllActiveTouches(preservingVoiceSession: Bool = false) {
        if !preservingVoiceSession, activeVoiceTouch != nil {
            activeVoiceTouch = nil
            model?.endVoiceBigBang(commit: false)
        }
        let all = Array(activeTouches.values)
        activeTouches.removeAll()
        nextKeyboardHighlightedCoord = nil
        let now = ProcessInfo.processInfo.systemUptime
        for state in all {
            cancelTouchState(state, at: now)
        }
        if !nextKeyboardControl.isHidden {
            let coord = nextKeyboardControl.placementCoord
            model?.setKeyReleased(row: coord.row, col: coord.col, at: now)
        }
        model?.clearAllKeyPressStates()
        syncPressHighlightOverlay()
    }

    private static func isMainVoiceZoneAction(_ action: KeyAction) -> Bool {
        switch action {
        case .character(let s):
            return s.count == 1 && (s.first?.isLetter == true)
        case .t9Key:
            return true
        default:
            return false
        }
    }

    private func maybeScheduleVoiceBigBang(
        for state: ActiveTouch,
        touch: UITouch,
        spec: KeySpec,
        model: KeyboardViewModel
    ) {
        // 先判最輕量常駐欄位（零計算屬性開銷），絕大多數正常指尖敲擊在第一行即 O(1) 返回
        guard model.voiceInputEnabled,
              touch.majorRadius >= model.voiceTouchRadiusThreshold,
              activeTouches.count == 1,
              Self.isMainVoiceZoneAction(state.initialAction),
              model.canTriggerVoiceBigBang else { return }

        state.voiceAreaReached = true
        state.voiceAnchorLocation = state.startLocation
        voiceIgniteFeedback.prepare()
        let delayMs = Int((model.voiceHoldDelaySeconds * 1000.0).rounded())
        scheduleVoiceHoldTask(for: state, id: ObjectIdentifier(touch), delayMs: delayMs)
    }

    private func scheduleVoiceHoldTask(
        for state: ActiveTouch,
        id: ObjectIdentifier,
        delayMs: Int,
        overridePoint: CGPoint? = nil
    ) {
        state.cancelVoiceHold()
        let interval = max(0.01, Double(delayMs) / 1000.0)
        let expectedBegan = state.beganUptime
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self,
                      let model = self.model,
                      self.activeTouches.count == 1,
                      let state = self.activeTouches[id],
                      state.beganUptime == expectedBegan,
                      !state.voiceCancelledBySlide,
                      !state.isFlickingDown,
                      !state.isOutsideCancelled,
                      model.canTriggerVoiceBigBang,
                      let touch = state.touch,
                      touch.phase != .ended,
                      touch.phase != .cancelled else { return }

                let ignitePoint = overridePoint ?? touch.location(in: self)
                self.activeVoiceTouch = touch
                self.cancelAllActiveTouches(preservingVoiceSession: true)
                self.voiceIgniteFeedback.impactOccurred(intensity: 0.85)
                model.beginVoiceBigBang(at: ignitePoint)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        state.voiceHoldTimer = timer
    }

    private func cancelTouchState(_ state: ActiveTouch, at uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        state.cancelTimer()
        state.cancelVoiceHold()
        guard let model else { return }
        if state.isFlickingDown {
            model.setKeyFlickingDown(row: state.pressedCoord.row, col: state.pressedCoord.col, isFlicking: false)
        }
        switch state.kind {
        case .flickCross:
            model.cancelFlickCrossKeyPress()
        case .variant:
            model.cancelVariantKeyPress()
        case .spaceKey:
            model.cancelSpacePress()
        case .returnLongPress:
            model.cancelReturnPress()
        case .deleteKey:
            break
        case .standard(let token, _, let action):
            switch action {
            case .character, .t9Key:
                model.pressCancelled(token)
            default:
                break
            }
        }
        syncCoordinateRelease(state.pressedCoord, at: uptime)
    }
}

/// 地球鍵專屬原生 `UIControl` 觸控錨點：
/// - `UIInputViewController.handleInputModeList(from:with:)` 要求傳入實際接收 `UITouch`（`event.touches(for: view)`）的 `UIControl`，
///   並以 `view.bounds` 將系統輸入法列表浮窗精準錨定在地球鍵正上方；
/// - `frame` 設為地球鍵視覺鍵帽矩形，`point(inside:with:)` 擴展至無死區觸發領地（`hitBounds`），兼顧 0pt 死區點擊與浮窗居中對齊。
@MainActor
private final class NextKeyboardTouchControl: UIControl {
    var placementCoord: (row: Int, col: Int) = (0, 0)
    var hitBounds: CGRect = .zero
    var onPressDown: (((row: Int, col: Int), TimeInterval) -> Void)?
    var onInputModeListEvent: ((UIControl, UIEvent) -> Void)?
    var onFallbackTap: (() -> Void)?
    var onRelease: (((row: Int, col: Int), TimeInterval) -> Void)?

    private var lastForwardedPhase: UITouch.Phase?
    private var lastForwardedTimestamp: TimeInterval = -1

    override init(frame: CGRect) {
        super.init(frame: frame)
        autoresizingMask = []
        isMultipleTouchEnabled = false
        isExclusiveTouch = false
        // 鍵盤擴展內透明觸控區必須保留極微 alpha（不可用 .clear）
        backgroundColor = UIColor(white: 1, alpha: 0.001)
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        addTarget(self, action: #selector(handleAllTouchEvents(_:forEvent:)), for: .allTouchEvents)
        addTarget(self, action: #selector(handleTouchUpInside), for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard !isHidden, isUserInteractionEnabled else { return false }
        return hitBounds.contains(point)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let timestamp = touches.first?.timestamp ?? ProcessInfo.processInfo.systemUptime
        onPressDown?(placementCoord, timestamp)
        super.touchesBegan(touches, with: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let timestamp = touches.first?.timestamp ?? ProcessInfo.processInfo.systemUptime
        super.touchesEnded(touches, with: event)
        onRelease?(placementCoord, timestamp)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        let timestamp = touches.first?.timestamp ?? ProcessInfo.processInfo.systemUptime
        super.touchesCancelled(touches, with: event)
        onRelease?(placementCoord, timestamp)
    }

    @objc private func handleAllTouchEvents(_ sender: UIControl, forEvent event: UIEvent?) {
        guard let event else { return }
        if let touch = event.touches(for: sender)?.first {
            if touch.phase == lastForwardedPhase && touch.timestamp == lastForwardedTimestamp {
                return
            }
            lastForwardedPhase = touch.phase
            lastForwardedTimestamp = touch.timestamp
        }
        onInputModeListEvent?(sender, event)
    }

    @objc private func handleTouchUpInside() {
        onFallbackTap?()
    }
}
#endif
