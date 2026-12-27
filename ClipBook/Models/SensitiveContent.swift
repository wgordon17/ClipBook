import AppKit
import CryptoKit
import Foundation

/// What the user said about an item, which always wins over what the app
/// detects on its own. An item the user said nothing about has none.
nonisolated enum ItemSensitivity: String, Codable, Hashable, Sendable {
    /// The whole content is hidden.
    case sensitive
    /// Nothing is hidden, whatever the content looks like.
    case notSensitive
}

/// Hides passwords, keys and tokens in the text the history shows. Only what
/// is drawn on screen is masked: pasting, copying, dragging and searching all
/// work with the real content.
nonisolated enum SensitiveContent {
    /// A fully hidden item always shows the same number of dots, so the length
    /// of the secret is not given away.
    static let wholeMask = String(repeating: maskCharacter, count: 12)
    static let inlineMask = String(repeating: maskCharacter, count: 8)
    /// A card number keeps its last four digits, the way a receipt shows it,
    /// so cards can be told apart. The groups before them are always three,
    /// whatever the length of the number.
    private static let cardNumberMask = Array(
        repeating: String(repeating: maskCharacter, count: 4),
        count: 3
    ).joined(separator: " ")
    // A circle rather than a bullet: it is bigger, and it is rare in text, so
    // a row of them is told apart from the text around it.
    private static let maskCharacter = "●"
    private static let maskExpression = try! NSRegularExpression(
        pattern: "\(maskCharacter){\(inlineMask.count),}|\(cardNumberMask)(?= \\d{4}(?!\\d))"
    )

    // The circle is as tall as a capital letter, which is too heavy for a row of
    // them, so the dots are drawn smaller than the text and lifted to stay in
    // the middle of the line.
    private static let maskFontScale: CGFloat = 0.42
    private static let maskBaselineOffsetScale: CGFloat = 0.19
    private static let maskSpacing: CGFloat = 3

    /// What the dots are drawn with in text of the given font, besides their
    /// color.
    @MainActor
    static func maskAttributes(for font: NSFont) -> [NSAttributedString.Key: Any] {
        [
            .font: NSFontManager.shared.convert(font, toSize: font.pointSize * maskFontScale),
            .baselineOffset: font.pointSize * maskBaselineOffsetScale,
            .kern: maskSpacing
        ]
    }

    /// Sets the dots in `range` apart from the text right before them by the
    /// space there is between the dots themselves.
    @MainActor
    static func addSpacing(beforeMaskAt range: NSRange, in attributedText: NSMutableAttributedString) {
        guard range.location > 0 else {
            return
        }

        let precedingCharacter = (attributedText.string as NSString)
            .rangeOfComposedCharacterSequence(at: range.location - 1)
        attributedText.addAttribute(.kern, value: maskSpacing, range: precedingCharacter)
    }

    @MainActor
    static func applyMaskStyle(
        to textField: NSTextField,
        text: String,
        hidesSensitiveContent: Bool
    ) {
        guard hidesSensitiveContent, text.utf8.contains(0x97) else {
            textField.stringValue = text
            return
        }
        let ranges = maskRanges(in: text)
        guard !ranges.isEmpty else {
            textField.stringValue = text
            return
        }

        let font = textField.font ?? .systemFont(ofSize: NSFont.systemFontSize)
        let color = textField.textColor ?? .labelColor
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = textField.alignment
        paragraphStyle.lineBreakMode = textField.lineBreakMode
        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraphStyle
        ]

        let attributed = NSMutableAttributedString(string: text, attributes: baseAttributes)
        for range in ranges {
            attributed.addAttributes(maskAttributes(for: font), range: range)
            attributed.addAttribute(.foregroundColor, value: NSColor.labelColor, range: range)
            addSpacing(beforeMaskAt: range, in: attributed)
        }
        textField.attributedStringValue = attributed
    }

    static func strippingMasks(from text: String) -> String {
        guard text.utf8.contains(0x97) else {
            return text
        }
        let ranges = maskRanges(in: text)
        guard !ranges.isEmpty else {
            return text
        }
        let mutable = NSMutableString(string: text)
        for range in ranges.reversed() {
            mutable.replaceCharacters(in: range, with: "")
        }
        return (mutable as String).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Where the dots that stand for hidden content are in a text that was
    /// masked, so they can be drawn unlike the text itself.
    static func maskRanges(in maskedText: String) -> [NSRange] {
        guard maskedText.contains(maskCharacter) else {
            return []
        }

        let string = maskedText as NSString
        let fullRange = NSRange(location: 0, length: string.length)
        return maskExpression.matches(in: maskedText, range: fullRange).flatMap { match in
            // The groups of a card number are drawn one by one, so the spaces
            // between them stay as wide as in the text.
            string.substring(with: match.range).contains(" ")
                ? groupRanges(in: match.range, of: string)
                : [match.range]
        }
    }

    private static func groupRanges(in range: NSRange, of string: NSString) -> [NSRange] {
        var ranges: [NSRange] = []
        var location = range.location
        while location < NSMaxRange(range) {
            let space = string.range(
                of: " ",
                range: NSRange(location: location, length: NSMaxRange(range) - location)
            )
            let end = space.location == NSNotFound ? NSMaxRange(range) : space.location
            ranges.append(NSRange(location: location, length: end - location))
            location = end + 1
        }
        return ranges
    }

    private static func mask(for secret: SensitiveContentDetector.Secret) -> String {
        guard let ending = secret.cardNumberEnding else {
            return inlineMask
        }
        return "\(cardNumberMask) \(ending)"
    }

    // The text a row shows is searched for secrets up to `itemCharacterLimit`
    // characters, and the preview, which shows far more, up to
    // `previewCharacterLimit`. Whether an item holds a secret at all is decided
    // over the preview's reach: the preview masks only an item that holds one,
    // so a secret past a row's reach would otherwise show in it unmasked.
    private static let itemCharacterLimit = 4_000
    static let previewCharacterLimit = 200_000
    static let maxEncryptionScanUTF16Length = 16 * 1024 * 1024
    // A secret that begins inside a limit may end after it, so the search goes
    // on this far past it. The longest tokens and keys are shorter.
    private static let straddlingMargin = 4_096

    /// The part of `text` to search when the first `limit` characters of it are
    /// shown. The whitespace a text begins with is not shown, so it does not
    /// count against the limit.
    private static func searchedText(_ text: String, limit: Int) -> String {
        // The byte count is known without walking through the text, and no text
        // has fewer bytes than UTF-16 code units.
        guard text.utf8.count > limit + straddlingMargin else {
            return text
        }

        let scalars = text.unicodeScalars
        var cursor = scalars.startIndex
        var skippedUTF16 = 0
        while cursor < scalars.endIndex, skippedUTF16 < HiddenUnicode.maxScanUTF16Units {
            let scalar = scalars[cursor]
            guard scalar.isSkippableLeadingWhitespace else {
                break
            }
            skippedUTF16 += scalar.utf16.count
            scalars.formIndex(after: &cursor)
        }

        let tailPrefix = text[cursor...].scalarBoundedUTF16Prefix(limit + straddlingMargin)
        return tailPrefix.endIndex == text.endIndex ? text : String(text[..<tailPrefix.endIndex])
    }

    /// Puts the masks in place of `secrets` in a text of `length` characters,
    /// the last first so the ranges before it hold. `replace` does it for the
    /// kind of text at hand.
    private static func maskSecrets(
        _ secrets: [SensitiveContentDetector.Secret],
        inTextOfLength length: Int,
        replacing replace: (NSRange, String) -> Void
    ) {
        let bounds = NSRange(location: 0, length: length)
        for secret in secrets.reversed() {
            // A range outside the text would raise an exception.
            let clamped = NSIntersectionRange(secret.range, bounds)
            if clamped.length > 0 {
                replace(clamped, mask(for: secret))
            }
        }
    }

    static func livePreviewSecretExists(in item: ClipboardItem) -> Bool {
        guard item.kind.canHoldSensitiveContent else {
            return false
        }
        let previewText = item.scannablePreviewText
        guard SensitiveContentDetector.mayContainSecret(in: previewText) else {
            return false
        }
        return containsSecretAtRest(
            in: searchedText(previewText, limit: previewCharacterLimit),
            detectsPasswordLikeText: item.kind == .text || item.kind == .richText
        )
    }

    static func detectsPreviewSecret(in item: ClipboardItem) -> Bool {
        if let itemTitle = item.itemTitle,
           containsSecretAtRest(
               in: searchedText(itemTitle, limit: previewCharacterLimit),
               detectsPasswordLikeText: false
           ) {
            return true
        }

        switch item.kind {
        case .text, .richText, .link, .email:
            if item.containsPreviewSecret {
                return true
            }
            if let previewTitle = item.linkPreviewDetails?.title,
               containsSecretAtRest(
                   in: searchedText(previewTitle, limit: previewCharacterLimit),
                   detectsPasswordLikeText: false
               ) {
                return true
            }
            if let previewDescription = item.linkPreviewDetails?.description,
               containsSecretAtRest(
                   in: searchedText(previewDescription, limit: previewCharacterLimit),
                   detectsPasswordLikeText: false
               ) {
                return true
            }
            return false
        case .image:
            return item.containsRestSecret
        case .file:
            return item.containsRestSecret || item.filePaths.contains { path in
                containsSecretAtRest(in: path, detectsPasswordLikeText: false)
            }
        case .color:
            return false
        }
    }

    static func containsSecretAtRest(in text: String?, detectsPasswordLikeText: Bool) -> Bool {
        guard let text, !text.isEmpty else {
            return false
        }
        if text.utf8.count > maxEncryptionScanUTF16Length,
           text.utf16.count > maxEncryptionScanUTF16Length {
            return true
        }
        guard SensitiveContentDetector.mayContainSecret(in: text) else {
            return false
        }
        let key = restVerdictCacheKey(for: text, detectsPasswordLikeText: detectsPasswordLikeText)
        if let cached = restVerdictCache.object(forKey: key) {
            return cached.containsSecret
        }
        let hasSecret = !SensitiveContentDetector.secrets(
            in: text,
            detectsPasswordLikeText: detectsPasswordLikeText
        ).isEmpty
        restVerdictCache.setObject(hasSecret ? .yes : .no, forKey: key)
        return hasSecret
    }

    static func detectsBodySecretAtRest(
        kind: ClipboardKind,
        text: String?,
        qrCodeText: String?,
        html: String?,
        rtfData: Data? = nil
    ) -> Bool {
        if containsSecretAtRest(in: text, detectsPasswordLikeText: kind == .text || kind == .richText) {
            return true
        }
        if containsSecretAtRest(in: qrCodeText, detectsPasswordLikeText: false) {
            return true
        }
        if containsSecretAtRest(in: html, detectsPasswordLikeText: false) {
            return true
        }
        if let rtfData, !rtfData.isEmpty {
            if rtfData.count > maxEncryptionScanUTF16Length * 4 {
                return true
            }
            let rtfString = String(decoding: rtfData, as: UTF8.self)
            if containsSecretAtRest(in: rtfString, detectsPasswordLikeText: false) {
                return true
            }
        }
        return false
    }

    static func detectsAnySecretAtRest(in item: ClipboardItem) -> Bool {
        if item.containsRestSecret {
            return true
        }
        if containsSecretAtRest(in: item.title, detectsPasswordLikeText: false) {
            return true
        }
        if let linkPreview = item.linkPreviewDetails {
            if containsSecretAtRest(in: linkPreview.url, detectsPasswordLikeText: false)
                || containsSecretAtRest(in: linkPreview.title, detectsPasswordLikeText: false)
                || containsSecretAtRest(in: linkPreview.description, detectsPasswordLikeText: false) {
                return true
            }
        }
        for path in item.filePaths {
            if containsSecretAtRest(in: path, detectsPasswordLikeText: false) {
                return true
            }
        }
        return false
    }

    static func shouldEncryptAtRest(_ item: ClipboardItem) -> Bool {
        switch item.sensitivity {
        case .sensitive:
            return true
        case .notSensitive:
            return false
        case .none:
            return detectsAnySecretAtRest(in: item)
        }
    }

    /// Whether `transform` made a text of `previous` that shows more of a secret
    /// than the item did, or that keeps one where it is no longer found.
    static func losesTrackOfSecret(
        from previous: ClipboardItem,
        to updated: ClipboardItem,
        through transform: ClipboardTextTransform
    ) -> Bool {
        let isStillProtected = shouldEncryptAtRest(updated)
        let rtf = previous.rtfData.map { String(decoding: $0, as: UTF8.self) }
        // Bodies this large count as secrets without being searched.
        guard [previous.text, updated.text, previous.html, rtf].allSatisfy({
            ($0?.utf8.count ?? 0) <= maxEncryptionScanUTF16Length
        }) else {
            return transform.contentUse != .replaces && !isStillProtected
        }

        let previousRanges = secretRanges(of: previous)
        let ranges = secretRanges(of: updated)
        let previousText = (previous.text ?? "") as NSString
        // The secrets found in the text, and the ones that only the formatting gave away.
        let textSecrets = Set(Set(previousRanges.map(previousText.substring)).filter { !isPlaceholder($0) }.map(SecretKey.init))
        let formatSecrets = formatSecrets(html: previous.html, rtf: rtf).subtracting(textSecrets)
        // A word such as "password" in the place of a URL's password. Other text has the word as well, so where it
        // shows says nothing.
        let commonWords = Set(
            previousRanges.map(previousText.substring).filter(SensitiveContentDetector.isPlaceholder).map(SecretKey.init)
        )

        // Each is searched for in the whole text, so a great many in a long one are not told apart.
        let length = (updated.text ?? "").utf16.count
        guard (textSecrets.count + formatSecrets.count) * (length + ranges.count) <= 50_000_000 else {
            return transform.contentUse != .replaces
        }

        let before = SecretReading(text: previous.text ?? "", secretRanges: previousRanges)
        let after = SecretReading(text: updated.text ?? "", secretRanges: ranges)
        for secret in textSecrets.union(formatSecrets) {
            let isFromText = textSecrets.contains(secret)
            // A word that only the formatting takes for a secret, and that has no digit, is more likely the type of
            // a field in some code. It counts only where the result shows it anew.
            let isCertain = isFromText || secret.value.contains(where: \.isNumber)
            let shownCount = after.shownCount(of: secret)
            if shownCount > 0, !commonWords.contains(secret),
               (isCertain && !isStillProtected) || shownCount > before.shownCount(of: secret) {
                return true
            }
            if transform.contentUse == .rewrites, isCertain, !after.finds(secret),
               isFromText || before.shownCount(of: secret) > 0 {
                return true
            }
        }
        return transform.contentUse == .extracts
            && extractsPartOfSecret(textSecrets, before: before, after: after, through: transform)
    }

    private static func secretRanges(of item: ClipboardItem) -> [NSRange] {
        SensitiveContentDetector.secrets(
            in: item.text ?? "",
            detectsPasswordLikeText: item.kind == .text || item.kind == .richText
        ).map(\.range)
    }

    /// Whether a line of the result is there because of a secret, and is not one
    /// where that secret is found. The same transform of the text without its
    /// secrets tells which lines are not.
    private static func extractsPartOfSecret(
        _ secrets: Set<SecretKey>,
        before: SecretReading,
        after: SecretReading,
        through transform: ClipboardTextTransform
    ) -> Bool {
        let harmlessLines = Set(transform.apply(to: before.shownText).split(separator: "\n"))
        let lines = Set(after.text.split(separator: "\n")).subtracting(harmlessLines)
        guard lines.count * secrets.count <= 1_000_000 else {
            return true
        }
        return lines.contains { line in
            let line = String(line)
            guard SecretKey(line).isFolded else {
                return false
            }
            let ranges = SensitiveContentDetector.secrets(in: line, detectsPasswordLikeText: false).map(\.range)
            return !secrets.contains(where: SecretReading(text: line, secretRanges: ranges).finds)
        }
    }

    /// The secrets in the formatting of an item, also as an address spells them.
    private static func formatSecrets(html: String?, rtf: String?) -> Set<SecretKey> {
        var secrets: [String] = []
        if let rtf {
            secrets += SensitiveContentDetector.secrets(in: rtf, detectsPasswordLikeText: false).map {
                (rtf as NSString).substring(with: $0.range)
            }
        }
        if let html {
            let string = html as NSString
            for range in SensitiveContentDetector.secrets(in: html, detectsPasswordLikeText: false).map(\.range) {
                var secret = string.substring(with: range)
                // The detector ends a secret at a semicolon, which leaves the start of an entity on it.
                if NSMaxRange(range) < string.length, string.character(at: NSMaxRange(range)) == 0x3B {
                    secret = secret.replacingOccurrences(of: "&[a-zA-Z0-9#]+$", with: "", options: .regularExpression)
                }
                secrets.append(ClipboardTextTransform.decodeHTMLEntities(secret))
            }
        }
        let encoded = secrets.compactMap { $0.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) }
        return Set((secrets + encoded).filter {
            !isPlaceholder($0) && !SensitiveContentDetector.isPlaceholder($0)
        }.map(SecretKey.init))
    }

    /// Whether what was found is only a word that stands for a secret, with the
    /// Markdown marks around it that the detector takes for a part of it. The
    /// word alone is found only in the place of a URL's password, which it is.
    private static func isPlaceholder(_ secret: String) -> Bool {
        !SensitiveContentDetector.isPlaceholder(secret)
            && SensitiveContentDetector.isPlaceholder(secret.trimmingCharacters(in: CharacterSet(charactersIn: "`*_~")))
    }

    /// A secret by its letters and digits, which stay when a transform changes the
    /// case, the accents, the spacing or the marks between them. One with too few
    /// to tell it from other text is known by all its characters.
    private nonisolated struct SecretKey: Hashable {
        let value: String
        let isFolded: Bool

        init(_ secret: String) {
            let folded = Self.folding(secret)
            isFolded = folded.count >= 4
            value = isFolded ? folded : secret
        }

        /// The letters and digits of a text, and the marks that stand for its secrets.
        static func folding(_ text: String) -> String {
            var folded = String.UnicodeScalarView()
            let plainText = text.replacingOccurrences(of: "<br>", with: " ")
                .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            for scalar in plainText.unicodeScalars
            where scalar.properties.isAlphabetic || scalar.properties.numericType != nil || scalar == SecretReading.secretMark {
                folded.append(scalar)
            }
            return String(folded)
        }
    }

    /// A text as the interface shows it, with the secrets that are found in it hidden.
    private nonisolated struct SecretReading {
        static let secretMark: Unicode.Scalar = "\u{FFFC}"

        let text: String
        let shownText: String
        private let foldedShownText: String
        private let foundTexts: Set<String>
        private let foldedFoundTexts: Set<String>

        /// The ranges are in order and apart.
        init(text: String, secretRanges: [NSRange]) {
            let string = text as NSString
            var shown = ""
            var found: Set<String> = []
            var location = 0
            for range in secretRanges {
                shown += string.substring(with: NSRange(location: location, length: range.location - location))
                shown.unicodeScalars.append(Self.secretMark)
                found.insert(string.substring(with: range))
                location = NSMaxRange(range)
            }
            shown += string.substring(from: location)
            self.text = text
            shownText = shown
            foldedShownText = SecretKey.folding(shown)
            foundTexts = found
            foldedFoundTexts = Set(found.map(SecretKey.folding))
        }

        /// Whether one of the secrets that are found holds all of `secret`.
        func finds(_ secret: SecretKey) -> Bool {
            secret.isFolded
                ? foldedFoundTexts.contains(secret.value) || foldedFoundTexts.contains { $0.contains(secret.value) }
                : foundTexts.contains { $0.contains(secret.value) }
        }

        /// How often the text shows `secret` where it is not found to be one.
        func shownCount(of secret: SecretKey) -> Int {
            let string = (secret.isFolded ? foldedShownText : shownText) as NSString
            var count = 0
            var location = 0
            while location < string.length {
                let found = string.range(
                    of: secret.value,
                    options: .literal,
                    range: NSRange(location: location, length: string.length - location)
                )
                guard found.location != NSNotFound, found.length > 0 else {
                    break
                }
                count += 1
                location = NSMaxRange(found)
            }
            return count
        }
    }

    static func requiresEncryptedAsset(for item: ClipboardItem, role: AssetRole = .image) -> Bool {
        shouldEncryptAtRest(item) || (role == .image && item.hasUnverifiedEncryptedImageAsset)
    }

    static func isMasked(_ item: ClipboardItem, detectsAutomatically: Bool) -> Bool {
        switch item.sensitivity {
        case .sensitive:
            return true
        case .notSensitive:
            return false
        case .none:
            return detectsAutomatically && detectsPreviewSecret(in: item)
        }
    }

    /// Whether the item holds a secret anywhere in its content, which decides
    /// whether it stays out of the history. What the user said about the item
    /// wins over what is found in it.
    static func containsSensitiveContent(_ item: ClipboardItem) -> Bool {
        shouldEncryptAtRest(item)
    }

    /// The text to show in place of `text`, which is the item's content or a
    /// part of it.
    static func maskedText(
        _ text: String,
        for item: ClipboardItem,
        detectsAutomatically: Bool,
        characterLimit: Int = itemCharacterLimit
    ) -> String {
        switch item.sensitivity {
        case .sensitive:
            return wholeMask
        case .notSensitive:
            return text
        case .none:
            guard detectsAutomatically,
                  item.kind.canHoldSensitiveContent || item.kind == .image || item.kind == .file else {
                return text
            }

            let secrets = detectedSecrets(in: searchedText(text, limit: characterLimit), for: item)
            guard !secrets.isEmpty else {
                return text
            }

            let masked = NSMutableString(string: text)
            maskSecrets(secrets, inTextOfLength: masked.length) { masked.replaceCharacters(in: $0, with: $1) }
            return masked as String
        }
    }

    /// Masks inline secrets inside a user-assigned item title across all kinds
    /// while keeping non-secret human titles readable even on `.sensitive` rows.
    static func maskedTitle(
        _ title: String,
        for item: ClipboardItem,
        detectsAutomatically: Bool,
        characterLimit: Int = itemCharacterLimit
    ) -> String {
        if item.sensitivity == .notSensitive || (item.sensitivity == nil && !detectsAutomatically) {
            return title
        }
        guard SensitiveContentDetector.mayContainSecret(in: title) else {
            return title
        }

        let secrets = cachedSecrets(
            in: searchedText(title, limit: characterLimit),
            detectsPasswordLikeText: false
        )
        guard !secrets.isEmpty else {
            return title
        }

        let masked = NSMutableString(string: title)
        maskSecrets(secrets, inTextOfLength: masked.length) { masked.replaceCharacters(in: $0, with: $1) }
        return masked as String
    }

    /// The formatted counterpart of `maskedText`, for rich text.
    @MainActor
    static func maskedAttributedText(
        _ attributedText: NSAttributedString,
        for item: ClipboardItem,
        detectsAutomatically: Bool
    ) -> NSAttributedString {
        switch item.sensitivity {
        case .sensitive:
            let attributes = attributedText.length > 0
                ? attributedText.attributes(at: 0, effectiveRange: nil)
                : [:]
            return NSAttributedString(string: wholeMask, attributes: attributes)
        case .notSensitive:
            return attributedText
        case .none:
            guard detectsAutomatically, item.kind.canHoldSensitiveContent else {
                return attributedText
            }

            // Only the preview shows rich text, so all of its reach is searched.
            let secrets = detectedSecrets(
                in: searchedText(attributedText.string, limit: previewCharacterLimit),
                for: item
            )
            guard !secrets.isEmpty else {
                return attributedText
            }

            let masked = NSMutableAttributedString(attributedString: attributedText)
            maskSecrets(secrets, inTextOfLength: masked.length) { masked.replaceCharacters(in: $0, with: $1) }
            return masked
        }
    }

    // Rows are configured again and again while the list scrolls and reloads,
    // so what was found in a text is remembered.
    nonisolated(unsafe) private static let cache: NSCache<NSString, CachedSecrets> = {
        let cache = NSCache<NSString, CachedSecrets>()
        cache.countLimit = 2_000
        cache.totalCostLimit = 8_000_000
        return cache
    }()

    private nonisolated final class CachedRestVerdict: Sendable {
        static let yes = CachedRestVerdict(true)
        static let no = CachedRestVerdict(false)

        let containsSecret: Bool

        private init(_ containsSecret: Bool) {
            self.containsSecret = containsSecret
        }
    }

    nonisolated(unsafe) private static let restVerdictCache: NSCache<NSString, CachedRestVerdict> = {
        let cache = NSCache<NSString, CachedRestVerdict>()
        cache.countLimit = 32_768
        return cache
    }()

    private static func restVerdictCacheKey(for text: String, detectsPasswordLikeText: Bool) -> NSString {
        var hasher = SHA256()
        var flag: UInt8 = detectsPasswordLikeText ? 1 : 0
        withUnsafeBytes(of: &flag) { hasher.update(bufferPointer: $0) }
        var utf8Count = text.utf8.count
        withUnsafeBytes(of: &utf8Count) { hasher.update(bufferPointer: $0) }
        var copy = text
        copy.withUTF8 { hasher.update(bufferPointer: UnsafeRawBufferPointer($0)) }
        let digest = hasher.finalize()
        return digest.withUnsafeBytes { bytes -> NSString in
            var hex = [UInt8](repeating: 0, count: 64)
            let alphabet: StaticString = "0123456789abcdef"
            alphabet.withUTF8Buffer { lut in
                for i in 0..<32 {
                    let b = bytes[i]
                    hex[i * 2] = lut[Int(b >> 4)]
                    hex[i * 2 + 1] = lut[Int(b & 0x0F)]
                }
            }
            return String(decoding: hex, as: UTF8.self) as NSString
        }
    }

    nonisolated static func removeAll() {
        cache.removeAllObjects()
        restVerdictCache.removeAllObjects()
    }

    #if DEBUG
    nonisolated static func hasCachedMaskSecretsForTesting(
        in text: String,
        detectsPasswordLikeText: Bool
    ) -> Bool {
        let key = "\(detectsPasswordLikeText ? 1 : 0)\(text)" as NSString
        return cache.object(forKey: key) != nil
    }
    #endif

    private nonisolated final class CachedSecrets: Sendable {
        let secrets: [SensitiveContentDetector.Secret]

        init(_ secrets: [SensitiveContentDetector.Secret]) {
            self.secrets = secrets
        }
    }

    private static func cachedSecrets(
        in text: String,
        detectsPasswordLikeText: Bool
    ) -> [SensitiveContentDetector.Secret] {
        guard !text.isEmpty else {
            return []
        }
        let key = "\(detectsPasswordLikeText ? 1 : 0)\(text)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached.secrets
        }

        let secrets = SensitiveContentDetector.secrets(
            in: text,
            detectsPasswordLikeText: detectsPasswordLikeText
        )
        cache.setObject(CachedSecrets(secrets), forKey: key, cost: key.length)
        return secrets
    }

    private static func detectedSecrets(
        in text: String,
        for item: ClipboardItem
    ) -> [SensitiveContentDetector.Secret] {
        // A link or an email address is one token by nature, so only text is
        // checked for being a password as a whole.
        let detectsPasswordLikeText = item.kind == .text || item.kind == .richText
        return cachedSecrets(in: text, detectsPasswordLikeText: detectsPasswordLikeText)
    }
}

