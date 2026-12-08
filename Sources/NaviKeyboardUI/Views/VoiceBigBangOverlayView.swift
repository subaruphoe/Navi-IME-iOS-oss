import NaviCore
import SwiftUI

// MARK: - Apple Intelligence Palette & Exact Intelligence Glass Sweep Capsule (Livsy90/IntelligenceGlow)

private extension Array where Element == Color {
    static let naviIntelligenceColors: [Color] = [
        Color(red: 188.0 / 255.0, green: 130.0 / 255.0, blue: 243.0 / 255.0),
        Color(red: 245.0 / 255.0, green: 185.0 / 255.0, blue: 234.0 / 255.0),
        Color(red: 141.0 / 255.0, green: 159.0 / 255.0, blue: 255.0 / 255.0),
        Color(red: 255.0 / 255.0, green: 103.0 / 255.0, blue: 120.0 / 255.0),
        Color(red: 255.0 / 255.0, green: 186.0 / 255.0, blue: 113.0 / 255.0),
        Color(red: 198.0 / 255.0, green: 134.0 / 255.0, blue: 255.0 / 255.0),
    ]
}

/// 頂欄語音即時出字／狀態膠囊：基於 `Livsy90/IntelligenceGlow` `Intelligence Glass Sweep` 演算法並針對 `32pt` 頂欄膠囊比例強化流光濃度。
/// - 色彩層採用全域對角 `LinearGradient`（`.topLeading -> .bottomTrailing`）而非將 6 色擠入單一角向扇區，色彩過渡絲滑無割裂；
/// - 內緣 `.destinationOut` 羽化半徑按 `32pt` 膠囊高度精確縮放（內縮 `4.5pt`＋`6.5pt` 柔化），避免過大模糊半徑吃掉邊緣飽和度；搭配常駐微光底襯與 `210°` 旋轉聚光波束，流光濃郁飽滿且淺色模式零黑框。
public struct VoiceIntelligenceSweepCapsule: View {
    public let text: String
    var featherInset: CGFloat = 4.5
    var featherBlur: CGFloat = 6.5
    var lineWidth: CGFloat = 1.45
    var sweepSpan: Double = 210
    var sweepOffset: Double = 200

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    public init(
        text: String,
        featherInset: CGFloat = 4.5,
        featherBlur: CGFloat = 6.5,
        lineWidth: CGFloat = 1.45,
        sweepSpan: Double = 210,
        sweepOffset: Double = 200
    ) {
        self.text = text
        self.featherInset = featherInset
        self.featherBlur = featherBlur
        self.lineWidth = lineWidth
        self.sweepSpan = sweepSpan
        self.sweepOffset = sweepOffset
    }

    public var body: some View {
        let shape = Capsule(style: .continuous)
        Text(text.isEmpty ? " " : text)
            .font(.system(size: 13.5, weight: .medium))
            .foregroundStyle(.primary.opacity(text.isEmpty ? 0 : 0.90))
            .lineLimit(1)
            .minimumScaleFactor(0.84)
            .padding(.horizontal, 16)
            .frame(minWidth: 92)
            .frame(height: 32)
            .animation(.spring(response: 0.26, dampingFraction: 0.86), value: text)
            .glassEffect(.clear, in: shape)
            .background {
                Group {
                    if reduceMotion {
                        sweepContent(shape: shape, rotation: 25)
                    } else {
                        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
                            let t = timeline.date.timeIntervalSinceReferenceDate
                            let rotation = (t.truncatingRemainder(dividingBy: 2.5) / 2.5) * 360.0
                            sweepContent(shape: shape, rotation: rotation)
                        }
                    }
                }
                .padding(0.5)
            }
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private func sweepContent(shape: Capsule, rotation: Double) -> some View {
        let spotlightMask = AngularGradient(
            stops: [
                .init(color: .clear, location: 0.00),
                .init(color: .white.opacity(0.86), location: 0.24),
                .init(color: .white, location: 0.50),
                .init(color: .white.opacity(0.86), location: 0.76),
                .init(color: .clear, location: 1.00),
            ],
            center: .center,
            startAngle: .degrees(sweepOffset + rotation),
            endAngle: .degrees(sweepOffset + sweepSpan + rotation)
        )
        let sweepGradient = LinearGradient(
            colors: .naviIntelligenceColors,
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        let ambientOpacity: Double = colorScheme == .dark ? 0.30 : 0.38
        let waveOpacity: Double = colorScheme == .dark ? 0.92 : 1.0

        ZStack {
            // 1. 全周柔和彩光底襯：令膠囊非聚光側亦保有溫潤通透的色彩呼應，不再蒼白發淡
            rimGlowLayer(shape: shape, gradient: sweepGradient)
                .opacity(ambientOpacity)

            // 2. 主旋轉流光波束：寬幅 210° 聚光掃掠全域對角漸層，色彩濃郁且過渡如奶油般順滑
            rimGlowLayer(shape: shape, gradient: sweepGradient)
                .opacity(waveOpacity)
                .mask {
                    shape
                        .fill(spotlightMask)
                        .blur(radius: 5.5)
                        .padding(-14)
                }

            // 3. 玻璃邊緣高光描邊：隨波束同步流轉的彩色亮邊＋全周細緻底邊
            shape
                .stroke(sweepGradient.opacity(colorScheme == .dark ? 0.34 : 0.42), lineWidth: 0.9)

            shape
                .stroke(sweepGradient, lineWidth: lineWidth)
                .mask {
                    shape
                        .fill(spotlightMask)
                        .blur(radius: 3.0)
                        .padding(-8)
                }
        }
        .saturation(colorScheme == .dark ? 1.12 : 1.22)
        .clipShape(shape)
    }

    @ViewBuilder
    private func rimGlowLayer(shape: Capsule, gradient: LinearGradient) -> some View {
        shape
            .fill(gradient)
            .mask {
                Rectangle()
                    .fill(.white)
                    .overlay {
                        shape
                            .inset(by: featherInset)
                            .fill(.white)
                            .blur(radius: featherBlur)
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
            }
    }
}
