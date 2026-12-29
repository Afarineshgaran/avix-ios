import Foundation

enum SharedConstants {
    static let appName = "Avix"
    static let appNameFA = "آویکس"
    static let domain = "ohid.app"

    static let appGroupID = "group.app.ohid.avix"
    static let urlScheme = "avix"
    static let dictateURLString = "avix://dictate"

    enum Keys {
        static let pendingTranscript = "avix.pendingTranscript"
        static let lastTranscript = "avix.lastTranscript"
        static let isRecording = "avix.isRecording"
        static let updatedAt = "avix.updatedAt"
        static let history = "avix.history"
        static let customReplacements = "avix.customReplacements"
        static let autoInsertPending = "avix.autoInsertPending"
    }

    static var sharedDefaults: UserDefaults? {
        UserDefaults(suiteName: appGroupID)
    }

    static var sharedContainerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }
}
