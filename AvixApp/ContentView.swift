import SwiftUI
import UIKit

struct ContentView: View {
    @ObservedObject var engine: TinyASREngine
    @Binding var shouldStartDictation: Bool
    @Binding var shouldOpenSettings: Bool

    @State private var showSetupSheet = false
    @State private var showHistorySheet = false
    @State private var showDictionarySheet = false
    @State private var showSettingsSheet = false
    @State private var didCopy = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                // Status Card
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: engine.isModelLoaded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(engine.isModelLoaded ? .green : .orange)
                        Text(engine.isModelLoaded ? "مدل آفلاین فارسی آویکس آماده است" : "در حال آماده‌سازی مدل آفلاین...")
                            .font(AvixFont.swiftUIFont(size: 15, weight: .semibold))
                    }
                    Text(engine.statusMessage)
                        .font(AvixFont.swiftUIFont(size: 12, weight: .regular))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 14))

                // Transcript Preview (Live committed + partial)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("متن تبدیل‌شده:")
                            .font(AvixFont.swiftUIFont(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if engine.isRecording {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(Color.red)
                                    .frame(width: 8, height: 8)
                                Text("زنده")
                                    .font(AvixFont.swiftUIFont(size: 11, weight: .semibold))
                                    .foregroundStyle(.red)
                            }
                        } else if engine.isFinalizing {
                            ProgressView()
                                .scaleEffect(0.75)
                        }
                    }

                    ScrollViewReader { proxy in
                        ScrollView {
                            Group {
                                if engine.committedTranscript.isEmpty && engine.partialTranscript.isEmpty {
                                    Text(engine.isRecording ? "در حال شنیدن... شروع به صحبت کنید" : "دکمه میکروفون را بزنید و فارسی صحبت کنید...")
                                        .foregroundStyle(.tertiary)
                                } else {
                                    liveTranscriptText
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .id("transcript-bottom")
                        }
                        .frame(minHeight: 130, maxHeight: 240)
                        .onChange(of: engine.transcript) { _ in
                            withAnimation(.easeOut(duration: 0.15)) {
                                proxy.scrollTo("transcript-bottom", anchor: .bottom)
                            }
                        }
                    }
                }
                .padding()
                .background(Color(.systemBackground))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(engine.isRecording ? Color.red.opacity(0.6) : Color(.separator), lineWidth: engine.isRecording ? 1.5 : 1)
                )

                // Return-to-host-app banner after keyboard-initiated dictation
                if engine.readyToReturnToHostApp && !engine.isRecording && !engine.isFinalizing {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.uturn.backward.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("متن آماده و کپی شد")
                                .font(AvixFont.swiftUIFont(size: 15, weight: .semibold))
                            Text("از دکمه بازگشت بالای صفحه به اپ قبلی بروید تا خودکار درج شود.")
                                .font(AvixFont.swiftUIFont(size: 12, weight: .regular))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .background(Color.green.opacity(0.12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Color.green.opacity(0.35), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }

                // Copy & Send to Keyboard
                if !engine.transcript.isEmpty && !engine.isRecording && !engine.isFinalizing {
                    HStack(spacing: 10) {
                        Button {
                            UIPasteboard.general.string = engine.transcript
                            didCopy = true
                            Task {
                                try? await Task.sleep(nanoseconds: 1_500_000_000)
                                didCopy = false
                            }
                        } label: {
                            Label(didCopy ? "کپی شد" : "کپی متن", systemImage: didCopy ? "checkmark" : "doc.on.doc")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)

                        Button {
                            engine.saveForKeyboard(engine.transcript, addToHistory: false)
                        } label: {
                            Label("ارسال به کیبورد", systemImage: "keyboard")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }

                Spacer(minLength: 8)

                // Lively circular mic button with dual audio-reactive pulsing halos
                HStack(spacing: 28) {
                    if engine.isRecording {
                        Button(role: .destructive) {
                            engine.cancelRecording()
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 18, weight: .semibold))
                                    .frame(width: 48, height: 48)
                                    .background(Color(.secondarySystemBackground))
                                    .clipShape(Circle())
                                Text("لغو")
                                    .font(AvixFont.swiftUIFont(size: 12, weight: .medium))
                            }
                        }
                        .transition(.scale.combined(with: .opacity))
                    }

                    CircularMicButton(
                        isRecording: engine.isRecording,
                        isFinalizing: engine.isFinalizing,
                        isEnabled: engine.isModelLoaded && !engine.isFinalizing,
                        level: CGFloat(engine.inputLevel)
                    ) {
                        Task {
                            if engine.isRecording {
                                await engine.stopAndFinalize()
                            } else {
                                await engine.startRecording()
                            }
                        }
                    }
                }
                .animation(.spring(response: 0.28, dampingFraction: 0.78), value: engine.isRecording)
                .padding(.vertical, 12)

                Text(engine.isRecording ? "برای توقف و اصلاح نهایی دوباره ضربه بزنید" : (engine.isFinalizing ? "در حال اصلاح نهایی..." : "برای شروع ضبط فارسی ضربه بزنید"))
                    .font(AvixFont.swiftUIFont(size: 12, weight: .regular))
                    .foregroundStyle(.secondary)

                Spacer(minLength: 4)

                // Setup Guide Hint
                Button {
                    showSetupSheet = true
                } label: {
                    Label("راهنمای فعال‌سازی و درباره آویکس", systemImage: "questionmark.circle")
                        .font(AvixFont.swiftUIFont(size: 13, weight: .medium))
                }
            }
            .padding()
            .navigationTitle("آویکس | Avix")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 12) {
                        Button {
                            showHistorySheet = true
                        } label: {
                            Image(systemName: "clock.arrow.circlepath")
                        }
                        .accessibilityLabel("تاریخچه")

                        Button {
                            showDictionarySheet = true
                        } label: {
                            Image(systemName: "text.book.closed")
                        }
                        .accessibilityLabel("دیکشنری اختصاصی")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSettingsSheet = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("تنظیمات")
                }
            }
            .sheet(isPresented: $showSetupSheet) {
                SetupGuideView()
            }
            .sheet(isPresented: $showHistorySheet) {
                HistoryView(engine: engine)
            }
            .sheet(isPresented: $showDictionarySheet) {
                DictionaryView(engine: engine)
            }
            .sheet(isPresented: $showSettingsSheet) {
                SettingsView(engine: engine)
            }
            .onAppear {
                handlePendingDeepLinks()
            }
            .onChange(of: shouldStartDictation) { _ in
                handlePendingDeepLinks()
            }
            .onChange(of: shouldOpenSettings) { _ in
                handlePendingDeepLinks()
            }
        }
    }

    private func handlePendingDeepLinks() {
        if shouldOpenSettings {
            shouldOpenSettings = false
            showSettingsSheet = true
        }
        if shouldStartDictation {
            shouldStartDictation = false
            Task {
                try? await Task.sleep(nanoseconds: 350_000_000)
                if !engine.isRecording {
                    await engine.startRecording(fromKeyboard: true)
                }
            }
        }
    }

    private var liveTranscriptText: Text {
        let committed = engine.committedTranscript
        let partial = engine.partialTranscript

        if committed.isEmpty {
            return Text(partial).foregroundColor(.secondary)
        } else if partial.isEmpty {
            return Text(committed).foregroundColor(.primary)
        } else {
            let joined = TinyASREngine.joinTranscriptSegments(committed: committed, partial: partial)
            let suffixLen = partial.count
            if joined.count >= suffixLen {
                let splitIdx = joined.index(joined.endIndex, offsetBy: -suffixLen)
                let head = String(joined[..<splitIdx])
                let tail = String(joined[splitIdx...])
                return Text(head).foregroundColor(.primary) + Text(tail).foregroundColor(.secondary)
            }
            return Text(committed).foregroundColor(.primary) + Text(" ") + Text(partial).foregroundColor(.secondary)
        }
    }
}

