import SwiftUI
import UIKit

struct ContentView: View {
    @ObservedObject var engine: TinyASREngine
    @Binding var shouldStartDictation: Bool
    @State private var showSetupSheet = false
    @State private var showHistorySheet = false
    @State private var showDictionarySheet = false
    @State private var didCopy = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                // Status Card
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: engine.isModelLoaded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(engine.isModelLoaded ? .green : .orange)
                        Text(engine.isModelLoaded ? "مدل آفلاین فارسی آویکس آماده است" : "مدل tinyasr هنوز متصل نشده (حالت تست)")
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
                                ProgressView(value: Double(engine.inputLevel))
                                    .frame(width: 48)
                                    .tint(.red)
                                Circle()
                                    .fill(Color.red)
                                    .frame(width: 8, height: 8)
                                Text("زنده")
                                    .font(.caption2.weight(.semibold))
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
                        .frame(minHeight: 140)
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

                // Record Button
                Button {
                    Task {
                        if engine.isRecording {
                            await engine.stopAndFinalize()
                        } else {
                            await engine.startRecording()
                        }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: engine.isRecording ? "stop.circle.fill" : "mic.circle.fill")
                            .font(.title2)
                        Text(engine.isRecording ? "توقف و اصلاح نهایی" : (engine.isFinalizing ? "در حال اصلاح نهایی..." : "شروع ضبط صدا"))
                            .font(AvixFont.swiftUIFont(size: 17, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(engine.isRecording ? Color.red : Color.accentColor)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .disabled(engine.isFinalizing || !engine.isModelLoaded)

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

                Spacer()

                // Setup Guide Hint
                Button {
                    showSetupSheet = true
                } label: {
                    Label("راهنمای فعال‌سازی و درباره آویکس", systemImage: "questionmark.circle")
                        .font(.footnote)
                }
            }
            .padding()
            .navigationTitle("آویکس | Avix")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showHistorySheet = true
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                    .accessibilityLabel("تاریخچه")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showDictionarySheet = true
                    } label: {
                        Image(systemName: "text.book.closed")
                    }
                    .accessibilityLabel("دیکشنری اختصاصی")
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
            .onAppear {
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
            .onChange(of: shouldStartDictation) { newValue in
                if newValue {
                    shouldStartDictation = false
                    Task {
                        // Brief pause so UI and audio session stabilize after URL handoff.
                        try? await Task.sleep(nanoseconds: 350_000_000)
                        if !engine.isRecording {
                            await engine.startRecording(fromKeyboard: true)
                        }
                    }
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
            return Text(committed).foregroundColor(.primary)
                + Text(" ")
                + Text(partial).foregroundColor(.secondary)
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
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 40)
                    } else {
                        ForEach(Array(engine.history.enumerated()), id: \.offset) { index, item in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(item)
                                    .font(.subheadline)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)

                                HStack(spacing: 12) {
                                    Button {
                                        UIPasteboard.general.string = item
                                        copiedIndex = index
                                    } label: {
                                        Label(copiedIndex == index ? "کپی شد" : "کپی", systemImage: copiedIndex == index ? "checkmark" : "doc.on.doc")
                                            .font(.caption)
                                    }

                                    Button {
                                        engine.saveForKeyboard(item, addToHistory: false)
                                        dismiss()
                                    } label: {
                                        Label("درج در کیبورد", systemImage: "keyboard")
                                            .font(.caption)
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
                            .font(.footnote.weight(.semibold))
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
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)

                            VStack(spacing: 0) {
                                ForEach(Array(entries.enumerated()), id: \.element.key) { idx, entry in
                                    HStack {
                                        Text("\(entry.key)  ←  \(entry.value)")
                                            .font(.subheadline)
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
                            .font(.caption)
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
                        Text("۴. در هر اپ، با آیکون کره زمین (Globe) به کیبورد آویکس بروید و میکروفون را بزنید.")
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
                        Text("Avix By Ohid Studio")
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            Text("پشتیبانی:")
                                .foregroundStyle(.secondary)
                            Link("support@ohid.app", destination: URL(string: "mailto:support@ohid.app")!)
                        }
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
    private func guideSection<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)

            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }
}
