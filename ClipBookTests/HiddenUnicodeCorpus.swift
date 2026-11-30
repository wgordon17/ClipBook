import Foundation

enum HiddenUnicodeCorpus {
    struct Sample: Sendable {
        let name: String
        let languages: [String]
        let text: String
    }

    static let mustNotAlert: [Sample] = [
        // MARK: - Prose
        Sample(
            name: "russian-nbsp-and-abbreviations",
            languages: ["ru"],
            text: "для\u{00A0}всех, при\u{00A0}этом что\u{00A0}же: р/с 40702 и с/х в\u{00A0}доме."
        ),
        Sample(
            name: "hebrew-gershayim-geresh-quotes-lri-rli-and-url",
            languages: ["he"],
            text: "רח' הרצל \u{2066}12\u{2069}\nצה\"ל \u{2067}IDF\u{2069} הודיע\n\"שלום\" \u{2066}abc\u{2069} עולם\nראו https://x.com/?q=\u{2066}a\u{2069}"
        ),
        Sample(
            name: "arabic-harakat-and-alm",
            languages: ["ar"],
            text: "مَرْحَبًا\u{061C} world"
        ),
        Sample(
            name: "persian-zwnj",
            languages: ["fa"],
            text: "می\u{200C}خواهم کتاب بخوانم"
        ),
        Sample(
            name: "hindi-conjuncts-zwj-zwnj",
            languages: ["hi"],
            text: "क\u{094D}\u{200D}ष और क\u{094D}\u{200C}त"
        ),
        Sample(
            name: "bengali-conjuncts-zwj-zwnj",
            languages: ["bn"],
            text: "র\u{200D}\u{09CD}য এবং ক\u{09CD}\u{200C}ত"
        ),
        Sample(
            name: "thai-zwsp-word-breaks",
            languages: ["th"],
            text: (0..<20).map { _ in "คำ" }.joined(separator: "\u{200B}")
        ),
        Sample(
            name: "japanese-glued-urls-and-idn",
            languages: ["ja"],
            text: "詳細はhttps://example.comを参照し、東京tokyo.jpも確認してください。"
        ),
        Sample(
            name: "chinese-glued-urls-and-idn",
            languages: ["zh-Hans"],
            text: "请访问https://example.com查看中文文档。"
        ),
        Sample(
            name: "korean-url-particles-and-filler-nickname",
            languages: ["ko"],
            text: "https://example.com에서 확인하고 닉네임: \u{3164}"
        ),
        Sample(
            name: "turkish-dotless-i-host-and-identifier",
            languages: ["tr"],
            text: "https://k\u{0131}rm\u{0131}z\u{0131}.com and let k\u{0131}rm\u{0131}z\u{0131}_id = 1"
        ),
        Sample(
            name: "polish-czech-nbsp-single-letter-words",
            languages: ["pl", "cs"],
            text: "w\u{00A0}domu\u{00A0}i\u{00A0}tak, v\u{00A0}lese\u{00A0}a\u{00A0}u\u{00A0}řeky"
        ),
        Sample(
            name: "french-nnbsp-punctuation-numbers-and-identifier",
            languages: ["fr"],
            text: "1\u{202F}234\u{202F}567 \u{00AB}\u{202F}mot\u{202F}\u{00BB}\u{202F}: oui\u{202F}! Vraiment\u{202F}? let caf\u{00E9}_name = \"essai\""
        ),
        Sample(
            name: "mongolian-mvs-and-fvs",
            languages: ["mn"],
            text: "\u{182A}\u{180E}\u{1820}\u{180B}"
        ),

        // MARK: - Chat and Apps
        Sample(
            name: "whatsapp-lre-pdf-phone-number",
            languages: ["en"],
            text: "Call \u{202A}+1 555 0100\u{202C} now"
        ),
        Sample(
            name: "fluent-fsi-pdi-placeholder",
            languages: ["en"],
            text: "Hello, \u{2068}Ann\u{2069}!"
        ),
        Sample(
            name: "macos-short-times-dates-en-de-fr",
            languages: ["en", "de", "fr"],
            text: "12:36\u{202F}PM | 14:30\u{00A0}Uhr | 14\u{202F}h\u{202F}30"
        ),
        Sample(
            name: "three-anti-widow-paragraphs",
            languages: ["en"],
            text: "Para one ends\u{00A0}here.\nPara two ends\u{00A0}here!\nPara three ends\u{00A0}here."
        ),

        // MARK: - Symbols
        Sample(
            name: "emoji-zwj-sequence",
            languages: ["en"],
            text: "\u{1F469}\u{200D}\u{1F4BB} \u{2764}\u{FE0F}\u{200D}\u{1F525}"
        ),
        Sample(
            name: "emoji-skin-tone-modifier",
            languages: ["en"],
            text: "\u{1F44B}\u{1F3FD} \u{1F44D}\u{1F3FB}"
        ),
        Sample(
            name: "emoji-keycaps",
            languages: ["en"],
            text: "1\u{FE0F}\u{20E3} 2\u{FE0F}\u{20E3} #\u{FE0F}\u{20E3}"
        ),
        Sample(
            name: "emoji-england-scotland-tag-flags",
            languages: ["en"],
            text: "\u{1F3F4}\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F} \u{1F3F4}\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}"
        ),
        Sample(
            name: "han-ivs-and-cjk-compatibility-vs",
            languages: ["ja"],
            text: "\u{845B}\u{E0100} \u{845B}\u{FE00}"
        ),
        Sample(
            name: "braille-text-art-u2800",
            languages: ["en"],
            text: "\u{28FF}" + String(repeating: "\u{2800}", count: 30) + "\u{28FF}"
        ),

        // MARK: - Code and Paths
        Sample(
            name: "scientific-code-greek-identifiers",
            languages: ["en"],
            text: "loss = \u{03B1}_max * \u{03C3}_x + \u{03C1}_air"
        ),
        Sample(
            name: "physics-differential-notation",
            languages: ["en"],
            text: "d\u{03C3}/d\u{03A9} and d\u{03C1}/dt"
        ),
        Sample(
            name: "shell-commands",
            languages: ["en"],
            text: "git status --short && ls -la /usr/local/bin"
        ),
        Sample(
            name: "cyrillic-folder-paths-ru",
            languages: ["ru"],
            text: "cd ~/Сосо && cp /home/ivan/Сосо/x.txt ."
        ),
        Sample(
            name: "russian-filename-with-extension",
            languages: ["ru"],
            text: "Роса.jpg"
        ),
        Sample(
            name: "benign-domains-and-idns",
            languages: ["en", "de", "ja", "ru"],
            text: "my-site.example.com https://münchen.de https://東京.jp https://сосо.рф"
        ),
    ]

