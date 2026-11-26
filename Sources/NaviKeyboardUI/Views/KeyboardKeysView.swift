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
            letterLayout: model.letterLayout,
            isEnglish: model.isEnglish,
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
        if model.mode == .letters {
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
        guard point.y >= rowTop, point.y <= rowTop + theme.keyHeight else { return nil }
        let row = rows[approxRow]
        let rowCols = columns[approxRow]
        for c in row.indices where row[c].action != .spacer {
            let col = rowCols[c]
            let insetX: CGFloat = min(2.5, col.visualWidth * 0.10)
            if point.x >= col.visualMinX + insetX && point.x <= col.visualMinX + col.visualWidth - insetX {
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
            letterLayout: model.letterLayout,
            isEnglish: model.isEnglish,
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
                }
            }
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
        case deleteKey
        case spaceKey(lastTrackpadX: CGFloat)
        case returnLongPress
    }

    private final class ActiveTouch {
        var kind: TouchKind
        var pressedCoord: (row: Int, col: Int)
        let startLocation: CGPoint
        let beganUptime: TimeInterval
        var isFlickingDown = false
        var isOutsideCancelled = false
        var timerTask: Task<Void, Never>?

        init(kind: TouchKind, pressedCoord: (row: Int, col: Int), startLocation: CGPoint, beganUptime: TimeInterval) {
            self.kind = kind
            self.pressedCoord = pressedCoord
            self.startLocation = startLocation
            self.beganUptime = beganUptime
        }

        func cancelTimer() {
            timerTask?.cancel()
            timerTask = nil
        }
    }

    private var geometry: KeyGridGeometry?
    private weak var model: KeyboardViewModel?
    private var activeTouches: [ObjectIdentifier: ActiveTouch] = [:]
    private let nextKeyboardControl = NextKeyboardTouchControl()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isExclusiveTouch = false
        // 極微透明度確保鍵盤擴展 100% 接收所有像素點擊；無障礙隱藏以讓 VoiceOver 穿透至底層各顆 KeyButton
        backgroundColor = UIColor(white: 1, alpha: 0.001)
        isAccessibilityElement = false
        accessibilityElementsHidden = true

        nextKeyboardControl.isHidden = true
        nextKeyboardControl.isUserInteractionEnabled = false
        nextKeyboardControl.onPressDown = { [weak self] coord, timestamp in
            guard let model = self?.model else { return }
            model.setKeyPressed(row: coord.row, col: coord.col, at: timestamp)
            model.beginNextKeyboardPress()
        }
        nextKeyboardControl.onInputModeListEvent = { [weak self] control, event in
            self?.model?.onHandleInputModeList?(control, event)
        }
        nextKeyboardControl.onFallbackTap = { [weak self] in
            guard let model = self?.model, model.onHandleInputModeList == nil else { return }
            model.handle(.nextKeyboard)
        }
        nextKeyboardControl.onRelease = { [weak self] coord, timestamp in
            self?.model?.setKeyReleased(row: coord.row, col: coord.col, at: timestamp)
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
            if !nextKeyboardControl.isHidden {
                nextKeyboardControl.isHidden = true
            }
            if nextKeyboardControl.isUserInteractionEnabled {
                nextKeyboardControl.isUserInteractionEnabled = false
            }
        }
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            cancelAllActiveTouches()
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
              (model.activePanel == nil || model.isMandarinReverseLookup),
              let resolver = geo.resolver else {
            return (target.spec.action, target.row, target.col, target.spec, nil)
        }
        let resolved = resolver.resolveTouch(
            for: own,
            row: target.row,
            col: target.col,
            at: location,
            rawInput: model.session.rawInput,
            enhanced: model.enhancedTypoCorrection,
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
        // 按硬體觸碰時間戳由早到晚處理同批次到達的多指觸點
        let ordered = touches.sorted { $0.timestamp < $1.timestamp }
        for touch in ordered {
            let id = ObjectIdentifier(touch)
            if let stale = activeTouches.removeValue(forKey: id) {
                stale.cancelTimer()
            }
            let loc = touch.location(in: self)
            guard let hit = geo.hitTarget(at: loc) else { continue }
            let touchDate = hardwareTouchDate(for: touch)
            let beganUptime = touch.timestamp
            let spec = hit.spec

            if !spec.variants.isEmpty {
                let coord = (row: hit.row, col: hit.col)
                model.setKeyPressed(row: coord.row, col: coord.col, at: beganUptime)
                model.beginVariantKeyPress(spec.action, time: touchDate)
                let state = ActiveTouch(
                    kind: .variant(spec: spec, column: hit.column, longPressed: false),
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
                }
                activeTouches[id] = state
            } else if spec.action == .delete {
                let coord = (row: hit.row, col: hit.col)
                model.setKeyPressed(row: coord.row, col: coord.col, at: beganUptime)
                _ = model.pressBegan(.delete, time: touchDate)
                let state = ActiveTouch(kind: .deleteKey, pressedCoord: coord, startLocation: loc, beganUptime: beganUptime)
                state.timerTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(380))
                    while !Task.isCancelled {
                        guard let model = self?.model else { break }
                        model.performRepeatDelete()
                        try? await Task.sleep(for: .milliseconds(62))
                    }
                }
                activeTouches[id] = state
            } else if spec.action == .space {
                let coord = (row: hit.row, col: hit.col)
                model.setKeyPressed(row: coord.row, col: coord.col, at: beganUptime)
                model.beginSpacePress(time: touchDate)
                let state = ActiveTouch(
                    kind: .spaceKey(lastTrackpadX: loc.x),
                    pressedCoord: coord,
                    startLocation: loc,
                    beganUptime: beganUptime
                )
                state.timerTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(300))
                    guard !Task.isCancelled, let model = self?.model else { return }
                    model.activateTrackpadMode()
                }
                activeTouches[id] = state
            } else if spec.action == .returnKey && model.usesLongPressReturnForNewline {
                let coord = (row: hit.row, col: hit.col)
                model.setKeyPressed(row: coord.row, col: coord.col, at: beganUptime)
                model.beginReturnPress(time: touchDate)
                let state = ActiveTouch(kind: .returnLongPress, pressedCoord: coord, startLocation: loc, beganUptime: beganUptime)
                state.timerTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled, let model = self?.model else { return }
                    model.triggerLongPressReturnNewline()
                }
                activeTouches[id] = state
            } else {
                let resolved = resolveLetterTouch(target: hit, at: loc, geo: geo, model: model)
                let coord = (row: resolved.row, col: resolved.col)
                model.setKeyPressed(row: coord.row, col: coord.col, at: beganUptime)
                let token = model.pressBegan(resolved.action, touchSample: resolved.touchSample, time: touchDate)
                let state = ActiveTouch(
                    kind: .standard(token: token, spec: resolved.spec, action: resolved.action),
                    pressedCoord: coord,
                    startLocation: loc,
                    beganUptime: beganUptime
                )
                activeTouches[id] = state
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let geo = geometry, let model else { return }
        let flickThreshold = max(18, geo.theme.keyHeight * 0.34)

        for touch in touches {
            let id = ObjectIdentifier(touch)
            guard let state = activeTouches[id] else { continue }
            let loc = touch.location(in: self)
            let rawDx = loc.x - state.startLocation.x
            let rawDy = loc.y - state.startLocation.y

            switch state.kind {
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

                // 3. 按住滑指修正（Slide-to-Key）：須滿足停留時間門檻（避免極速盲打離地拖尾誤跳鄰鍵）
                let dwell = touch.timestamp - state.beganUptime
                let minDwell: TimeInterval = model.showsKeyCallouts ? 0.065 : 0.095
                let moveDistSq = rawDx * rawDx + rawDy * rawDy
                if dwell >= minDwell, moveDistSq >= 110,
                   case .character = currentSpec.action,
                   let visualHit = geo.visualTarget(at: loc),
                   (visualHit.row != state.pressedCoord.row || visualHit.col != state.pressedCoord.col),
                   case .character = visualHit.spec.action,
                   visualHit.spec.variants.isEmpty {
                    let prevCoord = state.pressedCoord
                    let nextCoord = (row: visualHit.row, col: visualHit.col)
                    let nextAction = visualHit.spec.action
                    let sample: KeyTouchSample? = if case .character(let s) = nextAction, s.count == 1, let ch = s.first, ch.isLetter,
                                                     model.mode == .letters, !model.isEnglish, model.shift == .off,
                                                     (model.activePanel == nil || model.isMandarinReverseLookup),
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
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let ordered = touches.sorted { $0.timestamp < $1.timestamp }
        for touch in ordered {
            let id = ObjectIdentifier(touch)
            guard let state = activeTouches.removeValue(forKey: id) else { continue }
            state.cancelTimer()
            guard let model else { continue }
            let flicked = state.isFlickingDown
            if flicked {
                model.setKeyFlickingDown(row: state.pressedCoord.row, col: state.pressedCoord.col, isFlicking: false)
            }

            switch state.kind {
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
            model.setKeyReleased(row: state.pressedCoord.row, col: state.pressedCoord.col, at: touch.timestamp)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let id = ObjectIdentifier(touch)
            guard let state = activeTouches.removeValue(forKey: id) else { continue }
            cancelTouchState(state)
        }
    }

    private func cancelAllActiveTouches() {
        let all = Array(activeTouches.values)
        activeTouches.removeAll()
        for state in all {
            cancelTouchState(state)
        }
        if !nextKeyboardControl.isHidden {
            let coord = nextKeyboardControl.placementCoord
            model?.setKeyReleased(row: coord.row, col: coord.col)
        }
    }

    private func cancelTouchState(_ state: ActiveTouch) {
        state.cancelTimer()
        guard let model else { return }
        if state.isFlickingDown {
            model.setKeyFlickingDown(row: state.pressedCoord.row, col: state.pressedCoord.col, isFlicking: false)
        }
        switch state.kind {
        case .variant:
            model.cancelVariantKeyPress()
        case .spaceKey:
            model.cancelSpacePress()
        case .returnLongPress:
            model.cancelReturnPress()
        case .deleteKey:
            break
        case .standard(let token, _, let action):
            if case .character = action {
                model.pressCancelled(token)
            }
        }
        model.setKeyReleased(row: state.pressedCoord.row, col: state.pressedCoord.col)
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
