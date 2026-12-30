import FindexKit
import Foundation
import Observation

/// Manages on-demand TinyASR model downloads and live microphone voice input via `findex-engine` helpers.
@Observable
final class VoiceController {
    private(set) var asrReady = false
    private(set) var asrDownloading = false
    private(set) var asrVerifying = false
    private(set) var asrProgress: Double = 0
    private(set) var asrError: String?
    private(set) var isListening = false
    private(set) var audioLevel: Double = 0
    private(set) var voiceError: String?
    var language: String

    @ObservationIgnored private let modelsDirectory: URL
    @ObservationIgnored private let modelSourceProvider: () -> (ModelDownloadSource, String)
    @ObservationIgnored var onModelsReady: () -> Void = {}
    @ObservationIgnored private var activeTranscriptHandler: ((String, Bool) -> Void)?
    @ObservationIgnored private var pendingStartAfterDownload = false

    @ObservationIgnored private var downloadProcess: Process?
    @ObservationIgnored private var downloadBuffer = Data()
    @ObservationIgnored private var voiceProcess: Process?
    @ObservationIgnored private var voiceInput: FileHandle?
    @ObservationIgnored private var voiceBuffer = Data()

    init(
        modelsDirectory: URL,
        language: String,
        modelSourceProvider: @escaping () -> (ModelDownloadSource, String)
    ) {
        self.modelsDirectory = modelsDirectory
        self.language = language == "en" ? "en" : "zh"
        self.modelSourceProvider = modelSourceProvider
        self.asrReady = ASRModelFiles.isReady(in: modelsDirectory)
    }

