import NaviCore

/// 保留學堂／協會的偏好；錢拼沒有噝音 -yu 對應拼音，故僅在畫面上強制開啟並鎖定「司書弗分」。
enum AccentOptionPresentation {
    static func canEditYuY(scheme: RomanizationScheme) -> Bool {
        scheme != .qianNairong
    }

    static func effectiveYuY(scheme: RomanizationScheme, stored: Bool) -> Bool {
        !canEditYuY(scheme: scheme) || stored
    }

    static func effectiveOptions(_ options: AccentOptions, scheme: RomanizationScheme) -> AccentOptions {
        var copy = options
        copy.mergesYuY = effectiveYuY(scheme: scheme, stored: options.mergesYuY)
        return copy
    }
}
