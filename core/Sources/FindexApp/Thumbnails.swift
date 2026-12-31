import AppKit
import QuickLookThumbnailing

/// Result thumbnails from Quick Look with concurrency limiting (max 6), in-flight request deduplication,
/// true cancellation propagation (`QLThumbnailGenerator.cancel`), scale-aware cache keys, and delayed idle cleanup.
final class Thumbnails {
    static let shared = Thumbnails()
    private let cache = NSCache<NSString, NSImage>()
    private var inFlightTasks: [String: Task<NSImage?, Never>] = [:]
    private var inFlight = 0
    private var waiters: [() -> Void] = []
    private var clearTimer: Task<Void, Never>?
    private let semaphore = ThumbnailLimiter(limit: 6)
    private var pressureSource: DispatchSourceMemoryPressure?

    init() {
        cache.totalCostLimit = 64 << 20
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.clear() }
        }
        source.resume()
        pressureSource = source
    }

    private func key(_ url: URL, side: CGFloat, scale: CGFloat) -> String {
        "\(Int(side))@\(max(1, Int(scale.rounded()))) \(url.path)"
    }

    func cached(_ url: URL, side: CGFloat, scale: CGFloat = 2) -> NSImage? {
        cache.object(forKey: key(url, side: side, scale: scale) as NSString)
    }

    func load(_ url: URL, side: CGFloat, scale: CGFloat) async -> NSImage? {
        cancelDelayedClear()
        let cacheKey = key(url, side: side, scale: scale)
        if let image = cache.object(forKey: cacheKey as NSString) { return image }
        if let existing = inFlightTasks[cacheKey] {
            return await existing.value
        }
        inFlight += 1
        let limiter = semaphore
        let task = Task<NSImage?, Never> {
            await limiter.acquire()
            defer { Task { await limiter.release() } }
            guard !Task.isCancelled else { return nil }
            guard let cgImage = await Self.generate(url, side: side, scale: scale) else { return nil }
            return NSImage(cgImage: cgImage, size: NSSize(width: CGFloat(cgImage.width) / scale,
                                                           height: CGFloat(cgImage.height) / scale))
        }
        inFlightTasks[cacheKey] = task
        let image = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if inFlightTasks[cacheKey] == task {
            inFlightTasks.removeValue(forKey: cacheKey)
        }
        inFlight -= 1
        if let image {
            let cost = Int(image.size.width * scale) * Int(image.size.height * scale) * 4
            cache.setObject(image, forKey: cacheKey as NSString, cost: max(1024, cost))
        }
        if inFlight == 0 { notifyIdle() }
        return image
    }

    /// Nonisolated with cancellation propagated to `QLThumbnailGenerator.shared.cancel(request)`.
    private nonisolated static func generate(_ url: URL, side: CGFloat, scale: CGFloat) async -> CGImage? {
        let box = RequestResumeBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side, height: side),
                                                           scale: scale, representationTypes: .thumbnail)
                box.setContinuation(continuation, request: request)
                if Task.isCancelled {
                    box.cancel()
                    return
                }
                QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
                    box.resume(representation?.cgImage)
                }
            }
        } onCancel: {
            box.cancel()
        }
    }

    func scheduleClear(after seconds: TimeInterval = 60) {
        clearTimer?.cancel()
        clearTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.clear()
        }
    }

    func cancelDelayedClear() {
        clearTimer?.cancel()
        clearTimer = nil
    }

    func clear() {
        clearTimer?.cancel()
        clearTimer = nil
        cache.removeAllObjects()
    }

    /// Runs `body` once no thumbnail is loading (or after `timeout`), for debug snapshots.
    func whenIdle(timeout: TimeInterval, _ body: @escaping () -> Void) {
        var done = false
        let once = {
            guard !done else { return }
            done = true
            body()
        }
        if inFlight == 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self else { return once() }
                if self.inFlight == 0 { once() } else { self.waiters.append(once) }
            }
        } else {
            waiters.append(once)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { once() }
    }

    private func notifyIdle() {
        let pending = waiters
        waiters = []
        pending.forEach { $0() }
    }
}

private actor ThumbnailLimiter {
    private var available: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) { self.available = max(1, limit) }

    func acquire() async {
        if available > 0 {
            available -= 1
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if let next = waiters.first {
            waiters.removeFirst()
            next.resume()
        } else {
            available += 1
        }
    }
}

nonisolated final class RequestResumeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<CGImage?, Never>?
    private var request: QLThumbnailGenerator.Request?
    private var resumed = false

    func setContinuation(_ continuation: CheckedContinuation<CGImage?, Never>, request: QLThumbnailGenerator.Request? = nil) {
        lock.withLock {
            self.continuation = continuation
            self.request = request
        }
    }

    func cancel() {
        let (cont, req): (CheckedContinuation<CGImage?, Never>?, QLThumbnailGenerator.Request?) = lock.withLock {
            let r = request
            request = nil
            guard !resumed else { return (nil, r) }
            resumed = true
            let c = continuation
            continuation = nil
            return (c, r)
        }
        if let req { QLThumbnailGenerator.shared.cancel(req) }
        cont?.resume(returning: nil)
    }

    func resume(_ image: CGImage?) {
        let cont: CheckedContinuation<CGImage?, Never>? = lock.withLock {
            request = nil
            guard !resumed else { return nil }
            resumed = true
            let c = continuation
            continuation = nil
            return c
        }
        cont?.resume(returning: image)
    }
}