    var helperURL: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/findex-engine")
    }

    var statusText: String {
        if asrReady { return L("Ready") }
        if asrVerifying { return L("Checking the download…") }
        if asrDownloading {
            let pct = Int((min(1, max(0, asrProgress)) * 100).rounded(.down))
            return L("Downloading speech model · \(pct)%")
        }
        if let asrError { return asrError }
        return L("Not downloaded yet")
    }

    func refreshStatus() {
        asrReady = ASRModelFiles.isReady(in: modelsDirectory)
    }

    func setLanguage(_ next: String) {
        let normalized = next == "en" ? "en" : "zh"
        guard normalized != language else { return }
        language = normalized
        AppSettings.save(voiceLanguage: normalized)
        if isListening, let handler = activeTranscriptHandler {
            stopListening()
            startListening(onTranscript: handler)
        }
    }

    func downloadModels() {
        guard !asrDownloading && !asrVerifying else { return }
        refreshStatus()
        if asrReady {
            onModelsReady()
            return
        }
        asrError = nil
        asrDownloading = true
        asrVerifying = false
        asrProgress = 0
        downloadBuffer = Data()

        let (source, customMirror) = modelSourceProvider()
        let process = Process()
        process.executableURL = helperURL
        var args = ["download-asr", "--to", modelsDirectory.path, "--source", source.rawValue]
        if source == .custom && !customMirror.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            args += ["--mirror", customMirror.trimmingCharacters(in: .whitespacesAndNewlines)]
        }
        process.arguments = args
        process.environment = ProcessInfo.processInfo.environment.merging(["FINDEX_MODELS": modelsDirectory.path]) { $1 }
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            Task { @MainActor [weak self] in
                self?.consumeDownloadData(data)
            }
        }
        process.terminationHandler = { [weak self] proc in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.downloadProcess = nil
                self.refreshStatus()
                if self.asrDownloading || self.asrVerifying {
                    self.asrDownloading = false
                    self.asrVerifying = false
                    if !self.asrReady && proc.terminationStatus != 0 && self.asrError == nil {
                        self.asrError = L("Download failed")
                    }
                }
            }
        }
        do {
            try process.run()
            downloadProcess = process
        } catch {
            asrDownloading = false
            asrError = error.localizedDescription
        }
    }

    private func consumeDownloadData(_ data: Data) {
        guard !data.isEmpty else { return }
        downloadBuffer.append(data)
        while let newline = downloadBuffer.firstIndex(of: 0x0A) {
            let line = downloadBuffer.prefix(upTo: newline)
            downloadBuffer.removeSubrange(...newline)
            guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let event = obj["event"] as? String else { continue }
            switch event {
            case "progress":
                asrDownloading = true
                asrVerifying = false
                if let done = (obj["all_bytes"] as? NSNumber)?.doubleValue,
                   let total = (obj["all_total"] as? NSNumber)?.doubleValue,
                   total > 0 {
                    asrProgress = min(1, done / total)
                }
            case "verifying":
                asrVerifying = true
            case "done":
                asrDownloading = false
                asrVerifying = false
                asrProgress = 1
                asrReady = true
                asrError = nil
                onModelsReady()
                if pendingStartAfterDownload, let handler = activeTranscriptHandler {
                    pendingStartAfterDownload = false
                    startListening(onTranscript: handler)
                }
            case "error":
                asrDownloading = false
                asrVerifying = false
                asrError = (obj["message"] as? String) ?? L("Download failed")
                pendingStartAfterDownload = false
            default:
                break
            }
        }
    }

    func toggleListening(onTranscript: @escaping (String, Bool) -> Void) {
        if isListening {
            stopListening()
            return
        }
        refreshStatus()
        activeTranscriptHandler = onTranscript
        voiceError = nil
        if !asrReady {
            pendingStartAfterDownload = true
            downloadModels()
            return
        }
        startListening(onTranscript: onTranscript)
    }

    private func startListening(onTranscript: @escaping (String, Bool) -> Void) {
        activeTranscriptHandler = onTranscript
        ensureVoiceProcess()
        sendVoiceCommand(["op": "start", "lang": language])
    }

    func stopListening() {
        pendingStartAfterDownload = false
        guard voiceProcess != nil else {
            isListening = false
            audioLevel = 0
            return
        }
        sendVoiceCommand(["op": "stop"])
    }

    func shutdown() {
        pendingStartAfterDownload = false
        downloadProcess?.terminate()
        downloadProcess = nil
        if let proc = voiceProcess {
            sendVoiceCommand(["op": "quit"])
            try? voiceInput?.close()
            voiceInput = nil
            proc.terminate()
            voiceProcess = nil
        }
        isListening = false
        audioLevel = 0
    }

    private func ensureVoiceProcess() {
        if let existing = voiceProcess, existing.isRunning { return }
        let process = Process()
        process.executableURL = helperURL
        process.arguments = ["voice-service", "--models", modelsDirectory.path]
        process.environment = ProcessInfo.processInfo.environment.merging(["FINDEX_MODELS": modelsDirectory.path]) { $1 }
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        voiceBuffer = Data()
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            Task { @MainActor [weak self] in
                self?.consumeVoiceData(data)
            }
        }
        process.terminationHandler = { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.voiceProcess = nil
                self.voiceInput = nil
                self.isListening = false
                self.audioLevel = 0
            }
        }
        do {
            try process.run()
            voiceProcess = process
            voiceInput = input.fileHandleForWriting
        } catch {
            voiceError = error.localizedDescription
            isListening = false
        }
    }

    private func sendVoiceCommand(_ payload: [String: Any]) {
        guard let handle = voiceInput,
              var data = try? JSONSerialization.data(withJSONObject: payload) else { return }
        data.append(0x0A)
        try? handle.write(contentsOf: data)
    }

    private func consumeVoiceData(_ data: Data) {
        guard !data.isEmpty else { return }
        voiceBuffer.append(data)
        while let newline = voiceBuffer.firstIndex(of: 0x0A) {
            let line = voiceBuffer.prefix(upTo: newline)
            voiceBuffer.removeSubrange(...newline)
            guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let event = obj["event"] as? String else { continue }
            switch event {
            case "state":
                let listening = (obj["state"] as? String) == "listening"
                isListening = listening
                if !listening { audioLevel = 0 }
            case "transcript":
                if let text = obj["text"] as? String {
                    let isFinal = (obj["final"] as? Bool) ?? false
                    activeTranscriptHandler?(text, isFinal)
                }
            case "level":
                audioLevel = (obj["rms"] as? NSNumber)?.doubleValue ?? 0
            case "error":
                isListening = false
                audioLevel = 0
                let code = obj["code"] as? String ?? ""
                if code == "permission_denied" {
                    voiceError = L("Microphone access denied. Enable it in System Settings → Privacy & Security → Microphone.")
                } else if code == "models_missing" {
                    asrReady = false
                    pendingStartAfterDownload = true
                    downloadModels()
                } else {
                    voiceError = (obj["message"] as? String) ?? L("Voice input failed")
                }
            default:
                break
            }
        }
    }
}
