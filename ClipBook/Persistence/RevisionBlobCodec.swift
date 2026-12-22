import Compression
import Foundation

nonisolated enum RevisionBlobCodecError: Error, Equatable, Sendable {
    case outputLimitExceeded
    case corruptedData
    case lengthMismatch
    case checksumMismatch
}

/// Compresses the bodies of revisions with LZFSE and reads them back within a
/// fixed limit, so a damaged or hostile blob cannot grow without bound.
nonisolated enum RevisionBlobCodec {
    static let defaultMaxOutputBytes = 16 * 1024 * 1024

    private static let rawThreshold = 128
    private static let chunkSize = 64 * 1024

    static func encode(
        _ data: Data
    ) throws -> (compression: RevisionBlobCompression, bytes: Data, sha256Hex: String, rawByteLength: Int) {
        let body = try encodeBody(data)
        return (body.compression, body.bytes, ContentDigest.sha256(data), data.count)
    }

    /// Compresses `data` when that makes it smaller and keeps it as it is
    /// otherwise.
    static func encodeBody(
        _ data: Data,
        maxInputBytes: Int = defaultMaxOutputBytes
    ) throws -> (compression: RevisionBlobCompression, bytes: Data) {
        guard data.count <= maxInputBytes else {
            throw RevisionBlobCodecError.outputLimitExceeded
        }
        guard data.count >= rawThreshold, let compressed = try compress(data), compressed.count < data.count else {
            return (.raw, data)
        }
        return (.lzfse, compressed)
    }

    /// `willProduceOutput` is called with the size the output would reach
    /// before each chunk is added to it, so a caller can refuse the chunk.
    static func decode(
        bytes: Data,
        compression: RevisionBlobCompression,
        expectedRawByteLength: Int? = nil,
        expectedSHA256Hex: String? = nil,
        maxOutputBytes: Int = defaultMaxOutputBytes,
        willProduceOutput: ((Int) throws -> Void)? = nil
    ) throws -> Data {
        let output: Data
        switch compression {
        case .raw:
            guard bytes.count <= maxOutputBytes else {
                throw RevisionBlobCodecError.outputLimitExceeded
            }
            try willProduceOutput?(bytes.count)
            output = bytes
        case .lzfse:
            output = try decompress(bytes, maxOutputBytes: maxOutputBytes, willProduceOutput: willProduceOutput)
        }
        if let expectedRawByteLength, output.count != expectedRawByteLength {
            throw RevisionBlobCodecError.lengthMismatch
        }
        if let expectedSHA256Hex, ContentDigest.sha256(output) != expectedSHA256Hex {
            throw RevisionBlobCodecError.checksumMismatch
        }
        return output
    }

    /// Returns nil when compressing does not shrink the data, which is known
    /// before the whole stream has been written.
    private static func compress(_ data: Data) throws -> Data? {
        var compressed = Data()
        var exceedsInput = false
        do {
            let filter = try OutputFilter(.compress, using: .lzfse, bufferCapacity: chunkSize) { chunk in
                guard let chunk else {
                    return
                }
                compressed.append(chunk)
                if compressed.count >= data.count {
                    exceedsInput = true
                }
            }
            var offset = data.startIndex
            while offset < data.endIndex, !exceedsInput {
                let end = data.index(offset, offsetBy: chunkSize, limitedBy: data.endIndex) ?? data.endIndex
                try filter.write(data[offset..<end])
                offset = end
            }
            if !exceedsInput {
                try filter.finalize()
            }
        } catch {
            throw RevisionBlobCodecError.corruptedData
        }
        return exceedsInput ? nil : compressed
    }

    private static func decompress(
        _ bytes: Data,
        maxOutputBytes: Int,
        willProduceOutput: ((Int) throws -> Void)?
    ) throws -> Data {
        var offset = bytes.startIndex
        let filter: InputFilter<Data>
        do {
            filter = try InputFilter(.decompress, using: .lzfse, bufferCapacity: chunkSize) { length in
                let end = bytes.index(offset, offsetBy: length, limitedBy: bytes.endIndex) ?? bytes.endIndex
                defer { offset = end }
                return bytes[offset..<end]
            }
        } catch {
            throw RevisionBlobCodecError.corruptedData
        }

        var accumulated = Data()
        while true {
            let chunk: Data?
            do {
                chunk = try filter.readData(ofLength: chunkSize)
            } catch {
                throw RevisionBlobCodecError.corruptedData
            }
            guard let chunk, !chunk.isEmpty else {
                return accumulated
            }
            guard accumulated.count + chunk.count <= maxOutputBytes else {
                throw RevisionBlobCodecError.outputLimitExceeded
            }
            try willProduceOutput?(accumulated.count + chunk.count)
            accumulated.append(chunk)
        }
    }
}

nonisolated extension EncodedRevisionPayload {
    static func encode(text: String?, html: String?, rtfData: Data?) throws -> EncodedRevisionPayload {
        EncodedRevisionPayload(
            text: try text.map { try Slot.encode(Data($0.utf8)) },
            html: try html.map { try Slot.encode(Data($0.utf8)) },
            rtfData: try rtfData.map { try Slot.encode($0) }
        )
    }

    func decode(
        maxOutputBytes: Int = RevisionBlobCodec.defaultMaxOutputBytes
    ) throws -> (text: String?, html: String?, rtfData: Data?) {
        (
            text: try text.map { try $0.decodedString(maxOutputBytes: maxOutputBytes) },
            html: try html.map { try $0.decodedString(maxOutputBytes: maxOutputBytes) },
            rtfData: try rtfData.map { try $0.decodedData(maxOutputBytes: maxOutputBytes) }
        )
    }
}

nonisolated extension EncodedRevisionPayload.Slot {
    fileprivate static func encode(_ data: Data) throws -> EncodedRevisionPayload.Slot {
        let encoded = try RevisionBlobCodec.encode(data)
        return EncodedRevisionPayload.Slot(
            compression: encoded.compression,
            bytes: encoded.bytes,
            rawByteLength: encoded.rawByteLength
        )
    }

    fileprivate func decodedData(maxOutputBytes: Int) throws -> Data {
        try RevisionBlobCodec.decode(
            bytes: bytes,
            compression: compression,
            expectedRawByteLength: rawByteLength,
            maxOutputBytes: maxOutputBytes
        )
    }

    fileprivate func decodedString(maxOutputBytes: Int) throws -> String {
        guard let string = String(data: try decodedData(maxOutputBytes: maxOutputBytes), encoding: .utf8) else {
            throw RevisionBlobCodecError.corruptedData
        }
        return string
    }
}

nonisolated extension EncodedRevisionSnapshot {
    static func encode(_ snapshot: ClipboardRevisionSnapshot) throws -> EncodedRevisionSnapshot {
        EncodedRevisionSnapshot(
            summary: snapshot.summary,
            payload: try EncodedRevisionPayload.encode(
                text: snapshot.text,
                html: snapshot.html,
                rtfData: snapshot.rtfData
            )
        )
    }

    func decodedSnapshot() throws -> ClipboardRevisionSnapshot {
        let decoded = try payload.decode()
        return ClipboardRevisionSnapshot(
            summary: summary,
            text: decoded.text,
            html: decoded.html,
            rtfData: decoded.rtfData
        )
    }
}
