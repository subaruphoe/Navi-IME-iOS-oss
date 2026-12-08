import CoreGraphics
import Foundation
import NaviCore

/// 鍵盤大面積按壓語音輸入之視覺與收音狀態。
public struct VoiceBigBangState: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case idle
        case active
        /// 已鬆手停止收音，正執行模型識別與詞庫異寫重排（維持鍵盤毛玻璃與柔和流光直至上屏完成）。
        case recognizing
        case collapsing
    }

    public var phase: Phase = .idle
    public var originPoint: CGPoint = .zero
    public var fingerPoint: CGPoint = .zero
    public var startUptime: TimeInterval = 0
    public var collapseStartUptime: TimeInterval = 0
    public var statusText: String = ""
    public var isMicReady: Bool = false
    public var requiresSettingsAction: Bool = false

    public init() {}

    public var isVisible: Bool {
        phase != .idle
    }

    public var showsTopStatusCapsule: Bool {
        phase == .active || phase == .recognizing
    }
}

/// 頂欄藍線 Mirror 校對條中的單一分詞片段（保留完整候選池以支援無限次改回原詞或改選其他異寫）。
public struct VoiceMirrorSegmentItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var text: String
    public var rawText: String
    public var reading: String?
    public var isPunctuation: Bool
    public var uncertain: Bool
    public var autoCorrected: Bool
    public var scoreGain: Int
    /// 包含初始上屏詞與所有備選異寫的完整循環池，切換後原詞自動進入可選列表供隨時改回。
    public var candidatePool: [ASRSegmentAlternative]

    public init(
        id: UUID = UUID(),
        from seg: ASRRescoredSegment
    ) {
        self.id = id
        self.text = seg.text
        self.rawText = seg.rawText
        self.reading = seg.reading
        self.isPunctuation = seg.isPunctuation
        self.uncertain = seg.uncertain
        self.autoCorrected = seg.autoCorrected
        self.scoreGain = seg.scoreGain

        var pool: [ASRSegmentAlternative] = []
        var seen = Set<String>()
        if !seg.text.isEmpty {
            seen.insert(seg.text)
            let initialSource = seg.autoCorrected ? "navi_context" : "asr_raw"
            pool.append(ASRSegmentAlternative(text: seg.text, source: initialSource, scoreDelta: seg.scoreGain, reading: seg.reading))
        }
        for alt in seg.alternatives where !alt.text.isEmpty {
            if seen.insert(alt.text).inserted {
                pool.append(alt)
            }
        }
        self.candidatePool = pool
    }

    /// 排除當前已上屏字面量後的可替換備選項清單（最多保留前 3 項）。
    public var alternatives: [ASRSegmentAlternative] {
        Array(candidatePool.filter { $0.text != text }.prefix(3))
    }

    public var showsBlueUnderline: Bool {
        !isPunctuation && uncertain && candidatePool.count > 1
    }
}

/// 語音重排完成後的頂欄藍線校對會話狀態。
public struct VoiceMirrorSession: Equatable, Sendable {
    public var segments: [VoiceMirrorSegmentItem]
    public var activePopoverSegmentID: UUID?
    public var activePopoverAnchorGlobalRect: CGRect?

    public init(
        segments: [VoiceMirrorSegmentItem],
        activePopoverSegmentID: UUID? = nil,
        activePopoverAnchorGlobalRect: CGRect? = nil
    ) {
        self.segments = segments
        self.activePopoverSegmentID = activePopoverSegmentID
        self.activePopoverAnchorGlobalRect = activePopoverAnchorGlobalRect
    }

    public var fullCommittedText: String {
        segments.map(\.text).joined()
    }
}
