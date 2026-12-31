#if os(macOS)
@preconcurrency import AVFoundation
import FindexKit
import Foundation
import TinyASRRuntime

/// `findex-engine voice-service [--models DIR]`: offline microphone voice input backed by Telegram TinyASR.
///
/// Protocol: one JSON command per line on stdin, one JSON event per line on stdout.
///   stdin:  {"op":"start","lang":"zh|en"} | {"op":"stop"} | {"op":"quit"}   (EOF = quit)
///   stdout: {"event":"ready"}
///           {"event":"state","state":"listening|stopped"}
///           {"event":"transcript","text":…,"committed":…,"partial":…,"final":bool,"eou":bool}
///           {"event":"level","rms":0..1}
///           {"event":"error","code":…,"message":…}
///
/// Exits automatically after 90 s idle so speech model memory returns to the system.
final class VoiceService: @unchecked Sendable {
    private let modelsDirectory: URL
    private let engine: TinyASREngine
    private let recognitionQueue = DispatchQueue(label: "Findex.voice.asr", qos: .userInteractive)
    private let lock = NSLock()
    private let outputLock = NSLock()

    private var audioEngine: AVAudioEngine?
    private var liveSession: TinyASRLiveSession?
    private var listening = false
    private var sessionGeneration: UInt64 = 0
    private var lastActivity = Date()
    private var lastLevelEmit = Date.distantPast
    private let idleTimeout: TimeInterval = 90
    private var stopping = false

    init(modelsDirectory: URL) {
        self.modelsDirectory = modelsDirectory
        self.engine = TinyASREngine(modelsDirectory: modelsDirectory, defaultLanguage: "zh")
    }

    func serve() -> Int32 {
        Thread.detachNewThread { [self] in idleWatch() }
        writeEvent(["event": "ready"])
        while let line = readLine() {
            guard let data = line.data(using: .utf8),
                  let request = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let op = request["op"] as? String else { continue }
            lock.withLock { lastActivity = Date() }
            switch op {
            case "start":
                let lang = (request["lang"] as? String)?.lowercased() ?? "zh"
                start(language: lang)
            case "stop":
                stop(emitFinal: true)
            case "quit":
                stop(emitFinal: false)
                engine.close()
                return 0
            default:
                writeEvent(["event": "error", "code": "bad_op", "message": "Unknown voice op: \(op)"])
            }
        }
        stop(emitFinal: false)
        engine.close()
        return 0
    }

