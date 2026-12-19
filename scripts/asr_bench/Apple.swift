import AVFoundation
import Speech

@main struct AppleBenchmark {
  static func main() async {
    do { try await run() } catch {
      FileHandle.standardError.write(Data("\(error)\n".utf8))
      exit(1)
    }
  }
  static func run() async throws {
    let locale = Locale(identifier: "zh-CN")
    for path in CommandLine.arguments.dropFirst(2) {
      switch CommandLine.arguments[1] {
      case "speech":
        guard let resolved = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
          throw NSError(domain: "Unsupported zh-CN", code: 2)
        }
        try await recognize(
          SpeechTranscriber(locale: resolved, preset: .progressiveTranscription), path
        ) { $0.text }
      case "dictation":
        try await recognize(
          DictationTranscriber(locale: locale, preset: .progressiveShortDictation), path
        ) { $0.text }
      default: exit(2)
      }
    }
  }
  static func recognize<M: SpeechModule>(
    _ module: M, _ path: String, words: (M.Result) -> AttributedString
  ) async throws {
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
      try await request.downloadAndInstall()
    }
    guard await AssetInventory.status(forModules: [module]) == .installed else {
      throw NSError(domain: "Missing zh-CN dictation assets", code: 1)
    }
    let start = Date()
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    let context = AnalysisContext()
    if let hints = ProcessInfo.processInfo.environment["ASR_HINTS"] {
      context.contextualStrings[.general] = hints.split(separator: ",").map(String.init)
    }
    let analyzer = try await SpeechAnalyzer(
      inputAudioFile: file, modules: [module], analysisContext: context, finishAfterFile: true)
    var text = ""
    for try await result in module.results where result.isFinal {
      text += String(words(result).characters)
    }
    withExtendedLifetime(analyzer) {}
    let row: [String: Any] = ["text": text, "seconds": Date().timeIntervalSince(start)]
    print(String(decoding: try JSONSerialization.data(withJSONObject: row), as: UTF8.self))
  }
}
