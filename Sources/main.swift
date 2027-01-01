import Cocoa
import InputMethodKit
import os

private let logger = Logger(subsystem: "local.lanss.inputmethod.TryInput", category: "Main")

final class AppContext {
    static let shared = AppContext()
    var server: IMKServer?
    lazy var candidatePanel: CandidatePanel = CandidatePanel()
    lazy var modeIndicator: ModeIndicator = ModeIndicator()
    lazy var smartFeatures: SmartFeatures = SmartFeatures()
    lazy var aiProofreader: AIProofreader = AIProofreader()
    lazy var dictionary: TryInputDictionary = TryInputDictionary.loadFromBundle()
}

guard let bundleID = Bundle.main.bundleIdentifier,
      let connectionName = Bundle.main.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String else {
    fputs("TryInput: 無法讀取 CFBundleIdentifier 或 InputMethodConnectionName\n", stderr)
    exit(1)
}

guard let server = IMKServer(name: connectionName, bundleIdentifier: bundleID) else {
    fputs("TryInput: 無法啟動 IMKServer\n", stderr)
    exit(1)
}

AppContext.shared.server = server
let dataDir = TryInputDictionary.defaultUserFreqURL().deletingLastPathComponent()
_ = SecureFileStore.ensurePrivateDirectory(dataDir)
SecureFileStore.removeStaleTempFiles(in: dataDir)
_ = AppContext.shared.dictionary
_ = AppContext.shared.smartFeatures
_ = AppContext.shared.candidatePanel
_ = AppContext.shared.modeIndicator

// 當使用者用滑鼠切換到其他 App 時，保證立即隱藏所有浮動視窗，避免擋住點擊
NSWorkspace.shared.notificationCenter.addObserver(
    forName: NSWorkspace.didActivateApplicationNotification,
    object: nil,
    queue: .main
) { _ in
    AppContext.shared.candidatePanel.hide()
    AppContext.shared.modeIndicator.hide()
}

// 程式結束前等待背景學習檔寫入完成
NotificationCenter.default.addObserver(
    forName: NSApplication.willTerminateNotification,
    object: nil,
    queue: nil
) { _ in
    AppContext.shared.dictionary.flush()
    AppContext.shared.smartFeatures.flush()
}

logger.info("TryInput IMKServer started: connection=\(connectionName, privacy: .public), bundleID=\(bundleID, privacy: .public)")

NSApplication.shared.run()
