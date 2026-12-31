import Foundation
import AVFoundation
import SwiftUI
import UIKit

private struct TinyASRWord: Decodable {
    let text: String
    let join: Bool?
}

private struct TinyASREvent: Decodable {
    let type: String
    let words: [TinyASRWord]?
    let open: [TinyASRWord]?
    let tail: [TinyASRWord]?
}

private func appendTinyASRWords(_ words: [TinyASRWord], to text: inout String) {
    for word in words {
        let token = word.text
        guard !token.isEmpty else { continue }
        if word.join == true || text.isEmpty || text.last?.isWhitespace == true {
            text.append(token)
        } else {
            text.append(" ")
            text.append(token)
        }
    }
}

private func formatTinyASRWords(_ words: [TinyASRWord]) -> String {
    var result = ""
    appendTinyASRWords(words, to: &result)
    return result
}

private final class TinyASRSessionBox: @unchecked Sendable {
    private let pointer: OpaquePointer
    private let decoder = JSONDecoder()
    private var committedWords: [TinyASRWord] = []
    private var openWords: [TinyASRWord] = []
    private var tailWords: [TinyASRWord] = []

    init(models: OpaquePointer, language: String = "fa", beam: UInt32 = 4, contextTitle: String? = nil) throws {
        var errBuf = [CChar](repeating: 0, count: 512)
        guard let session = language.withCString({ langCStr in
            tinyasr_session_new(models, langCStr, nil, beam, 0, &errBuf, errBuf.count)
        }) else {
            let reason = String(cString: errBuf)
            throw NSError(
                domain: "app.ohid.avix.tinyasr",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: reason.isEmpty ? "خطا در شروع جلسه live tinyasr" : reason]
            )
        }
        self.pointer = session
        if let contextTitle, !contextTitle.isEmpty {
            contextTitle.withCString { titleCStr in
                tinyasr_session_set_context(session, titleCStr, nil, nil, 0)
            }
        }
    }

    deinit {
        tinyasr_session_free(pointer)
    }

    func push(samples: [Float]) -> (committed: String, partial: String)? {
        guard !samples.isEmpty else { return nil }
        let jsonPtr: UnsafePointer<CChar>? = samples.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return nil }
            return tinyasr_session_push(pointer, base, buffer.count)
        }
        return applyEvents(from: jsonPtr)
    }

    func finish() -> String {
        let jsonPtr = tinyasr_session_finish(pointer)
        _ = applyEvents(from: jsonPtr)
        openWords.removeAll()
        tailWords.removeAll()
        return formatTinyASRWords(committedWords)
    }

    private func applyEvents(from cStr: UnsafePointer<CChar>?) -> (committed: String, partial: String)? {
        guard let cStr else { return nil }
        let jsonString = String(cString: cStr)
        guard let data = jsonString.data(using: .utf8),
              let events = try? decoder.decode([TinyASREvent].self, from: data),
              !events.isEmpty else {
            return nil
        }

        var didChange = false
        for event in events {
            switch event.type {
            case "commit":
                if let words = event.words, !words.isEmpty {
                    committedWords.append(contentsOf: words)
                    didChange = true
                }
            case "replace":
                if let words = event.words {
                    committedWords = words
                    didChange = true
                }
            case "partial":
                openWords = event.open ?? []
                tailWords = event.tail ?? []
                didChange = true
            default:
                continue
            }
        }

        guard didChange else { return nil }
        return (formatTinyASRWords(committedWords), formatTinyASRWords(openWords + tailWords))
    }
}

private final class TinyASRModelBox: @unchecked Sendable {
    let pointer: OpaquePointer