private struct CircularMicButton: View {
    let isRecording: Bool
    let isFinalizing: Bool
    let isEnabled: Bool
    let level: CGFloat
    let action: () -> Void

    var body: some View {
        let baseColor: Color = isRecording ? .red : .accentColor
        let outerScale: CGFloat = isRecording ? (1.0 + level * 0.72) : 1.0
        let innerScale: CGFloat = isRecording ? (1.0 + level * 0.42) : 1.0
        let buttonScale: CGFloat = isRecording ? (1.0 + level * 0.08) : 1.0

        Button(action: action) {
            ZStack {
                Circle()
                    .fill(baseColor.opacity(isRecording ? 0.16 : 0))
                    .frame(width: 96, height: 96)
                    .scaleEffect(outerScale)

                Circle()
                    .fill(baseColor.opacity(isRecording ? 0.28 : 0))
                    .frame(width: 86, height: 86)
                    .scaleEffect(innerScale)

                Circle()
                    .fill(isEnabled ? baseColor : Color.gray.opacity(0.4))
                    .frame(width: 78, height: 78)
                    .scaleEffect(buttonScale)
                    .shadow(color: baseColor.opacity(isRecording ? 0.4 : 0.25), radius: 10, y: 4)

                if isFinalizing {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                } else {
                    Image(systemName: isRecording ? "stop.fill" : "mic.fill")
                        .font(.system(size: isRecording ? 26 : 30, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .animation(.easeOut(duration: 0.08), value: level)
            .animation(.easeInOut(duration: 0.2), value: isRecording)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(isRecording ? "توقف ضبط" : "شروع ضبط")
    }
}

private struct SettingsView: View {
    @ObservedObject var engine: TinyASREngine
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    settingsCard(title: "صدا و دستورهای صوتی") {
                        Toggle(isOn: Binding(
                            get: { engine.voiceCommandsEnabled },
                            set: { engine.updateVoiceCommandsEnabled($0) }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("دستورهای صوتی فارسی")
                                    .font(AvixFont.swiftUIFont(size: 15, weight: .medium))
                                Text("تبدیل «نقطه»، «ویرگول»، «خط جدید» و… به علائم واقعی")
                                    .font(AvixFont.swiftUIFont(size: 12, weight: .regular))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    settingsCard(title: "کیبورد و ویبره") {
                        Toggle(isOn: Binding(
                            get: { engine.vibrationEnabled },
                            set: { engine.updateVibrationEnabled($0) }
                        )) {
                            Text("ویبره هنگام لمس کلیدها")
                                .font(AvixFont.swiftUIFont(size: 15, weight: .medium))
                        }

                        if engine.vibrationEnabled {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("شدت ویبره")
                                        .font(AvixFont.swiftUIFont(size: 13, weight: .regular))
                                    Spacer()
                                    Text("\(engine.vibrationIntensity)%")
                                        .font(AvixFont.swiftUIFont(size: 13, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                }
                                Slider(
                                    value: Binding(
                                        get: { Double(engine.vibrationIntensity) },
                                        set: { engine.updateVibrationIntensity(Int($0)) }
                                    ),
                                    in: 0...100,
                                    step: 5
                                )
                            }
                        }

                        Divider()

                        Toggle(isOn: Binding(
                            get: { engine.autoCorrectEnabled },
                            set: { engine.updateAutoCorrectEnabled($0) }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("اصلاح خودکار هنگام زدن فاصله")
                                    .font(AvixFont.swiftUIFont(size: 15, weight: .medium))
                                Text("پیش‌فرض خاموش؛ با یک Backspace برمی‌گردد.")
                                    .font(AvixFont.swiftUIFont(size: 12, weight: .regular))
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Divider()

                        Toggle(isOn: Binding(
                            get: { engine.soundClickEnabled },
                            set: { engine.updateSoundClickEnabled($0) }
                        )) {
                            Text("صدای کلیک کلیدها")
                                .font(AvixFont.swiftUIFont(size: 15, weight: .medium))
                        }

                        Divider()

                        Toggle(isOn: Binding(
                            get: { engine.doubleSpacePeriodEnabled },
                            set: { engine.updateDoubleSpacePeriodEnabled($0) }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("نقطه با دوبار زدن فاصله")
                                    .font(AvixFont.swiftUIFont(size: 15, weight: .medium))
                                Text("دوبار تپ سریع روی Space بعد از کلمه، «. » درج می‌کند.")
                                    .font(AvixFont.swiftUIFont(size: 12, weight: .regular))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    settingsCard(title: "حافظه یادگیری شخصی") {
                        HStack {
                            Text("تعداد واژه‌های یادگرفته‌شده")
                                .font(AvixFont.swiftUIFont(size: 15, weight: .medium))
                            Spacer()
                            Text("\(engine.learnedWordCount)")
                                .font(AvixFont.swiftUIFont(size: 14, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }

                        if engine.learnedWordCount > 0 {
                            Button(role: .destructive) {
                                engine.clearLearnedMemory()
                            } label: {
                                Label("پاک کردن حافظه یادگیری", systemImage: "trash")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("تنظیمات")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("بستن") { dismiss() }
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
        .font(AvixFont.swiftUIFont(size: 15, weight: .regular))
    }

    @ViewBuilder
    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(AvixFont.swiftUIFont(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)

            VStack(alignment: .leading, spacing: 12) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }
}

private struct HistoryView: View {
    @ObservedObject var engine: TinyASREngine
    @Environment(\.dismiss) private var dismiss
    @State private var copiedIndex: Int?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if engine.history.isEmpty {
                        Text("هنوز متنی در تاریخچه ذخیره نشده است.")
                            .font(AvixFont.swiftUIFont(size: 14, weight: .regular))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 40)
                    } else {
                        ForEach(Array(engine.history.enumerated()), id: \.offset) { index, item in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(item)
                                    .font(AvixFont.swiftUIFont(size: 14, weight: .regular))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)

                                HStack(spacing: 12) {
                                    Button {
                                        UIPasteboard.general.string = item
                                        copiedIndex = index
                                    } label: {
                                        Label(copiedIndex == index ? "کپی شد" : "کپی", systemImage: copiedIndex == index ? "checkmark" : "doc.on.doc")
                                            .font(AvixFont.swiftUIFont(size: 12, weight: .medium))
                                    }

                                    Button {
                                        engine.saveForKeyboard(item, addToHistory: false)
                                        dismiss()
                                    } label: {
                                        Label("درج در کیبورد", systemImage: "keyboard")
                                            .font(AvixFont.swiftUIFont(size: 12, weight: .medium))
                                    }

                                    Spacer()

                                    Button(role: .destructive) {
                                        engine.deleteHistoryItem(at: index)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.caption)
                                    }
                                }
                            }
                            .padding()
                            .background(Color(.secondarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("تاریخچه")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !engine.history.isEmpty {
                        Button("پاک کردن همه", role: .destructive) {
                            engine.clearHistory()
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("بستن") { dismiss() }
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
        .font(AvixFont.swiftUIFont(size: 15, weight: .regular))
    }
}

private struct DictionaryView: View {
    @ObservedObject var engine: TinyASREngine
    @Environment(\.dismiss) private var dismiss
    @State private var wrongWord = ""
    @State private var rightWord = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("افزودن اصلاح خودکار")
                            .font(AvixFont.swiftUIFont(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)

                        TextField("کلمه اشتباه (مثلاً: اویکس)", text: $wrongWord)
                            .textFieldStyle(.roundedBorder)
                        TextField("کلمه درست (مثلاً: آویکس)", text: $rightWord)
                            .textFieldStyle(.roundedBorder)

                        Button {
                            engine.setReplacement(wrong: wrongWord, right: rightWord)
                            wrongWord = ""
                            rightWord = ""
                        } label: {
                            Label("افزودن به دیکشنری", systemImage: "plus.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(wrongWord.trimmingCharacters(in: .whitespaces).isEmpty || rightWord.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .padding()
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    let entries = engine.customReplacements.sorted { $0.key < $1.key }
                    if !entries.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("واژه‌های ثبت‌شده")
                                .font(AvixFont.swiftUIFont(size: 13, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)

                            VStack(spacing: 0) {
                                ForEach(Array(entries.enumerated()), id: \.element.key) { idx, entry in
                                    HStack {
                                        Text("\(entry.key)  ←  \(entry.value)")
                                            .font(AvixFont.swiftUIFont(size: 14, weight: .regular))
                                        Spacer()
                                        Button(role: .destructive) {
                                            engine.removeReplacement(wrong: entry.key)
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.caption)
                                        }
                                    }
                                    .padding()
                                    if idx < entries.count - 1 {
                                        Divider().padding(.horizontal)
                                    }
                                }
                            }
                            .background(Color(.secondarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                    } else {
                        Text("کلماتی که اینجا اضافه کنید هم بعد از تبدیل متن اصلاح می‌شوند و هم به‌عنوان زمینه به tinyasr داده می‌شوند.")
                            .font(AvixFont.swiftUIFont(size: 12, weight: .regular))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("دیکشنری اختصاصی")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("بستن") { dismiss() }
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
        .font(AvixFont.swiftUIFont(size: 15, weight: .regular))
    }
}

private struct SetupGuideView: View {
    @Environment(\.dismiss) private var dismiss

    private var appVersionLabel: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        return "v\(version)"
    }

    private var bugReportURL: URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = SharedConstants.supportEmail
        let body = """
        لطفاً مشکل مشاهده‌شده را شرح دهید:

        ---
        Version: \(appVersionLabel)
        iOS: \(UIDevice.current.systemVersion)
        Device: \(UIDevice.current.model)
        """
        components.queryItems = [
            URLQueryItem(name: "subject", value: "گزارش مشکل در Avix \(appVersionLabel)"),
            URLQueryItem(name: "body", value: body)
        ]
        return components.url
    }

    private var supportMailURL: URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = SharedConstants.supportEmail
        components.queryItems = [
            URLQueryItem(name: "subject", value: "پشتیبانی Avix \(appVersionLabel)")
        ]
        return components.url
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    guideSection(title: "مراحل فعال‌سازی کیبورد آویکس") {
                        Text("۱. به Settings → General → Keyboard → Keyboards بروید.")
                        Divider()
                        Text("۲. روی Add New Keyboard بزنید و Avix را انتخاب کنید.")
                        Divider()
                        Text("۳. وارد Avix شوید و گزینه Allow Full Access را روشن کنید.")
                        Divider()
                        Text("۴. با دکمه فا/EN یا 🌐 بین فارسی و English جابه‌جا شوید؛ با نگه‌داشتن Space مکان‌نما را مثل ترک‌پد حرکت دهید.")
                    }

                    guideSection(title: "دستورهای صوتی فارسی (خلاصه)") {
                        Text("• «خط جدید» / «خط بعد» / «برو خط بعد» ← رفتن به خط بعدی")
                        Text("• «پاراگراف جدید» ← یک خط فاصله")
                        Text("• «کاما» / «کاما بذار» / «ویرگول» ← ،")
                        Text("• «نقطه» ← . («نقطه نظر» و «نقطه شروع» حفظ می‌شوند)")
                        Text("• «نقطه سر خط» ← . + خط جدید")
                        Text("• «علامت سوال» / «علامت تعجب» ← ؟ / !")
                        Text("• «دو نقطه» / «نقطه ویرگول» ← : / ؛")
                        Text("• «پرانتز باز / بسته» و «گیومه باز / بسته» ← () / «»")
                    }

                    guideSection(title: "حریم خصوصی") {
                        Text("تمام پردازش گفتار به متن در آویکس به‌صورت کاملاً آفلاین روی گوشی شما انجام می‌شود و هیچ صدایی به سرور ارسال نمی‌شود.")
                    }

                    guideSection(title: "درباره") {
                        Text("توسعه‌دهندگان:")
                            .font(AvixFont.swiftUIFont(size: 15, weight: .semibold))
                        Text("محسن رسولی")
                        Text("فیض‌احمد دایی")
                        Divider()
                        Text("Avix by Ohid Studio")
                            .font(AvixFont.swiftUIFont(size: 15, weight: .semibold))
                            .frame(maxWidth: .infinity, alignment: .center)
                        Divider()
                        if let webURL = URL(string: SharedConstants.websiteURLString) {
                            aboutActionRow(icon: "globe", label: "وب‌سایت", value: "ohid.app", isLTR: true, url: webURL)
                        }
                        if let mailURL = supportMailURL {
                            aboutActionRow(icon: "envelope", label: "پشتیبانی", value: SharedConstants.supportEmail, isLTR: true, url: mailURL)
                        }
                        if let bugURL = bugReportURL {
                            aboutActionRow(icon: "ant", label: "گزارش مشکلات", value: "ارسال ایمیل با مشخصات دستگاه", isLTR: false, url: bugURL)
                        }
                        Divider()
                        Text("موتور گفتار به متن: dkaraush/tinyasr (لایسنس GPL-3.0-or-later با استثنای اپ‌استور) و تشخیص فعالیت گفتاری: Silero VAD (لایسنس MIT).")
                            .font(AvixFont.swiftUIFont(size: 12, weight: .regular))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("راهنمای راه‌اندازی")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("بستن") { dismiss() }
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
        .font(AvixFont.swiftUIFont(size: 15, weight: .regular))
    }

    @ViewBuilder
    private func aboutActionRow(icon: String, label: String, value: String, isLTR: Bool, url: URL) -> some View {
        Link(destination: url) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 22)
                Text(label)
                    .font(AvixFont.swiftUIFont(size: 14, weight: .medium))
                    .foregroundStyle(.primary)
                Spacer()
                Text(value)
                    .font(AvixFont.swiftUIFont(size: isLTR ? 14 : 12, weight: .regular))
                    .foregroundStyle(isLTR ? Color.accentColor : Color.secondary)
                    .environment(\.layoutDirection, isLTR ? .leftToRight : .rightToLeft)
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private func guideSection<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(AvixFont.swiftUIFont(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)

            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .font(AvixFont.swiftUIFont(size: 14, weight: .regular))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }
}
