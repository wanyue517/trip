import AVFoundation
import Combine
import Speech
import SwiftUI

struct SpeechInputView: View {
    let initialText: String
    let fieldTitle: String
    let messageLimit: Int?
    let onUseText: ((String) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var input: SpeechInput

    init(initialText: String = "", fieldTitle: String = "旅行需求", messageLimit: Int? = nil,
         onUseText: ((String) -> Void)? = nil) {
        self.initialText = initialText
        self.fieldTitle = fieldTitle
        self.messageLimit = messageLimit
        self.onUseText = onUseText
        _input = State(initialValue: SpeechInput(text: initialText))
    }

    var body: some View {
        AppScaffold {
            AppCard {
                AppSection(title: fieldTitle) {
                    TextEditor(text: $input.text)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 110)
                        .accessibilityLabel(fieldTitle)
                        .accessibilityIdentifier("speech-input-draft")
                }
            }
            AppCard {
                AppSection(title: "设备内转写") {
                    switch input.phase {
                    case .idle:
                        AppButton(title: "开始录音", icon: "mic", variant: .ai) {
                            Task { await input.start() }
                        }
                    case .requesting:
                        ProgressView("正在检查权限")
                    case .recording:
                        AppButton(title: "停止并转写", icon: "stop.circle") {
                            input.transcribe()
                        }
                    case .transcribing:
                        ProgressView("正在转写")
                    }
                    if input.phase != .idle {
                        AppButton(title: "取消本次语音输入", variant: .quiet) { input.cancel() }
                    }
                    if let message = input.message {
                        AppText(message, color: TripTheme.Palette.secondaryText)
                    }
                }
            }
            if let onUseText {
                if let messageLimit, normalized.utf16.count > messageLimit {
                    AppText("请将文字缩短到 \(messageLimit) 个字符以内。", color: TripTheme.Palette.danger)
                }
                AppButton(title: "使用这段文字", disabled: !canUseText) {
                    onUseText(input.text)
                    dismiss()
                }
            }
        }
        .navigationTitle("录音与转写")
        .toolbar(.visible, for: .navigationBar)
        .onDisappear { input.cancel() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { input.cancel() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: DispatchQueue.main)) { notification in
            if let value = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
               AVAudioSession.InterruptionType(rawValue: value) == .began {
                input.interruptRecording()
            }
        }
    }

    private var normalized: String { input.text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var canUseText: Bool {
        input.phase == .idle && (!normalized.isEmpty || !initialText.isEmpty)
            && (messageLimit.map { normalized.utf16.count <= $0 } ?? true)
    }
}

@MainActor
@Observable
final class SpeechInput {
    enum Phase: Equatable {
        case idle, requesting, recording, transcribing
    }

    var text: String
    private(set) var phase: Phase = .idle
    private(set) var message: String?
    private var attempt = UUID()
    private var recorder: AVAudioRecorder?
    private var recordingURL: URL?
    private var sessionActive = false
    private var recognizer: SFSpeechRecognizer?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var deadline: Task<Void, Never>?

    init(text: String) {
        self.text = text
    }

    func start(whileRequested: (() -> Bool)? = nil) async {
        guard phase == .idle else { return }
        guard hasUsageDescription("NSMicrophoneUsageDescription"),
              hasUsageDescription("NSSpeechRecognitionUsageDescription") else {
            message = "此安装缺少录音或语音识别权限说明，可以继续输入文字。"
            return
        }
        let currentAttempt = UUID()
        attempt = currentAttempt
        phase = .requesting
        message = nil

        #if DEBUG
        let authorizationFixture = ProcessInfo.processInfo.arguments.contains("--speech-authorization-queue-fixture")
        let microphoneAllowed = if authorizationFixture {
            true
        } else {
            await AVAudioApplication.requestRecordPermission()
        }
        #else
        let microphoneAllowed = await AVAudioApplication.requestRecordPermission()
        #endif
        guard attempt == currentAttempt else { return }
        guard microphoneAllowed else {
            finish("麦克风权限未开启，可以继续输入文字。")
            return
        }
        let speechAllowed = await withCheckedContinuation { continuation in
            // Speech can invoke this callback off the main queue. Resuming the task returns to the main actor.
            let complete: @Sendable (SFSpeechRecognizerAuthorizationStatus) -> Void = { status in
                continuation.resume(returning: status == .authorized)
            }
            #if DEBUG
            if authorizationFixture {
                DispatchQueue.global().async { complete(.denied) }
                return
            }
            #endif
            SFSpeechRecognizer.requestAuthorization(complete)
        }
        guard attempt == currentAttempt else { return }
        guard speechAllowed else {
            finish("语音识别权限未开启，可以继续输入文字。")
            return
        }
        if whileRequested?() == false {
            finish("录音已就绪，再按住说话。")
            return
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
              recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            finish("这台设备暂时无法在本地转写普通话，可以继续输入文字。")
            return
        }
        self.recognizer = recognizer

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true)
            sessionActive = true
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("trip-\(currentAttempt.uuidString).m4a")
            recordingURL = url
            let audioRecorder = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44_100.0,
                AVNumberOfChannelsKey: 1,
            ])
            recorder = audioRecorder
            guard audioRecorder.record(forDuration: 30) else {
                finish("录音未能启动，请重试或输入文字。")
                return
            }
            phase = .recording
            deadline = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                self?.transcribe()
            }
        } catch {
            finish("录音未能启动，请重试或输入文字。")
        }
    }

    func transcribe() {
        guard phase == .recording, let recordingURL, let recognizer else { return }
        let currentAttempt = attempt
        deadline?.cancel()
        stopRecording()
        phase = .transcribing

        let request = SFSpeechURLRecognitionRequest(url: recordingURL)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        recognitionTask = recognizer.recognitionTask(with: request) { @Sendable [weak self] result, error in
            let text = result?.isFinal == true ? result?.bestTranscription.formattedString : nil
            let failed = error != nil
            guard text != nil || failed else { return }
            Task { @MainActor [weak self] in
                guard let self, self.attempt == currentAttempt else { return }
                if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.append(text)
                    self.finish("转写完成，可以继续编辑。")
                } else {
                    self.finish("未得到可用的转写，请重试或输入文字。")
                }
            }
        }
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            self?.finish("转写超时，请重试或输入文字。")
        }
    }

    func releaseToTranscribe() {
        guard phase == .recording else { return }
        if let recorder, recorder.currentTime < 0.25 {
            finish("这段录音太短，按住话筒再试一次。")
        } else {
            transcribe()
        }
    }

    func cancel() {
        guard phase != .idle else { return }
        finish("已取消。")
    }

    func interruptRecording() {
        guard phase == .recording else { return }
        finish("录音被系统中断，已有文字已保留。")
    }

    private func hasUsageDescription(_ key: String) -> Bool {
        guard let description = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return false }
        return !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func append(_ transcription: String) {
        if !text.isEmpty && text.last?.isNewline != true { text += "\n" }
        text += transcription.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func stopRecording() {
        recorder?.stop()
        recorder = nil
        if sessionActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            sessionActive = false
        }
    }

    private func finish(_ message: String) {
        attempt = UUID()
        deadline?.cancel()
        deadline = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        recognizer = nil
        stopRecording()
        if let recordingURL {
            try? FileManager.default.removeItem(at: recordingURL)
            self.recordingURL = nil
        }
        phase = .idle
        self.message = message
    }
}