    init(asrPath: String, vadPath: String) throws {
        var errBuf = [CChar](repeating: 0, count: 512)
        guard let models = asrPath.withCString({ asrCStr in
            vadPath.withCString { vadCStr in
                tinyasr_load_file(asrCStr, vadCStr, &errBuf, errBuf.count)
            }
        }) else {
            let reason = String(cString: errBuf)
            throw NSError(
                domain: "app.ohid.avix.tinyasr",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: reason.isEmpty ? "خطا در بارگذاری مدل tinyasr" : reason]
            )
        }
        self.pointer = models
        tinyasr_set_threads(models, Self.preferredThreadCount())
    }

    deinit {
        tinyasr_free(pointer)
    }

    func makeSession(language: String = "fa", beam: UInt32 = 4, contextTitle: String? = nil) throws -> TinyASRSessionBox {
        try TinyASRSessionBox(models: pointer, language: language, beam: beam, contextTitle: contextTitle)
    }

    private static func preferredThreadCount() -> UInt32 {
        var perfCores: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &perfCores, &size, nil, 0) == 0, perfCores > 0 {
            return UInt32(min(max(perfCores, 1), 4))
        }
        return UInt32(min(max(ProcessInfo.processInfo.activeProcessorCount, 1), 2))
    }
}

@MainActor
final class TinyASREngine: ObservableObject {
    @Published var isModelLoaded = false
    @Published var isModelLoading = false
    @Published var isRecording = false
    @Published var isFinalizing = false
    @Published var readyToReturnToHostApp = false
    @Published var committedTranscript = ""
    @Published var partialTranscript = ""
    @Published var transcript = ""
    @Published var inputLevel: Float = 0
    @Published var statusMessage = "در حال بارگذاری مدل آفلاین فارسی..."
    @Published var history: [String] = []
    @Published var customReplacements: [String: String] = [:]

    // User preferences synced via App Group
    @Published var voiceCommandsEnabled: Bool = SharedConstants.defaultVoiceCommandsEnabled
    @Published var vibrationEnabled: Bool = SharedConstants.defaultVibrationEnabled
    @Published var vibrationIntensity: Int = SharedConstants.defaultVibrationIntensity
    @Published var autoCorrectEnabled: Bool = SharedConstants.defaultAutoCorrectEnabled
    @Published var doubleSpacePeriodEnabled: Bool = SharedConstants.defaultDoubleSpacePeriodEnabled
    @Published var soundClickEnabled: Bool = SharedConstants.defaultSoundClickEnabled
    @Published var learnedWordCount: Int = 0

    private let audioEngine = AVAudioEngine()
    private let bufferLock = NSLock()
    private var pendingSamples: [Float] = []
    private var totalSampleCount = 0
    private var smoothedLevel: Float = 0
    private let targetSampleRate: Double = 16_000
    /// Keep 0.7s leading silence so tinyasr does not drop the first word.
    private let leadingSilenceSamples = Int(16_000 * 0.7)
    /// Push audio in ~120ms batches to balance latency and CPU usage.
    private let livePushBatchSize = 1_920
    /// Smooth RMS+peak level cadence (~32ms).
    private let levelSmoothingAttack: Float = 0.55
    private let levelSmoothingDecay: Float = 0.18
    /// Unload model after 4 minutes of background inactivity.
    private let idleUnloadDelay: TimeInterval = 4 * 60

    private let asrQueue = DispatchQueue(label: "app.ohid.avix.asr", qos: .userInitiated)
    private var modelBox: TinyASRModelBox?
    private var activeSession: TinyASRSessionBox?
    private var activeSessionId: UInt64 = 0
    private var idleUnloadWorkItem: DispatchWorkItem?
    private var launchedFromKeyboard = false

    private static let openingPunct: Set<Character> = ["(", "«", "[", "{"]
    private static let closingPunct: Set<Character> = ["،", "؛", "؟", "!", ".", ":", ",", ";", "?", ")", "»", "]", "}"]

    init() {
        loadPersistedState()
        loadPersianModelIfAvailable()
    }

    func loadPersistedState() {
        guard let defaults = SharedConstants.sharedDefaults else { return }
        history = defaults.stringArray(forKey: SharedConstants.Keys.history) ?? []
        customReplacements = SharedConstants.customReplacements
        voiceCommandsEnabled = SharedConstants.voiceCommandsEnabled
        vibrationEnabled = SharedConstants.vibrationEnabled
        vibrationIntensity = SharedConstants.vibrationIntensity
        autoCorrectEnabled = SharedConstants.autoCorrectEnabled
        doubleSpacePeriodEnabled = SharedConstants.doubleSpacePeriodEnabled
        soundClickEnabled = SharedConstants.soundClickEnabled
        learnedWordCount = PersonalLmDatabase.shared.wordCount()
    }

