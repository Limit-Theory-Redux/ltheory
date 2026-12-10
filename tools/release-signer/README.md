# release-signer

Signs the game's release archives with **ML-DSA-65** (FIPS 204), a post-quantum signature, next to
their minisign (Ed25519) signatures. The launcher requires both before it installs a release.

The release workflow (`.github/workflows/release.yaml`) builds this tool, signs every
`ltheory-<os>.zip` into `ltheory-<os>.zip.mldsa` and checks each signature against
`game-release.mldsa.pub` before publishing.

```sh
cargo run --release --manifest-path tools/release-signer/Cargo.toml -- <command>

keygen <secret-key-out> <public-key-out>   # a new key pair; neither file may exist
sign <archive>...                          # secret key text in $LTR_MLDSA_SECRET_KEY
verify <public-key> <archive>...           # checks <archive>.mldsa
```

## Signature file

Text, one field per line:

```text
ltr-release-signature-v1
algorithm: ML-DSA-65
key: <first 8 bytes of SHA-256 of the public key, hex>
asset: <archive file name>
sha512: <archive SHA-512, lowercase hex>
signature: <base64>
```

The signature covers `ltr-release-signature-v1\nasset: <name>\nsha512: <hex>\n` under the FIPS 204
context `ltr-game-release`. The verifier rebuilds that message from the asset it asked for and the
bytes it got, so a signature for one platform's archive does not pass for another's.

## Keys

- `game-release.mldsa.pub` is the public key. The launcher pins the same file as
  `src-tauri/keys/game-release.mldsa.pub`.
- The secret key is the GitHub secret `GAME_MLDSA_SECRET_KEY` in the `game-release-signing`
  environment: the complete text of the secret key file, both lines.

To replace the key: run `keygen`, store the secret offline, put it in `GAME_MLDSA_SECRET_KEY`,
commit the new public key here and in the launcher, and release the launcher before the next game
release (older launchers only trust the old key).
