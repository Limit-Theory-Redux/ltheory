//! Signs the game's release archives with ML-DSA-65 (FIPS 204), a post-quantum signature, next to
//! their minisign (Ed25519) signatures. The launcher requires both.
//!
//! ```text
//! release-signer keygen <secret-key-out> <public-key-out>
//! release-signer sign <archive>...                     # secret key text in $LTR_MLDSA_SECRET_KEY
//! release-signer verify <public-key> <archive>...
//! ```
//!
//! `sign` writes `<archive>.mldsa` (see [`SIGNATURE_FORMAT`]), `verify` checks it.

use std::{
    env, fs,
    io::{self, Read, Write},
    path::Path,
    process::ExitCode,
};

use base64::{Engine, engine::general_purpose::STANDARD as BASE64};
use ml_dsa::{
    EncodedSignature, EncodedVerifyingKey, Generate, Keypair, MlDsa65, Seed, Signature, SigningKey,
    VerifyingKey,
};
use sha2::{Digest, Sha256, Sha512};

/// First line of a signature file. The file then has, one per line: `algorithm: ML-DSA-65`,
/// `key: <key id>`, `asset: <archive file name>`, `sha512: <archive hash, lowercase hex>` and
/// `signature: <base64>`. What is signed is [`signed_message`], under [`SIGNATURE_CONTEXT`].
const SIGNATURE_FORMAT: &str = "ltr-release-signature-v1";
/// The FIPS 204 context string the signatures are made under.
const SIGNATURE_CONTEXT: &[u8] = b"ltr-game-release";
const ALGORITHM: &str = "ML-DSA-65";
const SECRET_KEY_HEADER: &str = "ltr-mldsa65-secret-v1";
const PUBLIC_KEY_HEADER: &str = "ltr-mldsa65-public-v1";
const SECRET_KEY_ENV: &str = "LTR_MLDSA_SECRET_KEY";

fn main() -> ExitCode {
    let args: Vec<String> = env::args().skip(1).collect();
    let result = match args.split_first() {
        Some((command, rest)) => match (command.as_str(), rest) {
            ("keygen", [secret, public]) => keygen(Path::new(secret), Path::new(public)),
            ("sign", archives) if !archives.is_empty() => sign(archives),
            ("verify", [public, archives @ ..]) if !archives.is_empty() => {
                verify(Path::new(public), archives)
            }
            _ => Err(usage()),
        },
        None => Err(usage()),
    };
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("release-signer: {error}");
            ExitCode::FAILURE
        }
    }
}

fn usage() -> String {
    "usage: release-signer keygen <secret-out> <public-out> | sign <archive>... | verify <public-key> <archive>...".into()
}

/// Makes a new key pair: the secret seed into a new file only its owner can read, the public key
/// into another. Neither may exist yet.
fn keygen(secret_path: &Path, public_path: &Path) -> Result<(), String> {
    let signing_key = SigningKey::<MlDsa65>::generate();
    let public = encode_public_key(&signing_key.verifying_key());
    let secret = format!(
        "{SECRET_KEY_HEADER}\n{}\n",
        BASE64.encode(signing_key.to_seed().as_slice())
    );
    write_new(secret_path, secret.as_bytes(), 0o600)?;
    write_new(public_path, public.as_bytes(), 0o644)?;
    println!(
        "key {}: secret in {}, public key in {}",
        key_id(&signing_key.verifying_key()),
        secret_path.display(),
        public_path.display()
    );
    Ok(())
}

fn sign(archives: &[String]) -> Result<(), String> {
    let secret = env::var(SECRET_KEY_ENV).map_err(|_| format!("{SECRET_KEY_ENV} is not set"))?;
    let signing_key = decode_secret_key(&secret)?;
    let verifying_key = signing_key.verifying_key();
    for archive in archives {
        let path = Path::new(archive);
        let asset = asset_name(path)?;
        let digest = sha512_hex(path)?;
        let signature = signing_key
            .expanded_key()
            .sign_deterministic(
                signed_message(&asset, &digest).as_bytes(),
                SIGNATURE_CONTEXT,
            )
            .map_err(|error| format!("could not sign {archive}: {error}"))?;
        let text = format!(
            "{SIGNATURE_FORMAT}\nalgorithm: {ALGORITHM}\nkey: {}\nasset: {asset}\nsha512: {digest}\nsignature: {}\n",
            key_id(&verifying_key),
            BASE64.encode(signature.encode().as_slice())
        );
        let out = format!("{archive}.mldsa");
        fs::write(&out, text).map_err(|error| format!("could not write {out}: {error}"))?;
        println!("signed {asset} -> {out}");
    }
    Ok(())
}

