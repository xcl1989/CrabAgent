import ActivityKit
import AVFoundation
import Foundation
import Speech

/// Microphone → live transcript, device-side first.
///
/// Two engines behind one protocol so the view does not care which iOS it
/// is on:
///   - iOS 26+: `SpeechAnalyzer` + `DictationTranscriber` (on-device
///     model, downloaded once through `AssetInventory`).
///   - older: `SFSpeechRecognizer` with `requiresOnDeviceRecognition` when
///     the locale supports it, falling back to server recognition with a
///     flag so the UI can say "这段会经过苹果服务器".
///
/// The transcript streams back progressively; the view shows it growing
/// while the user speaks. Nothing is written to disk — a voice note is a
/// means to text, not a recording to keep.
@MainActor
@Observable
final class VoiceRecorder {
    enum Phase: Equatable {
        case idle
        case requestingPermission
        case preparingModel
        case listening
        case finishing
    }

    private(set) var phase: Phase = .idle
    /// Progressive transcript of the current take.
    private(set) var transcript = ""
    /// True when words may still change (volatile segment).
    private(set) var isVolatile = false
    private(set) var error: String?
    /// Set when the fallback engine has to use server recognition.
    private(set) var onServer = false
    private(set) var audioLevel: Float = 0
    /// Start timestamp for elapsed timer & Live Activity.
    private(set) var startedAt: Date?
    private(set) var elapsedSeconds: Int = 0
    private(set) var liveActivityActive = false

    private let locale: Locale
    private var engine: AVAudioEngine?
    private var task: _Concurrency.Task<Void, Never>?
    private var analyzerTask: _Concurrency.Task<Void, Never>?
    private var timerTask: _Concurrency.Task<Void, Never>?
    private var recognizer: SFSpeechRecognizer?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    /// Finishes the analyzer input stream; typed as a closure so the
    /// iOS-26-only `AnalyzerInput` never appears in a stored property.
    private var finishInput: (() -> Void)?
    private var liveActivityID: String?
    private var lastActivityUpdate: Date = .distantPast
    private var interruptionObserver: NSObjectProtocol?
    private var activeModeTitle = "语音速记"

    init(locale: Locale = .autoupdatingCurrent) {
        self.locale = locale
    }

    var isRecording: Bool { phase == .listening || phase == .preparingModel || phase == .requestingPermission }

    // MARK: - Permissions

    enum Permission: Equatable, Sendable { case granted, denied, speechDenied, micDenied }

    /// `nonisolated` on purpose: TCC invokes both completion handlers on its
    /// own queue. Inside a `@MainActor` type the closures would inherit
    /// main-actor isolation and trip Swift 6's dispatch assertion the
    /// moment the system calls back (verified in the device crash log).
    nonisolated static func requestPermissions() async -> Permission {
        let speech: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { (c: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { @Sendable status in c.resume(returning: status) }
        }
        let mic: Bool = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            AVAudioApplication.requestRecordPermission { @Sendable granted in c.resume(returning: granted) }
        }
        switch (speech, mic) {
        case (.authorized, true): return .granted
        case (.authorized, false): return .micDenied
        case (_, false): return .micDenied
        default: return .speechDenied
        }
    }

    // MARK: - Control

