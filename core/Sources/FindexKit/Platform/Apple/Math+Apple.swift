// Vector math on macOS: Accelerate + multi-core chunked scoring. Platform/Portable has plain loops for Linux and Windows.
#if canImport(Accelerate)
import Accelerate
import Foundation

extension Vectors {
    /// Converts `count` float16s into float32s.
    static func floats(fromHalf source: UnsafePointer<Float16>, count: Int, to destination: UnsafeMutablePointer<Float>) {
        var from = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: source), height: 1,
                                 width: vImagePixelCount(count), rowBytes: count * 2)
        var to = vImage_Buffer(data: destination, height: 1, width: vImagePixelCount(count), rowBytes: count * 4)
        vImageConvert_Planar16FtoPlanarF(&from, &to, vImage_Flags(kvImageNoFlags))
    }

    /// `scores[i]` = the dot product of row `i` of `rows` (`count` rows of `dimension` floats) with `query`.
    static func scores(of rows: UnsafePointer<Float>, count: Int, query: UnsafePointer<Float>,
                       into scores: UnsafeMutablePointer<Float>) {
        vDSP_mmul(rows, 1, query, 1, scores, 1, vDSP_Length(count), 1, vDSP_Length(dimension))
    }

    /// Scores `rowCount` packed float16 vectors against `query`, using multi-core chunks for large matrices.
    static func scoreHalves(_ halves: UnsafePointer<Float16>, rows rowCount: Int, query: UnsafePointer<Float>,
                            into outScores: UnsafeMutablePointer<Float>) {
        guard rowCount > 0 else { return }
        let tileRows = 512
        if rowCount < 4096 {
            let block = UnsafeMutablePointer<Float>.allocate(capacity: min(tileRows, rowCount) * dimension)
            defer { block.deallocate() }
            var row = 0
            while row < rowCount {
                let count = min(tileRows, rowCount - row)
                floats(fromHalf: halves + row * dimension, count: count * dimension, to: block)
                scores(of: block, count: count, query: query, into: outScores + row)
                row += count
            }
            return
        }
        let chunks = (rowCount + tileRows - 1) / tileRows
        let queryAddr = Int(bitPattern: query)
        let halvesAddr = Int(bitPattern: halves)
        let outAddr = Int(bitPattern: outScores)
        DispatchQueue.concurrentPerform(iterations: chunks) { chunk in
            let row = chunk * tileRows
            let count = min(tileRows, rowCount - row)
            let block = UnsafeMutablePointer<Float>.allocate(capacity: count * dimension)
            defer { block.deallocate() }
            let hPtr = UnsafePointer<Float16>(bitPattern: halvesAddr)! + row * dimension
            let qPtr = UnsafePointer<Float>(bitPattern: queryAddr)!
            let oPtr = UnsafeMutablePointer<Float>(bitPattern: outAddr)! + row
            floats(fromHalf: hPtr, count: count * dimension, to: block)
            scores(of: block, count: count, query: qPtr, into: oPtr)
        }
    }
}
#endif