fn verify(public_path: &Path, archives: &[String]) -> Result<(), String> {
    let public = fs::read_to_string(public_path)
        .map_err(|error| format!("could not read {}: {error}", public_path.display()))?;
    let verifying_key = decode_public_key(&public)?;
    for archive in archives {
        let path = Path::new(archive);
        let signature_path = format!("{archive}.mldsa");
        let text = fs::read_to_string(&signature_path)
            .map_err(|error| format!("could not read {signature_path}: {error}"))?;
        verify_archive(&verifying_key, path, &text)?;
        println!("verified {archive}");
    }
    Ok(())
}

/// Checks `signature_text` (a `.mldsa` file) for the archive at `path`.
fn verify_archive(
    verifying_key: &VerifyingKey<MlDsa65>,
    path: &Path,
    signature_text: &str,
) -> Result<(), String> {
    let asset = asset_name(path)?;
    let mut lines = signature_text.lines();
    if lines.next() != Some(SIGNATURE_FORMAT) {
        return Err(format!("{asset}: not a {SIGNATURE_FORMAT} file"));
    }
    let mut field = |name: &str| {
        lines
            .next()
            .and_then(|line| line.strip_prefix(name)?.strip_prefix(": "))
            .ok_or_else(|| format!("{asset}: the signature has no {name} line"))
    };
    let (algorithm, key, signed_asset, digest, signature) = (
        field("algorithm")?,
        field("key")?,
        field("asset")?,
        field("sha512")?,
        field("signature")?,
    );
    if algorithm != ALGORITHM || key != key_id(verifying_key) || signed_asset != asset {
        return Err(format!(
            "{asset}: the signature is for {signed_asset} with {algorithm} key {key}"
        ));
    }
    let actual = sha512_hex(path)?;
    if digest != actual {
        return Err(format!(
            "{asset}: the archive does not match its signed hash"
        ));
    }
    let signature = BASE64
        .decode(signature)
        .ok()
        .and_then(|bytes| EncodedSignature::<MlDsa65>::try_from(bytes.as_slice()).ok())
        .and_then(|encoded| Signature::<MlDsa65>::decode(&encoded))
        .ok_or_else(|| format!("{asset}: the signature is malformed"))?;
    if !verifying_key.verify_with_context(
        signed_message(&asset, &actual).as_bytes(),
        SIGNATURE_CONTEXT,
        &signature,
    ) {
        return Err(format!("{asset}: the signature does not verify"));
    }
    Ok(())
}

/// The message signed for an archive: what is claimed about it, nothing taken from the file.
fn signed_message(asset: &str, sha512_hex: &str) -> String {
    format!("{SIGNATURE_FORMAT}\nasset: {asset}\nsha512: {sha512_hex}\n")
}

/// The first 8 bytes of the SHA-256 of the encoded public key, in hex.
fn key_id(verifying_key: &VerifyingKey<MlDsa65>) -> String {
    hex(&Sha256::digest(verifying_key.encode().as_slice())[..8])
}

fn encode_public_key(verifying_key: &VerifyingKey<MlDsa65>) -> String {
    format!(
        "{PUBLIC_KEY_HEADER}\n{}\n",
        BASE64.encode(verifying_key.encode().as_slice())
    )
}

fn decode_public_key(text: &str) -> Result<VerifyingKey<MlDsa65>, String> {
    let body = text
        .trim()
        .strip_prefix(PUBLIC_KEY_HEADER)
        .ok_or_else(|| format!("the public key does not start with {PUBLIC_KEY_HEADER}"))?;
    BASE64
        .decode(body.trim())
        .ok()
        .and_then(|bytes| EncodedVerifyingKey::<MlDsa65>::try_from(bytes.as_slice()).ok())
        .map(|encoded| VerifyingKey::<MlDsa65>::decode(&encoded))
        .ok_or_else(|| "the public key is malformed".to_string())
}

