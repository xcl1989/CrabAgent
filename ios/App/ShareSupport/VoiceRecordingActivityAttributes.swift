import ActivityKit
import Foundation

/// Live Activity attributes shared by the main app and the Widget extension
/// for background voice memo & meeting recording.
public struct VoiceRecordingActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var startedAt: Date
        public var isRecording: Bool
        public var charCount: Int
        public var preview: String

        public init(startedAt: Date, isRecording: Bool, charCount: Int = 0, preview: String = "") {
            self.startedAt = startedAt
            self.isRecording = isRecording
            self.charCount = charCount
            self.preview = preview
        }
    }

    public var modeTitle: String

    public init(modeTitle: String) {
        self.modeTitle = modeTitle
    }
}
