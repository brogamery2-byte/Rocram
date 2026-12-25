import Foundation

public enum InflateError: Error, LocalizedError, Equatable {
    case unexpectedEnd
    case invalidBlockType(Int)
    case invalidStoredLength
    case invalidHuffmanCode
    case invalidLengthCode(Int)
    case invalidDistanceCode(Int)
    case distanceTooFarBack
    case outputTooLarge(limit: Int)

    public var errorDescription: String? {
        switch self {
        case .unexpectedEnd: return "Compressed data ended early."
        case .invalidBlockType(let value): return "Invalid deflate block type \(value)."
        case .invalidStoredLength: return "Stored block length check failed."
        case .invalidHuffmanCode: return "Invalid Huffman code."
        case .invalidLengthCode(let value): return "Invalid length code \(value)."
        case .invalidDistanceCode(let value): return "Invalid distance code \(value)."
        case .distanceTooFarBack: return "Back-reference points before the start of the output."
        case .outputTooLarge(let limit): return "Output is larger than the \(limit) byte limit."
        }
    }
}

/// RFC 1951 DEFLATE decoder. Used for ZIP entries (method 8).
/// No platform dependencies, so it also runs in the Linux test suite.
public enum Inflate {
    public static func decompress(_ input: Data, limit: Int = 512 * 1024 * 1024) throws -> Data {
        var reader = BitReader(bytes: [UInt8](input))
        var output: [UInt8] = []
        output.reserveCapacity(min(limit, max(1024, input.count * 3)))
        var isFinal = false

        while !isFinal {
            isFinal = try reader.bits(1) == 1
            let blockType = try reader.bits(2)
            switch blockType {
            case 0:
                reader.alignToByte()
                let length = try reader.bits(16)
                let complement = try reader.bits(16)
                guard (length ^ 0xFFFF) == complement else { throw InflateError.invalidStoredLength }
                for _ in 0..<length {
                    guard output.count < limit else { throw InflateError.outputTooLarge(limit: limit) }
                    output.append(try reader.byte())
                }
            case 1:
                try decodeHuffmanBlock(
                    &reader,
                    literalTree: Huffman.fixedLiteralTree,
                    distanceTree: Huffman.fixedDistanceTree,
                    output: &output,
                    limit: limit
                )
            case 2:
                let (literalTree, distanceTree) = try readDynamicTrees(&reader)
                try decodeHuffmanBlock(
                    &reader,
                    literalTree: literalTree,
                    distanceTree: distanceTree,
                    output: &output,
                    limit: limit
                )
            default:
                throw InflateError.invalidBlockType(blockType)
            }
        }
        return Data(output)
    }

    private static func readDynamicTrees(_ reader: inout BitReader) throws -> (Huffman, Huffman) {
        let literalCount = try reader.bits(5) + 257
        let distanceCount = try reader.bits(5) + 1
        let codeLengthCount = try reader.bits(4) + 4
        guard literalCount <= 286, distanceCount <= 30 else { throw InflateError.invalidHuffmanCode }

        let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
        var codeLengthLengths = [Int](repeating: 0, count: 19)
        for index in 0..<codeLengthCount {
            codeLengthLengths[order[index]] = try reader.bits(3)
        }
        let codeLengthTree = try Huffman(lengths: codeLengthLengths)

        var lengths: [Int] = []
        lengths.reserveCapacity(literalCount + distanceCount)
        while lengths.count < literalCount + distanceCount {
            let symbol = try codeLengthTree.decode(&reader)
            switch symbol {
            case 0...15:
                lengths.append(symbol)
            case 16:
                guard let previous = lengths.last else { throw InflateError.invalidHuffmanCode }
                let repeatCount = try reader.bits(2) + 3
                lengths.append(contentsOf: [Int](repeating: previous, count: repeatCount))
            case 17:
                let repeatCount = try reader.bits(3) + 3
                lengths.append(contentsOf: [Int](repeating: 0, count: repeatCount))
            case 18:
                let repeatCount = try reader.bits(7) + 11
                lengths.append(contentsOf: [Int](repeating: 0, count: repeatCount))
            default:
                throw InflateError.invalidHuffmanCode
            }
            guard lengths.count <= literalCount + distanceCount else {
                throw InflateError.invalidHuffmanCode
            }
        }

        let literalLengths = Array(lengths[0..<literalCount])
        let distanceLengths = Array(lengths[literalCount..<(literalCount + distanceCount)])
        let literalTree = try Huffman(lengths: literalLengths)
        // A block with no distance codes is valid if it never uses a match.
        let distanceTree = try Huffman(lengths: distanceLengths, allowEmpty: true)
        return (literalTree, distanceTree)
    }

    private static let lengthBases = [
        3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
        35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258
    ]
    private static let lengthExtraBits = [
        0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
        3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0
    ]
    private static let distanceBases = [
        1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
        257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577
    ]
    private static let distanceExtraBits = [
        0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
        7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13
    ]