fn decode_secret_key(text: &str) -> Result<SigningKey<MlDsa65>, String> {
    let body = text
        .trim()
        .strip_prefix(SECRET_KEY_HEADER)
        .ok_or_else(|| format!("the secret key does not start with {SECRET_KEY_HEADER}"))?;
    BASE64
        .decode(body.trim())
        .ok()
        .and_then(|bytes| Seed::try_from(bytes.as_slice()).ok())
        .map(|seed| SigningKey::<MlDsa65>::from_seed(&seed))
        .ok_or_else(|| "the secret key is malformed".to_string())
}

fn asset_name(path: &Path) -> Result<String, String> {
    path.file_name()
        .and_then(|name| name.to_str())
        .map(str::to_string)
        .ok_or_else(|| format!("{} has no file name", path.display()))
}

fn sha512_hex(path: &Path) -> Result<String, String> {
    let mut file = fs::File::open(path)
        .map_err(|error| format!("could not open {}: {error}", path.display()))?;
    let mut hasher = Sha512::new();
    let mut buffer = vec![0u8; 1 << 20];
    loop {
        let read = file
            .read(&mut buffer)
            .map_err(|error| format!("could not read {}: {error}", path.display()))?;
        if read == 0 {
            break;
        }
        hasher.update(&buffer[..read]);
    }
    Ok(hex(&hasher.finalize()))
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn write_new(path: &Path, contents: &[u8], mode: u32) -> Result<(), String> {
    let mut options = fs::OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    std::os::unix::fs::OpenOptionsExt::mode(&mut options, mode);
    #[cfg(not(unix))]
    let _ = mode;
    let mut file = options
        .open(path)
        .map_err(|error| format!("could not create {}: {error}", path.display()))?;
    file.write_all(contents)
        .and_then(|()| file.flush())
        .map_err(|error: io::Error| format!("could not write {}: {error}", path.display()))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn test_key() -> SigningKey<MlDsa65> {
        SigningKey::<MlDsa65>::from_seed(&Seed::from([7u8; 32]))
    }

    fn signed_archive(dir: &Path, name: &str, contents: &[u8]) -> (std::path::PathBuf, String) {
        let path = dir.join(name);
        fs::write(&path, contents).unwrap();
        let key = test_key();
        let digest = sha512_hex(&path).unwrap();
        let signature = key
            .expanded_key()
            .sign_deterministic(signed_message(name, &digest).as_bytes(), SIGNATURE_CONTEXT)
            .unwrap();
        let text = format!(
            "{SIGNATURE_FORMAT}\nalgorithm: {ALGORITHM}\nkey: {}\nasset: {name}\nsha512: {digest}\nsignature: {}\n",
            key_id(&key.verifying_key()),
            BASE64.encode(signature.encode().as_slice())
        );
        (path, text)
    }

    #[test]
    fn keys_round_trip_through_their_text_forms() {
        let key = test_key();
        let secret = format!(
            "{SECRET_KEY_HEADER}\n{}\n",
            BASE64.encode(key.to_seed().as_slice())
        );
        assert_eq!(
            decode_secret_key(&secret).unwrap().verifying_key(),
            key.verifying_key()
        );
        let public = encode_public_key(&key.verifying_key());
        assert_eq!(decode_public_key(&public).unwrap(), key.verifying_key());
    }

    #[test]
    fn verifies_its_own_signature_and_rejects_changes() {
        let dir = std::env::temp_dir().join(format!("release-signer-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let key = test_key().verifying_key();
        let (path, text) = signed_archive(&dir, "ltheory-linux.zip", b"archive");
        verify_archive(&key, &path, &text).unwrap();

        // Another archive, another asset name, another key: all refused.
        fs::write(&path, b"tampered").unwrap();
        assert!(verify_archive(&key, &path, &text).is_err());
        fs::write(&path, b"archive").unwrap();
        let renamed = dir.join("ltheory-windows.zip");
        fs::write(&renamed, b"archive").unwrap();
        assert!(verify_archive(&key, &renamed, &text).is_err());
        let other = SigningKey::<MlDsa65>::from_seed(&Seed::from([8u8; 32])).verifying_key();
        assert!(verify_archive(&other, &path, &text).is_err());
        fs::remove_dir_all(&dir).unwrap();
    }
}