    func updateVoiceCommandsEnabled(_ enabled: Bool) {
        voiceCommandsEnabled = enabled
        SharedConstants.voiceCommandsEnabled = enabled
    }

    func updateVibrationEnabled(_ enabled: Bool) {
        vibrationEnabled = enabled
        SharedConstants.vibrationEnabled = enabled
    }

    func updateVibrationIntensity(_ value: Int) {
        let clamped = min(max(value, 0), 100)
        vibrationIntensity = clamped
        SharedConstants.vibrationIntensity = clamped
    }

    func updateAutoCorrectEnabled(_ enabled: Bool) {
        autoCorrectEnabled = enabled
        SharedConstants.autoCorrectEnabled = enabled
    }

    func updateDoubleSpacePeriodEnabled(_ enabled: Bool) {
        doubleSpacePeriodEnabled = enabled
        SharedConstants.doubleSpacePeriodEnabled = enabled
    }

    func updateSoundClickEnabled(_ enabled: Bool) {
        soundClickEnabled = enabled
        SharedConstants.soundClickEnabled = enabled
    }

    func clearLearnedMemory() {
        PersonalLmDatabase.shared.clearAll()
        AvixLearnedMemory.clear()
        learnedWordCount = 0
    }

    func handleScenePhaseChange(_ phase: ScenePhase) {
        switch phase {
        case .active:
            cancelIdleUnload()
            loadPersistedState()
            if !isModelLoaded && !isModelLoading {
                loadPersianModelIfAvailable()
            }
        case .background:
            scheduleIdleUnload()
        default:
            break
        }
    }

