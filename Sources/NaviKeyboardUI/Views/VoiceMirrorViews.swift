import NaviCore
import SwiftUI

/// 語音輸入完成後複用 `TopBar` 候選列槽位顯示的藍線校對條（左側附 `<` 收起鈕，點擊藍線詞彈出替代項）。
struct VoiceMirrorTopBarContent: View {
    let model: KeyboardViewModel
    let mirror: VoiceMirrorSession

    var body: some View {
        HStack(spacing: 0) {
            Button {
                model.dismissVoiceMirrorSession()
            } label: {
                ZStack {
                    Color.primary.opacity(0.001)
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .frame(width: 36)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(NaviI18n.text("返回工具列", script: model.uiScript))

            Rectangle()
                .fill(.separator)
                .frame(width: 1, height: 22)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    ForEach(mirror.segments) { seg in
                        VoiceMirrorSegmentChip(
                            seg: seg,
                            isActive: mirror.activePopoverSegmentID == seg.id
                        ) { globalRect in
                            model.toggleVoiceMirrorPopover(for: seg.id, anchorGlobalRect: globalRect)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .frame(maxHeight: .infinity)
            }
            .scrollEdgeEffectHidden()
        }
    }
}

private struct VoiceMirrorSegmentChip: View {
    let seg: VoiceMirrorSegmentItem
    let isActive: Bool
    let onTapUncertain: (CGRect) -> Void

    @State private var globalFrame: CGRect = .zero

    var body: some View {
        if seg.showsBlueUnderline {
            Button {
                onTapUncertain(globalFrame)
            } label: {
                Text(seg.text)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 3)
                    .padding(.vertical, 3)
                    .background(
                        isActive ? Color.accentColor.opacity(0.16) : Color.clear,
                        in: .rect(cornerRadius: 5, style: .continuous)
                    )
                    .overlay(alignment: .bottom) {
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(height: 2.4)
                            .padding(.horizontal, 2)
                            .offset(y: 1)
                    }
            }
            .buttonStyle(.plain)
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { next in
                globalFrame = next
            }
        } else {
            Text(seg.text)
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(.primary.opacity(0.86))
                .padding(.horizontal, 1)
                .padding(.vertical, 3)
        }
    }
}

/// 點擊頂欄藍線詞後彈出的 Liquid Glass 備選替換浮層（與 `CandidateDeleteMenuOverlay` 採用一致的實測寬高防越界夾緊與上下自動翻轉邏輯）。
struct VoiceMirrorAlternativePopover: View {
    let model: KeyboardViewModel
    let mirror: VoiceMirrorSession

    @State private var isPoppedUp = false
    @State private var measuredSize: CGSize = .zero

    private static let pillHeight: CGFloat = 38

    private static func estimatedWidth(for items: [ASRSegmentAlternative]) -> CGFloat {
        let charWidthSum = items.reduce(CGFloat(0)) { acc, item in
            acc + CGFloat(max(item.text.count, 1)) * 17.0 + 26.0
        }
        let dividers = CGFloat(max(0, items.count - 1)) * 5.0
        return max(64, charWidthSum + dividers + 12.0)
    }

    var body: some View {
        if let activeID = mirror.activePopoverSegmentID,
           let anchorGlobal = mirror.activePopoverAnchorGlobalRect,
           let seg = mirror.segments.first(where: { $0.id == activeID }),
           !seg.alternatives.isEmpty {
            let displayedAlts = Array(seg.alternatives.prefix(3))
            GeometryReader { proxy in
                let rootGlobal = proxy.frame(in: .global)
                let size = proxy.size
                let localRect = anchorGlobal.offsetBy(dx: -rootGlobal.minX, dy: -rootGlobal.minY)
                let estW = Self.estimatedWidth(for: displayedAlts)
                let pillW = min(max(size.width - 20, 64), measuredSize.width > 1 ? measuredSize.width : estW)
                let pillH = measuredSize.height > 1 ? measuredSize.height : Self.pillHeight
                let halfW = pillW * 0.5
                let halfH = pillH * 0.5
                let minX = min(10 + halfW, size.width * 0.5)
                let maxX = max(minX, size.width - 10 - halfW)
                let centerX = min(max(localRect.midX, minX), maxX)
                // 與長按候選「刪脫」選單一致：頂部空間足夠時自正上方彈起，頂部貼邊時自動改自正下方彈出，絕不超出鍵盤四邊
                let placesAbove = localRect.minY >= (pillH + 6)
                let desiredY: CGFloat = placesAbove
                    ? max(2 + halfH, localRect.minY - 5 - halfH)
                    : localRect.maxY + 6 + halfH
                let centerY = min(max(desiredY, 2 + halfH), max(2 + halfH, size.height - 8 - halfH))

                ZStack(alignment: .topLeading) {
                    Color.primary.opacity(0.001)
                        .contentShape(.rect)
                        .onTapGesture {
                            model.dismissVoiceMirrorPopover()
                        }

                    HStack(spacing: 2) {
                        ForEach(Array(displayedAlts.enumerated()), id: \.offset) { idx, alt in
                            if idx > 0 {
                                Rectangle()
                                    .fill(.separator)
                                    .frame(width: 1, height: 18)
                            }
                            Button {
                                model.applyVoiceMirrorAlternative(segmentID: activeID, replacementText: alt.text)
                            } label: {
                                Text(alt.text)
                                    .font(.system(size: 16.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .padding(.horizontal, 13)
                                    .frame(height: Self.pillHeight)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 5)
                    .frame(height: Self.pillHeight)
                    .onGeometryChange(for: CGSize.self) { geo in
                        geo.size
                    } action: { nextSize in
                        measuredSize = nextSize
                    }
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .scaleEffect(isPoppedUp ? 1.0 : 0.62, anchor: placesAbove ? .bottom : .top)
                    .offset(y: isPoppedUp ? 0 : (placesAbove ? 8 : -8))
                    .opacity(isPoppedUp ? 1.0 : 0.0)
                    .position(x: centerX, y: centerY)
                }
                .frame(width: size.width, height: size.height)
                .onAppear {
                    isPoppedUp = false
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.74)) {
                        isPoppedUp = true
                    }
                }
                .onChange(of: activeID) { _, _ in
                    measuredSize = .zero
                    isPoppedUp = false
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.74)) {
                        isPoppedUp = true
                    }
                }
            }
        }
    }
}