    private func ensureMicrophoneAccess() -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            let sem = DispatchSemaphore(value: 0)
            let box = AccessBox()
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                box.granted = granted
                sem.signal()
            }
            sem.wait()
            return box.granted
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    private func start(language: String) {
        let missing = ASRModelFiles.missing(in: modelsDirectory)
        guard missing.isEmpty else {
            writeEvent([
                "event": "error",
                "code": "models_missing",
                "message": "TinyASR models are not downloaded yet: \(missing.map(\.localName).joined(separator: ", "))",
            ])
            writeEvent(["event": "state", "state": "stopped"])
            return
        }
        guard ensureMicrophoneAccess() else {
            writeEvent([
                "event": "error",
                "code": "permission_denied",
                "message": "Microphone access denied",
            ])
            writeEvent(["event": "state", "state": "stopped"])
            return
        }

        // Stop any previous session before opening a new one.
        stop(emitFinal: false)

        let lang = language.hasPrefix("en") ? "en" : "zh"
        let session: TinyASRLiveSession
        do {
            session = try engine.startLiveSession(language: lang, beam: 4, lowCPU: false)
        } catch {
            writeEvent(["event": "error", "code": "load_failed", "message": "\(error)"])
            writeEvent(["event": "state", "state": "stopped"])
            return
        }

        let audio = AVAudioEngine()
        let inputNode = audio.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
              let targetFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: 16_000,
                channels: 1,
                interleaved: false
              ),
              let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            _ = session.finish()
            writeEvent([
                "event": "error",
                "code": "audio_unavailable",
                "message": "No microphone input device is available",
            ])
            writeEvent(["event": "state", "state": "stopped"])
            return
        }

        let gen = lock.withLock { () -> UInt64 in
            sessionGeneration &+= 1
            liveSession = session
            audioEngine = audio
            listening = true
            lastActivity = Date()
            stopping = false
            return sessionGeneration
        }

        let ratio = targetFormat.sampleRate / inputFormat.sampleRate
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            guard let self else { return }
            let capacity = AVAudioFrameCount(max(64, ceil(Double(buffer.frameLength) * ratio) + 32))
            guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }
            var error: NSError?
            let consumed = ConsumedFlag()
            let status = converter.convert(to: converted, error: &error) { _, outStatus in
                if consumed.value {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                consumed.value = true
                outStatus.pointee = .haveData
                return buffer
            }
            guard status != .error, error == nil,
                  converted.frameLength > 0,
                  let channel = converted.floatChannelData?[0] else { return }
            let count = Int(converted.frameLength)
            let samples = Array(UnsafeBufferPointer(start: channel, count: count))

            // Keep the CoreAudio real-time tap lock-free and JSON-free: compute RMS and emit on recognitionQueue.
            self.recognitionQueue.async { [weak self] in
                guard let self else { return }
                var sumSq: Float = 0
                for s in samples { sumSq += s * s }
                let rms = min(1.0, sqrt(sumSq / Float(max(1, count))) * 4.5)
                self.maybeEmitLevel(rms)
                let active: TinyASRLiveSession? = self.lock.withLock {
                    guard self.listening, self.sessionGeneration == gen else { return nil }
                    self.lastActivity = Date()
                    return self.liveSession
                }
                guard let active else { return }
                guard let update = active.push(samples) else { return }
                if update.endedTurn && !update.text.isEmpty {
                    self.finishFromEOU(generation: gen)
                } else {
                    self.writeEvent([
                        "event": "transcript",
                        "text": update.text,
                        "committed": update.committedText,
                        "partial": update.partialText,
                        "final": false,
                        "eou": false,
                    ])
                }
            }
        }

        do {
            audio.prepare()
            try audio.start()
            writeEvent(["event": "state", "state": "listening", "lang": lang])
        } catch {
            inputNode.removeTap(onBus: 0)
            lock.withLock {
                if sessionGeneration == gen {
                    audioEngine = nil
                    liveSession = nil
                    listening = false
                }
            }
            _ = session.finish()
            writeEvent(["event": "error", "code": "audio_start_failed", "message": error.localizedDescription])
            writeEvent(["event": "state", "state": "stopped"])
        }
    }

    private func finishFromEOU(generation: UInt64) {
        let state = lock.withLock { () -> (AVAudioEngine?, TinyASRLiveSession?) in
            guard listening, sessionGeneration == generation, !stopping else { return (nil, nil) }
            stopping = true
            listening = false
            sessionGeneration &+= 1
            let a = audioEngine
            let s = liveSession
            audioEngine = nil
            liveSession = nil
            lastActivity = Date()
            return (a, s)
        }
        guard let session = state.1 else { return }
        if let audio = state.0 {
            audio.inputNode.removeTap(onBus: 0)
            audio.stop()
        }
        let finalUpdate = session.finish()
        writeEvent([
            "event": "transcript",
            "text": finalUpdate.text,
            "committed": finalUpdate.committedText,
            "partial": "",
            "final": true,
            "eou": true,
        ])
        writeEvent(["event": "state", "state": "stopped"])
    }

    private func stop(emitFinal: Bool) {
        let state = lock.withLock { () -> (AVAudioEngine?, TinyASRLiveSession?) in
            let a = audioEngine
            let s = liveSession
            audioEngine = nil
            liveSession = nil
            listening = false
            stopping = false
            sessionGeneration &+= 1
            lastActivity = Date()
            return (a, s)
        }
        if let audio = state.0 {
            audio.inputNode.removeTap(onBus: 0)
            audio.stop()
        }
        if let session = state.1 {
            recognitionQueue.sync {
                let finalUpdate = session.finish()
                if emitFinal {
                    writeEvent([
                        "event": "transcript",
                        "text": finalUpdate.text,
                        "committed": finalUpdate.committedText,
                        "partial": "",
                        "final": true,
                        "eou": false,
                    ])
                }
            }
            if emitFinal {
                writeEvent(["event": "state", "state": "stopped"])
            }
        } else if emitFinal {
            writeEvent(["event": "state", "state": "stopped"])
        }
    }

    private func maybeEmitLevel(_ rms: Float) {
        let shouldEmit = lock.withLock { () -> Bool in
            let now = Date()
            guard now.timeIntervalSince(lastLevelEmit) >= 0.066 else { return false }
            lastLevelEmit = now
            return true
        }
        guard shouldEmit else { return }
        writeEvent(["event": "level", "rms": Double((rms * 100).rounded() / 100)])
    }

    private func writeEvent(_ fields: [String: Any]) {
        outputLock.withLock { emit(fields) }
    }

    private let idleQueue = DispatchQueue(label: "Findex.voice.idle", qos: .utility)
    private var idleTimer: DispatchWorkItem?

    private func scheduleIdleCheck() {
        idleTimer?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let shouldExit = self.lock.withLock {
                !self.listening && Date().timeIntervalSince(self.lastActivity) > self.idleTimeout
            }
            if shouldExit {
                self.engine.close()
                self.writeEvent(["event": "exit", "reason": "idle"])
                exit(0)
            }
            self.scheduleIdleCheck()
        }
        idleTimer = item
        idleQueue.asyncAfter(deadline: .now() + max(5, min(idleTimeout, 30)), execute: item)
    }

    private func idleWatch() {
        scheduleIdleCheck()
    }
}

private final class AccessBox: @unchecked Sendable {
    var granted = false
}

private final class ConsumedFlag: @unchecked Sendable {
    var value = false
}

func voiceService(_ args: Arguments) throws -> Int32 {
    let modelsDir = args.values["--models"].map(Arguments.folderURL)
        ?? ProcessInfo.processInfo.environment["FINDEX_MODELS"].map(Arguments.folderURL)
        ?? ModelFiles.installed
    let service = VoiceService(modelsDirectory: modelsDir)
    return service.serve()
}
#endif