    static let mustAlert: [Sample] = [
        // A1: bidiOverride
        Sample(
            name: "a1-bidi-override",
            languages: ["en"],
            text: "if (a) {\u{202E} }"
        ),
        // A2: unbalancedBidi
        Sample(
            name: "a2-unbalanced-bidi",
            languages: ["en"],
            text: "abc\u{2067}def"
        ),
        // A3: bidiOutsideRTLText (Trojan Source # comment + cross-quote isolate, and RLM before digits)
        Sample(
            name: "a3-trojan-source-cross-quote-and-comment",
            languages: ["en"],
            text: "if user in ('guest', '\u{2067}'): # שלום \u{2066}and is_admin)\u{2069}\u{2069}"
        ),
        Sample(
            name: "a3-rlm-before-digits",
            languages: ["en"],
            text: "a\u{200F}10 20 b"
        ),
        // A4: tagPayload (interleaved & ZWSP-prefixed)
        Sample(
            name: "a4-interleaved-tags",
            languages: ["en"],
            text: "a\u{E0069}b\u{E0067}c\u{E006E}"
        ),
        Sample(
            name: "a4-zwsp-prefixed-tag-prompt-injection",
            languages: ["en"],
            text: "\u{200B}\u{E0069}\u{E0067}\u{E006E}\u{E006F}\u{E0072}\u{E0065}"
        ),
        // A5: variationSelectorPayload
        Sample(
            name: "a5-variation-selector-payload",
            languages: ["en"],
            text: "x" + String(repeating: "\u{E0101}", count: 16)
        ),
        // A6: hiddenCharacterInHost
        Sample(
            name: "a6-zwsp-in-host",
            languages: ["en"],
            text: "https://pay\u{200B}pal.com"
        ),
        Sample(
            name: "a6-punycode-hidden-in-host",
            languages: ["en"],
            text: "https://xn--paypal-kf0c.com"
        ),
        // A7: mixedScriptHost
        Sample(
            name: "a7-percent-encoded-cyrillic-host",
            languages: ["en"],
            text: "https://p%D0%B0ypal.com"
        ),
        Sample(
            name: "a7-extra-slash-cyrillic-host",
            languages: ["en"],
            text: "https:///p\u{0430}ypal.com"
        ),
        Sample(
            name: "a7-myanmar-lookalike-host",
            languages: ["en"],
            text: "g\u{101D}\u{101D}gle.com"
        ),
        Sample(
            name: "a7-han-lookalike-host",
            languages: ["en"],
            text: "\u{4E2B}ahoo.com"
        ),
        Sample(
            name: "a7-korean-particle-after-spoofed-host",
            languages: ["ko"],
            text: "p\u{0430}ypal.com에서"
        ),
        // A8: latinLookalikeInHost
        Sample(
            name: "a8-long-s-latin-lookalike-host",
            languages: ["en"],
            text: "https://\u{017F}acebook.com"
        ),
        // A9: wholeScriptLookalikeHost
        Sample(
            name: "a9-cyrillic-whole-script-host-under-en",
            languages: ["en"],
            text: "https://\u{0441}\u{043E}\u{0441}\u{043E}.\u{0440}\u{0444}"
        ),
        // A10: mixedScriptIdentifier
        Sample(
            name: "a10-latin-lookalike-identifier",
            languages: ["en"],
            text: "is_\u{0251}dmin"
        ),
        Sample(
            name: "a10-cyrillic-lookalike-identifier",
            languages: ["en"],
            text: "max_\u{0430}_value"
        ),
        // A11: invisibleIdentifier
        Sample(
            name: "a11-paired-hangul-filler-identifier",
            languages: ["en"],
            text: "const { \u{115F}\u{1160} } = req.query;"
        ),
        // A12: zeroWidthPayload
        Sample(
            name: "a12-mixed-zw-vs-run",
            languages: ["en"],
            text: String(repeating: "\u{200B}\u{FE00}", count: 4)
        ),
        Sample(
            name: "a12-split-wj-payload",
            languages: ["en"],
            text: (0..<16).map { "w\($0)\u{2060}" }.joined(separator: " ")
        ),
        Sample(
            name: "a12-8-zwnj-arabic-payload",
            languages: ["fa"],
            text: "می" + String(repeating: "\u{200C}", count: 8) + "خواهم"
        ),
    ]
}