    func start(modeTitle: String = "语音速记", enableLiveActivity: Bool = true) async {
        guard phase == .idle else { return }
        activeModeTitle = modeTitle
        error = nil
        transcript = ""
        onServer = false
        startedAt = nil
        elapsedSeconds = 0
        phase = .requestingPermission
        switch await Self.requestPermissions() {
        case .granted: break
        case .speechDenied: fail("没有语音识别权限。在系统设置里允许 CrabAgent 使用语音识别。"); return
        case .micDenied, .denied: fail("没有麦克风权限。在系统设置里允许 CrabAgent 使用麦克风。"); return
        }

        do {
            try Self.configureAudioSession()
            installInterruptionObserver()
            if #available(iOS 26, *) {
                try await startAnalyzer()
            } else {
                try startLegacy()
            }
            let now = Date()
            startedAt = now
            startElapsedTimer(from: now)
            if enableLiveActivity {
                startLiveActivity(modeTitle: modeTitle, startedAt: now)
            }
        } catch {
            removeInterruptionObserver()
            Self.deactivateAudioSession()
            fail("无法开始录音：\(error.localizedDescription)")
        }
    }

    /// The engine's input node throws (and on some builds crashes) when the
    /// session category does not allow recording — the default
    /// `.soloAmbient` does not. Must run after both permissions are granted.
    private static func configureAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord,
            mode: .measurement,
            options: [.defaultToSpeaker, .allowBluetooth, .mixWithOthers]
        )
        try session.setActive(true, options: .notifyOthersOnDeactivation)
    }

    private static func deactivateAudioSession() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Stop the microphone, let the engine settle the tail, return the
    /// final transcript.
    func stop() async -> String {
        guard isRecording else { return transcript }
        phase = .finishing
        timerTask?.cancel(); timerTask = nil
        updateLiveActivity(isRecording: false, force: true)
        engine?.stop()
        engine = nil
        if #available(iOS 26, *) {
            finishInput?(); finishInput = nil
        } else {
            request?.endAudio()
            recognitionTask?.finish()
        }
        // Give the recognizer a moment to flush the last segment.
        try? await _Concurrency.Task.sleep(for: .milliseconds(350))
        task?.cancel(); task = nil
        recognitionTask = nil
        request = nil
        phase = .idle
        isVolatile = false
        startedAt = nil
        removeInterruptionObserver()
        endLiveActivity()
        Self.deactivateAudioSession()
        return transcript.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cancel() {
        task?.cancel(); task = nil
        analyzerTask?.cancel(); analyzerTask = nil
        timerTask?.cancel(); timerTask = nil
        finishInput?(); finishInput = nil
        engine?.stop(); engine = nil
        request?.endAudio()
        recognitionTask?.cancel(); recognitionTask = nil
        request = nil
        recognitionTask = nil
        transcript = ""
        phase = .idle
        isVolatile = false
        startedAt = nil
        elapsedSeconds = 0
        removeInterruptionObserver()
        endLiveActivity()
        Self.deactivateAudioSession()
    }

    private func fail(_ message: String) {
        error = message
        phase = .idle
        task?.cancel(); task = nil
        analyzerTask?.cancel(); analyzerTask = nil
        timerTask?.cancel(); timerTask = nil
        finishInput?(); finishInput = nil
        engine?.stop(); engine = nil
        startedAt = nil
        removeInterruptionObserver()
        endLiveActivity()
        Self.deactivateAudioSession()
    }

    // MARK: - Background Interruption & Live Activity

    private func startElapsedTimer(from start: Date) {
        timerTask?.cancel()
        timerTask = _Concurrency.Task { @MainActor [weak self] in
            while !_Concurrency.Task.isCancelled {
                try? await _Concurrency.Task.sleep(for: .seconds(1))
                guard let self, self.isRecording else { break }
                self.elapsedSeconds = max(0, Int(Date().timeIntervalSince(start)))
            }
        }
    }

    private func installInterruptionObserver() {
        removeInterruptionObserver()
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            let typeRaw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optionsRaw = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            _Concurrency.Task { @MainActor [weak self] in
                guard let self, self.isRecording, let typeRaw,
                      let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
                if type == .ended {
                    let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
                    if options.contains(.shouldResume) {
                        try? AVAudioSession.sharedInstance().setActive(true)
                        try? self.engine?.start()
                    }
                }
            }
        }
    }

    private func removeInterruptionObserver() {
        if let obs = interruptionObserver {
            NotificationCenter.default.removeObserver(obs)
            interruptionObserver = nil
        }
    }

    private func startLiveActivity(modeTitle: String, startedAt: Date) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attrs = VoiceRecordingActivityAttributes(modeTitle: modeTitle)
        let state = VoiceRecordingActivityAttributes.ContentState(
            startedAt: startedAt,
            isRecording: true,
            charCount: 0,
            preview: ""
        )
        if let act = try? Activity.request(
            attributes: attrs,
            content: .init(state: state, staleDate: nil),
            pushType: nil
        ) {
            liveActivityID = act.id
            liveActivityActive = true
            lastActivityUpdate = Date()
        }
    }

    private func updateLiveActivity(isRecording: Bool, force: Bool = false) {
        guard let activityID = liveActivityID, let start = startedAt else { return }
        let now = Date()
        if !force && now.timeIntervalSince(lastActivityUpdate) < 2.0 { return }
        lastActivityUpdate = now
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let tail = trimmed.count > 44 ? "…" + String(trimmed.suffix(44)) : trimmed
        let state = VoiceRecordingActivityAttributes.ContentState(
            startedAt: start,
            isRecording: isRecording,
            charCount: trimmed.count,
            preview: tail
        )
        _Concurrency.Task {
            await Self.applyLiveActivityUpdate(activityID: activityID, state: state)
        }
    }

    private func endLiveActivity() {
        guard let activityID = liveActivityID else { liveActivityActive = false; return }
        liveActivityID = nil
        liveActivityActive = false
        let finalState = VoiceRecordingActivityAttributes.ContentState(
            startedAt: startedAt ?? Date(),
            isRecording: false,
            charCount: transcript.count,
            preview: ""
        )
        _Concurrency.Task {
            await Self.applyLiveActivityEnd(activityID: activityID, state: finalState)
        }
    }

    private nonisolated static func applyLiveActivityUpdate(
        activityID: String,
        state: VoiceRecordingActivityAttributes.ContentState
    ) async {
        if let act = Activity<VoiceRecordingActivityAttributes>.activities.first(where: { $0.id == activityID }) {
            await act.update(ActivityContent(state: state, staleDate: nil))
        }
    }

    private nonisolated static func applyLiveActivityEnd(
        activityID: String,
        state: VoiceRecordingActivityAttributes.ContentState
    ) async {
        if let act = Activity<VoiceRecordingActivityAttributes>.activities.first(where: { $0.id == activityID }) {
            await act.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .immediate)
        }
    }

    // MARK: - iOS 26+: SpeechAnalyzer

    @available(iOS 26, *)
    private func startAnalyzer() async throws {
        // The transcriber wants a locale it knows. `autoupdatingCurrent` can
        // be a variant (zh_Hans_CN, zh_TW…) that is not literally in its list
        // even though an equivalent is; "unsupported configuration" is what
        // prepareToAnalyze throws in that case.
        let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale)
        let resolved = supported ?? locale
        // Live mode: volatile results stream while speaking, final ones
        // accumulate. DictationTranscriber is for bounded "take a note"
        // segments and waits for an explicit end; this is a conversation.
        let transcriber = SpeechTranscriber(locale: resolved, preset: .progressiveTranscription)
        phase = .preparingModel
        // On-device model: downloaded once, kept by the system afterwards.
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        // Let the analyzer pick its own format when it has a preference;
        // pass nil rather than a hardware format it may not accept.
        let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
        do {
            try await analyzer.prepareToAnalyze(in: format)
        } catch {
            // Surface enough to diagnose from a screenshot: locale, asset
            // status and the format the analyzer was offered.
            let status = await AssetInventory.status(forModules: [transcriber])
            throw VoiceError.analyzerConfig(
                locale: locale.identifier, resolved: resolved.identifier,
                supported: supported != nil, status: "\(status)",
                format: format.map { "\($0.sampleRate)Hz/\($0.channelCount)ch" } ?? "nil",
                reason: error.localizedDescription
            )
        }

        let input = AVAudioEngine()
        let inputNode = input.inputNode
        let hw = inputNode.outputFormat(forBus: 0)
        guard hw.channelCount > 0, hw.sampleRate > 0 else {
            input.reset()
            throw VoiceError.noInput
        }
        // Convert to the analyzer's format only when it named one and it
        // differs from the hardware; otherwise feed the buffers as-is.
        let target = format.flatMap { $0 == hw ? nil : $0 }

        // Buffers flow to the analyzer through a stream; the tap only
        // pushes, the analyzer pulls on its own schedule.
        let (stream, inputContinuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(32))
        analyzerTask = _Concurrency.Task { [weak self] in
            do {
                try await analyzer.start(inputSequence: stream)
                try await analyzer.finalizeAndFinishThroughEndOfInput()
            } catch is CancellationError {
            } catch {
                guard let self else { return }
                self.fail("识别中断：\(error.localizedDescription)")
            }
        }
        self.finishInput = { inputContinuation.finish() }

        let level = makeLevelSink()
        // The tap block is `NS_SWIFT_NONSENDABLE`, so a closure written
        // here would inherit this method's main-actor isolation and trap
        // when AVAudioEngine calls it on its realtime queue. Build it in a
        // nonisolated context instead; only plain values cross.
        Self.installAnalyzerTap(node: inputNode, format: hw, target: target, level: level, continuation: inputContinuation)
        input.prepare()
        try input.start()
        engine = input

        phase = .listening
        // Each result carries one segment, not the whole transcript:
        // finals append, volatile replaces only the tail shown live.
        task = _Concurrency.Task { @MainActor [weak self] in
            var committed = ""
            do {
                for try await result in transcriber.results {
                    guard let self else { break }
                    let text = String(result.text.characters)
                    if result.isFinal {
                        committed += (committed.isEmpty ? "" : " ") + text
                        self.transcript = committed
                        self.isVolatile = false
                        self.updateLiveActivity(isRecording: true)
                    } else {
                        self.transcript = committed + (committed.isEmpty ? "" : " ") + text
                        self.isVolatile = true
                        self.updateLiveActivity(isRecording: true)
                    }
                }
            } catch is CancellationError {
            } catch {
                guard let self else { return }
                self.fail("识别中断：\(error.localizedDescription)")
            }
        }
    }

    /// Called from the audio tap: must be nonisolated or the realtime
    /// thread trips the main-actor assertion.
    /// See `installAnalyzerTap`: the block type is non-Sendable, so the
    /// closure must be created outside main-actor isolation.
    private nonisolated static func installLegacyTap(
        node: AVAudioInputNode, format: AVAudioFormat,
        level: @escaping @Sendable (AVAudioPCMBuffer) -> Void, request: SFSpeechAudioBufferRecognitionRequest
    ) {
        // `append` is documented as safe to call from the audio thread.
        let bufferSize = AVAudioFrameCount(max(1024, min(format.sampleRate * 0.2, format.sampleRate * 0.4)))
        node.installTap(onBus: 0, bufferSize: bufferSize, format: format) { buffer, _ in
            level(buffer)
            request.append(buffer)
        }
    }

    private nonisolated static func convert(_ buffer: AVAudioPCMBuffer, using converter: AVAudioConverter?, to format: AVAudioFormat) -> AVAudioPCMBuffer {
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate) * 2) else { return buffer }
        var error: NSError?
        var consumed = false
        converter.convert(to: out, error: &error) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        if let error { return buffer }
        return out
    }

    /// RMS of the first channel. Pure and nonisolated: the audio tap runs
    /// on the realtime thread and must not touch actor-isolated state.
    private nonisolated static func rms(_ buffer: AVAudioPCMBuffer) -> Float? {
        guard let channel = buffer.floatChannelData?[0] else { return nil }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return nil }
        var sum: Float = 0
        for i in 0..<n { sum += channel[i] * channel[i] }
        return (sum / Float(n)).squareRoot()
    }

    /// A sendable sink the audio tap can call without touching `self`.
    /// The main-actor hop lives inside; the tap never references the
    /// recorder, so Swift 6 has no isolation to assert on that thread.
    /// Runs outside any actor so the closure below is inferred nonisolated.
    @available(iOS 26, *)
    private nonisolated static func installAnalyzerTap(
        node: AVAudioInputNode, format: AVAudioFormat, target: AVAudioFormat?,
        level: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
        continuation: AsyncStream<AnalyzerInput>.Continuation
    ) {
        let converter = target.flatMap { AVAudioConverter(from: format, to: $0) }
        // AVAudioNode documents [100, 400] ms as the supported tap size;
        // a fixed 2048 frames is ~43 ms at 48 kHz and the engine may
        // silently coalesce or drop.
        let bufferSize = AVAudioFrameCount(max(1024, min(format.sampleRate * 0.2, format.sampleRate * 0.4)))
        node.installTap(onBus: 0, bufferSize: bufferSize, format: format) { buffer, _ in
            level(buffer)
            let converted = target.map { VoiceRecorder.convert(buffer, using: converter, to: $0) } ?? buffer
            continuation.yield(AnalyzerInput(buffer: converted))
        }
    }

    private func makeLevelSink() -> @Sendable (AVAudioPCMBuffer) -> Void {
        // The closure captures only a plain function value; the main-actor
        // hop and the weak reference live inside `MainActor.assumeIsolated`-
        // free code so the realtime thread has no isolation to assert on.
        let sink: @Sendable (Float) -> Void = { value in
            Task { @MainActor [weak self] in self?.audioLevel = value }
        }
        return { buffer in
            if let level = VoiceRecorder.rms(buffer) { sink(level) }
        }
    }

    // MARK: - Older iOS: SFSpeechRecognizer

    private func startLegacy() throws {
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            throw VoiceError.localeUnsupported(locale.identifier)
        }
        recognizer.queue = .main
        self.recognizer = recognizer
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        } else {
            onServer = true
        }
        self.request = request

        let input = AVAudioEngine()
        let node = input.inputNode
        let format = node.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw VoiceError.noInput }
        let level = makeLevelSink()
        Self.installLegacyTap(node: node, format: format, level: level, request: request)
        input.prepare()
        try input.start()
        engine = input

        phase = .listening
        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let result {
                    self.transcript = result.bestTranscription.formattedString
                    self.isVolatile = !result.isFinal
                    self.updateLiveActivity(isRecording: true)
                }
                if let error {
                    // The "no speech detected" case is a normal stop, not a failure.
                    if let e = error as NSError?, e.domain == "kAFAssistantErrorDomain", e.code == 1110 || e.code == 216 {
                        return
                    }
                    self.fail("识别中断：\(error.localizedDescription)")
                }
            }
        }
    }
}

enum VoiceError: LocalizedError {
    case localeUnsupported(String)
    case noInput
    case analyzerConfig(locale: String, resolved: String, supported: Bool, status: String, format: String, reason: String)

    var errorDescription: String? {
        switch self {
        case .localeUnsupported(let id): "当前语言（\(id)）没有可用的语音识别模型。"
        case .noInput: "没有可用的麦克风输入。"
        case .analyzerConfig(let locale, let resolved, let supported, let status, let format, let reason):
            "识别器配置被拒绝。\n语言：\(locale) → \(resolved)（支持：\(supported ? "是" : "否")）\n模型状态：\(status)\n音频格式：\(format)\n原因：\(reason)"
        }
    }
}
