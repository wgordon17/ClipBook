import CommonCrypto
import CryptoKit
import Darwin
import Foundation

nonisolated enum AssetRole: String, Sendable {
    case image = "image"
    case linkPreview = "link-preview"
    case linkFavicon = "link-favicon"
}

nonisolated struct ClipBookDerivedKeys: Sendable {
    static let hkdfSalt = Data("com.ikryanov.clipbook.v2.hkdf.v1".utf8)

    let dbColumnAEADKey: SymmetricKey
    let assetFileAEADKey: SymmetricKey
    let contentKeyHMACKey: SymmetricKey
    let keyVerifierHMACKey: SymmetricKey

    init(masterKey: SymmetricKey) {
        self.dbColumnAEADKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: masterKey,
            salt: Self.hkdfSalt,
            info: Data("clipbook.db.column.aes256gcm.v1".utf8),
            outputByteCount: 32
        )
        self.assetFileAEADKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: masterKey,
            salt: Self.hkdfSalt,
            info: Data("clipbook.fs.asset.aes256gcm.v1".utf8),
            outputByteCount: 32
        )
        self.contentKeyHMACKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: masterKey,
            salt: Self.hkdfSalt,
            info: Data("clipbook.db.contentkey.hmacsha256.v1".utf8),
            outputByteCount: 32
        )
        self.keyVerifierHMACKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: masterKey,
            salt: Self.hkdfSalt,
            info: Data("clipbook.db.keyverifier.hmacsha256.v1".utf8),
            outputByteCount: 32
        )
    }
}

nonisolated struct ClipBookArchiveDerivedKeys: Sendable {
    let aeadKey: SymmetricKey
    let verifierHMACKey: SymmetricKey
}