    private func scheduleIdleUnload() {
        cancelIdleUnload()
        guard modelBox != nil else { return }
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isRecording, !self.isFinalizing else { return }
                self.modelBox = nil
                self.isModelLoaded = false
                self.statusMessage = "مدل برای صرفه‌جویی در حافظه آزاد شد؛ با ضبط بعدی دوباره بارگذاری می‌شود."
            }
        }
        idleUnloadWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + idleUnloadDelay, execute: work)
    }

    private func cancelIdleUnload() {
        idleUnloadWorkItem?.cancel()
        idleUnloadWorkItem = nil
    }

    func loadPersianModelIfAvailable() {
        cancelIdleUnload()
        guard !isModelLoaded, !isModelLoading else { return }
        guard let (asrPath, vadPath) = resolveModelPaths() else {
            isModelLoaded = false
            statusMessage = "فایل‌های fa.tzf یا silero_vad.onnx در باندل اپ پیدا نشدند."
            return
        }

        isModelLoading = true
        statusMessage = "در حال بارگذاری مدل آفلاین فارسی..."
        asrQueue.async { [weak self] in
            do {
                let loaded = try TinyASRModelBox(asrPath: asrPath, vadPath: vadPath)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.modelBox = loaded
                    self.isModelLoading = false
                    self.isModelLoaded = true
                    self.statusMessage = "مدل آفلاین فارسی آماده است (tinyasr v\(tinyasr_version()))"
                }
            } catch {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.modelBox = nil
                    self.isModelLoading = false
                    self.isModelLoaded = false
                    self.statusMessage = "خطا در بارگذاری مدل: \(error.localizedDescription)"
                }
            }
        }
    }

    private func resolveModelPaths() -> (asrPath: String, vadPath: String)? {
        if let asrURL = Bundle.main.url(forResource: "fa", withExtension: "tzf"),
           let vadURL = Bundle.main.url(forResource: "silero_vad", withExtension: "onnx") {
            return (asrURL.path, vadURL.path)
        }
        if let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            let modelsDir = docs.appendingPathComponent("Models", isDirectory: true)
            let asrURL = modelsDir.appendingPathComponent("fa.tzf")
            let vadURL = modelsDir.appendingPathComponent("silero_vad.onnx")
            if FileManager.default.fileExists(atPath: asrURL.path),
               FileManager.default.fileExists(atPath: vadURL.path) {
                return (asrURL.path, vadURL.path)
            }
        }
        return nil
    }

    func startRecording(fromKeyboard: Bool = false) async {
        guard !isRecording, !isFinalizing else { return }
        cancelIdleUnload()
        launchedFromKeyboard = fromKeyboard

        if !isModelLoaded {
            if !isModelLoading {
                loadPersianModelIfAvailable()
            }
            statusMessage = "در حال آماده‌سازی مدل فارسی..."
            for _ in 0..<80 {
                if isModelLoaded { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }

        let granted = await requestMicrophonePermission()
        guard granted else {
            statusMessage = "دسترسی میکروفون داده نشده است."
            return
        }

        guard let box = modelBox else {
            statusMessage = "مدل آفلاین هنوز بارگذاری نشده است."
            return
        }

        let contextBiasWords = customReplacements.values
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        do {
            let sessionObj = try await withCheckedThrowingContinuation { continuation in
                asrQueue.async {
                    do {
                        let s = try box.makeSession(
                            language: "fa",
                            beam: 4,
                            contextTitle: contextBiasWords.isEmpty ? nil : contextBiasWords
                        )
                        let silence = Array(repeating: Float(0), count: self.leadingSilenceSamples)
                        _ = s.push(samples: silence)
                        continuation.resume(returning: s)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }

            activeSessionId &+= 1
            let thisSessionId = activeSessionId
            activeSession = sessionObj

            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .default, options: [])
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            audioEngine.stop()
            audioEngine.reset()

            bufferLock.lock()
            pendingSamples.removeAll(keepingCapacity: true)
            totalSampleCount = leadingSilenceSamples
            smoothedLevel = 0
            bufferLock.unlock()

            committedTranscript = ""
            partialTranscript = ""
            transcript = ""
            inputLevel = 0
            readyToReturnToHostApp = false

            let inputNode = audioEngine.inputNode
            let inputFormat = inputNode.outputFormat(forBus: 0)
            guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
                activeSession = nil
                statusMessage = "ورودی میکروفون آماده نیست."
                return
            }

            let srcRate = inputFormat.sampleRate
            let dstRate = targetSampleRate
            let currentSessionBox = sessionObj

            inputNode.removeTap(onBus: 0)
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
                guard let self else { return }
                let inFrames = Int(buffer.frameLength)
                guard inFrames > 0, let channels = buffer.floatChannelData else { return }
                let chCount = Int(buffer.format.channelCount)
                let actualRate = buffer.format.sampleRate > 0 ? buffer.format.sampleRate : srcRate

                var mono = [Float](repeating: 0, count: inFrames)
                if chCount == 1 {
                    let src = channels[0]
                    for i in 0..<inFrames { mono[i] = src[i] }
                } else {
                    let inv = 1.0 / Float(chCount)
                    for c in 0..<chCount {
                        let src = channels[c]
                        for i in 0..<inFrames { mono[i] += src[i] * inv }
                    }
                }

                let chunk: [Float]
                if abs(actualRate - dstRate) < 1.0 {
                    chunk = mono
                } else {
                    let step = actualRate / dstRate
                    let outCount = max(1, Int(Double(inFrames) / step))
                    var out = [Float](repeating: 0, count: outCount)
                    for i in 0..<outCount {
                        let pos = Double(i) * step
                        let idx = Int(pos)
                        let frac = Float(pos - Double(idx))
                        if idx + 1 < inFrames {
                            out[i] = mono[idx] + (mono[idx + 1] - mono[idx]) * frac
                        } else if idx < inFrames {
                            out[i] = mono[idx]
                        }
                    }
                    chunk = out
                }

                // RMS + peak smoothing (fast attack, smooth decay) for lively voice halos
                var peak: Float = 0
                var sumSq: Float = 0
                for sample in chunk {
                    let absVal = abs(sample)
                    if absVal > peak { peak = absVal }
                    sumSq += sample * sample
                }
                let rms = sqrt(sumSq / Float(max(chunk.count, 1)))
                let rawLevel = min(max(rms * 5.0, peak * 2.2), 1.0)

                var batchToPush: [Float]?
                var levelOut: Float = 0
                self.bufferLock.lock()
                let alpha = rawLevel > self.smoothedLevel ? self.levelSmoothingAttack : self.levelSmoothingDecay
                self.smoothedLevel += (rawLevel - self.smoothedLevel) * alpha
                levelOut = self.smoothedLevel
                self.pendingSamples.append(contentsOf: chunk)
                self.totalSampleCount += chunk.count
                if self.pendingSamples.count >= self.livePushBatchSize {
                    batchToPush = self.pendingSamples
                    self.pendingSamples.removeAll(keepingCapacity: true)
                }
                self.bufferLock.unlock()

                Task { @MainActor [weak self] in
                    guard let self, self.isRecording, self.activeSessionId == thisSessionId else { return }
                    self.inputLevel = levelOut
                }

                if let batch = batchToPush {
                    self.asrQueue.async { [weak self] in
                        guard let self else { return }
                        if let snapshot = currentSessionBox.push(samples: batch) {
                            Task { @MainActor [weak self] in
                                guard let self, self.isRecording, self.activeSessionId == thisSessionId else { return }
                                self.applyLiveSnapshot(committed: snapshot.committed, partial: snapshot.partial)
                            }
                        }
                    }
                }
            }

            audioEngine.prepare()
            try audioEngine.start()
            isRecording = true
            SharedConstants.sharedDefaults?.set(true, forKey: SharedConstants.Keys.isRecording)
            statusMessage = "در حال گوش دادن زنده... (فارسی)"
        } catch {
            activeSession = nil
            statusMessage = "خطا در شروع ضبط: \(error.localizedDescription)"
        }
    }

    func stopAndFinalize() async {
        guard isRecording else { return }
        // Bump sessionId immediately so any queued live snapshots are ignored.
        activeSessionId &+= 1
        audioEngine.inputNode.removeTap(onBus: 0)
        audioEngine.stop()
        isRecording = false
        inputLevel = 0
        isFinalizing = true
        SharedConstants.sharedDefaults?.set(false, forKey: SharedConstants.Keys.isRecording)

        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)

        bufferLock.lock()
        let remainingSamples = pendingSamples
        pendingSamples.removeAll(keepingCapacity: false)
        let durationSec = Double(totalSampleCount) / targetSampleRate
        bufferLock.unlock()

        guard let sessionObj = activeSession else {
            isFinalizing = false
            statusMessage = "جلسه ضبط فعالی پیدا نشد."
            return
        }
        activeSession = nil

        statusMessage = String(format: "در حال نهایی‌سازی %.1f ثانیه صدا (beam=4)...", durationSec)

        let rawFinal: String = await withCheckedContinuation { continuation in
            asrQueue.async {
                if !remainingSamples.isEmpty {
                    _ = sessionObj.push(samples: remainingSamples)
                }
                continuation.resume(returning: sessionObj.finish())
            }
        }

        let cleaned = PersianTextNormalizer.normalize(
            rawFinal,
            customReplacements: customReplacements,
            applyVoiceCommands: voiceCommandsEnabled
        )
        committedTranscript = cleaned
        partialTranscript = ""
        transcript = cleaned
        isFinalizing = false

        if !cleaned.isEmpty {
            let fromKeyboard = launchedFromKeyboard
            launchedFromKeyboard = false
            saveForKeyboard(cleaned, addToHistory: true, autoInsert: fromKeyboard)
            UIPasteboard.general.string = cleaned
            PersonalLmDatabase.shared.recordMultiWord(phrase: cleaned)
            PersonalLmDatabase.shared.flush()
            learnedWordCount = PersonalLmDatabase.shared.wordCount()

            if fromKeyboard {
                readyToReturnToHostApp = true
                statusMessage = "متن آماده است و خودکار در اپ قبلی درج می‌شود."
            } else {
                readyToReturnToHostApp = false
                statusMessage = "متن نهایی آماده است و برای کیبورد آویکس ذخیره شد."
            }
        } else {
            launchedFromKeyboard = false
            statusMessage = "گفتار فارسی قابل تشخیصی در صدا پیدا نشد."
        }
    }

    func cancelRecording() {
        activeSessionId &+= 1
        guard isRecording || activeSession != nil else { return }
        audioEngine.inputNode.removeTap(onBus: 0)
        audioEngine.stop()
        isRecording = false
        isFinalizing = false
        inputLevel = 0
        launchedFromKeyboard = false
        readyToReturnToHostApp = false
        activeSession = nil
        partialTranscript = ""
        committedTranscript = ""
        transcript = ""
        SharedConstants.sharedDefaults?.set(false, forKey: SharedConstants.Keys.isRecording)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)

        bufferLock.lock()
        pendingSamples.removeAll(keepingCapacity: false)
        bufferLock.unlock()

        statusMessage = "ضبط لغو شد."
    }

    private func applyLiveSnapshot(committed: String, partial: String) {
        let normalizedCommitted = PersianTextNormalizer.normalize(
            committed,
            customReplacements: customReplacements,
            applyVoiceCommands: voiceCommandsEnabled,
            preserveBoundaryNewlines: true
        )
        let normalizedPartial = PersianTextNormalizer.normalize(
            partial,
            customReplacements: customReplacements,
            applyVoiceCommands: voiceCommandsEnabled,
            preserveBoundaryNewlines: true
        )

        committedTranscript = normalizedCommitted
        partialTranscript = normalizedPartial
        transcript = Self.joinTranscriptSegments(committed: normalizedCommitted, partial: normalizedPartial)
    }

    static func joinTranscriptSegments(committed: String, partial: String) -> String {
        if committed.isEmpty { return partial }
        if partial.isEmpty { return committed }
        guard let last = committed.last, let first = partial.first else {
            return committed + partial
        }
        let needsSpace = !last.isWhitespace && !openingPunct.contains(last)
            && !first.isWhitespace && !closingPunct.contains(first)
        return needsSpace ? "\(committed) \(partial)" : "\(committed)\(partial)"
    }

    func saveForKeyboard(_ text: String, addToHistory: Bool = true, autoInsert: Bool = false) {
        guard let defaults = SharedConstants.sharedDefaults else { return }
        let normalized = PersianTextNormalizer.normalize(
            text,
            customReplacements: customReplacements,
            applyVoiceCommands: voiceCommandsEnabled
        )
        guard !normalized.isEmpty else { return }

        defaults.set(normalized, forKey: SharedConstants.Keys.pendingTranscript)
        defaults.set(normalized, forKey: SharedConstants.Keys.lastTranscript)
        defaults.set(autoInsert, forKey: SharedConstants.Keys.autoInsertPending)
        defaults.set(Date().timeIntervalSince1970, forKey: SharedConstants.Keys.updatedAt)

        if addToHistory {
            var updatedHistory = history
            updatedHistory.removeAll { $0 == normalized }
            updatedHistory.insert(normalized, at: 0)
            if updatedHistory.count > SharedConstants.maxHistory {
                updatedHistory = Array(updatedHistory.prefix(SharedConstants.maxHistory))
            }
            history = updatedHistory
            defaults.set(updatedHistory, forKey: SharedConstants.Keys.history)
        }
        defaults.synchronize()
    }

    func deleteHistoryItem(at index: Int) {
        guard history.indices.contains(index) else { return }
        history.remove(at: index)
        SharedConstants.sharedDefaults?.set(history, forKey: SharedConstants.Keys.history)
        SharedConstants.sharedDefaults?.synchronize()
    }

    func clearHistory() {
        history.removeAll()
        SharedConstants.sharedDefaults?.removeObject(forKey: SharedConstants.Keys.history)
        SharedConstants.sharedDefaults?.synchronize()
    }

    func setReplacement(wrong: String, right: String) {
        let key = wrong.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = right.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !value.isEmpty else { return }
        customReplacements[key] = value
        SharedConstants.customReplacements = customReplacements
        SharedConstants.sharedDefaults?.synchronize()
    }

    func removeReplacement(wrong: String) {
        customReplacements.removeValue(forKey: wrong)
        SharedConstants.customReplacements = customReplacements
        SharedConstants.sharedDefaults?.synchronize()
    }

    private func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }
}
