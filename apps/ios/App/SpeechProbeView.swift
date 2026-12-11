import AVFoundation
import Speech
import SwiftUI

struct SpeechProbeView: View {
    var onUseDraft: ((String) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var probe = SpeechProbe()

    var body: some View {
        Form {
            Section("旅行需求") {
                TextEditor(text: $probe.draft)
                    .frame(minHeight: 100)
                    .accessibilityLabel("旅行需求")
                    .accessibilityIdentifier("speech-probe-draft")
            }
            Section("设备内转写") {
                switch probe.phase {
                case .idle:
                    Button("开始录音", systemImage: "mic") {
                        Task { await probe.start() }
                    }
                case .requesting:
                    ProgressView("正在检查权限")
                case .recording:
                    Button("停止并转写", systemImage: "stop.circle") {
                        probe.transcribe()
                    }
                case .transcribing:
                    ProgressView("正在转写")
                }
                if probe.phase != .idle {
                    Button("取消本次录音", role: .cancel) { probe.cancel() }
                }
                if let message = probe.message {
                    Text(message)
                }
            }
            if let onUseDraft {
                AppButton(title: "使用这段文字", disabled: probe.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                    onUseDraft(probe.draft)
                    dismiss()
                }
            }
        }
        .navigationTitle("录音与转写")
        .toolbar(.visible, for: .navigationBar)
        .onDisappear { probe.cancel() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { probe.cancel() }
        }
    }
}

@MainActor
@Observable
private final class SpeechProbe {
    enum Phase {
        case idle, requesting, recording, transcribing
    }

    var draft = ""
    private(set) var phase: Phase = .idle
    private(set) var message: String?
    private var attempt = UUID()
    private var recorder: AVAudioRecorder?
    private var recordingURL: URL?
    private var sessionActive = false
    private var recognizer: SFSpeechRecognizer?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var deadline: Task<Void, Never>?

    func start() async {
        guard phase == .idle else { return }
        let currentAttempt = UUID()
        attempt = currentAttempt
        phase = .requesting
        message = nil

        let microphoneAllowed = await AVAudioApplication.requestRecordPermission()
        guard attempt == currentAttempt else { return }
        guard microphoneAllowed else {
            finish("麦克风权限未开启，可以继续输入文字。")
            return
        }
        let speechAllowed = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
        guard attempt == currentAttempt else { return }
        guard speechAllowed else {
            finish("语音识别权限未开启，可以继续输入文字。")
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
                    self.draft += self.draft.isEmpty ? text : "\n" + text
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

    func cancel() {
        guard phase != .idle else { return }
        finish("已取消。")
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
