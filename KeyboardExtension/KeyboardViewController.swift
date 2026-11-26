import Foundation
import NaviKeyboardHost
import NaviLexicon

/// 所有邏輯都在 NaviKit 套件中，擴展本身只是一層殼，詞庫透過共享 NaviLexicon.framework 單一副本提供。
final class KeyboardViewController: NaviInputViewController {
    override func viewDidLoad() {
        _ = NaviLexicon.bundle
        super.viewDidLoad()
    }
}
