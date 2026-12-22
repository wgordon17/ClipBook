# Offline History & Encrypted Archive Recovery

ClipBook encrypts sensitive rows in `History.sqlite` (`PRAGMA user_version = 6`; `5` is still accepted and has no revision tables), managed `.enc` files under `Images/` and `LinkPreviews/`, and passphrase-protected `formatVersion = 3` `.clipbookarchive` exports (`2`, written by earlier versions, is still read) using `HKDF-SHA256`, `PBKDF2-HMAC-SHA256`, and `AES-256-GCM` with authenticated associated data (AAD).

Because macOS ships LibreSSL (`openssl enc` does not support `AES-256-GCM` with AAD and lacks `openssl kdf`), offline recovery uses Python with [`cryptography`](https://pypi.org/project/cryptography/) via `uv run --with cryptography`. Revision bodies and archive entries can also be LZFSE-compressed; those recipes add [`pyliblzfse`](https://pypi.org/project/pyliblzfse/) (`uv run --with pyliblzfse --with cryptography`).

---

## 1. Obtaining the Master Key (Local Store Recovery)

Certificate-signed Release builds store the 256-bit master key as **64 lowercase ASCII hex characters** in `~/Library/Keychains/login.keychain-db`:

- **Service:** `com.ikryanov.clipbook.v2.encryption`
- **Account:** `master-key-v1`
- **Debug / ad-hoc Release builds (`ClipBook2-Debug/`):** stored in `~/Library/Application Support/ClipBook2-Debug/.devkey` (64 lowercase hex chars).

**GUI Terminal session:**
```bash
KEY_HEX="$(security find-generic-password \
  -s com.ikryanov.clipbook.v2.encryption \
  -a master-key-v1 \
  -w ~/Library/Keychains/login.keychain-db)"
```

**Headless / SSH session** (native `SecItemAdd` items omit `apple-tool:` from the partition list, so `security find-generic-password -w` fails with `errSecInteractionNotAllowed` until `apple-tool:` is added; `-S` replaces the item's entire partition list, so keep `unsigned:` for self-signed Fork builds — and include `teamid:<TEAMID>` if using an Apple Developer ID build — and omit `-k` so `security` prompts on the TTY rather than exposing your keychain password in `ps`):
```bash
security unlock-keychain ~/Library/Keychains/login.keychain-db
security set-generic-password-partition-list \
  -s com.ikryanov.clipbook.v2.encryption \
  -a master-key-v1 \
  -S "apple-tool:,apple:,unsigned:" \
  ~/Library/Keychains/login.keychain-db
KEY_HEX="$(security find-generic-password \
  -s com.ikryanov.clipbook.v2.encryption \
  -a master-key-v1 \
  -w ~/Library/Keychains/login.keychain-db)"
```

---

## 2. Wire Format Specification

All `AES-256-GCM` ciphertexts use CryptoKit's `combined` layout: `nonce (12 B) || ciphertext || tag (16 B)`.

### Local Store (`History.sqlite` v5/v6 + `Images/*.enc` / `LinkPreviews/*.enc`)
- **HKDF-SHA256 salt:** `com.ikryanov.clipbook.v2.hkdf.v1`
- **Derived 32-byte keys:**
  - `dbColumnAEADKey`: info = `clipbook.db.column.aes256gcm.v1`
  - `assetFileAEADKey`: info = `clipbook.fs.asset.aes256gcm.v1`
  - `contentKeyHMACKey`: info = `clipbook.db.contentkey.hmacsha256.v1` (keys the `e:` revision blob names and `confidentialContentKey`; never needed to decrypt)
- **Encrypted DB columns** (when `clips.isEncrypted = 1`, sealed with `0x01 || combined`):
  - `clips`: `title`, `textPreview`, `htmlDigest`, `imageDigest`, `assetPath`, `filePathsData`, `linkPreviewData`
  - `clip_contents`: `text`, `qrCodeText`, `rtf`, `html`
  - **Column AAD:** `0x01 || uint8(len(table)) || table_utf8 || uint8(len(column)) || column_utf8 || clip_uuid_16bytes`
- **Encrypted external assets** (`.enc`, sealed with `b"CBENC01\x00" || combined`):
  - **Asset AAD:** `0x01 || uint8(len(role)) || role_utf8 || clip_uuid_16bytes`, where `role` is `"image"`, `"link-preview"`, or `"link-favicon"`.

### Modification History (`user_version = 6`)

**New `clips` columns** (all plaintext, never sealed): `modifiedAt REAL`, `revisionCount INTEGER NOT NULL DEFAULT 0`, `hasSensitiveRevisions INTEGER NOT NULL DEFAULT 0`, `lastAction TEXT`, `lastTransformRawValue TEXT`, `confidentialContentKey BLOB` (an `HMAC-SHA256` over the item's content under `contentKeyHMACKey`, used only to match items).

**`clip_revisions`** (one row per saved version; sequence `0` is the Original):

```sql
id INTEGER PRIMARY KEY AUTOINCREMENT,
clipId TEXT NOT NULL REFERENCES clips(id) ON DELETE CASCADE,
sequence INTEGER NOT NULL,
action TEXT, transformRawValue TEXT,
createdAt REAL NOT NULL, kind TEXT NOT NULL,
title BLOB, byteSize INTEGER NOT NULL, preview BLOB,
isSensitive INTEGER NOT NULL DEFAULT 0, sensitivity TEXT,
isEncrypted INTEGER NOT NULL DEFAULT 0, integrity BLOB,
expiresAt REAL, confidentialContentKey BLOB,
textHash TEXT, htmlHash TEXT, rtfHash TEXT,
UNIQUE(clipId, sequence)
```

Indexes: the automatic index of `UNIQUE(clipId, sequence)`, which serves reads of a clip's revisions in either order, and partial indexes on `expiresAt`, `isSensitive = 1`, `textHash`, `htmlHash`, `rtfHash`. `image` and `file` revisions keep no body, so their hashes are `NULL`.

**Downgrading is not supported.** A build that predates revisions opens a version 6 store without complaint, but it does not seal the revisions of an item marked sensitive, does not keep `confidentialContentKey` up to date, and leaves the blobs of a deleted clip behind. When ClipBook opens such a store again it deletes the orphaned blobs, seals the revisions held in the clear of every item marked sensitive, and sets a missing `confidentialContentKey` where the item's body can be read. Revisions written while the older build ran may have been readable in the meantime, so keep to one build.

**`clip_revision_blobs`** (bodies, shared by every revision that names the same hash):

```sql
hash TEXT PRIMARY KEY NOT NULL,
compression INTEGER NOT NULL,   -- 0 = raw, 1 = LZFSE
isEncrypted INTEGER NOT NULL DEFAULT 0,
rawByteLength INTEGER NOT NULL,
bytes BLOB NOT NULL
```

- **Hash:** always 66 ASCII bytes, `p:` or `e:` followed by 64 lowercase hex characters, and computed over the **uncompressed** body.
  - `p:<sha256>`: `SHA-256(body)`; the blob is stored unsealed (`isEncrypted = 0`).
  - `e:<hmac>`: `HMAC-SHA256(key = contentKeyHMACKey, b"rev-blob-v1\x00" || body)`; the blob is sealed (`isEncrypted = 1`).
- **Compression:** `0` = the body as it is, `1` = a raw Apple LZFSE block stream (not an `aa`/`pbze` container). A body under 128 bytes, or one LZFSE does not make smaller, is stored raw. A body is at most 16 MB. `rawByteLength` is the uncompressed length.
- **Sealed blob** (`e:`): `bytes = 0x01 || nonce (12 B) || ciphertext || tag (16 B)` under `dbColumnAEADKey`; the plaintext is the (possibly LZFSE-compressed) body. **Blob AAD:** `0x01 || uint8(len("clip_revision_blobs")) || "clip_revision_blobs" || uint8(len(hash)) || hash_utf8`, with `hash` the full `e:...` string.
- **Sealed `title`, `preview`, `integrity`** (when `clip_revisions.isEncrypted = 1`): `0x01 || combined` under `dbColumnAEADKey`, with the usual column AAD where `table` = `clip_revisions` and `column` = `title`, `preview`, or `integrity`, bound to `clipId`. A sensitive revision always has `isSensitive = 1`, `isEncrypted = 1`, and `integrity` set; any other revision has all three clear and `title`/`preview` in plaintext.
- **Row-integrity plaintext** (the opened `integrity` column): `0x01` followed by five fields in order, each framed as `uint32_be(len) || utf8`: `kind`, `sensitivity` (empty if `NULL`), `textHash`, `htmlHash`, `rtfHash` (each empty if `NULL`).

### Passphrase-Encrypted `.clipbookarchive` (`formatVersion = 3`; `2` is still read)
- **Passphrase KDF:** Unicode NFC passphrase → `PBKDF2-HMAC-SHA256(salt=base64_decode(manifest.encryption.saltBase64), iterations=manifest.encryption.iterations, length=32)` → `archiveMasterKey`
- **HKDF-SHA256 salt:** `manifest.encryption.archiveID.lower()` (UTF-8)
- **AEAD key:** info = `clipbook.archive.aes256gcm.v2` (32 bytes)
- **Encrypted entries** (`tags.json.enc`, `history.json.enc`, `assets/**/*.enc`) come in two layouts, told apart by the 8-byte magic:
  - **`b"CBARC02\x00" || combined`** (in `formatVersion = 2` archives, written by earlier versions): the plaintext is the file as it is. **Entry AAD:** `0x02 || archive_uuid_16bytes || sha256(raw manifest.json bytes) || uint16_be(len(relativePath)) || relativePath_utf8`, where `relativePath` is the on-disk encrypted path including `.enc` (e.g. `"tags.json.enc"`, `"history.json.enc"`, `"assets/images/<id>.enc"`, `"assets/link-previews/<id>-preview.enc"`).
  - **`b"CBARC03\x00" || combined`** (in `formatVersion = 3` archives, written now; an earlier version cannot open it and reports the archive version as unsupported): the same AAD with the first byte `0x03`. The plaintext is a 9-byte frame followed by the body: `uint8(compression) || uint64_be(rawByteLength) || body`, where `compression` is `0` (body is the file) or `1` (body is a raw LZFSE stream that expands to `rawByteLength` bytes). An entry is at most 256 MB uncompressed.
- **Container:** an archive written now is a single file holding an Apple Archive (LZFSE-compressed, starting with the bytes `pbze`) whose first entry is `manifest.json`, then `tags.json`/`tags.json.enc`, `history.json`/`history.json.enc`, and `assets/`. An unencrypted (`formatVersion = 1`) or encrypted (`formatVersion = 3`) export uses it. Archives written by earlier versions are plain directories with the same contents and are still read.
- **Modification history:** when an archive was exported with history included, each item in `history.json` carries `modifiedAt`, `lastAction`, `lastTransformRawValue`, and `revisions` (each with `sequence`, `action`, `transformRawValue`, `createdAt`, `kind`, `title`, `text`, `rtfBase64`, `html`, `sensitivity`, and `isSensitive` only when true). These fields are absent otherwise. Revision bodies are inline, so they need no separate decryption beyond the entry itself.

---

## 3. Decrypt Local `History.sqlite` + Assets

Copies `History.sqlite` (and `-wal` if present) into a temporary directory so the live support directory is never modified, then writes decrypted `history.json` (including each item's revisions, when the store has any) and decrypted `.enc` images into `OUT_DIR`:

```bash
SUPPORT_DIR="$HOME/Library/Application Support/ClipBook2" \
OUT_DIR="$HOME/Desktop/clipbook-recovered" \
KEY_HEX="$KEY_HEX" \
uv run --with pyliblzfse --with cryptography python3 - <<'PY'
import base64, json, os, pathlib, shutil, sqlite3, struct, tempfile, uuid
import liblzfse
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF

support = pathlib.Path(os.environ["SUPPORT_DIR"])
out = pathlib.Path(os.environ["OUT_DIR"])
os.umask(0o077)
out.mkdir(parents=True, exist_ok=True, mode=0o700)
(out / "assets").mkdir(exist_ok=True, mode=0o700)
master = bytes.fromhex(os.environ["KEY_HEX"].strip())
salt = b"com.ikryanov.clipbook.v2.hkdf.v1"
db_key = AESGCM(HKDF(hashes.SHA256(), 32, salt, b"clipbook.db.column.aes256gcm.v1").derive(master))
asset_key = AESGCM(HKDF(hashes.SHA256(), 32, salt, b"clipbook.fs.asset.aes256gcm.v1").derive(master))

def open_col(val, table, col, uid, enc):
    if val is None: return None
    raw = val if isinstance(val, bytes) else val.encode()
    if not enc: return raw
    assert raw[0] == 1, f"bad version for {uid}.{col}"
    aad = bytes([1, len(table)]) + table.encode() + bytes([len(col)]) + col.encode() + uid.bytes
    return db_key.decrypt(raw[1:13], raw[13:], aad)

def open_asset(path, role, uid):
    raw = pathlib.Path(path).read_bytes()
    if not raw.startswith(b"CBENC01\x00"): return raw
    aad = bytes([1, len(role)]) + role.encode() + uid.bytes
    return asset_key.decrypt(raw[8:20], raw[20:], aad)

def open_blob(conn, h):
    # Revision body: unseal (e: hashes), then LZFSE-decompress (compression = 1).
    if h is None: return None
    row = conn.execute("SELECT compression, isEncrypted, rawByteLength, bytes FROM clip_revision_blobs WHERE hash = ?", (h,)).fetchone()
    if row is None: return None
    comp, sealed, length, data = row
    if sealed:
        assert data[0] == 1 and h.startswith("e:"), f"bad blob {h}"
        table, hb = b"clip_revision_blobs", h.encode()
        aad = bytes([1, len(table)]) + table + bytes([len(hb)]) + hb
        data = db_key.decrypt(data[1:13], data[13:], aad)
    if comp == 1: data = liblzfse.decompress(data)
    assert len(data) == length, f"bad length for {h}"
    return data

def frame(s):
    b = (s or "").encode()
    return struct.pack(">I", len(b)) + b

with tempfile.TemporaryDirectory() as tmp:
    for name in ("History.sqlite", "History.sqlite-wal"):
        src = support / name
        if src.exists(): shutil.copy2(src, pathlib.Path(tmp) / name)
    conn = sqlite3.connect(pathlib.Path(tmp) / "History.sqlite")
    rows = conn.execute("""
        SELECT c.id, c.kind, c.copiedAt, c.isEncrypted, c.title, c.assetPath, c.filePathsData,
               cc.text, cc.qrCodeText, cc.html
        FROM clips c LEFT JOIN clip_contents cc ON cc.clipId = c.id
        WHERE c.deletedAt IS NULL ORDER BY c.copiedAt DESC
    """).fetchall()
    # Revisions exist from user_version 6 on; a v5 store has no such table.
    revisions = {}
    if conn.execute("SELECT 1 FROM sqlite_master WHERE name = 'clip_revisions'").fetchone():
        for (clip_id, seq, action, transform, created, kind, title, byte_size, preview, enc, integrity,
             expires, sensitivity, th, hh, rh) in conn.execute("""
                SELECT clipId, sequence, action, transformRawValue, createdAt, kind, title, byteSize, preview,
                       isEncrypted, integrity, expiresAt, sensitivity, textHash, htmlHash, rtfHash
                FROM clip_revisions ORDER BY clipId, sequence""").fetchall():
            uid = uuid.UUID(clip_id)
            if enc:  # sealed row: check the integrity seal before trusting its fields
                expected = b"\x01" + b"".join(frame(f) for f in (kind, sensitivity, th, hh, rh))
                assert open_col(integrity, "clip_revisions", "integrity", uid, 1) == expected, f"integrity {uid}#{seq}"
            dec = lambda v, col: None if (b := open_col(v, "clip_revisions", col, uid, enc)) is None else b.decode("utf-8", "replace")
            text, html, rtf = open_blob(conn, th), open_blob(conn, hh), open_blob(conn, rh)
            revisions.setdefault(uid, []).append({
                "sequence": seq, "action": action, "transformRawValue": transform, "createdAt": created,
                "expiresAt": expires, "kind": kind, "sensitivity": sensitivity, "isSensitive": bool(enc),
                "byteSize": byte_size, "title": dec(title, "title"), "preview": dec(preview, "preview"),
                "text": None if text is None else text.decode("utf-8", "replace"),
                "html": None if html is None else html.decode("utf-8", "replace"),
                "rtfBase64": None if rtf is None else base64.b64encode(rtf).decode(),
            })

items = []
for cid, kind, copied_at, enc, title, asset_path, fp_data, text, qr, html in rows:
    uid = uuid.UUID(bytes=cid) if isinstance(cid, bytes) else uuid.UUID(cid)
    dec = lambda v, t, col: None if (b := open_col(v, t, col, uid, enc)) is None else b.decode("utf-8", "replace")
    ap = dec(asset_path, "clips", "assetPath")
    out_asset = None
    if ap:
        asset_src = pathlib.Path(ap)
        if not asset_src.is_file():
            asset_src = support / "Images" / asset_src.name
        if asset_src.is_file():
            data = open_asset(asset_src, "image", uid)
            ext = ".png" if data.startswith(b"\x89PNG") else (asset_src.suffix if not asset_src.name.endswith(".enc") else ".bin")
            dest = out / "assets" / f"{uid}{ext}"
            dest.write_bytes(data)
            out_asset = str(dest)
    items.append({
        "id": str(uid), "kind": kind, "copiedAt": copied_at,
        "title": dec(title, "clips", "title"), "text": dec(text, "clip_contents", "text"),
        "qrCodeText": dec(qr, "clip_contents", "qrCodeText"), "html": dec(html, "clip_contents", "html"),
        "filePaths": json.loads(dec(fp_data, "clips", "filePathsData") or "[]"),
        "asset": out_asset,
        "revisions": revisions.get(uid, []),
    })

(out / "history.json").write_text(json.dumps(items, indent=2, ensure_ascii=False))
print(f"Recovered {len(items)} items to {out}")
PY
```

---

## 4. Decrypt a Passphrase-Encrypted `v2` or `v3` `.clipbookarchive`

A `.clipbookarchive` written now is a single compressed file. Unpack it into a **new, empty** directory with the system `aa` tool first (an archive written by an earlier version is already a directory, so skip this step and point `ARCHIVE_DIR` at it). This also reads an unencrypted `formatVersion = 1` archive; its `history.json` and `assets/` are then plain files and need no decryption.

```bash
mkdir -m 700 "$HOME/Desktop/Backup-extracted"
/usr/bin/aa extract -i "$HOME/Desktop/Backup.clipbookarchive" -d "$HOME/Desktop/Backup-extracted"
```

Then decrypt the extracted directory. The recipe reads both entry layouts (`CBARC02` as it is, `CBARC03` after removing the 9-byte frame and LZFSE-decompressing when the compression byte is `1`):

```bash
ARCHIVE_DIR="$HOME/Desktop/Backup-extracted" \
OUT_DIR="$HOME/Desktop/archive-recovered" \
uv run --with pyliblzfse --with cryptography python3 - <<'PY'
import base64, getpass, hashlib, json, os, pathlib, struct, unicodedata, uuid
import liblzfse
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF

src = pathlib.Path(os.environ["ARCHIVE_DIR"])
out = pathlib.Path(os.environ["OUT_DIR"])
os.umask(0o077)
out.mkdir(parents=True, exist_ok=True, mode=0o700)
manifest_raw = (src / "manifest.json").read_bytes()
manifest = json.loads(manifest_raw)
enc = manifest["encryption"]
archive_id = uuid.UUID(enc["archiveID"])
manifest_sha = hashlib.sha256(manifest_raw).digest()

pw = unicodedata.normalize("NFC", getpass.getpass("Archive passphrase: ")).encode("utf-8")
master = hashlib.pbkdf2_hmac("sha256", pw, base64.b64decode(enc["saltBase64"]), enc["iterations"], 32)
aead = AESGCM(HKDF(hashes.SHA256(), 32, str(archive_id).lower().encode(), b"clipbook.archive.aes256gcm.v2").derive(master))

def open_entry(rel_enc, enc_path):
    raw = enc_path.read_bytes()
    version = {b"CBARC02\x00": 2, b"CBARC03\x00": 3}.get(raw[:8])
    assert version, f"bad magic: {enc_path}"
    p = rel_enc.encode("utf-8")
    aad = bytes([version]) + archive_id.bytes + manifest_sha + struct.pack(">H", len(p)) + p
    plain = aead.decrypt(raw[8:20], raw[20:], aad)
    if version == 2:
        return plain
    compression, length = plain[0], struct.unpack(">Q", plain[1:9])[0]
    body = plain[9:]
    if compression == 1: body = liblzfse.decompress(body)
    assert compression in (0, 1) and len(body) == length, f"bad frame: {enc_path}"
    return body

for name in ("tags.json", "history.json"):
    (out / name).write_bytes(open_entry(f"{name}.enc", src / f"{name}.enc"))
assets_dir = src / "assets"
if assets_dir.is_dir():
    for enc_file in assets_dir.rglob("*.enc"):
        rel_enc = enc_file.relative_to(src).as_posix()
        dest = out / rel_enc[:-4]  # strip .enc for plaintext output
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(open_entry(rel_enc, enc_file))
print(f"Decrypted archive to {out}")
PY
```

---

## 5. Security Notes

- **Extract only archives you made.** `aa extract` writes whatever paths an archive names. Run it only on a `.clipbookarchive` you exported yourself, and only into a new, empty directory (`mkdir -m 700`), never into a folder that holds other files. Treat an archive from anyone else as untrusted. ClipBook itself validates entry paths, sizes, and counts before it imports one.
- **Row integrity is partial.** A sensitive revision's `integrity` seal binds its `kind`, `sensitivity`, and `textHash`/`htmlHash`/`rtfHash` to its clip. It does **not** bind `expiresAt`, `createdAt`, or the revision's `sequence` (its position), so someone who can write `History.sqlite` can change a revision's expiry or reorder revisions without the seal failing.
- **Compressed length leaks.** Sealed data is compressed before it is sealed, and AES-GCM does not hide length. A sealed revision blob's size (`bytes`) and a `CBARC03` entry's file size therefore reveal roughly how well the content compressed, which can hint at how repetitive it is. A merged item's sealed blobs are stored uncompressed to avoid this.
- **Revisions outlive retention.** Revisions follow their clip's lifetime. The per-kind **Keep history** periods do not trim them, so an item's Original can be older than the retention window.
