import Foundation
#if os(Windows)
import WinSDK
#endif

/// Vectors are stored as 768 × float16 (1.5 KB each), kept that way in memory too, and scored as float32.
enum Vectors {
    static let dimension = 768
    static let rowBytes = dimension * MemoryLayout<Float16>.stride

    static func half(_ vector: [Float]) -> Data {
        let halves = vector.map { Float16($0) }
        return halves.withUnsafeBufferPointer { Data(buffer: $0) }
    }
}

/// The vectors search scores, as stored (float16). Backed either by an anonymous mmap (for freshly read or
/// incremental append blocks) or a read-only file mmap (`vectors.bin` sidecar cache) so cold startup maps
/// hundreds of megabytes in <2 ms and `munmap` returns memory immediately on release.
final class VectorStorage: @unchecked Sendable {
    static let blockRows = 1024
    let rows: Int
    let halves: UnsafePointer<Float16>   // rows × dimension
    private let mutableHalves: UnsafeMutablePointer<Float16>?
    private let raw: UnsafeMutableRawPointer
    private let bytes: Int
    private let offsetBytes: Int

    /// Anonymous read/write allocation sized for `rows` float16 vectors.
    init?(rows: Int) {
        guard rows > 0 else { return nil }
        let halfBytes = rows * Vectors.rowBytes
        bytes = halfBytes
        offsetBytes = 0
        #if os(Windows)
        guard let raw = VirtualAlloc(nil, SIZE_T(bytes), DWORD(MEM_COMMIT | MEM_RESERVE), DWORD(PAGE_READWRITE))
        else { return nil }
        #else
        guard let raw = mmap(nil, bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0), raw != MAP_FAILED
        else { return nil }
        #endif
        self.raw = raw
        self.rows = rows
        let ptr = raw.bindMemory(to: Float16.self, capacity: rows * Vectors.dimension)
        self.halves = UnsafePointer(ptr)
        self.mutableHalves = ptr
    }

    /// Zero-copy read-only view backed by a file descriptor mapping (`vectors.bin` sidecar).
    init?(mappedFile url: URL, byteOffset: Int, rows: Int) {
        #if os(Windows)
        return nil
        #else
        guard rows > 0, byteOffset >= 0 else { return nil }
        let fd = open(url.path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0 else { return nil }
        let total = Int(st.st_size)
        let needed = byteOffset + rows * Vectors.rowBytes
        guard total >= needed else { return nil }
        guard let raw = mmap(nil, total, PROT_READ, MAP_SHARED, fd, 0), raw != MAP_FAILED else { return nil }
        madvise(raw.advanced(by: byteOffset), rows * Vectors.rowBytes, MADV_WILLNEED)
        self.raw = raw
        self.bytes = total
        self.offsetBytes = byteOffset
        self.rows = rows
        self.halves = UnsafePointer(raw.advanced(by: byteOffset).bindMemory(to: Float16.self, capacity: rows * Vectors.dimension))
        self.mutableHalves = nil
        #endif
    }

    func writableRow(_ index: Int) -> UnsafeMutablePointer<Float16>? {
        mutableHalves?.advanced(by: index * Vectors.dimension)
    }

    deinit {
        #if os(Windows)
        VirtualFree(raw, 0, DWORD(MEM_RELEASE))
        #else
        munmap(raw, bytes)
        #endif
    }
}
