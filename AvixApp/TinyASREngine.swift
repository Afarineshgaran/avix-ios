import Foundation
import AVFoundation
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

    /// Feeds PCM samples (16kHz mono Float32) and returns (committed, partial) text snapshots.
    func push(samples: [Float]) -> (committed: String, partial: String)? {
        guard !samples.isEmpty else { return nil }
        let jsonPtr: UnsafePointer<CChar>? = samples.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return nil }
            return tinyasr_session_push(pointer, base, buffer.count)
        }
        return applyEvents(from: jsonPtr)
    }

    /// Finishes the session, runs final full-context re-decode (beam=4), and clears partial words.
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
            case "eou":
                continue
            default:
                continue
            }
        }

        guard didChange else { return nil }
        let committedText = formatTinyASRWords(committedWords)
        let partialText = formatTinyASRWords(openWords + tailWords)
        return (committedText, partialText)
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

    private let audioEngine = AVAudioEngine()
    private let bufferLock = NSLock()
    private var pendingSamples: [Float] = []
    private var totalSampleCount = 0
    private let targetSampleRate: Double = 16_000
    /// Keep 0.7s leading silence so tinyasr does not drop the first word.
    private let leadingSilenceSamples = Int(16_000 * 0.7)
    /// Push audio in ~120ms batches to balance latency and CPU usage.
    private let livePushBatchSize = 1_920

    private let asrQueue = DispatchQueue(label: "app.ohid.avix.asr", qos: .userInitiated)
    private var modelBox: TinyASRModelBox?
    private var activeSession: TinyASRSessionBox?
    private var launchedFromKeyboard = false

    init() {
        loadPersistedState()
        loadPersianModelIfAvailable()
    }

    private func loadPersistedState() {
        guard let defaults = SharedConstants.sharedDefaults else { return }
        history = defaults.stringArray(forKey: SharedConstants.Keys.history) ?? []
        if let dict = defaults.dictionary(forKey: SharedConstants.Keys.customReplacements) as? [String: String] {
            customReplacements = dict
        }
    }

    private func loadPersianModelIfAvailable() {
        guard let (asrPath, vadPath) = resolveModelPaths() else {
            isModelLoaded = false
            statusMessage = "فایل‌های fa.tzf یا silero_vad.onnx در باندل اپ پیدا نشدند."
            return
        }

        asrQueue.async { [weak self] in
            do {
                let loaded = try TinyASRModelBox(asrPath: asrPath, vadPath: vadPath)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.modelBox = loaded
                    self.isModelLoaded = true
                    self.statusMessage = "مدل آفلاین فارسی آماده است (tinyasr v\(tinyasr_version()))"
                }
            } catch {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.modelBox = nil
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
        launchedFromKeyboard = fromKeyboard

        // If cold-launched via avix://dictate, wait briefly for model to finish loading.
        if !isModelLoaded {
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
            activeSession = sessionObj

            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .default, options: [])
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            audioEngine.stop()
            audioEngine.reset()

            bufferLock.lock()
            pendingSamples.removeAll(keepingCapacity: true)
            totalSampleCount = leadingSilenceSamples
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
                statusMessage = "ورودی میکروفون آماده نیست (sr=\(inputFormat.sampleRate), ch=\(inputFormat.channelCount))."
                return
            }

            let srcRate = inputFormat.sampleRate
            let dstRate = targetSampleRate
            let currentSessionBox = sessionObj

            inputNode.removeTap(onBus: 0)
            // Pass nil format so iOS always uses the hardware's native bus format without throwing mismatch errors.
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
                guard let self else { return }
                let inFrames = Int(buffer.frameLength)
                guard inFrames > 0, let channels = buffer.floatChannelData else { return }
                let chCount = Int(buffer.format.channelCount)
                let actualRate = buffer.format.sampleRate > 0 ? buffer.format.sampleRate : srcRate

                // Downmix to mono Float32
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

                // Linear resample to 16 kHz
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

                var peak: Float = 0
                for sample in chunk {
                    let absVal = abs(sample)
                    if absVal > peak { peak = absVal }
                }

                var batchToPush: [Float]?
                self.bufferLock.lock()
                self.pendingSamples.append(contentsOf: chunk)
                self.totalSampleCount += chunk.count
                if self.pendingSamples.count >= self.livePushBatchSize {
                    batchToPush = self.pendingSamples
                    self.pendingSamples.removeAll(keepingCapacity: true)
                }
                self.bufferLock.unlock()

                if let batch = batchToPush {
                    Task { @MainActor [weak self] in
                        guard let self, self.isRecording else { return }
                        self.inputLevel = min(peak * 6, 1.0)
                    }
                    self.asrQueue.async { [weak self] in
                        if let snapshot = currentSessionBox.push(samples: batch) {
                            Task { @MainActor [weak self] in
                                guard let self, self.isRecording else { return }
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
                let finalText = sessionObj.finish()
                continuation.resume(returning: finalText)
            }
        }

        let cleaned = PersianTextNormalizer.normalize(rawFinal, customReplacements: customReplacements)
        committedTranscript = cleaned
        partialTranscript = ""
        transcript = cleaned
        isFinalizing = false

        if !cleaned.isEmpty {
            let fromKeyboard = launchedFromKeyboard
            launchedFromKeyboard = false
            saveForKeyboard(cleaned, addToHistory: true, autoInsert: fromKeyboard)
            UIPasteboard.general.string = cleaned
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

    private func applyLiveSnapshot(committed: String, partial: String) {
        let normalizedCommitted = PersianTextNormalizer.normalize(committed, customReplacements: customReplacements)
        let normalizedPartial = PersianTextNormalizer.normalize(partial, customReplacements: customReplacements)

        committedTranscript = normalizedCommitted
        partialTranscript = normalizedPartial

        if normalizedCommitted.isEmpty {
            transcript = normalizedPartial
        } else if normalizedPartial.isEmpty {
            transcript = normalizedCommitted
        } else {
            transcript = "\(normalizedCommitted) \(normalizedPartial)"
        }
    }

    func saveForKeyboard(_ text: String, addToHistory: Bool = true, autoInsert: Bool = false) {
        guard let defaults = SharedConstants.sharedDefaults else { return }
        let normalized = PersianTextNormalizer.normalize(text, customReplacements: customReplacements)
        guard !normalized.isEmpty else { return }

        defaults.set(normalized, forKey: SharedConstants.Keys.pendingTranscript)
        defaults.set(normalized, forKey: SharedConstants.Keys.lastTranscript)
        defaults.set(autoInsert, forKey: SharedConstants.Keys.autoInsertPending)
        defaults.set(Date().timeIntervalSince1970, forKey: SharedConstants.Keys.updatedAt)

        if addToHistory {
            var updatedHistory = history
            updatedHistory.removeAll { $0 == normalized }
            updatedHistory.insert(normalized, at: 0)
            if updatedHistory.count > 30 {
                updatedHistory = Array(updatedHistory.prefix(30))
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
        SharedConstants.sharedDefaults?.set(customReplacements, forKey: SharedConstants.Keys.customReplacements)
        SharedConstants.sharedDefaults?.synchronize()
    }

    func removeReplacement(wrong: String) {
        customReplacements.removeValue(forKey: wrong)
        SharedConstants.sharedDefaults?.set(customReplacements, forKey: SharedConstants.Keys.customReplacements)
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