    private static func decodeHuffmanBlock(
        _ reader: inout BitReader,
        literalTree: Huffman,
        distanceTree: Huffman,
        output: inout [UInt8],
        limit: Int
    ) throws {
        while true {
            let symbol = try literalTree.decode(&reader)
            if symbol < 256 {
                guard output.count < limit else { throw InflateError.outputTooLarge(limit: limit) }
                output.append(UInt8(symbol))
                continue
            }
            if symbol == 256 { return }
            let lengthIndex = symbol - 257
            guard lengthIndex >= 0, lengthIndex < lengthBases.count else {
                throw InflateError.invalidLengthCode(symbol)
            }
            var length = lengthBases[lengthIndex]
            let lengthExtra = lengthExtraBits[lengthIndex]
            if lengthExtra > 0 {
                length += try reader.bits(lengthExtra)
            }

            let distanceSymbol = try distanceTree.decode(&reader)
            guard distanceSymbol >= 0, distanceSymbol < distanceBases.count else {
                throw InflateError.invalidDistanceCode(distanceSymbol)
            }
            var distance = distanceBases[distanceSymbol]
            let distanceExtra = distanceExtraBits[distanceSymbol]
            if distanceExtra > 0 {
                distance += try reader.bits(distanceExtra)
            }
            guard distance <= output.count, distance > 0 else {
                throw InflateError.distanceTooFarBack
            }
            guard output.count + length <= limit else {
                throw InflateError.outputTooLarge(limit: limit)
            }
            var copyIndex = output.count - distance
            for _ in 0..<length {
                output.append(output[copyIndex])
                copyIndex += 1
            }
        }
    }
}

// MARK: - Bit reader

struct BitReader {
    let bytes: [UInt8]
    private(set) var byteIndex = 0
    private var bitBuffer: UInt32 = 0
    private var bitCount = 0

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    mutating func bits(_ count: Int) throws -> Int {
        precondition(count >= 0 && count <= 16)
        while bitCount < count {
            guard byteIndex < bytes.count else { throw InflateError.unexpectedEnd }
            bitBuffer |= UInt32(bytes[byteIndex]) << UInt32(bitCount)
            byteIndex += 1
            bitCount += 8
        }
        let mask: UInt32 = count == 0 ? 0 : (1 << UInt32(count)) - 1
        let value = bitBuffer & mask
        bitBuffer >>= UInt32(count)
        bitCount -= count
        return Int(value)
    }

    mutating func byte() throws -> UInt8 {
        if bitCount == 0 {
            guard byteIndex < bytes.count else { throw InflateError.unexpectedEnd }
            defer { byteIndex += 1 }
            return bytes[byteIndex]
        }
        return UInt8(try bits(8))
    }

    mutating func alignToByte() {
        let drop = bitCount % 8
        if drop > 0 {
            bitBuffer >>= UInt32(drop)
            bitCount -= drop
        }
    }
}

// MARK: - Huffman

struct Huffman {
    private let counts: [Int]
    private let symbols: [Int]
    private let isEmpty: Bool

    init(lengths: [Int], allowEmpty: Bool = false) throws {
        var counts = [Int](repeating: 0, count: 16)
        for length in lengths {
            guard length >= 0, length <= 15 else { throw InflateError.invalidHuffmanCode }
            if length > 0 { counts[length] += 1 }
        }

        // Check for an over-subscribed code set.
        var left = 1
        for length in 1...15 {
            left <<= 1
            left -= counts[length]
            if left < 0 { throw InflateError.invalidHuffmanCode }
        }

        var offsets = [Int](repeating: 0, count: 16)
        for length in 1..<15 {
            offsets[length + 1] = offsets[length] + counts[length]
        }

        var symbols = [Int](repeating: 0, count: lengths.count)
        for (symbol, length) in lengths.enumerated() where length > 0 {
            symbols[offsets[length]] = symbol
            offsets[length] += 1
        }

        self.counts = counts
        self.symbols = symbols
        self.isEmpty = lengths.allSatisfy { $0 == 0 }
        if isEmpty && !allowEmpty {
            throw InflateError.invalidHuffmanCode
        }
    }

    func decode(_ reader: inout BitReader) throws -> Int {
        guard !isEmpty else { throw InflateError.invalidHuffmanCode }
        var code = 0
        var first = 0
        var index = 0
        for length in 1...15 {
            code |= try reader.bits(1)
            let count = counts[length]
            if code - first < count {
                return symbols[index + (code - first)]
            }
            index += count
            first = (first + count) << 1
            code <<= 1
        }
        throw InflateError.invalidHuffmanCode
    }

    static let fixedLiteralTree: Huffman = {
        var lengths = [Int](repeating: 0, count: 288)
        for symbol in 0...143 { lengths[symbol] = 8 }
        for symbol in 144...255 { lengths[symbol] = 9 }
        for symbol in 256...279 { lengths[symbol] = 7 }
        for symbol in 280...287 { lengths[symbol] = 8 }
        // Fixed tables are valid by construction.
        return try! Huffman(lengths: lengths)
    }()

    static let fixedDistanceTree: Huffman = {
        let lengths = [Int](repeating: 5, count: 32)
        return try! Huffman(lengths: lengths)
    }()
}

// MARK: - CRC32

public enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { index -> UInt32 in
        var value = UInt32(index)
        for _ in 0..<8 {
            if value & 1 == 1 {
                value = 0xEDB88320 ^ (value >> 1)
            } else {
                value >>= 1
            }
        }
        return value
    }

    public static func checksum(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in bytes {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }

    public static func checksum(_ data: Data) -> UInt32 {
        checksum([UInt8](data))
    }
}
