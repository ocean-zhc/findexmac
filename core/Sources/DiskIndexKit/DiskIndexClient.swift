import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Connects directly to `findex-index`'s Unix Domain Socket (`findex-index.sock`) with zero proxy subprocesses
/// when `executableURL == nil` (or when `socketURL` is passed). Retains the stdio proxy path whenever an explicit
/// `executableURL` is provided so existing fixture tests stay fully compatible.
public actor DiskIndexClient {
    private struct Pending {
        let continuation: CheckedContinuation<DiskIndexResponse, any Error>
        let timeout: Task<Void, Never>
    }

    private let executableURL: URL?
    private let explicitSocketURL: URL?
    private let timeout: TimeInterval
    private let writer = DispatchQueue(label: "Findex.DiskIndex.stdin")
    private let decoder = JSONDecoder()
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    #if canImport(Darwin)
    private var socketFD: Int32 = -1
    private var socketSource: DispatchSourceRead?
    private static let daemonLaunchLock = NSLock()
    #endif
    private var reader: Task<Void, Never>?
    private var generation = UUID()
    private var buffer = Data()
    private var pending: [String: Pending] = [:]

    public init(executableURL: URL? = nil, socketURL: URL? = nil, timeout: TimeInterval = 15) {
        self.executableURL = executableURL
        self.explicitSocketURL = socketURL
        self.timeout = timeout.isFinite && timeout > 0 ? timeout : 15
    }

    deinit {
        reader?.cancel()
        output?.readabilityHandler = nil
        #if canImport(Darwin)
        socketSource?.cancel()
        socketSource = nil
        if socketFD >= 0 { Darwin.close(socketFD); socketFD = -1 }
        #endif
        if let process, process.isRunning { process.terminate() }
        try? input?.close()
        try? output?.close()
        for request in pending.values {
            request.timeout.cancel()
            request.continuation.resume(throwing: DiskIndexError.connectionClosed)
        }
    }

    public func request(_ request: DiskIndexRequest) async throws -> DiskIndexResponse {
        try Task.checkCancellation()
        let id = UUID().uuidString
        let data = try request.encoded(id: id)
        try startIfNeeded()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                let timer = Task { [weak self, timeout] in
                    do { try await Task.sleep(for: .seconds(timeout)) } catch { return }
                    await self?.timedOut(id)
                }
                pending[id] = Pending(continuation: continuation, timeout: timer)
                let generation = generation
                #if canImport(Darwin)
                if socketFD >= 0 {
                    let fd = fcntl(socketFD, F_DUPFD_CLOEXEC, 0)
                    guard fd >= 0 else {
                        reset(throwing: DiskIndexError.connectionClosed)
                        return
                    }
                    _ = fcntl(fd, F_SETNOSIGPIPE, 1)
                    writer.async { [weak self] in
                        defer { Darwin.close(fd) }
                        var sent = 0
                        let ok = data.withUnsafeBytes { raw -> Bool in
                            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return true }
                            while sent < raw.count {
                                let n = Darwin.write(fd, base + sent, raw.count - sent)
                                if n > 0 {
                                    sent += n
                                } else if n < 0 && errno == EINTR {
                                    continue
                                } else {
                                    return false
                                }
                            }
                            return true
                        }
                        if !ok {
                            Task { await self?.writeFailed(generation: generation) }
                        }
                    }
                    return
                }
                #endif
                do {
                    guard let input else { throw DiskIndexError.connectionClosed }
                    #if canImport(Darwin)
                    // Each queued write owns its descriptor: closing/reopening a connection cannot reuse it.
                    let descriptor = fcntl(input.fileDescriptor, F_DUPFD_CLOEXEC, 0)
                    guard descriptor != -1 else { throw DiskIndexError.connectionClosed }
                    let writingHandle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
                    guard fcntl(descriptor, F_SETNOSIGPIPE, 1) != -1 else {
                        try? writingHandle.close()
                        throw DiskIndexError.connectionClosed
                    }
                    #else
                    let writingHandle = input
                    #endif
                    writer.async { [weak self] in
                        #if canImport(Darwin)
                        defer { try? writingHandle.close() }
                        #endif
                        do {
                            try writingHandle.write(contentsOf: data)
                        } catch {
                            Task { await self?.writeFailed(generation: generation) }
                        }
                    }
                } catch {
                    reset(throwing: DiskIndexError.connectionClosed)
                }
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    /// Disconnects this client without stopping the shared daemon.
    public func close() {
        reset(throwing: DiskIndexError.connectionClosed)
    }

    /// Resolves the `findex-index` binary for launching the daemon on demand or displaying in Settings.
    public static func resolveExecutable() -> URL? {
        let source = URL(fileURLWithPath: #filePath)
        let repository = source.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let candidates: [URL] = [
            Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/findex-index"),
            Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/findex-index"),
            repository.appendingPathComponent("indexer/target/release/findex-index"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/findex-index"),
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    public static func defaultIndexDirectory() -> URL {
        let env = ProcessInfo.processInfo.environment
        if let custom = env["FINDEX_INDEX_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: custom)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Findex/DiskIndex")
    }

    public static func defaultSocketURL() -> URL {
        defaultIndexDirectory().appendingPathComponent("findex-index.sock")
    }

    /// Mirrors `indexer/src/engine.rs::has_full_disk_access`: probes TCC.db without triggering a prompt.
    public static func appHasFullDiskAccess() -> Bool {
        #if canImport(Darwin)
        let fd = Darwin.open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        if fd >= 0 {
            Darwin.close(fd)
            return true
        }
        return false
        #else
        return true
        #endif
    }

    /// Stops a stale default `findex-index serve` daemon (e.g. started before Full Disk Access was granted)
    /// and starts a fresh one inheriting the app's current permissions. Safe no-op for explicit test sockets/proxies.
    public func restartDaemon() async throws {
        #if canImport(Darwin)
        guard explicitSocketURL == nil, executableURL == nil else { return }
        close()
        let lockURL = Self.defaultIndexDirectory().appendingPathComponent("socket.lock")
        if let raw = try? String(contentsOf: lockURL, encoding: .utf8),
           let pid = Int32(raw.trimmingCharacters(in: .whitespacesAndNewlines)),
           pid > 1 {
            _ = Darwin.kill(pid, SIGTERM)
            for _ in 0..<50 {
                if Darwin.kill(pid, 0) != 0 && errno == ESRCH { break }
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
        let socketURL = Self.defaultSocketURL()
        if let fd = Self.openUnixSocket(path: socketURL.path) {
            Darwin.close(fd)
        } else {
            try? FileManager.default.removeItem(at: socketURL)
        }
        try startIfNeeded()
        #endif
    }

    private func startIfNeeded() throws {
        #if canImport(Darwin)
        if socketFD >= 0 { return }
        if executableURL == nil {
            if process != nil { reset(throwing: DiskIndexError.connectionClosed) }
            try connectUnixSocket()
            return
        }
        #endif
        if let process, process.isRunning { return }
        if process != nil { reset(throwing: DiskIndexError.connectionClosed) }
        guard let executable = executableURL ?? Self.resolveExecutable(),
              FileManager.default.isExecutableFile(atPath: executable.path) else { throw DiskIndexError.unavailable }
        try startStdioProxy(executable)
    }

    #if canImport(Darwin)
    private func connectUnixSocket() throws {
        let socketURL = explicitSocketURL ?? Self.defaultSocketURL()
        if let fd = Self.openUnixSocket(path: socketURL.path) {
            attachSocket(fd)
            return
        }
        // Only spawn the daemon when using the default app socket (never for an explicit test socketURL).
        guard explicitSocketURL == nil else {
            throw DiskIndexError.connectionClosed
        }
        try Self.ensureDaemonStarted()
        for _ in 0..<25 {
            if let fd = Self.openUnixSocket(path: socketURL.path) {
                attachSocket(fd)
                return
            }
            usleep(40_000)
        }
        throw DiskIndexError.launch("Timed out waiting for DiskIndex daemon socket.")
    }

    private static func openUnixSocket(path: String) -> Int32? {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(fd, F_SETNOSIGPIPE, 1)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = path.utf8CString
        guard bytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else {
            Darwin.close(fd)
            return nil
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            bytes.withUnsafeBytes { src in
                raw.copyMemory(from: UnsafeRawBufferPointer(start: src.baseAddress, count: bytes.count))
            }
        }
        let result = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            Darwin.close(fd)
            return nil
        }
        return fd
    }

    private static func ensureDaemonStarted() throws {
        try daemonLaunchLock.withLock {
            let sock = defaultSocketURL()
            if let fd = openUnixSocket(path: sock.path) {
                Darwin.close(fd)
                return
            }
            guard let executable = resolveExecutable(),
                  FileManager.default.isExecutableFile(atPath: executable.path) else {
                throw DiskIndexError.unavailable
            }
            let dir = defaultIndexDirectory()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let process = Process()
            process.executableURL = executable
            process.arguments = ["serve"]
            var env = ProcessInfo.processInfo.environment
            env["FINDEX_INDEX_DIR"] = dir.path
            process.environment = env
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
        }
    }

    private func attachSocket(_ fd: Int32) {
        let generation = UUID()
        self.generation = generation
        self.socketFD = fd
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) | O_NONBLOCK)
        let queue = DispatchQueue(label: "Findex.DiskIndex.socketRead.\(generation.uuidString.prefix(8))")
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            var bytes = [UInt8](repeating: 0, count: 65_536)
            var chunks = Data()
            var closed = false
            while true {
                let n = Darwin.read(fd, &bytes, bytes.count)
                if n > 0 {
                    chunks.append(contentsOf: bytes.prefix(n))
                } else if n == 0 {
                    closed = true
                    break
                } else if errno == EINTR {
                    continue
                } else if errno == EAGAIN || errno == EWOULDBLOCK {
                    break
                } else {
                    closed = true
                    break
                }
            }
            if !chunks.isEmpty {
                let payload = chunks
                Task { await self?.receive(payload, generation: generation) }
            }
            if closed {
                source.cancel()
                Task { await self?.ended(generation: generation) }
            }
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }
        self.socketSource = source
        source.resume()
    }
    #endif

    private func startStdioProxy(_ executable: URL) throws {
        let process = Process()
        let stdin = Pipe()
        let stdout = Pipe()
        #if canImport(Darwin)
        // A proxy can exit between isRunning and write; do not let its broken pipe terminate the app.
        guard fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
            throw DiskIndexError.launch(String(cString: strerror(errno)))
        }
        #endif
        process.executableURL = executable
        process.arguments = ["stdio"]
        var env = ProcessInfo.processInfo.environment
        if env["FINDEX_INDEX_DIR"]?.isEmpty ?? true {
            env["FINDEX_INDEX_DIR"] = Self.defaultIndexDirectory().path
        }
        process.environment = env
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        let (stream, continuation) = AsyncStream<Data>.makeStream()
        stdout.fileHandleForReading.readabilityHandler = { handle in
            #if canImport(Darwin)
            var bytes = [UInt8](repeating: 0, count: 65_536)
            let count = Darwin.read(handle.fileDescriptor, &bytes, bytes.count)
            let data = count > 0 ? Data(bytes.prefix(count)) : Data()
            #else
            let data = handle.availableData
            #endif
            if data.isEmpty {
                handle.readabilityHandler = nil
                continuation.finish()
            } else {
                continuation.yield(data)
            }
        }
        do {
            try process.run()
        } catch {
            stdout.fileHandleForReading.readabilityHandler = nil
            continuation.finish()
            throw DiskIndexError.launch(error.localizedDescription)
        }
        let generation = UUID()
        self.generation = generation
        self.process = process
        input = stdin.fileHandleForWriting
        output = stdout.fileHandleForReading
        reader = Task { [weak self] in
            for await data in stream {
                guard !Task.isCancelled else { return }
                await self?.receive(data, generation: generation)
            }
            await self?.ended(generation: generation)
        }
    }

    private func receive(_ data: Data, generation: UUID) {
        guard self.generation == generation else { return }
        buffer.append(data)
        // A corrupt helper must not grow the app's memory without a JSON line boundary.
        guard buffer.count <= 32 * 1_024 * 1_024 else {
            reset(throwing: DiskIndexError.invalidResponse)
            return
        }
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer[..<newline])
            buffer.removeSubrange(...newline)
            if line.isEmpty { continue }
            guard let response = try? decoder.decode(DiskIndexResponse.self, from: line),
                  let id = response.id else {
                reset(throwing: DiskIndexError.invalidResponse)
                return
            }
            // A cancelled request can finish on the shared daemon; its answer is discarded.
            guard let request = pending.removeValue(forKey: id) else { continue }
            request.timeout.cancel()
            if response.ok {
                request.continuation.resume(returning: response)
            } else {
                request.continuation.resume(throwing: DiskIndexError.backend(response.error ?? "DiskIndex could not complete the request."))
            }
        }
    }

    private func ended(generation: UUID) {
        guard self.generation == generation else { return }
        reset(throwing: buffer.isEmpty ? DiskIndexError.connectionClosed : DiskIndexError.invalidResponse)
    }

    private func timedOut(_ id: String) {
        guard pending[id] != nil else { return }
        reset(throwing: DiskIndexError.timeout)
    }

    private func writeFailed(generation: UUID) {
        guard self.generation == generation else { return }
        reset(throwing: DiskIndexError.connectionClosed)
    }

    private func cancel(_ id: String) {
        guard let request = pending.removeValue(forKey: id) else { return }
        request.timeout.cancel()
        request.continuation.resume(throwing: CancellationError())
        // Closing a slow UDS connection aborts waiting without killing any proxy or daemon process.
        if pending.isEmpty { reset(throwing: CancellationError()) }
    }

    private func reset(throwing error: any Error) {
        generation = UUID()
        reader?.cancel()
        reader = nil
        output?.readabilityHandler = nil
        #if canImport(Darwin)
        if let source = socketSource {
            socketSource = nil
            socketFD = -1
            source.cancel()   // cancel handler closes fd cleanly
        } else if socketFD >= 0 {
            Darwin.close(socketFD)
            socketFD = -1
        }
        #endif
        if let process, process.isRunning { process.terminate() }
        try? input?.close()
        try? output?.close()
        input = nil
        output = nil
        process = nil
        buffer.removeAll(keepingCapacity: false)
        let requests = pending.values
        pending.removeAll()
        for request in requests {
            request.timeout.cancel()
            request.continuation.resume(throwing: error)
        }
    }
}
