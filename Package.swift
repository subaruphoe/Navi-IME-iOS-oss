// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "NaviKit",
    defaultLocalization: "wuu",
    platforms: [
        .iOS(.v26),
        .macOS(.v26),
    ],
    products: [
        .library(name: "NaviCore", targets: ["NaviCore"]),
        .library(name: "NaviLexiconData", targets: ["NaviLexiconData"]),
        .library(name: "NaviKeyboardUI", targets: ["NaviKeyboardUI"]),
        .library(name: "NaviKeyboardHost", targets: ["NaviKeyboardHost"]),
        .library(name: "NaviAppUI", targets: ["NaviAppUI"]),
        .executable(name: "navi-cli", targets: ["navi-cli"]),
    ],
    targets: [
        // 純邏輯：輸入引擎、Wugniu 正規化與切分、組字狀態機、共用設定。無 UI 依賴，可單元測試。
        .target(name: "NaviCore"),
        // 詞庫定位層（iOS 經由共享 NaviLexicon.framework 單一副本提供 Resources/navi.sqlite，避免主 App 與鍵盤擴展雙份打包）。
        .target(name: "NaviLexiconData", dependencies: ["NaviCore"], exclude: ["Resources"]),
        // 鍵盤 SwiftUI 介面（Liquid Glass）。
        .target(name: "NaviKeyboardUI", dependencies: ["NaviCore", "NaviLexiconData"], resources: [.process("Resources")]),
        // UIInputViewController 封裝，鍵盤擴展只需繼承。
        .target(name: "NaviKeyboardHost", dependencies: ["NaviCore", "NaviKeyboardUI", "NaviLexiconData"]),
        // 容器 App 介面：安裝引導、試打、詞庫、設定。
        .target(name: "NaviAppUI", dependencies: ["NaviCore", "NaviKeyboardUI", "NaviLexiconData"], resources: [.process("Resources")]),
        // 終端機試打工具：swift run navi-cli nonhau
        .executableTarget(name: "navi-cli", dependencies: ["NaviCore", "NaviLexiconData"]),
        .testTarget(
            name: "NaviCoreTests",
            dependencies: ["NaviCore", "NaviLexiconData", "NaviKeyboardUI", "NaviAppUI"],
            resources: [.copy("Resources/wugniu_vectors.json")]
        ),
    ]
)