nonisolated enum HistoryCrypto {
    static let columnFormatVersion: UInt8 = 0x01
    static let aadFormatVersion: UInt8 = 0x01
    static let archiveFormatVersion: UInt8 = 0x02
    static let contentKeyFormatVersion: UInt8 = 0x01
    static let minimumSealedColumnLength = 29
    static let archiveEntryMagic = Data("CBARC02\0".utf8)
    static let minimumSealedArchiveEntryLength = 36
    static let keyVerifierContext = Data("clipbook-key-verifier-v1".utf8)
    static let archiveKeyVerifierPrefix = "clipbook-archive-v2-verifier\0"
    static let imageDigestDomainPrefix = Data("image-v1\0".utf8)
    static let revisionBlobDomainPrefix = Data("rev-blob-v1\0".utf8)
    static let confidentialContentDomainPrefix = Data("confidential-v1\0".utf8)
    static let revisionBlobTable = "clip_revision_blobs"
    static let revisionBlobHashByteCount = 66
    static let revisionRowIntegrityFormatVersion: UInt8 = 0x01

    static let productionKDFIterations = 600_000
    static let minimumProductionKDFIterations = 100_000
    static let minimumTestKDFIterations = 1_000
    static let maximumKDFIterations = 10_000_000
    static let archiveSaltByteCount = 32
    static let archiveDerivedKeyByteCount = 32
    static let archiveAEADHKDFInfo = Data("clipbook.archive.aes256gcm.v2".utf8)
    static let archiveKeyVerifierHKDFInfo = Data("clipbook.archive.keyverifier.hmacsha256.v2".utf8)

    static func columnAAD(table: String, column: String, clipID: UUID) -> Data {
        let tableUTF8 = Data(table.utf8)
        let columnUTF8 = Data(column.utf8)
        precondition(tableUTF8.count <= Int(UInt8.max), "Table identifier exceeds UInt8 length bound")
        precondition(columnUTF8.count <= Int(UInt8.max), "Column identifier exceeds UInt8 length bound")

        var aad = Data(capacity: 1 + 1 + tableUTF8.count + 1 + columnUTF8.count + 16)
        aad.append(aadFormatVersion)
        aad.append(UInt8(tableUTF8.count))
        aad.append(tableUTF8)
        aad.append(UInt8(columnUTF8.count))
        aad.append(columnUTF8)
        withUnsafeBytes(of: clipID.uuid) { uuidBytes in
            aad.append(contentsOf: uuidBytes)
        }
        return aad
    }

    static func assetAAD(role: AssetRole, clipID: UUID) -> Data {
        let roleUTF8 = Data(role.rawValue.utf8)
        precondition(roleUTF8.count <= Int(UInt8.max), "Asset role identifier exceeds UInt8 length bound")

        var aad = Data(capacity: 1 + 1 + roleUTF8.count + 16)
        aad.append(aadFormatVersion)
        aad.append(UInt8(roleUTF8.count))
        aad.append(roleUTF8)
        withUnsafeBytes(of: clipID.uuid) { uuidBytes in
            aad.append(contentsOf: uuidBytes)
        }
        return aad
    }

    static func sealColumn(
        _ plaintext: Data,
        table: String,
        column: String,
        clipID: UUID,
        keys: ClipBookDerivedKeys
    ) throws -> Data {
        let aad = columnAAD(table: table, column: column, clipID: clipID)
        return try sealVersioned(plaintext, aad: aad, key: keys.dbColumnAEADKey)
    }

    static func openColumn(
        _ blob: Data,
        table: String,
        column: String,
        clipID: UUID,
        keys: ClipBookDerivedKeys
    ) throws -> Data {
        let aad = columnAAD(table: table, column: column, clipID: clipID)
        return try openVersioned(blob, aad: aad, key: keys.dbColumnAEADKey)
    }

    /// The version byte followed by the `AES.GCM` combined box.
    private static func sealVersioned(_ plaintext: Data, aad: Data, key: SymmetricKey) throws -> Data {
        let nonce = AES.GCM.Nonce()
        let sealedBox: AES.GCM.SealedBox
        do {
            sealedBox = try AES.GCM.seal(
                plaintext,
                using: key,
                nonce: nonce,
                authenticating: aad
            )
        } catch {
            throw HistoryStoreError.authenticationFailed
        }

        guard let combined = sealedBox.combined else {
            throw HistoryStoreError.authenticationFailed
        }

        var blob = Data(capacity: 1 + combined.count)
        blob.append(columnFormatVersion)
        blob.append(combined)
        return blob
    }

    private static func openVersioned(_ blob: Data, aad: Data, key: SymmetricKey) throws -> Data {
        guard blob.count >= minimumSealedColumnLength,
              blob.first == columnFormatVersion else {
            throw HistoryStoreError.authenticationFailed
        }

        do {
            let sealedBox = try AES.GCM.SealedBox(combined: blob.dropFirst())
            return try AES.GCM.open(
                sealedBox,
                using: key,
                authenticating: aad
            )
        } catch {
            throw HistoryStoreError.authenticationFailed
        }
    }

    // MARK: - Revision blobs and rows

    /// Whether the identifier is the one a revision blob of the given kind gets:
    /// `e:` and a keyed digest for sealed blobs, `p:` and a SHA-256 for plain ones.
    static func isValidRevisionBlobHash(_ hash: String, encrypted: Bool) -> Bool {
        let bytes = Array(hash.utf8)
        guard bytes.count == revisionBlobHashByteCount,
              bytes[0] == (encrypted ? UInt8(ascii: "e") : UInt8(ascii: "p")),
              bytes[1] == UInt8(ascii: ":") else {
            return false
        }
        return bytes.dropFirst(2).allSatisfy { byte in
            (0x30...0x39).contains(byte) || (0x61...0x66).contains(byte)
        }
    }

    static func revisionBlobHash(
        forPlaintext data: Data,
        encrypted: Bool,
        keys: ClipBookDerivedKeys?
    ) throws -> String {
        guard encrypted else {
            return "p:" + ContentDigest.sha256(data)
        }
        guard let keys else {
            throw HistoryStoreError.encryptionKeyUnavailable(.notFound)
        }
        return "e:" + keyedDigest(domain: revisionBlobDomainPrefix, data: data, keys: keys)
    }

    /// Binds a sealed revision blob to its own identifier. A hash that is too
    /// long to frame is refused rather than trapping, since it comes from a row.
    static func revisionBlobAAD(hash: String) throws -> Data {
        let tableUTF8 = Data(revisionBlobTable.utf8)
        let hashUTF8 = Data(hash.utf8)
        guard hashUTF8.count <= Int(UInt8.max) else {
            throw HistoryStoreError.authenticationFailed
        }

        var aad = Data(capacity: 1 + 1 + tableUTF8.count + 1 + hashUTF8.count)
        aad.append(aadFormatVersion)
        aad.append(UInt8(tableUTF8.count))
        aad.append(tableUTF8)
        aad.append(UInt8(hashUTF8.count))
        aad.append(hashUTF8)
        return aad
    }

    static func sealRevisionBlob(_ compressedBytes: Data, hash: String, keys: ClipBookDerivedKeys) throws -> Data {
        guard isValidRevisionBlobHash(hash, encrypted: true) else {
            throw HistoryStoreError.authenticationFailed
        }
        return try sealVersioned(
            compressedBytes,
            aad: try revisionBlobAAD(hash: hash),
            key: keys.dbColumnAEADKey
        )
    }

    static func openRevisionBlob(_ storedBytes: Data, hash: String, keys: ClipBookDerivedKeys) throws -> Data {
        guard isValidRevisionBlobHash(hash, encrypted: true) else {
            throw HistoryStoreError.authenticationFailed
        }
        return try openVersioned(
            storedBytes,
            aad: try revisionBlobAAD(hash: hash),
            key: keys.dbColumnAEADKey
        )
    }

    /// What a sealed revision row's `integrity` column holds, so the row's
    /// kind, sensitivity and blob identifiers cannot be changed or moved to
    /// another clip without the seal failing.
    static func revisionRowIntegrityPlaintext(
        kind: String,
        sensitivity: String?,
        textHash: String?,
        htmlHash: String?,
        rtfHash: String?
    ) -> Data {
        var plaintext = Data([revisionRowIntegrityFormatVersion])
        for field in [kind, sensitivity ?? "", textHash ?? "", htmlHash ?? "", rtfHash ?? ""] {
            appendFramed(Data(field.utf8), to: &plaintext)
        }
        return plaintext
    }

    /// Identifies the exact confidential payload of an item, with the text of an
    /// image or file left out because it is read in after the item is saved.
    /// Unlike `contentKey` it tells apart links that differ only in a fragment.
    static func confidentialContentKey(
        kind: ClipboardKind,
        text: String?,
        html: String?,
        rtfData: Data?,
        keys: ClipBookDerivedKeys
    ) -> Data {
        var hmac = HMAC<SHA256>(key: keys.contentKeyHMACKey)
        hmac.update(data: confidentialContentDomainPrefix)
        var framed = Data()
        appendFramed(Data(kind.rawValue.utf8), to: &framed)
        appendFramed(Data((text ?? "").utf8), to: &framed)
        appendFramed(Data((html ?? "").utf8), to: &framed)
        appendFramed(rtfData ?? Data(), to: &framed)
        hmac.update(data: framed)
        return Data(hmac.finalize())
    }

    private static func appendFramed(_ field: Data, to data: inout Data) {
        var lengthBE = UInt32(truncatingIfNeeded: field.count).bigEndian
        withUnsafeBytes(of: &lengthBE) { lengthBytes in
            data.append(contentsOf: lengthBytes)
        }
        data.append(field)
    }

    private static func keyedDigest(domain: Data, data: Data, keys: ClipBookDerivedKeys) -> String {
        var hmac = HMAC<SHA256>(key: keys.contentKeyHMACKey)
        hmac.update(data: domain)
        hmac.update(data: data)
        return lowercaseHexString(hmac.finalize())
    }

    static func makeKeyVerifier(keys: ClipBookDerivedKeys) -> Data {
        let mac = HMAC<SHA256>.authenticationCode(
            for: keyVerifierContext,
            using: keys.keyVerifierHMACKey
        )
        return Data(mac)
    }

    static func verifyKeyVerifier(_ verifier: Data, keys: ClipBookDerivedKeys) -> Bool {
        guard verifier.count == SHA256.byteCount else {
            return false
        }
        return HMAC<SHA256>.isValidAuthenticationCode(
            verifier,
            authenticating: keyVerifierContext,
            using: keys.keyVerifierHMACKey
        )
    }

    static func imageDigest(forPNGData pngData: Data, keys: ClipBookDerivedKeys) -> String {
        keyedDigest(domain: imageDigestDomainPrefix, data: pngData, keys: keys)
    }

    static func contentKey(
        kind: ClipboardKind,
        canonicalContent: String,
        htmlDigest: String?,
        keys: ClipBookDerivedKeys
    ) -> Data {
        let kindUTF8 = Data(kind.rawValue.utf8)
        precondition(kindUTF8.count <= Int(UInt8.max), "ClipboardKind identifier exceeds UInt8 length bound")

        let htmlDigestUTF8 = Data((htmlDigest ?? "").utf8)
        precondition(UInt64(htmlDigestUTF8.count) <= UInt64(UInt32.max), "htmlDigest exceeds UInt32 length bound")

        var header = Data(capacity: 1 + 1 + kindUTF8.count + 4)
        header.append(contentKeyFormatVersion)
        header.append(UInt8(kindUTF8.count))
        header.append(kindUTF8)
        var htmlDigestLengthBE = UInt32(htmlDigestUTF8.count).bigEndian
        withUnsafeBytes(of: &htmlDigestLengthBE) { lengthBytes in
            header.append(contentsOf: lengthBytes)
        }

        var hmac = HMAC<SHA256>(key: keys.contentKeyHMACKey)
        hmac.update(data: header)
        hmac.update(data: htmlDigestUTF8)
        hmac.update(data: Data(canonicalContent.utf8))
        return Data(hmac.finalize())
    }

    static func deriveArchiveKeys(
        passphrase: String,
        salt: Data,
        iterations: Int,
        archiveID: UUID,
        allowTestIterations: Bool = false
    ) throws -> ClipBookArchiveDerivedKeys {
        let nfc = passphrase.precomposedStringWithCanonicalMapping
        let minIterations = allowTestIterations ? minimumTestKDFIterations : minimumProductionKDFIterations
        guard !nfc.isEmpty,
              salt.count == archiveSaltByteCount,
              (minIterations...maximumKDFIterations).contains(iterations) else {
            throw HistoryStoreError.invalidArchiveKeyParameters
        }

        var nfcCString = nfc.utf8CString
        defer {
            nfcCString.withUnsafeMutableBytes { buffer in
                if let base = buffer.baseAddress {
                    _ = memset_s(base, buffer.count, 0, buffer.count)
                }
            }
        }

        var derivedBytes = [UInt8](repeating: 0, count: archiveDerivedKeyByteCount)
        defer {
            derivedBytes.withUnsafeMutableBytes { buffer in
                if let base = buffer.baseAddress {
                    _ = memset_s(base, buffer.count, 0, buffer.count)
                }
            }
        }

        let kdfStatus: Int32 = nfcCString.withUnsafeBufferPointer { passwordBuffer in
            let passwordLength = max(0, passwordBuffer.count - 1)
            return salt.withUnsafeBytes { saltRawBuffer in
                let saltPtr = saltRawBuffer.bindMemory(to: UInt8.self).baseAddress
                return CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passwordBuffer.baseAddress,
                    passwordLength,
                    saltPtr,
                    saltRawBuffer.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    UInt32(iterations),
                    &derivedBytes,
                    archiveDerivedKeyByteCount
                )
            }
        }

        guard kdfStatus == kCCSuccess else {
            throw HistoryStoreError.invalidArchiveKeyParameters
        }

        let archiveMasterKey = derivedBytes.withUnsafeBytes { SymmetricKey(data: $0) }
        let hkdfSalt = Data(archiveID.uuidString.lowercased().utf8)
        let aeadKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: archiveMasterKey,
            salt: hkdfSalt,
            info: archiveAEADHKDFInfo,
            outputByteCount: 32
        )
        let verifierHMACKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: archiveMasterKey,
            salt: hkdfSalt,
            info: archiveKeyVerifierHKDFInfo,
            outputByteCount: 32
        )
        return ClipBookArchiveDerivedKeys(aeadKey: aeadKey, verifierHMACKey: verifierHMACKey)
    }

    static func archiveEntryAAD(
        archiveID: UUID,
        manifestDigest: Data,
        relativePath: String
    ) throws -> Data {
        let pathUTF8 = Data(relativePath.utf8)
        guard manifestDigest.count == SHA256.byteCount,
              pathUTF8.count <= Int(UInt16.max) else {
            throw HistoryStoreError.invalidArchiveKeyParameters
        }

        var aad = Data(capacity: 1 + 16 + SHA256.byteCount + 2 + pathUTF8.count)
        aad.append(archiveFormatVersion)
        withUnsafeBytes(of: archiveID.uuid) { uuidBytes in
            aad.append(contentsOf: uuidBytes)
        }
        aad.append(manifestDigest)
        var pathLengthBE = UInt16(pathUTF8.count).bigEndian
        withUnsafeBytes(of: &pathLengthBE) { lengthBytes in
            aad.append(contentsOf: lengthBytes)
        }
        aad.append(pathUTF8)
        return aad
    }

    static func sealArchiveEntry(
        _ plaintext: Data,
        key: SymmetricKey,
        archiveID: UUID,
        manifestDigest: Data,
        relativePath: String
    ) throws -> Data {
        let aad = try archiveEntryAAD(
            archiveID: archiveID,
            manifestDigest: manifestDigest,
            relativePath: relativePath
        )
        let nonce = AES.GCM.Nonce()
        let sealedBox: AES.GCM.SealedBox
        do {
            sealedBox = try AES.GCM.seal(
                plaintext,
                using: key,
                nonce: nonce,
                authenticating: aad
            )
        } catch {
            throw HistoryStoreError.authenticationFailed
        }

        guard let combined = sealedBox.combined else {
            throw HistoryStoreError.authenticationFailed
        }

        var blob = Data(capacity: archiveEntryMagic.count + combined.count)
        blob.append(archiveEntryMagic)
        blob.append(combined)
        return blob
    }

    static func openArchiveEntry(
        _ blob: Data,
        key: SymmetricKey,
        archiveID: UUID,
        manifestDigest: Data,
        relativePath: String
    ) throws -> Data {
        let aad = try archiveEntryAAD(
            archiveID: archiveID,
            manifestDigest: manifestDigest,
            relativePath: relativePath
        )
        guard blob.count >= minimumSealedArchiveEntryLength,
              blob.prefix(archiveEntryMagic.count) == archiveEntryMagic else {
            throw HistoryStoreError.authenticationFailed
        }

        do {
            let sealedBox = try AES.GCM.SealedBox(combined: blob.dropFirst(archiveEntryMagic.count))
            return try AES.GCM.open(
                sealedBox,
                using: key,
                authenticating: aad
            )
        } catch {
            throw HistoryStoreError.authenticationFailed
        }
    }

    static func makeArchiveKeyVerifier(verifierKey: SymmetricKey, archiveID: UUID) -> Data {
        let context = Data((archiveKeyVerifierPrefix + archiveID.uuidString.lowercased()).utf8)
        let mac = HMAC<SHA256>.authenticationCode(for: context, using: verifierKey)
        return Data(mac)
    }

    static func verifyArchiveKeyVerifier(
        _ verifier: Data,
        verifierKey: SymmetricKey,
        archiveID: UUID
    ) -> Bool {
        guard verifier.count == SHA256.byteCount else {
            return false
        }
        let context = Data((archiveKeyVerifierPrefix + archiveID.uuidString.lowercased()).utf8)
        return HMAC<SHA256>.isValidAuthenticationCode(
            verifier,
            authenticating: context,
            using: verifierKey
        )
    }

    private static func lowercaseHexString<Bytes: Sequence>(_ bytes: Bytes) -> String where Bytes.Element == UInt8 {
        var ascii = [UInt8]()
        ascii.reserveCapacity(64)
        for byte in bytes {
            let high = byte >> 4
            let low = byte & 0x0F
            ascii.append(high < 10 ? (0x30 + high) : (0x61 + (high - 10)))
            ascii.append(low < 10 ? (0x30 + low) : (0x61 + (low - 10)))
        }
        return String(decoding: ascii, as: UTF8.self)
    }
}