/// How an item with sensitive content is shown at the moment.
nonisolated struct SensitiveContentPresentation: Equatable, Sendable {
    static let none = SensitiveContentPresentation(isMasked: false, isRevealed: false)

    /// The item has content to hide.
    var isMasked: Bool
    /// The user asked to see it for now.
    var isRevealed: Bool

    var hidesContent: Bool {
        isMasked && !isRevealed
    }
}

nonisolated extension ClipboardKind {
    /// The kinds whose content is text the history shows as it is.
    var canHoldSensitiveContent: Bool {
        switch self {
        case .text, .richText, .link, .email:
            return true
        case .color, .image, .file:
            return false
        }
    }
}

/// Finds the parts of a text that look like a secret. It prefers missing a
/// secret to hiding ordinary text, because the user can always hide an item by
/// hand, while text that is hidden for no reason gets in the way every time.
nonisolated enum SensitiveContentDetector {
    nonisolated struct Secret: Sendable {
        var range: NSRange
        /// The last four digits of a secret that is a card number.
        var cardNumberEnding: String?
    }

    /// False only when no pattern below can match `text`, so it is checked
    /// with a single pass over its bytes. Every pattern needs an ASCII digit,
    /// one of `-`, `_`, `:` or `=`, or one of the prefixes `AI` (AIza), `IA`
    /// (AKIA, ASIA), `G.` (SG.) or `yJ` (eyJ): the bearer and basic tokens
    /// and the passwords that stand alone are taken only with a digit in
    /// them. A pattern added here has to keep that true or be added below.
    /// Only the start of a long text is looked at, and it is let through.
    static func mayContainSecret(in text: String) -> Bool {
        var previousByte: UInt8 = 0
        var inspectedBytes = 0
        for byte in text.utf8 {
            if (byte >= 0x30 && byte <= 0x39)
                || byte == 0x2D || byte == 0x5F
                || byte == 0x3A || byte == 0x3D {
                return true
            }
            if (previousByte == 0x41 && byte == 0x49)
                || (previousByte == 0x49 && byte == 0x41)
                || (previousByte == 0x47 && byte == 0x2E)
                || (previousByte == 0x79 && byte == 0x4A) {
                return true
            }
            if byte < 0x80 {
                previousByte = byte
            }
            inspectedBytes += 1
            if inspectedBytes >= 16_000 {
                return true
            }
        }
        return false
    }

    private static func isSecretIgnorableScalar(_ scalar: Unicode.Scalar) -> Bool {
        HiddenUnicode.isInvisibleScalar(scalar) && scalar.value != 0x2800
    }

    /// The secrets in `text`, in order and without overlaps.
    static func secrets(in text: String, detectsPasswordLikeText: Bool) -> [Secret] {
        guard !text.isEmpty else {
            return []
        }
        if !detectsPasswordLikeText && !mayContainSecret(in: text) {
            return []
        }

        let hasNonASCII = text.utf8.contains { $0 >= 0x80 }
        guard hasNonASCII, text.unicodeScalars.contains(where: isSecretIgnorableScalar) else {
            return rawSecrets(in: text, detectsPasswordLikeText: detectsPasswordLikeText)
        }

        let scalars = text.unicodeScalars
        var strippedText = ""
        strippedText.reserveCapacity(min(text.utf8.count, 16_384))
        // Sparse list of stripped ignorable runs:
        // strippedUTF16Offset: offset in strippedText where the ignorable run was removed
        // delta: cumulative stripped UTF-16 units after this run
        var strippedRuns: [(strippedUTF16Offset: Int, delta: Int)] = []

        var utf16Offset = 0
        var strippedUTF16Offset = 0
        var scalarIndex = scalars.startIndex
        while scalarIndex < scalars.endIndex {
            let scalar = scalars[scalarIndex]
            let scalarLength = scalar.utf16.count
            if isSecretIgnorableScalar(scalar) {
                let delta = (utf16Offset + scalarLength) - strippedUTF16Offset
                if let last = strippedRuns.last, last.strippedUTF16Offset == strippedUTF16Offset {
                    strippedRuns[strippedRuns.count - 1].delta = delta
                } else {
                    strippedRuns.append((strippedUTF16Offset: strippedUTF16Offset, delta: delta))
                }
            } else {
                strippedText.unicodeScalars.append(scalar)
                strippedUTF16Offset += scalarLength
            }
            utf16Offset += scalarLength
            scalarIndex = scalars.index(after: scalarIndex)
        }

        guard !strippedText.isEmpty else {
            return []
        }

        let strippedSecrets = rawSecrets(in: strippedText, detectsPasswordLikeText: detectsPasswordLikeText)
        guard !strippedSecrets.isEmpty else {
            return []
        }

        func delta(for strippedOffset: Int, inclusive: Bool) -> Int {
            var lo = 0
            var hi = strippedRuns.count
            while lo < hi {
                let mid = (lo + hi) >> 1
                let runOffset = strippedRuns[mid].strippedUTF16Offset
                if inclusive ? (runOffset <= strippedOffset) : (runOffset < strippedOffset) {
                    lo = mid + 1
                } else {
                    hi = mid
                }
            }
            return lo > 0 ? strippedRuns[lo - 1].delta : 0
        }

        // Map stripped-text secret ranges back to original UTF-16 ranges with boundary expansion
        var mappedSecrets: [Secret] = []
        mappedSecrets.reserveCapacity(strippedSecrets.count)

        let utf16View = text.utf16
        for secret in strippedSecrets where secret.range.length > 0 {
            let startUnit = secret.range.location
            let endBoundary = NSMaxRange(secret.range)
            guard startUnit >= 0, endBoundary <= strippedUTF16Offset else {
                continue
            }
            var origStart = startUnit + delta(for: startUnit, inclusive: true)
            var origEnd = endBoundary + delta(for: endBoundary, inclusive: false)

            let startUTF16Idx = utf16View.index(utf16View.startIndex, offsetBy: origStart)
            let endUTF16Idx = utf16View.index(startUTF16Idx, offsetBy: origEnd - origStart)

            // Expand backwards across immediately adjacent non-exempt ignorable scalars
            if origStart > 0 {
                var cursor = startUTF16Idx
                while cursor > scalars.startIndex {
                    let prevIdx = scalars.index(before: cursor)
                    let prevScalar = scalars[prevIdx]
                    guard isSecretIgnorableScalar(prevScalar) else {
                        break
                    }
                    if isExemptTrailingScalar(at: prevIdx, in: scalars) {
                        break
                    }
                    origStart -= prevScalar.utf16.count
                    cursor = prevIdx
                }
            }

            // Expand forwards across immediately adjacent non-exempt ignorable scalars
            if origEnd < utf16Offset {
                var cursor = endUTF16Idx
                while cursor < scalars.endIndex {
                    let nextScalar = scalars[cursor]
                    guard isSecretIgnorableScalar(nextScalar) else {
                        break
                    }
                    if isExemptLeadingScalar(at: cursor, in: scalars) {
                        break
                    }
                    origEnd += nextScalar.utf16.count
                    cursor = scalars.index(after: cursor)
                }
            }

            mappedSecrets.append(Secret(
                range: NSRange(location: origStart, length: origEnd - origStart),
                cardNumberEnding: secret.cardNumberEnding
            ))
        }

        return merged(mappedSecrets)
    }

    private static func isExemptTrailingScalar(
        at idx: String.UnicodeScalarView.Index,
        in scalars: String.UnicodeScalarView
    ) -> Bool {
        let value = scalars[idx].value
        if value == 0xE007F {
            var cursor = idx
            var tagCount = 0
            while cursor > scalars.startIndex, tagCount < 6 {
                let prev = scalars.index(before: cursor)
                let previousValue = scalars[prev].value
                if (0xE0030...0xE0039).contains(previousValue) || (0xE0061...0xE007A).contains(previousValue) {
                    tagCount += 1
                    cursor = prev
                } else {
                    break
                }
            }
            if (5...6).contains(tagCount), cursor > scalars.startIndex {
                let flagBase = scalars.index(before: cursor)
                if scalars[flagBase].value == 0x1F3F4 {
                    return true
                }
            }
            return false
        }

        if (0xFE00...0xFE0F).contains(value) || (0xE0100...0xE01EF).contains(value) {
            let nextIdx = scalars.index(after: idx)
            if nextIdx < scalars.endIndex {
                let nextValue = scalars[nextIdx].value
                if (0xFE00...0xFE0F).contains(nextValue) || (0xE0100...0xE01EF).contains(nextValue) {
                    return false
                }
            }
            guard idx > scalars.startIndex else {
                return false
            }
            let prevIdx = scalars.index(before: idx)
            let previousValue = scalars[prevIdx].value
            if (0xFE00...0xFE0F).contains(previousValue) || (0xE0100...0xE01EF).contains(previousValue) {
                return false
            }
            if (value == 0xFE0E || value == 0xFE0F), previousValue > 0x7F, UnicodeData.isEmoji(previousValue) {
                return true
            }
            if (0xE0100...0xE01EF).contains(value) || (0xFE00...0xFE02).contains(value),
               UnicodeData.script(of: previousValue) == .han {
                return true
            }
        }

        return false
    }

    private static func isExemptLeadingScalar(
        at idx: String.UnicodeScalarView.Index,
        in scalars: String.UnicodeScalarView
    ) -> Bool {
        let value = scalars[idx].value
        if value == 0xFE0E || value == 0xFE0F, idx > scalars.startIndex {
            let previousValue = scalars[scalars.index(before: idx)].value
            let nextIdx = scalars.index(after: idx)
            if ((0x30...0x39).contains(previousValue) || previousValue == 0x23 || previousValue == 0x2A),
               nextIdx < scalars.endIndex,
               scalars[nextIdx].value == 0x20E3 {
                return true
            }
        }
        return false
    }

    private static func rawSecrets(in text: String, detectsPasswordLikeText: Bool) -> [Secret] {
        let string = text as NSString
        guard string.length > 0 else {
            return []
        }

        let fullRange = NSRange(location: 0, length: string.length)
        var ranges: [NSRange] = []
        var cardNumbers: [Secret] = []

        for expression in tokenExpressions {
            expression.enumerateMatches(in: text, range: fullRange) { match, _, _ in
                if let match {
                    ranges.append(match.range)
                }
            }
        }

        urlPasswordExpression.enumerateMatches(in: text, range: fullRange) { match, _, _ in
            if let range = match?.range(at: 1), range.location != NSNotFound {
                ranges.append(range)
            }
        }

        authorizationExpression.enumerateMatches(in: text, range: fullRange) { match, _, _ in
            guard let range = match?.range(at: 1), range.location != NSNotFound,
                  containsDigit(string.substring(with: range)) else {
                return
            }
            ranges.append(range)
        }

        // The value of a name in the query or the fragment of a URL ends where the
        // next parameter begins, which a value anywhere else does not. Each kind
        // has a pattern of its own: one that took the "&" into the value would
        // swallow the parameters after it, and one that left it out would not
        // match a password such as "P&ss1234".
        let hasQuerySeparator = string.rangeOfCharacter(from: Self.querySeparators).location != NSNotFound
        for (expression, isQuery) in [(assignmentExpression, false), (queryAssignmentExpression, true)]
        where !isQuery || hasQuerySeparator {
            expression.enumerateMatches(in: text, range: fullRange) { match, _, _ in
                // The value is in the group of the way it is written: in double
                // quotes, in single quotes or bare.
                guard let match,
                      match.range(at: 1).location != NSNotFound,
                      let valueRange = (2...4).map(match.range(at:)).first(where: { $0.location != NSNotFound }) else {
                    return
                }

                let nameRange = match.range(at: 1)
                let isBare = match.range(at: 4).location != NSNotFound
                let nameStart = startOfName(endingAt: nameRange.location, in: string)
                guard (isBare && followsQuerySeparator(nameStart, in: string)) == isQuery else {
                    return
                }

                // The link around a URL ends its last value. Elsewhere the value goes on, and is code.
                let end = NSMaxRange(valueRange)
                if isQuery, end < string.length, linkEnds.contains(string.character(at: end)),
                   !endsLink(at: end, in: string) || !isInLinkedURL(nameStart, in: string) {
                    return
                }

                let name = string.substring(with: nameRange).lowercased()
                let value = string.substring(with: valueRange)
                if value.count >= 4, isSecretValue(value, assignedTo: name) {
                    ranges.append(valueRange)
                }
            }
        }

        markupAssignmentExpression.enumerateMatches(in: text, range: fullRange) { match, _, _ in
            guard let match else {
                return
            }
            let nameRange = match.range(at: 1)
            let valueRange = match.range(at: 2)
            let name = string.substring(with: nameRange).lowercased()
            let value = string.substring(with: valueRange)
            // Text about passwords and tokens is written like this as well, so a word alone is not enough here, and
            // a name such as "Token" or "password_hash" needs a value that looks generated.
            guard containsDigit(value), value.contains(where: \.isLetter), !value.contains("://"),
                  passwordNames.contains(name) || (value.count >= 10 && digitRunCount(in: value) >= 2),
                  !followsQuerySeparator(startOfName(endingAt: nameRange.location, in: string), in: string),
                  isSecretValue(value, assignedTo: name) else {
                return
            }
            ranges.append(valueRange)
        }

        cardNumberExpression.enumerateMatches(in: text, range: fullRange) { match, _, _ in
            guard let match else {
                return
            }
            let candidate = string.substring(with: match.range)
            guard isCardNumber(candidate) else {
                return
            }
            let ending = String(candidate.filter { $0.wholeNumberValue != nil }.suffix(4))
            cardNumbers.append(Secret(range: match.range, cardNumberEnding: ending))
        }

        if detectsPasswordLikeText, ranges.isEmpty, cardNumbers.isEmpty {
            let trimmedRange = string.rangeOfTrimmedContent
            if trimmedRange.length > 0, isPasswordLike(string.substring(with: trimmedRange)) {
                ranges.append(trimmedRange)
            }
        }

        return merged(ranges.map { Secret(range: $0) } + cardNumbers)
    }

    // MARK: - Patterns

    // Tokens that say what they are with a prefix or a shape of their own.
    private static let tokenExpressions: [NSRegularExpression] = [
        // OpenAI, Anthropic
        #"\bsk-[A-Za-z0-9_\-]{20,}"#,
        // GitHub
        #"\bgh[pousr]_[A-Za-z0-9]{36,}"#,
        #"\bgithub_pat_[A-Za-z0-9_]{22,}"#,
        // GitLab
        #"\bglpat-[A-Za-z0-9_\-]{20,}"#,
        // AWS access key ID
        #"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"#,
        // Slack
        #"\bxox[abposr]-[A-Za-z0-9\-]{10,}"#,
        // Google API key
        #"\bAIza[0-9A-Za-z_\-]{35}"#,
        // Stripe secret and restricted keys
        #"\b[sr]k_(?:live|test)_[0-9A-Za-z]{16,}"#,
        // SendGrid
        #"\bSG\.[A-Za-z0-9_\-]{16,}\.[A-Za-z0-9_\-]{16,}"#,
        // npm
        #"\bnpm_[A-Za-z0-9]{36,}"#,
        // Hugging Face
        #"\bhf_[A-Za-z0-9]{30,}"#,
        // JSON Web Token
        #"\beyJ[A-Za-z0-9_\-]{8,}\.eyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]*"#,
        // Private key block, to its end or to the end of the text
        #"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|\z)"#,
        // TOTP / HOTP provisioning URI
        #"(?i)\botpauth://[^\s"'<>]+"#,
        // Wi-Fi QR credentials (bounded possessive linear-time scan supporting escaped semicolons)
        #"(?i)\bWIFI:(?:(?!(?:P|WIFI):)(?:\\.|[^\\;\r\n]){0,256}+;){0,10}+P:(?:\\.|[^\\;\r\n]){4,128}+;"#
    ].map(makeExpression)

    // The password in scheme://user:password@host
    private static let urlPasswordExpression = makeExpression(
        #"://[^\s/:@]+:([^\s/@]{3,})@"#
    )

    private static let authorizationExpression = makeExpression(
        #"(?i)(?:\bbearer|\bauthorization\s*:\s*basic)\s+([A-Za-z0-9_\-.=+/]{16,})"#
    )

    // name = value, name: value and "name": "value", where the name says the
    // value is a secret. The pattern starts at the word that says so, and the
    // beginning of the name is found by hand: a pattern that starts with the
    // rest of the name takes a time that grows with the square of the length
    // of a long run of letters and digits, such as encoded data.
    private static func makeAssignmentExpression(bareValue: String) -> NSRegularExpression {
        makeExpression(
            #"(?i)((?:password|passwd|passphrase|pwd|secret|token|api[_\-]?key|access[_\-]?key|private[_\-]?key|credential)"#
                + #"[A-Za-z0-9_\-]*)["']?\s*[:=]\s*(?:"([^"\n]{4,})"|'([^'\n]{4,})'|("# + bareValue + #"))"#
        )
    }

    // Anywhere but in the query of a URL a bare value runs to the next space
    // or quote, so "P&ss1234" and "ab#cdefgh" are whole. A "&" that starts the
    // next field of a form body, as in "password=hunter22&remember=1", ends it.
    private static let assignmentExpression = makeAssignmentExpression(
        bareValue: #"(?:[^\s"',;&]|&(?![A-Za-z0-9_\-]+=)){4,}"#
    )

    // The same with Markdown or HTML between the name and the value: marks
    // around the name, line breaks, a code fence, and the border of the next
    // cell. The value stands alone up to the end of its line or cell. The first
    // group ahead of the marks fails fast on a name without any.
    private static let markupAssignmentExpression = makeExpression(
        #"(?i)((?:password|passwd|passphrase|pwd|secret|token|api[_\-]?key|access[_\-]?key|private[_\-]?key|credential)"#
            + #"[A-Za-z0-9_\-]*+)(?=[*`~]|["']?\s*+[:=]\s*+(?:[*_`~|]|<br))"#
            + #"[*`~]{0,3}+["']?\s*+[:=](?:[*_`~]{1,3}+(?=[\s|<]))?+"#
            + #"(?:[ \t]*+\|[ \t]*+|\s*+(?:```\s++)?+)(?:<br ?/?>\s*+){0,6}+"#
            + #"((?:[^\s"',;|<>*`~\\]|\\\S){6,}+)(?=[ \t]*+(?:$|[\r\n|]|<br))"#
    )

    // In the query or the fragment of a URL a bare value ends at "&" or "#", or
    // with the link around the URL: at a bracket of Markdown or a tag of HTML.
    private static let querySeparators = CharacterSet(charactersIn: "?&#")
    private static let linkEnds = Set(")]<>".utf16)
    private static let queryAssignmentExpression = makeAssignmentExpression(bareValue: #"[^\s"',;&#)\]<>]{4,}+"#)

    private static let cardNumberExpression = makeExpression(#"(?<![\d.])[3-6]\d(?:[ \-]?\d){11,17}(?![\d.])"#)

    private static func makeExpression(_ pattern: String) -> NSRegularExpression {
        // The patterns are constants, so one that does not compile is a
        // programming error.
        try! NSRegularExpression(pattern: pattern)
    }

    // MARK: - Checks

    private static let passwordNames = ["password", "passwd", "passphrase", "pwd"]

    // What code and documentation put where a secret would be.
    private static let placeholderValues: Set<String> = [
        "true", "false", "null", "nil", "none", "undefined", "string", "str", "text",
        "varchar", "char", "bool", "boolean", "int", "integer", "data", "optional",
        "required", "self", "this", "password", "secret", "token", "changeme", "example"
    ]

    static func isPlaceholder(_ value: String) -> Bool {
        placeholderValues.contains(value.lowercased().trimmingCharacters(in: .punctuationCharacters))
    }

    private static func isSecretValue(_ value: String, assignedTo name: String) -> Bool {
        let lowercasedValue = value.lowercased()
        guard !isPlaceholder(value),
              // A call, a property, a variable or a template stands for a
              // secret that is somewhere else.
              value.rangeOfCharacter(from: CharacterSet(charactersIn: "()[]{}<>")) == nil,
              !value.hasPrefix("$"), !value.hasPrefix("%"),
              !lowercasedValue.hasPrefix("env."),
              !lowercasedValue.contains("process.env") else {
            return false
        }

        // People type passwords, so any word may be one. Keys and tokens are
        // generated, and a value without a digit is more likely a name or a
        // type next to a field that happens to be called "token".
        if passwordNames.contains(where: { name.contains($0) }) {
            return true
        }

        return value.count >= 6
            && containsDigit(value)
            && !value.allSatisfy { $0.isNumber || $0 == "." }
    }

    private static let nameCharacters = CharacterSet(charactersIn: "_-").union(.alphanumerics)
    private static let maximumNameLength = 64

    /// Where the name that ends with the word at `location` begins.
    private static func startOfName(endingAt location: Int, in string: NSString) -> Int {
        var start = location
        while start > 0, location - start < maximumNameLength {
            let charRange = string.rangeOfComposedCharacterSequence(at: start - 1)
            let scalars = string.substring(with: charRange).unicodeScalars
            guard scalars.count == 1, let scalar = scalars.first, nameCharacters.contains(scalar) else {
                break
            }
            start = charRange.location
        }
        return start
    }

    /// Whether the character before `location` begins a parameter of a URL.
    private static func followsQuerySeparator(_ location: Int, in string: NSString) -> Bool {
        location > 0 && "?&#".contains(string.substring(with: string.rangeOfComposedCharacterSequence(at: location - 1)))
    }

    /// Whether the bracket at `location` closes the link, rather than being a
    /// part of the value or opening a placeholder such as "<your-token>".
    private static func endsLink(at location: Int, in string: NSString) -> Bool {
        let rest = string.substring(with: NSRange(location: location, length: min(3, string.length - location)))
        switch rest.first {
        case "<":
            return rest.hasPrefix("</") || rest.lowercased().hasPrefix("<br")
        case ")", "]":
            return rest.dropFirst().first.map { !$0.isASCII || (!$0.isLetter && !$0.isNumber) } ?? true
        default:
            return true
        }
    }

    /// Whether the text up to `location` is a URL, back to the last space. The
    /// image of a README badge is left out, as its token is there to be public.
    private static func isInLinkedURL(_ location: Int, in string: NSString) -> Bool {
        let start = max(0, location - 2_048)
        let reach = NSRange(location: start, length: location - start)
        let space = string.rangeOfCharacter(from: .whitespacesAndNewlines, options: .backwards, range: reach)
        let wordStart = space.location == NSNotFound ? start : NSMaxRange(space)
        let scheme = string.range(
            of: "://", options: [.backwards, .literal], range: NSRange(location: wordStart, length: location - wordStart)
        )
        guard scheme.location != NSNotFound else {
            return false
        }
        let address = string.substring(with: NSRange(location: scheme.location, length: location - scheme.location)).lowercased()
        return !["badge", "://codecov.io/", "://circleci.com/", "bitrise.io/app/"].contains(where: address.contains)
    }

    private static func containsDigit(_ value: String) -> Bool {
        value.contains { $0.isASCII && $0.isNumber }
    }

    private static func isCardNumber(_ candidate: String) -> Bool {
        let digits = candidate.compactMap(\.wholeNumberValue)
        guard (13...19).contains(digits.count) else {
            return false
        }

        // The Luhn checksum every payment card number passes.
        var sum = 0
        for (index, digit) in digits.reversed().enumerated() {
            if index % 2 == 1 {
                let doubled = digit * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            } else {
                sum += digit
            }
        }
        return sum % 10 == 0
    }

    /// True for a single word that reads as a password someone made up or
    /// generated, rather than as a name, a version or a file.
    private static func isPasswordLike(_ text: String) -> Bool {
        guard (8...64).contains(text.count),
              text.allSatisfy({ $0.isASCII && !$0.isWhitespace }),
              text.contains(where: \.isLowercase),
              text.contains(where: \.isUppercase),
              containsDigit(text),
              !looksLikeCode(text) else {
            return false
        }

        // Made up: all four kinds of characters, the way password rules ask.
        // A generator may throw in a slash, a backslash or a colon as well, so
        // only a word built like a path or an address is left alone.
        if text.rangeOfCharacter(from: CharacterSet(charactersIn: "!@#$%^&*?~")) != nil {
            return !looksLikePath(text)
        }

        // Generated: digits scattered among the letters. A name with a number
        // in it, such as "Report2024Final", keeps its digits together. Without
        // a symbol to tell it apart, a word with a slash, a backslash or a
        // colon is taken for a path, a time or a key fingerprint.
        return text.count >= 12
            && digitRunCount(in: text) >= 3
            && text.rangeOfCharacter(from: CharacterSet(charactersIn: "\\/:")) == nil
    }

    // A path or an address has its separators in a pattern: a scheme before
    // "://", a drive letter before ":\", or the same separator more than once.
    private static func looksLikePath(_ text: String) -> Bool {
        if text.contains("://") || text.range(of: #"^[A-Za-z]:[\\/]"#, options: .regularExpression) != nil {
            return true
        }

        return "/\\:".contains { separator in
            text.filter { $0 == separator }.count >= 2
        }
    }

    // A password generator picks brackets and quotes one at a time, so they
    // rarely come in pairs. Code opens what it closes: a call, a subscript,
    // a string.
    private static let pairedDelimiters: [(Character, Character)] = [
        ("(", ")"), ("[", "]"), ("{", "}"), ("<", ">")
    ]

    private static func looksLikeCode(_ text: String) -> Bool {
        if pairedDelimiters.contains(where: { text.contains($0.0) && text.contains($0.1) }) {
            return true
        }

        return "\"'`".contains { quote in
            text.filter { $0 == quote }.count >= 2
        }
    }

    private static func digitRunCount(in text: String) -> Int {
        var count = 0
        var isInsideRun = false
        for character in text {
            let isDigit = character.isNumber
            if isDigit, !isInsideRun {
                count += 1
            }
            isInsideRun = isDigit
        }
        return count
    }

    private static func merged(_ secrets: [Secret]) -> [Secret] {
        let sorted = secrets
            .filter { $0.range.length > 0 }
            .sorted { $0.range.location < $1.range.location }
        var result: [Secret] = []
        for secret in sorted {
            guard let last = result.last, secret.range.location <= NSMaxRange(last.range) else {
                result.append(secret)
                continue
            }

            // A card number keeps its ending only while nothing around it is
            // hidden with it, such as the value of a "password" that is the
            // card number itself.
            let union = NSUnionRange(last.range, secret.range)
            let ending = [last, secret]
                .first { $0.range == union && $0.cardNumberEnding != nil }?
                .cardNumberEnding
            result[result.count - 1] = Secret(range: union, cardNumberEnding: ending)
        }
        return result
    }
}

private nonisolated extension NSString {
    var rangeOfTrimmedContent: NSRange {
        let visibleCharacters = CharacterSet.whitespacesAndNewlines.inverted
        let first = rangeOfCharacter(from: visibleCharacters)
        guard first.location != NSNotFound else {
            return NSRange(location: 0, length: 0)
        }

        let last = rangeOfCharacter(from: visibleCharacters, options: .backwards)
        return NSRange(location: first.location, length: NSMaxRange(last) - first.location)
    }
}
