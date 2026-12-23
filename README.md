# ClipBook

ClipBook is a clipboard manager for macOS.

## Requirements

- macOS 13.0 or later
- Xcode with the macOS SDK

## Development

To build ClipBook and launch it, run the following command in the root directory of the project:

```bash
./run.sh
```

The app is built into `DerivedData/Debug` and relaunched, replacing the instance
the script started previously. A copy installed in `/Applications` is left
running, so a rebuild never quits the ClipBook you use day to day.

Useful options:

| Option | Description |
| --- | --- |
| `--configuration NAME` | Build configuration. Default: `Debug`. |
| `--clean` | Clean the build before rebuilding. |
| `--build-only` | Build without launching the app. |
| `--foreground` | Run the app in the terminal, streaming its output. `Ctrl+C` quits. |
| `-h`, `--help` | Show all options. |

Build output is piped through [xcbeautify](https://github.com/cpisciotta/xcbeautify)
or [xcpretty](https://github.com/xcpretty/xcpretty) when either is installed, and
falls back to the raw `xcodebuild` log otherwise.

### Tests

To run the test suite:

```bash
./test.sh
```

Options:

| Option | Description |
| --- | --- |
| `--filter IDENTIFIER` | Run only the given test suite or test, for example `DomainAndSensitiveContentTests`. Repeat to run several. A suite inside another type is named by its path, as in `DomainAndSensitiveContentTests/SensitiveContentTests`, and a single test needs its parentheses, as in `Suite/test()`. The run fails when an identifier matches no test. |
| `--no-parallel` | Run tests serially. |
| `--clean` | Clean the build before running. |
| `--record-snapshots` | Re-record the reference images in `ClipBookTests/Snapshots/macOS-<major>`. |
| `-h`, `--help` | Show all options. |

Set `RESULT_BUNDLE_PATH=PATH` to write the `.xcresult` bundle, including test
attachments such as view snapshots, to `PATH`. The path must not exist yet.
Set `SNAPSHOT_EXPORT_DIR=PATH` to export rendered PNGs for recorded, failed, or
unrecorded-OS view snapshots under `PATH/macOS-<major>/`.

The view snapshot tests compare rendered views with per-OS reference images in
`ClipBookTests/Snapshots/macOS-<major>` (named `macOS-<major>-<scenario>.png`).
After an intentional UI change, run `./test.sh --record-snapshots` (it re-records
every image for the current macOS major version and reports each one as a failure),
review the image diff, and commit the new images. A snapshot that fails attaches
the rendered image, and a diff when the sizes match, to the test result. When a
macOS major version has no directory under `ClipBookTests/Snapshots` yet, the
tests verify that each view renders to a non-empty bitmap without failing the run.

### Unicode data

`ClipBook/Models/UnicodeData.generated.swift` contains generated Unicode 18.0.0
script ranges, confusable lookalike mappings, General_Category/property range
tables, and derived script sets. Do not edit it by hand; regenerate it with
`scripts/GenerateUnicodeData.swift` from the seven Unicode 18.0.0 data files:

```bash
mkdir -p .build/unicode-data
for f in \
  security/confusables.txt \
  ucd/Scripts.txt \
  ucd/extracted/DerivedGeneralCategory.txt \
  ucd/DerivedCoreProperties.txt \
  ucd/extracted/DerivedBidiClass.txt \
  ucd/IndicSyllabicCategory.txt \
  ucd/emoji/emoji-data.txt; do
  curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL \
    --output-dir .build/unicode-data -O "https://www.unicode.org/Public/18.0.0/$f" || exit 1
done
uv run python -I -c 'import hashlib, pathlib; p = pathlib.Path(".build/unicode-data"); (p / "unicode-data.sha256").write_text("".join(f"{hashlib.sha256(f.read_bytes()).hexdigest()}  {f.name}\n" for f in sorted(p.glob("*.txt"))))'
swift scripts/GenerateUnicodeData.swift .build/unicode-data ClipBook/Models/UnicodeData.generated.swift
```

The `unicode-data.sha256` file is written from the files just downloaded, so it
only shows that they did not change between download and generation. The
generator embeds the seven input SHA-256 digests in the generated file header,
so a reviewer can compare them with a fresh download.
`UnicodeDataTests` pins `UnicodeData.version` (`18.0.0`) so any regeneration is
an explicit, reviewed change.

The weekly `unicode-data` CI workflow (`.github/workflows/unicode-data.yml`)
checks whether `unicode.org` has published a newer UCD or UTS #39 security data
release: exit `1` means newer Unicode data is available to regenerate, while
exit `2` means the freshness check itself failed to fetch or parse upstream
metadata. Run `/bin/bash scripts/check-unicode-version.sh` to perform the same
check locally. Note that GitHub automatically disables scheduled workflows after
60 days without repository activity.

## Release

To build a signed and notarized release, run the following command in the root
directory of the project:

```bash
./release.sh --version 2.0.0
```

This archives a universal binary, packages it as a DMG, notarizes it, and updates
the Sparkle appcast under `Releases`. Notarization needs a `notarytool` keychain
profile; pass `--skip-notarization` to produce local artifacts without one. Run
`./release.sh --help` for the full list of options.

## Custom Fork Build, Auto-Updates & Upstream Interoperability

This fork (`wgordon17/ClipBook`) builds on upstream `vladimir-ikryanov/ClipBook`, adding `GRDB.swift v7.12.0` + Apple `CryptoKit` encryption at rest (`History.sqlite` `v6` normalized schema) while preserving 100% wire compatibility for preferences (`"ClipBookPreferencesV2"`, `"ClipBookForkPreferencesV1"`) and the contents of unencrypted `formatVersion = 1` `.clipbookarchive` exports, and publishing self-signed, Sparkle-updated universal macOS builds from the `fork` trunk.

### Branch Layout & Upstream Sync Workflow

- **`fork` (default protected release trunk):** Carries merged improvements, contract tests, and fork release automation. Protected by an active GitHub Repository Ruleset (`allowed_merge_methods: ["merge"]`) so two-parent merge commits preserve `upstream/main` ancestry.
- **`main` (pure upstream mirror):** Fast-forwarded to `vladimir-ikryanov/ClipBook:main` without fork-only commits.
- **Automated upstream sync (`.github/workflows/sync-upstream.yml`):** Runs weekly (Mondays 09:17 UTC) and via `workflow_dispatch` on `ubuntu-latest` with zero repository code or git hook execution. It mirrors `upstream/main` to `main`, checks upstream's appcast for `FORK_UPSTREAM_VERSION` updates, fails closed if upstream modifies `.github/workflows/`, and opens or updates a **draft** PR (`chore/sync-upstream` -> `fork`) using `GITHUB_TOKEN`. Human-opened draft PRs run `ci.yml` (`build-and-test`) directly on open/push; because GitHub Actions suppresses `on: pull_request` runs for `GITHUB_TOKEN`-created PRs, marking the sync draft PR **Ready for review** in GitHub triggers `ci.yml` (`build-and-test`), and merging with a merge commit triggers `release.yml`. Because `sync-upstream.yml` intentionally fails closed when `vladimir-ikryanov/ClipBook:main` modifies `.github/workflows/*`, if upstream later merges `.github/workflows/unicode-data.yml`, that sync PR is merged manually after inspecting the workflow diff.

### Initial Install, Secondary-Mac Trust & Sparkle Auto-Updates

Fork releases are signed inside-out with Hardened Runtime using a constrained self-signed X.509 `codeSigning` certificate (`CA:FALSE`) and explicit `/usr/bin/csreq` Designated Requirements (`certificate leaf = H"<sha1>"`), and verified via Ed25519-signed Sparkle 2.9.3 feeds (`SURequireSignedFeed = true`, `SUVerifyUpdateBeforeExtraction = true`).

On a Mac installing the fork build for the first time:

1. Trust the repository's public code-signing certificate strictly for the macOS Code Signing policy (`-p codeSign`):
   ```bash
   security add-trusted-cert -r trustRoot -p codeSign \
     -k ~/Library/Keychains/login.keychain-db \
     scripts/ClipBookForkCodeSigning.crt
   ```
2. After copying the first browser-downloaded `ClipBook.app` into `/Applications`, clear browser quarantine once:
   ```bash
   xattr -cr /Applications/ClipBook.app
   ```

Subsequent updates delivered through **Check for Updates...** (or background Sparkle checks against `https://github.com/wgordon17/ClipBook/releases/latest/download/appcast.xml`) verify both the feed and `.dmg` Ed25519 signatures before extraction, strip quarantine automatically, and preserve macOS Accessibility TCC across updates.

### Fork Packaging & Maintainer Signing Bootstrap

Upstream `./release.sh` remains untouched for Apple Developer ID + notarization builds. Fork builds use dedicated scripts under `scripts/`:

- **Local unprivileged smoke-test build** (archives Release, signs inside-out with Hardened Runtime, builds a compressed UDZO `.dmg`, and generates + verifies a Sparkle `appcast.xml` without touching `login.keychain-db`):
  ```bash
  ./scripts/release-fork.sh --run-number 1 --arch-list "$(uname -m)" --smoke-test --output-dir .build/release-smoke
  ```
- **Headless CI release build (`.github/workflows/release.yml`):** Uses SHA-256-verified `apple-codesign` (`rcodesign` `0.29.0`) + `/usr/bin/csreq` in user space so macOS 15+ SIP `trustd` restrictions on ephemeral runners never block signing, verifies leaf certificate `CN` authority, Hardened Runtime flags, Designated Requirements, and entitlements across all 6 Mach-O targets, and publishes `ClipBook-<version>-fork.<run>.dmg` (`CFBundleShortVersionString = <version>+fork.<run>`, `CFBundleVersion = 1000000 + <run>`) and `appcast.xml` atomically to GitHub Releases.

  `./scripts/release-fork.sh` options:

  | Option | Description |
  | --- | --- |
  | `--run-number N` | Required positive integer CI/release run number (`CFBundleVersion = 1000000 + N`). |
  | `--upstream-version X.Y.Z` | Upstream version baseline. Default: contents of `FORK_UPSTREAM_VERSION`. |
  | `--signing-identity ID` | macOS `codesign` identity when not using `--p12-file` or `--smoke-test`. Default: `ClipBook Fork Code Signing`. |
  | `--keychain PATH` | Optional keychain passed to macOS `codesign`. |
  | `--p12-file PATH` | Headless PKCS#12 bundle path for `rcodesign` mode (requires `--p12-password-file` and `--rcodesign-bin`). |
  | `--p12-password-file PATH` | File containing the PKCS#12 passphrase (`0600`). |
  | `--rcodesign-bin PATH` | Path to SHA-256-verified `apple-codesign` `rcodesign` binary. |
  | `--ed-key-file PATH` | File containing the 32-byte Base64 Sparkle Ed25519 private seed. |
  | `--derived-data-path DIR` | Xcode `DerivedData` directory. Default: `DerivedData/Release`. |
  | `--repo OWNER/REPO` | GitHub repository slug. Default: `wgordon17/ClipBook`. |
  | `--previous-build INT` | Optional monotonic `CFBundleVersion` floor (`BUILD_NUMBER` must exceed `INT`). |
  | `--output-dir DIR` | Output root directory for artifacts and `release-metadata.env`. Default: `Releases/fork`. |
  | `--arch-list "arm64 x86_64"` | Space-separated architectures to archive and verify. Default: `arm64 x86_64`. |
  | `--smoke-test` | Local/CI unprivileged verification mode (ephemeral Ed25519 keypair; ad-hoc Hardened Runtime unless `--p12-file` is also supplied). |
  | `-h`, `--help` | Show all options. |

- **One-time maintainer signing & GitHub Environment bootstrap** (supports `--dry-run` for offline verification):
  ```bash
  ./scripts/bootstrap-fork-signing.sh --output-backup-dir ~/.clipbook-fork-signing-backup
  ```
  Generates the 3072-bit RSA `codeSigning` PKCS#12 bundle and 32-byte Sparkle Ed25519 seed, locks and verifies the `fork`-only deployment branch policy on the `release` GitHub Environment before mutating repo files or `login.keychain-db`, writes public `scripts/ClipBookForkCodeSigning.crt` and `ClipBook/Info.plist` `SUPublicEDKey`, trusts only the public certificate locally for `-p codeSign`, uploads the signing secrets to the `release` GitHub Environment, and only then writes the `0700`/`0600` backup bundle (excluded from Spotlight and Time Machine before writing keys). Import the backup directory into an encrypted offline vault (such as 1Password) and delete the plaintext directory immediately afterward.

  `./scripts/bootstrap-fork-signing.sh` options:

  | Option | Description |
  | --- | --- |
  | `--repo OWNER/REPO` | GitHub repository slug. Default: `wgordon17/ClipBook`. |
  | `--env-name NAME` | GitHub Environment name. Default: `release`. |
  | `--branch-policy PATTERN` | Exclusive allowed deployment branch name verified on the Environment. Default: `fork`. |
  | `--cert-cn NAME` | Code-signing certificate Common Name. Default: `ClipBook Fork Code Signing`. |
  | `--output-backup-dir DIR` | Write a `0700`/`0600` Spotlight- and Time Machine-excluded backup bundle. |
  | `--skip-local-trust` | Skip installing `-p codeSign` trust in `~/Library/Keychains/login.keychain-db`. |
  | `--dry-run` | Generate and verify artifacts in a temporary workspace without modifying repo files, Keychain, or GitHub. |
  | `-h`, `--help` | Show all options. |

### Upstream Interoperability & TCC Reset

Fork and Upstream builds interoperate cleanly across preferences and archives while failing closed against accidental cross-version database corruption:

- **One-way `History.sqlite` (`v6`) clean-room schema:** On first launch, Fork migrates legacy `History.sqlite` (`v0`–`v4`) via a two-phase clean-room cutover (`History.v5.migrating.sqlite`, `0600`) to `PRAGMA user_version = 6` (`tags`, `clips`, `clip_contents`, `clip_tags`, `store_metadata`, plus the `clip_revisions` and `clip_revision_blobs` sidecars) and intentionally omits `clips.payload`. A `v5` store is still opened and upgraded in place. Going back to an older build after the upgrade is not supported. Revisions hold the earlier versions of a modified item; their bodies are stored once per content hash and LZFSE-compressed when that makes them smaller, and a sensitive revision has its title, preview, row-integrity seal, and bodies sealed with `AES-256-GCM` like other sensitive rows. A store without `store_metadata` at `user_version >= 5` is still migrated as legacy when its only tables are `clips` and `tags` (plus `sqlite_sequence`, `sqlite_stat*`, and `clips_fts*`), `tags` has exactly `id`/`name`/`color`, and `clips` has `payload` and only the columns known through `v4`; the migration then stops before cutover, keeping every source row, if any `payload` fails to decode. These checks cover tables, columns, and required `payload` keys, not payload fields the decoder ignores. If an older or Upstream binary opens a `v5` or `v6` database, `SELECT ... payload FROM clips` fails statement preparation cleanly rather than returning empty rows and triggering Upstream's `removeOrphanedStoredFiles()` deletion sweep over `Images/` and `LinkPreviews/`. To transfer history back to an Upstream build, export an unencrypted (`formatVersion = 1`) `.clipbookarchive` from Settings -> Import (for offline emergency plaintext decryption to JSON + asset files, see [docs/recovery.md](docs/recovery.md)).
- **Wire-compatible preferences & `v1` archives:** `UserDefaults` key `"ClipBookPreferencesV2"` (`AppPreferences`) and unencrypted `formatVersion = 1` `.clipbookarchive` exports (`manifest.json`, `tags.json`, `history.json`, and decrypted `assets/`) remain 100% wire-compatible with upstream `vladimir-ikryanov/ClipBook` once unpacked with `/usr/bin/aa extract` (see below).
- **Reboot detection compatibility:** Fork reads and writes `"ClipBookLastKnownKernelBootTime"` (`kern.boottime`) while keeping `"ClipBookLastKnownBootTime"` (`Date() - systemUptime`) warm so `clearHistoryOnReboot` works seamlessly across switches in either direction.
- **Isolated fork sidecars:** Fork-specific preferences use `"ClipBookForkPreferencesV1"` (`ForkPreferences`), fork-specific files live under `~/Library/Application Support/ClipBook2/Fork/` (outside `Images/` and `LinkPreviews/`), and Sparkle state uses `SUDefaultsDomain = $(PRODUCT_BUNDLE_IDENTIFIER).fork.sparkle`.
- **Accessibility TCC when switching binary families:** Because Upstream (Apple Developer ID) and Fork (`ClipBook Fork Code Signing`) have different code-signing Designated Requirements for `com.ikryanov.clipbook.v2`, reset Accessibility permission once whenever replacing `/Applications/ClipBook.app` with the other build family:
  ```bash
  tccutil reset Accessibility com.ikryanov.clipbook.v2
  ```

### Encrypted Storage, Debug Isolation & Offline Recovery

- **`GRDB.swift v7.12.0` + `CryptoKit` encryption at rest:**
  - `GRDBHistoryStore` runs on a WAL-mode `DatabasePool` (`auto_vacuum = INCREMENTAL`, `secure_delete = ON`, `trusted_schema = OFF`, `cell_size_check = ON`, `temp_store = MEMORY`) with lazy `clip_contents` offloading (`text`, `qrCodeText`, `rtf`, `html`) so resident `AppModel` headers keep full bodies out of idle RAM and hydrate on demand (`searchQueue` incremental donor reuse for search).
  - Certificate-signed Release builds store a 256-bit master key (encoded as 64 lowercase hex ASCII bytes) in `~/Library/Keychains/login.keychain-db` (`kSecClassGenericPassword`, service `com.ikryanov.clipbook.v2.encryption`, account `master-key-v1`, `kSecAttrSynchronizable = false`) and derive four domain-separated 256-bit `HKDF<SHA256>` subkeys (`dbColumnAEADKey`, `assetFileAEADKey`, `contentKeyHMACKey`, `keyVerifierHMACKey`, verified at startup against `store_metadata` `'key_verifier_v1'`). When Keychain is locked or the key is unavailable or mismatched at launch, ClipBook pauses clipboard capture instead of resetting `History.sqlite` and surfaces **Unlock History** controls in the History window, menu bar (**Unlock History...**), and **Settings -> Import**.
  - Whenever `SensitiveContent.shouldEncryptAtRest` holds (explicit `.sensitive` mark, concealed clipboard types, or detected credentials/tokens/`otpauth://`/`WIFI:` QR payloads across untruncated `text`, `qrCodeText`, `html`, `rtfData`, `title`, `linkPreviewDetails`, or `filePaths`), all 11 sensitive `clips` and `clip_contents` columns are sealed with `0x01` + `AES-256-GCM` authenticated against `columnAAD(table:column:clipID:)`, and managed external assets under `Images/*.enc` and `LinkPreviews/*.enc` are sealed with `"CBENC01\0"` + `AES-256-GCM` authenticated against `assetAAD(role:clipID:)`.
  - **Zero-plaintext screenshot staging:** New `.image` captures are written immediately as `0600` `Images/<id>.enc` before background Vision OCR runs on in-memory PNG bytes; once OCR finishes, secret or concealed captures stay encrypted (or purge immediately under `dontSave`) while benign captures demote cleanly to `.png`. Any staged `.enc` image whose OCR was interrupted by quit or lock remains protected across export, paste, drag, and preview until recognition resumes on next launch or unlock.
- **Development & ad-hoc Release storage isolation (`ClipBook2-Debug/`):**
  - `AppDirectories.usesIsolatedDebugStorage` inspects the running process via `SecCodeCopySigningInformation` and routes both `#if DEBUG` builds (`com.ikryanov.clipbook.v2.debug`) and any unsigned or ad-hoc `-configuration Release` build (for example `CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= CODE_SIGN_IDENTITY=-`, `./run.sh --configuration Release`, or `./scripts/release-fork.sh --smoke-test`) to `~/Library/Application Support/ClipBook2-Debug/` with a local `0600` `.devkey` (`FileDatabaseKeyProvider`). Local non-certificate builds never migrate production `~/Library/Application Support/ClipBook2/` or write `cdhash:`-pinned items into `login.keychain-db`.
- **Unencrypted (`v1`) vs passphrase-encrypted (`v3`) `.clipbookarchive` exports:**
  - Both formats are written as a single compressed file (an LZFSE Apple Archive, `manifest.json` first) instead of a folder, and an archive written by an earlier version as a folder is still read. Upstream builds expect the folder layout, so to hand an archive to Upstream, unpack it into a new empty directory with `/usr/bin/aa extract -i <file>.clipbookarchive -d <dir>` (only for archives you exported yourself).
  - Unencrypted exports produce `formatVersion = 1` archives with the same contents as Upstream's (prompting first when history contains sensitive items so you can encrypt, skip sensitive items, or confirm plaintext export).
  - Passphrase-encrypted exports produce `formatVersion = 3` archives backed by `600,000`-iteration `PBKDF2-HMAC-SHA256` (Unicode NFC passphrase) + `HKDF<SHA256>` and `AES-256-GCM` over `tags.json.enc`, `history.json.enc` (with `expectedAssets` 64-hex SHA-256 inventory), and `assets/**/*.enc` authenticated against `SHA256(manifest.json)`. Each entry is compressed before it is sealed (`"CBARC03\0"`); `formatVersion = 2` archives, whose entries are `"CBARC02\0"`, still import, and an earlier version reports a `formatVersion = 3` archive as unsupported.
  - **Item modification history:** The export is opt-in (**Settings -> Import -> Export -> Include item modification history**, off by default). When on, each item carries its revisions in `history.json`; an unencrypted export drops sensitive revisions, and revisions that expire are never exported. So that the archive can be imported again, a revision over 16 MB is left out, and an item with more than 500 revisions, or an archive over 50,000 revisions or 128 MB of revision content, loses its oldest revisions after the Original until it fits; the same happens when the encoded `history.json` would pass the 256 MB an import accepts. If an item then no longer fits the room earlier items' revisions left, the export is made again without any modification history, and the export message says so; it fails only when the items without their revisions are larger than that. A revision that cannot be read is left out of the export. An import replaces an item's revisions only when the archive carries revisions for it; an archive without history (the default export) leaves the revisions of the matching local item as they are. An import that replaces an item's content saves the replaced content as a revision, under the Modification history limit.
- **Modification history:** The **Modification history** setting (**Settings -> Storage**) controls how many earlier versions of an item are kept: Off, Original only, 5, 10 (default), 25, or 50 revisions, or Unlimited. The Original is never trimmed by this limit. Reverting an item to a revision deletes that revision and every later one; a later revision that cannot be read is deleted without being offered again, while the revision reverted to must be readable. Each time the store opens, ClipBook deletes revision bodies no revision refers to and seals the revisions of every item marked sensitive that an older build left in the clear. Revisions follow their clip's lifetime, so the per-kind **Keep history** periods do not trim them, and an item's Original can be older than the retention window. A change to an item too large to save a version of asks for confirmation before it is applied. A copy that brings an item back from the Trash keeps its revisions. An import that replaces an item's content saves the replaced content as a revision, and keeps the item's revisions when the archive has none.
- **Offline emergency recovery:** See [docs/recovery.md](docs/recovery.md) for the exact `HKDF-SHA256` / `PBKDF2-HMAC-SHA256` / `AES-256-GCM` wire format (including revisions and compressed archive entries), macOS Keychain retrieval commands (GUI and headless SSH), and runnable `uv run --with cryptography` recipes to decrypt a local `History.sqlite` + `.enc` assets or a `formatVersion = 2` or `3` `.clipbookarchive` offline.

## License

ClipBook’s source code is provided for transparency and personal use. However, its use in commercial or redistributed products is restricted without a license. Please refer to the [LICENSE](LICENSE.md) file for details.

## Terms of Use

By using ClipBook, you agree to the [Terms of Use](https://clipbook.app/terms/) and [Privacy Policy](https://clipbook.app/privacy/).

## Support

For questions or support, please [contact me](mailto:vladimir.ikryanov@clipbook.app).
