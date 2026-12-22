//
// Copyright 2026-Present Centreon (http://www.centreon.com/)
//
// Centreon is a full-fledged industry-strength solution that meets
// the needs in IT infrastructure and application monitoring for
// service performance.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//

//! SNMPv3 User-based Security Model (USM).
//!
//! `rasn-snmp` provides the v3 ASN.1 message structures; everything that makes them secure
//! lives here:
//!
//! * key derivation: passphrase to key, then localization to the authoritative engine ([RFC 3414 §A.2](https://www.rfc-editor.org/rfc/rfc3414#appendix-A.2));
//! * authentication: truncated HMAC over the whole encoded message (RFC 3414 for MD5 and
//!   SHA-1, [RFC 7860](https://www.rfc-editor.org/rfc/rfc7860) for the SHA-2 family);
//! * privacy: DES-CBC (RFC 3414 §8) and AES-CFB128 ([RFC 3826](https://www.rfc-editor.org/rfc/rfc3826)),
//!   with the two incompatible key extensions of AES-192 and AES-256: Blumenthal
//!   (draft-blumenthal-aes-usm-04, `AES192`/`AES256`, net-snmp `AES-192`/`AES-256`) and Reeder
//!   (draft-reeder-snmpv3-usm-3desede-00, `AES192C`/`AES256C`, net-snmp `AES-192-C`/`AES-256-C`),
//!   named as in the Perl plugins;
//! * engine discovery and time synchronization (RFC 3414 §4), including the `notInTimeWindows`
//!   report an agent sends when the engine ID is known in advance.
//!
//! The key extensions and the time synchronization follow the behavior of the `snmp2` crate
//! (<https://github.com/roboplc/snmp2>, MIT OR Apache-2.0).
//!
//! Authentication computes the HMAC over the message encoded with zeroed authentication
//! parameters, then writes the digest in their place: the placeholder has the length of the
//! digest, so the encoding, and every length prefix in it, is unchanged.

use super::Transport;
use crate::generic::error::{
    Error::{
        EmptyResponse, FailedToConnectToHost, InvalidSnmpPduDecode, NoResponse, UsmFailure,
        UsmReport, UsmUnsupported, UsmUsage,
    },
    Result,
};
use hmac::{Hmac, KeyInit, Mac};
use log::trace;
use rasn::types::{Integer, OctetString};
use rasn_snmp::{
    v2::{GetRequest, Pdu, Pdus},
    v3::{HeaderData, Message, ScopedPdu, ScopedPduData, USMSecurityParameters},
};
use sha2::Digest;
use std::{fmt, time::Instant};

/// Size of the buffer hashed by the passphrase-to-key algorithm (RFC 3414 §A.2).
const PASSWORD_EXPANSION_BYTES: usize = 1_048_576;

/// Minimum passphrase length required by the USM (RFC 3414 §11.2), enforced by net-snmp and the
/// Perl plugins too.
pub const MIN_PASSPHRASE_LEN: usize = 8;

/// Security model identifier of the USM (RFC 3411).
const SECURITY_MODEL_USM: u32 = 3;

/// Largest message this plugin accepts, advertised to the agent.
const MAX_MESSAGE_SIZE: u32 = 65_507;

/// Message flags (RFC 3412 §6.4).
const FLAG_AUTH: u8 = 0b001;
const FLAG_PRIV: u8 = 0b010;
const FLAG_REPORTABLE: u8 = 0b100;

/// Prefix of the `usmStats` counters an agent returns in a report (RFC 3414 §5).
const USM_STATS_PREFIX: &str = "1.3.6.1.6.3.15.1.1.";

/// Authentication protocol of a v3 user.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AuthProtocol {
    Md5,
    Sha1,
    Sha224,
    Sha256,
    Sha384,
    Sha512,
}

impl AuthProtocol {
    /// Parses the value of `--snmpv3-auth-protocol`, case insensitive, as the Perl plugins do.
    pub fn parse(name: &str) -> Result<AuthProtocol> {
        match name.to_ascii_uppercase().as_str() {
            "MD5" => Ok(AuthProtocol::Md5),
            "SHA" | "SHA1" => Ok(AuthProtocol::Sha1),
            "SHA224" => Ok(AuthProtocol::Sha224),
            "SHA256" => Ok(AuthProtocol::Sha256),
            "SHA384" => Ok(AuthProtocol::Sha384),
            "SHA512" => Ok(AuthProtocol::Sha512),
            _ => Err(UsmUnsupported {
                what: format!("authentication protocol '{}'", name),
                supported: "MD5, SHA, SHA224, SHA256, SHA384, SHA512",
            }),
        }
    }

    /// Length of the digest carried in `msgAuthenticationParameters`: 12 bytes for MD5 and
    /// SHA-1 (RFC 3414 §6.3.1, §7.3.1), and the length the RFC 7860 protocol names give for the
    /// SHA-2 family (`usmHMAC128SHA224AuthProtocol` is 128 bits, and so on).
    fn tag_len(self) -> usize {
        match self {
            AuthProtocol::Md5 | AuthProtocol::Sha1 => 12,
            AuthProtocol::Sha224 => 16,
            AuthProtocol::Sha256 => 24,
            AuthProtocol::Sha384 => 32,
            AuthProtocol::Sha512 => 48,
        }
    }

    /// Hashes `data` with the digest function of this protocol.
    fn digest(self, data: &[u8]) -> Vec<u8> {
        match self {
            AuthProtocol::Md5 => md5::Md5::digest(data).to_vec(),
            AuthProtocol::Sha1 => sha1::Sha1::digest(data).to_vec(),
            AuthProtocol::Sha224 => sha2::Sha224::digest(data).to_vec(),
            AuthProtocol::Sha256 => sha2::Sha256::digest(data).to_vec(),
            AuthProtocol::Sha384 => sha2::Sha384::digest(data).to_vec(),
            AuthProtocol::Sha512 => sha2::Sha512::digest(data).to_vec(),
        }
    }

    /// Passphrase-to-key algorithm (RFC 3414 §A.2.1): hashes 1 MB made of the passphrase
    /// repeated, without materializing it.
    fn passphrase_to_key(self, passphrase: &[u8]) -> Vec<u8> {
        fn expand<D: Digest>(passphrase: &[u8]) -> Vec<u8> {
            let mut hasher = D::new();
            let mut source = passphrase.iter().cycle();
            let mut chunk = [0u8; 64];
            for _ in 0..PASSWORD_EXPANSION_BYTES / chunk.len() {
                for (byte, value) in chunk.iter_mut().zip(&mut source) {
                    *byte = *value;
                }
                hasher.update(chunk);
            }
            hasher.finalize().to_vec()
        }
        match self {
            AuthProtocol::Md5 => expand::<md5::Md5>(passphrase),
            AuthProtocol::Sha1 => expand::<sha1::Sha1>(passphrase),
            AuthProtocol::Sha224 => expand::<sha2::Sha224>(passphrase),
            AuthProtocol::Sha256 => expand::<sha2::Sha256>(passphrase),
            AuthProtocol::Sha384 => expand::<sha2::Sha384>(passphrase),
            AuthProtocol::Sha512 => expand::<sha2::Sha512>(passphrase),
        }
    }

    /// Derives a key from a passphrase and localizes it to an engine (RFC 3414 §A.2): the
    /// localized key is `H(Ku || engineID || Ku)`.
    fn localized_key(self, passphrase: &[u8], engine_id: &[u8]) -> Vec<u8> {
        let ku = self.passphrase_to_key(passphrase);
        let mut buf = Vec::with_capacity(ku.len() * 2 + engine_id.len());
        buf.extend_from_slice(&ku);
        buf.extend_from_slice(engine_id);
        buf.extend_from_slice(&ku);
        self.digest(&buf)
    }

    /// Computes the HMAC of `data`, truncated to the length of the authentication parameters.
    fn hmac(self, key: &[u8], data: &[u8]) -> Result<Vec<u8>> {
        fn mac<D: hmac::EagerHash>(key: &[u8], data: &[u8]) -> Result<Vec<u8>> {
            let mut mac = <Hmac<D> as KeyInit>::new_from_slice(key).map_err(|_| UsmFailure {
                reason: "invalid HMAC key".to_string(),
            })?;
            mac.update(data);
            Ok(mac.finalize().into_bytes().to_vec())
        }
        let mut full = match self {
            AuthProtocol::Md5 => mac::<md5::Md5>(key, data)?,
            AuthProtocol::Sha1 => mac::<sha1::Sha1>(key, data)?,
            AuthProtocol::Sha224 => mac::<sha2::Sha224>(key, data)?,
            AuthProtocol::Sha256 => mac::<sha2::Sha256>(key, data)?,
            AuthProtocol::Sha384 => mac::<sha2::Sha384>(key, data)?,
            AuthProtocol::Sha512 => mac::<sha2::Sha512>(key, data)?,
        };
        full.truncate(self.tag_len());
        Ok(full)
    }
}

/// How a localized key shorter than the privacy key is extended (AES-192 and AES-256 only).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum KeyExtension {
    /// draft-blumenthal-aes-usm-04: append `H(key)` to the key until it is long enough.
    Blumenthal,
    /// draft-reeder-snmpv3-usm-3desede-00: append the key localized from the key itself, used
    /// as a passphrase, until it is long enough.
    Reeder,
}

/// Privacy (encryption) protocol of a v3 user.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PrivProtocol {
    /// CBC-DES, RFC 3414 §8.
    Des,
    /// CFB128-AES-128, RFC 3826.
    Aes128,
    /// CFB128-AES-192, Blumenthal key extension.
    Aes192,
    /// CFB128-AES-192, Reeder key extension.
    Aes192C,
    /// CFB128-AES-256, Blumenthal key extension.
    Aes256,
    /// CFB128-AES-256, Reeder key extension.
    Aes256C,
}

impl PrivProtocol {
    /// Parses the value of `--snmpv3-priv-protocol`, case insensitive, with the names of the Perl
    /// plugins.
    pub fn parse(name: &str) -> Result<PrivProtocol> {
        match name.to_ascii_uppercase().as_str() {
            "DES" => Ok(PrivProtocol::Des),
            "AES" | "AES128" => Ok(PrivProtocol::Aes128),
            "AES192" => Ok(PrivProtocol::Aes192),
            "AES192C" => Ok(PrivProtocol::Aes192C),
            "AES256" => Ok(PrivProtocol::Aes256),
            "AES256C" => Ok(PrivProtocol::Aes256C),
            _ => Err(UsmUnsupported {
                what: format!("privacy protocol '{}'", name),
                supported: "DES, AES, AES192, AES192C, AES256, AES256C",
            }),
        }
    }

    /// Number of bytes of the localized key the protocol uses: the DES key and pre-IV, or the
    /// AES key.
    fn key_len(self) -> usize {
        match self {
            PrivProtocol::Des | PrivProtocol::Aes128 => 16,
            PrivProtocol::Aes192 | PrivProtocol::Aes192C => 24,
            PrivProtocol::Aes256 | PrivProtocol::Aes256C => 32,
        }
    }

    fn key_extension(self) -> KeyExtension {
        match self {
            PrivProtocol::Aes192C | PrivProtocol::Aes256C => KeyExtension::Reeder,
            // DES and AES-128 never need an extension: every digest is at least 16 bytes long
            _ => KeyExtension::Blumenthal,
        }
    }
}

/// An authentication or a privacy protocol, with its passphrase.
#[derive(Clone)]
pub struct Secret<P> {
    protocol: P,
    passphrase: String,
}

/// The passphrase must never reach a log or an error message.
impl<P: fmt::Debug> fmt::Debug for Secret<P> {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Secret")
            .field("protocol", &self.protocol)
            .field("passphrase", &"<redacted>")
            .finish()
    }
}

/// The values of the SNMPv3 options, as given on the command line.
///
/// They are only validated, by [`UsmUser::from_options`], when the SNMP version is 3: with
/// another version they are ignored, even when they are invalid. An empty value counts as an
/// option not given: a command built from Centreon macros passes every option, empty when its
/// macro is not set.
#[derive(Default)]
pub struct UsmOptions {
    pub username: Option<String>,
    pub auth_protocol: Option<String>,
    pub auth_passphrase: Option<String>,
    pub priv_protocol: Option<String>,
    pub priv_passphrase: Option<String>,
    pub context_name: Option<String>,
    pub context_engine_id: Option<String>,
    pub security_engine_id: Option<String>,
}

/// A v3 user and the SNMP context it queries.
#[derive(Debug, Clone)]
pub struct UsmUser {
    name: String,
    auth: Option<Secret<AuthProtocol>>,
    privacy: Option<Secret<PrivProtocol>>,
    /// Selects a MIB instance inside the engine; empty for the default context.
    context_name: String,
    /// Engine that holds the context; the authoritative engine when unset, which is the usual
    /// case, everything but a proxy.
    context_engine_id: Option<Vec<u8>>,
    /// Engine ID of the agent when it is known in advance: the discovery is skipped.
    security_engine_id: Option<Vec<u8>>,
}

/// Security level of a user (RFC 3411).
#[allow(clippy::enum_variant_names)] // the names of the RFC
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum SecurityLevel {
    NoAuthNoPriv,
    AuthNoPriv,
    AuthPriv,
}

/// Decodes an engine ID given in hexadecimal, with or without a `0x` prefix.
fn parse_engine_id(option: &str, value: &str) -> Result<Vec<u8>> {
    let digits = value
        .strip_prefix("0x")
        .or_else(|| value.strip_prefix("0X"))
        .unwrap_or(value);
    let invalid = || UsmUsage {
        message: format!(
            "--{} must be an even number of hexadecimal digits, got '{}'",
            option, value
        ),
    };
    if digits.is_empty() || !digits.len().is_multiple_of(2) {
        return Err(invalid());
    }
    (0..digits.len())
        .step_by(2)
        .map(|i| {
            digits
                .get(i..i + 2)
                .and_then(|pair| u8::from_str_radix(pair, 16).ok())
        })
        .collect::<Option<Vec<u8>>>()
        .ok_or_else(invalid)
}

/// The value of an option, `None` when it is missing or empty.
fn given(option: &Option<String>) -> Option<&String> {
    option.as_ref().filter(|value| !value.is_empty())
}

/// Pairs a protocol with its passphrase: both are required, and the passphrase must be long
/// enough.
fn secret<P>(
    protocol_option: &str,
    protocol: Option<&String>,
    passphrase_option: &str,
    passphrase: Option<&String>,
    parse: fn(&str) -> Result<P>,
) -> Result<Option<Secret<P>>> {
    match (protocol, passphrase) {
        (None, None) => Ok(None),
        (Some(protocol), Some(passphrase)) => {
            let protocol = parse(protocol)?;
            // Octets, as net-snmp counts them
            if passphrase.len() < MIN_PASSPHRASE_LEN {
                return Err(UsmUsage {
                    message: format!(
                        "--{} must be at least {} bytes long (RFC 3414)",
                        passphrase_option, MIN_PASSPHRASE_LEN
                    ),
                });
            }
            Ok(Some(Secret {
                protocol,
                passphrase: passphrase.clone(),
            }))
        }
        (Some(_), None) => Err(UsmUsage {
            message: format!("--{} requires --{}", protocol_option, passphrase_option),
        }),
        (None, Some(_)) => Err(UsmUsage {
            message: format!("--{} requires --{}", passphrase_option, protocol_option),
        }),
    }
}

impl UsmUser {
    /// Validates the SNMPv3 options.
    ///
    /// # Errors
    /// Returns an error when the user name is missing, a protocol is unknown, a protocol or a
    /// passphrase is given without the other, a passphrase is shorter than 8 characters, privacy
    /// is requested without authentication, or an engine ID is not hexadecimal.
    pub fn from_options(options: &UsmOptions) -> Result<UsmUser> {
        let Some(name) = given(&options.username).cloned() else {
            return Err(UsmUsage {
                message: "SNMP version 3 requires a security name: use --snmpv3-username"
                    .to_string(),
            });
        };
        let auth = secret(
            "snmpv3-auth-protocol",
            given(&options.auth_protocol),
            "snmpv3-auth-passphrase",
            given(&options.auth_passphrase),
            AuthProtocol::parse,
        )?;
        let privacy = secret(
            "snmpv3-priv-protocol",
            given(&options.priv_protocol),
            "snmpv3-priv-passphrase",
            given(&options.priv_passphrase),
            PrivProtocol::parse,
        )?;
        if privacy.is_some() && auth.is_none() {
            return Err(UsmUsage {
                message: "privacy requires authentication: add --snmpv3-auth-protocol and --snmpv3-auth-passphrase"
                    .to_string(),
            });
        }
        let context_engine_id = given(&options.context_engine_id)
            .map(|id| parse_engine_id("snmpv3-context-engine-id", id))
            .transpose()?;
        let security_engine_id = given(&options.security_engine_id)
            .map(|id| parse_engine_id("snmpv3-security-engine-id", id))
            .transpose()?;
        Ok(UsmUser {
            name,
            auth,
            privacy,
            context_name: options.context_name.clone().unwrap_or_default(),
            context_engine_id,
            security_engine_id,
        })
    }

    fn level(&self) -> SecurityLevel {
        match (&self.auth, &self.privacy) {
            (None, _) => SecurityLevel::NoAuthNoPriv,
            (Some(_), None) => SecurityLevel::AuthNoPriv,
            (Some(_), Some(_)) => SecurityLevel::AuthPriv,
        }
    }

    /// Localizes the keys of the user to the engine `engine_id`.
    ///
    /// The privacy key is derived with the digest of the authentication protocol, the privacy
    /// protocol only tells how many bytes it uses (RFC 3414 §8.1.1, RFC 3826 §1.2), and how to
    /// extend the key when the digest is too short.
    fn localize(&self, engine_id: &[u8]) -> LocalizedKeys {
        let Some(auth) = &self.auth else {
            return LocalizedKeys::default();
        };
        let privacy = self.privacy.as_ref().map(|privacy| {
            let needed = privacy.protocol.key_len();
            let mut key = auth
                .protocol
                .localized_key(privacy.passphrase.as_bytes(), engine_id);
            while key.len() < needed {
                let extension = match privacy.protocol.key_extension() {
                    KeyExtension::Blumenthal => auth.protocol.digest(&key),
                    KeyExtension::Reeder => auth.protocol.localized_key(&key, engine_id),
                };
                key.extend_from_slice(&extension);
            }
            key.truncate(needed);
            (privacy.protocol, key)
        });
        LocalizedKeys {
            auth: Some((
                auth.protocol,
                auth.protocol
                    .localized_key(auth.passphrase.as_bytes(), engine_id),
            )),
            privacy,
        }
    }
}

/// Keys localized to the authoritative engine.
#[derive(Clone, Default)]
struct LocalizedKeys {
    auth: Option<(AuthProtocol, Vec<u8>)>,
    privacy: Option<(PrivProtocol, Vec<u8>)>,
}

/// Parameters of the authoritative engine, carried by every message.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
struct EngineParams {
    id: Vec<u8>,
    boots: u32,
    time: u32,
}

/// A unique salt for each encrypted message: RFC 3414 and RFC 3826 require it to be unique, not
/// unpredictable.
fn next_salt() -> u64 {
    use std::sync::atomic::{AtomicU64, Ordering};
    static COUNTER: AtomicU64 = AtomicU64::new(0);
    let n = COUNTER.fetch_add(1, Ordering::Relaxed);
    let seed = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos() as u64)
        .unwrap_or(0);
    seed ^ (u64::from(std::process::id()) << 32) ^ n
}

/// IV of the AES-CFB128 privacy protocols (RFC 3826 §3.1.2.1): engine boots, engine time, and
/// the salt carried in the privacy parameters.
fn aes_iv(engine: &EngineParams, salt: &[u8]) -> Result<[u8; 16]> {
    if salt.len() != 8 {
        return Err(UsmFailure {
            reason: "malformed AES privacy parameters".to_string(),
        });
    }
    let mut iv = [0u8; 16];
    iv[..4].copy_from_slice(&engine.boots.to_be_bytes());
    iv[4..8].copy_from_slice(&engine.time.to_be_bytes());
    iv[8..].copy_from_slice(salt);
    Ok(iv)
}

/// IV of the DES privacy protocol (RFC 3414 §8.1.1.1): the pre-IV, last 8 bytes of the key,
/// XOR the salt carried in the privacy parameters.
fn des_iv(key: &[u8], salt: &[u8]) -> Result<[u8; 8]> {
    if salt.len() != 8 || key.len() != 16 {
        return Err(UsmFailure {
            reason: "malformed DES privacy parameters".to_string(),
        });
    }
    let mut iv = [0u8; 8];
    for (i, byte) in iv.iter_mut().enumerate() {
        *byte = key[8 + i] ^ salt[i];
    }
    Ok(iv)
}

/// Applies AES-CFB128 with a key of 16, 24 or 32 bytes, in either direction.
fn aes_cfb(key: &[u8], iv: &[u8; 16], data: &mut [u8], encrypt: bool) -> Result<()> {
    use cipher::KeyIvInit;
    fn run<C>(key: &[u8], iv: &[u8; 16], data: &mut [u8], encrypt: bool) -> Result<()>
    where
        C: cipher::BlockCipherEncrypt + cipher::KeyInit,
        cfb_mode::BufEncryptor<C>: KeyIvInit,
        cfb_mode::BufDecryptor<C>: KeyIvInit,
    {
        let invalid = |_| UsmFailure {
            reason: "invalid AES key or IV length".to_string(),
        };
        if encrypt {
            cfb_mode::BufEncryptor::<C>::new_from_slices(key, iv)
                .map_err(invalid)?
                .encrypt(data);
        } else {
            cfb_mode::BufDecryptor::<C>::new_from_slices(key, iv)
                .map_err(invalid)?
                .decrypt(data);
        }
        Ok(())
    }
    match key.len() {
        16 => run::<aes::Aes128>(key, iv, data, encrypt),
        24 => run::<aes::Aes192>(key, iv, data, encrypt),
        _ => run::<aes::Aes256>(key, iv, data, encrypt),
    }
}

/// Encrypts a scoped PDU, returning the ciphertext and the privacy parameters (the salt).
fn encrypt(
    protocol: PrivProtocol,
    key: &[u8],
    engine: &EngineParams,
    plaintext: &[u8],
) -> Result<(Vec<u8>, Vec<u8>)> {
    match protocol {
        PrivProtocol::Des => {
            use cipher::{BlockModeEncrypt, KeyIvInit};
            // RFC 3414 §8.1.1.1: the salt is the engine boots and a local 32-bit integer
            let mut salt = [0u8; 8];
            salt[..4].copy_from_slice(&engine.boots.to_be_bytes());
            salt[4..].copy_from_slice(&(next_salt() as u32).to_be_bytes());
            let iv = des_iv(key, &salt)?;
            // CBC works on whole blocks: pad with zeros, the ASN.1 length tells the receiver
            // where the scoped PDU ends (RFC 3414 §8.1.1.2)
            let mut buf = plaintext.to_vec();
            buf.resize(plaintext.len().div_ceil(8) * 8, 0);
            let len = buf.len();
            cbc::Encryptor::<des::Des>::new_from_slices(&key[..8], &iv)
                .map_err(|_| UsmFailure {
                    reason: "invalid DES key or IV length".to_string(),
                })?
                .encrypt_padded::<cipher::block_padding::NoPadding>(&mut buf, len)
                .map_err(|_| UsmFailure {
                    reason: "DES encryption failed".to_string(),
                })?;
            Ok((buf, salt.to_vec()))
        }
        _ => {
            let salt = next_salt().to_be_bytes();
            let iv = aes_iv(engine, &salt)?;
            let mut buf = plaintext.to_vec();
            aes_cfb(key, &iv, &mut buf, true)?;
            Ok((buf, salt.to_vec()))
        }
    }
}

/// Decrypts a scoped PDU received from the agent. `engine` holds the parameters of the received
/// message, which the AES IV is built from.
fn decrypt(
    protocol: PrivProtocol,
    key: &[u8],
    engine: &EngineParams,
    salt: &[u8],
    ciphertext: &[u8],
) -> Result<Vec<u8>> {
    match protocol {
        PrivProtocol::Des => {
            use cipher::{BlockModeDecrypt, KeyIvInit};
            let iv = des_iv(key, salt)?;
            if !ciphertext.len().is_multiple_of(8) {
                return Err(UsmFailure {
                    reason: "decryption error: the DES ciphertext is not made of whole blocks"
                        .to_string(),
                });
            }
            let mut buf = ciphertext.to_vec();
            // No padding check: the padding is not specified (RFC 3414 §8.1.1.2)
            cbc::Decryptor::<des::Des>::new_from_slices(&key[..8], &iv)
                .map_err(|_| UsmFailure {
                    reason: "invalid DES key or IV length".to_string(),
                })?
                .decrypt_padded::<cipher::block_padding::NoPadding>(&mut buf)
                .map_err(|_| UsmFailure {
                    reason: "decryption error".to_string(),
                })?;
            Ok(buf)
        }
        _ => {
            let iv = aes_iv(engine, salt)?;
            let mut buf = ciphertext.to_vec();
            aes_cfb(key, &iv, &mut buf, false)?;
            Ok(buf)
        }
    }
}

/// A `usmStats` counter, sent in a report when the agent rejects a request (RFC 3414 §5).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum UsmStat {
    UnsupportedSecLevels,
    NotInTimeWindows,
    UnknownUserNames,
    UnknownEngineIds,
    WrongDigests,
    DecryptionErrors,
}

impl UsmStat {
    fn from_oid(oid: &str) -> Option<UsmStat> {
        let counter = oid.trim_start_matches('.').strip_prefix(USM_STATS_PREFIX)?;
        match counter.split('.').next()? {
            "1" => Some(UsmStat::UnsupportedSecLevels),
            "2" => Some(UsmStat::NotInTimeWindows),
            "3" => Some(UsmStat::UnknownUserNames),
            "4" => Some(UsmStat::UnknownEngineIds),
            "5" => Some(UsmStat::WrongDigests),
            "6" => Some(UsmStat::DecryptionErrors),
            _ => None,
        }
    }

    /// The cause, worded like the errors of the Perl plugins, and the options to check.
    fn reason(self) -> &'static str {
        match self {
            UsmStat::UnsupportedSecLevels => {
                "unsupported security level (check --snmpv3-auth-protocol and --snmpv3-priv-protocol against the security level of the user)"
            }
            UsmStat::NotInTimeWindows => "the message is not in the time window of the agent",
            UsmStat::UnknownUserNames => "unknown user name (check --snmpv3-username)",
            UsmStat::UnknownEngineIds => "unknown engine ID (check --snmpv3-security-engine-id)",
            UsmStat::WrongDigests => {
                "authentication failure (check --snmpv3-auth-protocol and --snmpv3-auth-passphrase)"
            }
            UsmStat::DecryptionErrors => {
                "decryption error (check --snmpv3-priv-protocol and --snmpv3-priv-passphrase)"
            }
        }
    }
}

/// The cause of a report that is not about the USM: the counters of the message processing
/// (RFC 3412 §5) and of the context selection (RFC 3413 §4.1.2), which an agent also reports.
fn other_report_reason(oid: &str) -> String {
    let counters = [
        ("1.3.6.1.6.3.11.2.1.1.", "unknown security model"),
        ("1.3.6.1.6.3.11.2.1.2.", "invalid message"),
        (
            "1.3.6.1.6.3.11.2.1.3.",
            "no application for the context engine ID (check --snmpv3-context-engine-id)",
        ),
        (
            "1.3.6.1.6.3.12.1.4.",
            "unavailable context (check --snmpv3-context-name)",
        ),
        (
            "1.3.6.1.6.3.12.1.5.",
            "unknown context (check --snmpv3-context-name)",
        ),
    ];
    let oid = oid.trim_start_matches('.');
    counters
        .iter()
        .find(|(prefix, _)| oid.starts_with(prefix))
        .map_or_else(
            || format!("report {}", oid),
            |(_, reason)| reason.to_string(),
        )
}

/// A message received from the agent, authenticated and decrypted.
struct Received {
    engine: EngineParams,
    authenticated: bool,
    encrypted: bool,
    pdu: Pdus,
}

/// Locates the authentication parameters of an outgoing message, from their known layout: they
/// are the second to last field of the USM parameters, followed by the privacy parameters.
fn auth_params_position(
    encoded: &[u8],
    security_bytes: &[u8],
    tag_len: usize,
    priv_len: usize,
) -> Option<usize> {
    let start = encoded
        .windows(security_bytes.len())
        .position(|window| window == security_bytes)?;
    let end_of_auth = start + security_bytes.len().checked_sub(2 + priv_len)?;
    let position = end_of_auth.checked_sub(tag_len)?;
    // The placeholder must be an OCTET STRING of zeros of the digest length
    let header = encoded.get(position.checked_sub(2)?..position)?;
    let placeholder = encoded.get(position..end_of_auth)?;
    (header == [0x04, tag_len as u8] && placeholder.iter().all(|b| *b == 0)).then_some(position)
}

/// Locates the received digest inside the raw message. Matching the wrong bytes can only make
/// the digest check fail, never pass.
fn find_digest(raw: &[u8], digest: &[u8]) -> Option<usize> {
    let mut needle = Vec::with_capacity(digest.len() + 2);
    needle.push(0x04);
    needle.push(digest.len() as u8);
    needle.extend_from_slice(digest);
    raw.windows(needle.len())
        .position(|window| window == needle)
        .map(|start| start + 2)
}

/// Engine counters are between 0 and 2^31-1 (RFC 3414 §2.2.1).
fn integer_to_u32(value: &Integer) -> u32 {
    u32::try_from(value).unwrap_or(0)
}

/// Compares two digests in constant time.
fn digests_match(a: &[u8], b: &[u8]) -> bool {
    a.len() == b.len() && a.iter().zip(b).fold(0u8, |diff, (x, y)| diff | (x ^ y)) == 0
}

/// An SNMPv3 session with one agent: discovers the authoritative engine on the first request,
/// then reuses the engine parameters and the localized keys for the next ones.
#[derive(Debug)]
pub struct V3Session {
    user: UsmUser,
    engine: Option<(EngineParams, Instant)>,
    keys: LocalizedKeys,
    message_id: i32,
}

impl fmt::Debug for LocalizedKeys {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("LocalizedKeys(<redacted>)")
    }
}

impl V3Session {
    pub fn new(user: UsmUser) -> V3Session {
        V3Session {
            user,
            engine: None,
            keys: LocalizedKeys::default(),
            message_id: 0,
        }
    }

    fn next_message_id(&mut self) -> i32 {
        // msgID is between 0 and 2^31-1 (RFC 3412 §6)
        self.message_id = self.message_id.checked_add(1).unwrap_or(1);
        self.message_id
    }

    /// Records the engine parameters, at the time they are received, and localizes the keys.
    fn set_engine(&mut self, engine: EngineParams) {
        let relocalize = self
            .engine
            .as_ref()
            .is_none_or(|(current, _)| current.id != engine.id);
        if relocalize {
            self.keys = self.user.localize(&engine.id);
        }
        self.engine = Some((engine, Instant::now()));
    }

    /// The engine parameters to put in an outgoing message: the engine time goes on with the
    /// local clock since it was received.
    fn current_engine(&self) -> EngineParams {
        match &self.engine {
            Some((engine, received_at)) => EngineParams {
                id: engine.id.clone(),
                boots: engine.boots,
                time: engine
                    .time
                    .saturating_add(u32::try_from(received_at.elapsed().as_secs()).unwrap_or(0)),
            },
            None => EngineParams::default(),
        }
    }

    /// Sends `pdu` to the agent at `target` and returns the PDU of the response.
    ///
    /// # Errors
    /// Returns an error when the agent does not answer, rejects the request with a report, or
    /// sends a response that fails the authentication or decryption.
    pub(crate) fn request(
        &mut self,
        pdu: Pdus,
        transport: &mut dyn Transport,
        target: &str,
    ) -> Result<Pdus> {
        if self.engine.is_none() {
            match self.user.security_engine_id.clone() {
                // The agent tells its boots and time in a notInTimeWindows report
                Some(id) => self.set_engine(EngineParams {
                    id,
                    boots: 0,
                    time: 0,
                }),
                None => self.discover(transport, target)?,
            }
        }
        let mut time_synchronized = false;
        loop {
            let message_id = self.next_message_id();
            let engine = self.current_engine();
            let encoded = self.build_message(message_id, &engine, pdu.clone())?;
            let (raw, message) = exchange(transport, target, &encoded, message_id)?;
            let received = self.open_message(&raw, message)?;
            let Pdus::Report(report) = &received.pdu else {
                // RFC 3412 §7.2: the response has the security level of the request
                let level = self.user.level();
                if !received.authenticated && level != SecurityLevel::NoAuthNoPriv {
                    return Err(UsmFailure {
                        reason: "the agent sent an unauthenticated response".to_string(),
                    });
                }
                if !received.encrypted && level == SecurityLevel::AuthPriv {
                    return Err(UsmFailure {
                        reason: "the agent sent an unencrypted response".to_string(),
                    });
                }
                return Ok(received.pdu);
            };
            let oid = report
                .0
                .variable_bindings
                .first()
                .map(|vb| vb.name.to_string())
                .unwrap_or_default();
            let stat = UsmStat::from_oid(&oid);
            // RFC 3414 §4: the agent tells its boots and time in an authenticated
            // notInTimeWindows report, synchronize and send the request again, once
            if stat == Some(UsmStat::NotInTimeWindows)
                && received.authenticated
                && !time_synchronized
                && received.engine.id == engine.id
            {
                trace!(
                    "time synchronization: boots={} time={}",
                    received.engine.boots, received.engine.time
                );
                self.set_engine(received.engine);
                time_synchronized = true;
                continue;
            }
            // An agent may check the time window before the engine ID: the report then carries
            // its own engine ID, the one the request should have used
            let stat = if stat == Some(UsmStat::NotInTimeWindows) && received.engine.id != engine.id
            {
                Some(UsmStat::UnknownEngineIds)
            } else {
                stat
            };
            return Err(UsmReport {
                reason: match stat {
                    Some(stat) => stat.reason().to_string(),
                    None => other_report_reason(&oid),
                },
            });
        }
    }

    /// Discovers the authoritative engine (RFC 3414 §4): an unauthenticated request with an
    /// empty engine ID and user name is answered by a report that carries the engine ID, and in
    /// practice its boots and time too.
    fn discover(&mut self, transport: &mut dyn Transport, target: &str) -> Result<()> {
        let message_id = self.next_message_id();
        let probe = Pdus::GetRequest(GetRequest(Pdu {
            request_id: message_id,
            error_status: 0,
            error_index: 0,
            variable_bindings: vec![],
        }));
        let scoped = ScopedPdu {
            engine_id: OctetString::from_static(b""),
            name: OctetString::from_static(b""),
            data: probe,
        };
        let security = USMSecurityParameters {
            authoritative_engine_id: OctetString::from_static(b""),
            authoritative_engine_boots: Integer::from(0),
            authoritative_engine_time: Integer::from(0),
            user_name: OctetString::from_static(b""),
            authentication_parameters: OctetString::from_static(b""),
            privacy_parameters: OctetString::from_static(b""),
        };
        let encoded = encode_message(
            message_id,
            FLAG_REPORTABLE,
            &security,
            ScopedPduData::CleartextPdu(scoped),
        )?
        .0;
        let (_, message) = exchange(transport, target, &encoded, message_id)?;
        let engine = engine_of(&message)?;
        if engine.id.is_empty() {
            return Err(UsmFailure {
                reason: "the agent did not tell its engine ID during the discovery".to_string(),
            });
        }
        trace!(
            "discovered engine: {} bytes, boots={} time={}",
            engine.id.len(),
            engine.boots,
            engine.time
        );
        self.set_engine(engine);
        Ok(())
    }

    /// Builds a message: the scoped PDU encrypted when the security level requires it, the USM
    /// parameters filled, and the digest computed over the final encoding.
    fn build_message(&self, message_id: i32, engine: &EngineParams, pdu: Pdus) -> Result<Vec<u8>> {
        let scoped = ScopedPdu {
            engine_id: OctetString::from(
                self.user
                    .context_engine_id
                    .clone()
                    .unwrap_or_else(|| engine.id.clone()),
            ),
            name: OctetString::from(self.user.context_name.clone().into_bytes()),
            data: pdu,
        };
        let mut flags = FLAG_REPORTABLE;
        let (scoped_data, priv_params) = match &self.keys.privacy {
            Some((protocol, key)) => {
                flags |= FLAG_PRIV;
                let plaintext = rasn::ber::encode(&scoped).map_err(|e| UsmFailure {
                    reason: format!("could not encode the scoped PDU: {}", e),
                })?;
                let (ciphertext, salt) = encrypt(*protocol, key, engine, &plaintext)?;
                (
                    ScopedPduData::EncryptedPdu(OctetString::from(ciphertext)),
                    salt,
                )
            }
            None => (ScopedPduData::CleartextPdu(scoped), Vec::new()),
        };
        let tag_len = match &self.keys.auth {
            Some((protocol, _)) => {
                flags |= FLAG_AUTH;
                protocol.tag_len()
            }
            None => 0,
        };
        let priv_len = priv_params.len();
        let security = USMSecurityParameters {
            authoritative_engine_id: OctetString::from(engine.id.clone()),
            authoritative_engine_boots: Integer::from(engine.boots),
            authoritative_engine_time: Integer::from(engine.time),
            user_name: OctetString::from(self.user.name.clone().into_bytes()),
            // RFC 3414 §6.3.1: zeros while the digest is computed; empty without authentication
            authentication_parameters: OctetString::from(vec![0u8; tag_len]),
            privacy_parameters: OctetString::from(priv_params),
        };
        let (mut encoded, security_bytes) =
            encode_message(message_id, flags, &security, scoped_data)?;
        let Some((protocol, key)) = &self.keys.auth else {
            return Ok(encoded);
        };
        let digest = protocol.hmac(key, &encoded)?;
        let position = auth_params_position(&encoded, &security_bytes, tag_len, priv_len)
            .ok_or_else(|| UsmFailure {
                reason: "could not locate the authentication parameters in the message".to_string(),
            })?;
        encoded[position..position + tag_len].copy_from_slice(&digest);
        Ok(encoded)
    }

    /// Checks the digest of a received message and decrypts its scoped PDU.
    fn open_message(&self, raw: &[u8], message: Message) -> Result<Received> {
        let flags = message.global_data.flags.first().copied().unwrap_or(0);
        let security: USMSecurityParameters = message
            .decode_security_parameters(rasn::Codec::Ber)
            .map_err(|e| InvalidSnmpPduDecode {
                err: format!("USM parameters: {}", e),
            })?;
        let engine = EngineParams {
            id: security.authoritative_engine_id.to_vec(),
            boots: integer_to_u32(&security.authoritative_engine_boots),
            time: integer_to_u32(&security.authoritative_engine_time),
        };
        let authenticated = flags & FLAG_AUTH != 0;
        if authenticated {
            let Some((protocol, key)) = &self.keys.auth else {
                return Err(UsmFailure {
                    reason:
                        "the agent sent an authenticated message to a user without authentication"
                            .to_string(),
                });
            };
            let received = security.authentication_parameters.as_ref();
            let position = (received.len() == protocol.tag_len())
                .then(|| find_digest(raw, received))
                .flatten()
                .ok_or_else(|| UsmFailure {
                    reason: "the response carries a malformed authentication digest".to_string(),
                })?;
            let mut zeroed = raw.to_vec();
            zeroed[position..position + received.len()].fill(0);
            if !digests_match(&protocol.hmac(key, &zeroed)?, received) {
                return Err(UsmFailure {
                    reason: "authentication failure: the digest of the response is wrong"
                        .to_string(),
                });
            }
        }
        let encrypted = matches!(message.scoped_data, ScopedPduData::EncryptedPdu(_));
        let scoped = match &message.scoped_data {
            ScopedPduData::CleartextPdu(scoped) => scoped.clone(),
            ScopedPduData::EncryptedPdu(ciphertext) => {
                let Some((protocol, key)) = &self.keys.privacy else {
                    return Err(UsmFailure {
                        reason: "the agent sent an encrypted message to a user without privacy"
                            .to_string(),
                    });
                };
                if !authenticated {
                    return Err(UsmFailure {
                        reason: "the agent sent an encrypted message without authentication"
                            .to_string(),
                    });
                }
                let plaintext = decrypt(
                    *protocol,
                    key,
                    &engine,
                    &security.privacy_parameters,
                    ciphertext,
                )?;
                // The DES padding follows the scoped PDU
                rasn::ber::decode_with_remainder::<ScopedPdu>(&plaintext)
                    .map_err(|_| UsmFailure {
                        reason: "decryption error: the response cannot be decrypted (check --snmpv3-priv-protocol and --snmpv3-priv-passphrase)"
                            .to_string(),
                    })?
                    .0
            }
        };
        Ok(Received {
            engine,
            authenticated,
            encrypted,
            pdu: scoped.data,
        })
    }
}

/// Sends `payload` and returns the response, raw and decoded: the first datagram that carries
/// the message ID `message_id`. A datagram that answers another request, late or sent twice by
/// the agent, is ignored. An agent that rejects the credentials or the context often drops the
/// request instead of answering with a report, so a timeout is told as such.
fn exchange(
    transport: &mut dyn Transport,
    target: &str,
    payload: &[u8],
    message_id: i32,
) -> Result<(Vec<u8>, Message)> {
    use std::io::ErrorKind;

    transport.send(payload)?;
    loop {
        let raw = match transport.receive() {
            Ok(raw) if raw.is_empty() => return Err(EmptyResponse {}),
            Ok(raw) => raw,
            Err(e) if matches!(e.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut) => {
                return Err(NoResponse {
                    url: target.to_string(),
                });
            }
            Err(e) => {
                return Err(FailedToConnectToHost {
                    url: target.to_string(),
                    os: e.to_string(),
                });
            }
        };
        let message = decode_message(&raw)?;
        if i32::try_from(&message.global_data.message_id) == Ok(message_id) {
            return Ok((raw, message));
        }
        trace!("ignoring a datagram that answers another request");
    }
}

/// Encodes a v3 message, returning it with the encoded USM parameters.
fn encode_message(
    message_id: i32,
    flags: u8,
    security: &USMSecurityParameters,
    scoped_data: ScopedPduData,
) -> Result<(Vec<u8>, Vec<u8>)> {
    let security_bytes = rasn::ber::encode(security).map_err(|e| UsmFailure {
        reason: format!("could not encode the USM parameters: {}", e),
    })?;
    let message = Message {
        version: Integer::from(3),
        global_data: HeaderData {
            message_id: Integer::from(message_id),
            max_size: Integer::from(MAX_MESSAGE_SIZE),
            flags: OctetString::from(vec![flags]),
            security_model: Integer::from(SECURITY_MODEL_USM),
        },
        security_parameters: OctetString::from(security_bytes.clone()),
        scoped_data,
    };
    let encoded = rasn::ber::encode(&message).map_err(|e| UsmFailure {
        reason: format!("could not encode the message: {}", e),
    })?;
    Ok((encoded, security_bytes))
}

fn decode_message(raw: &[u8]) -> Result<Message> {
    let message: Message =
        rasn::ber::decode(raw).map_err(|e| InvalidSnmpPduDecode { err: e.to_string() })?;
    if message.version != Integer::from(3)
        || message.global_data.security_model != Integer::from(SECURITY_MODEL_USM)
    {
        return Err(UsmFailure {
            reason: "the agent answered with another SNMP version or security model".to_string(),
        });
    }
    Ok(message)
}

/// Reads the engine parameters of a received message, without checking it.
fn engine_of(message: &Message) -> Result<EngineParams> {
    let security: USMSecurityParameters = message
        .decode_security_parameters(rasn::Codec::Ber)
        .map_err(|e| InvalidSnmpPduDecode {
            err: format!("USM parameters: {}", e),
        })?;
    Ok(EngineParams {
        id: security.authoritative_engine_id.to_vec(),
        boots: integer_to_u32(&security.authoritative_engine_boots),
        time: integer_to_u32(&security.authoritative_engine_time),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::VecDeque;

    const TARGET: &str = "test:161";

    /// A transport whose agent answers each datagram with `answer`, once or twice.
    struct Replies<F> {
        answer: F,
        twice: bool,
        pending: VecDeque<Vec<u8>>,
    }

    /// A transport whose agent never answers.
    struct Silent;

    impl Transport for Silent {
        fn send(&mut self, _payload: &[u8]) -> Result<()> {
            Ok(())
        }

        fn receive(&mut self) -> std::io::Result<Vec<u8>> {
            Err(std::io::ErrorKind::WouldBlock.into())
        }
    }

    fn replies<F: FnMut(&[u8]) -> Result<Vec<u8>>>(answer: F) -> Replies<F> {
        Replies {
            answer,
            twice: false,
            pending: VecDeque::new(),
        }
    }

    impl<F: FnMut(&[u8]) -> Result<Vec<u8>>> Transport for Replies<F> {
        fn send(&mut self, payload: &[u8]) -> Result<()> {
            let answer = (self.answer)(payload)?;
            if self.twice {
                self.pending.push_back(answer.clone());
            }
            self.pending.push_back(answer);
            Ok(())
        }

        fn receive(&mut self) -> std::io::Result<Vec<u8>> {
            self.pending
                .pop_front()
                .ok_or_else(|| std::io::ErrorKind::WouldBlock.into())
        }
    }

    /// Engine ID of the RFC 3414 §A.3 test vectors.
    const RFC_ENGINE_ID: [u8; 12] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2];

    fn hex(bytes: &[u8]) -> String {
        bytes.iter().map(|b| format!("{:02x}", b)).collect()
    }

    fn options(username: &str) -> UsmOptions {
        UsmOptions {
            username: Some(username.to_string()),
            ..UsmOptions::default()
        }
    }

    fn with_auth(mut options: UsmOptions, protocol: &str) -> UsmOptions {
        options.auth_protocol = Some(protocol.to_string());
        options.auth_passphrase = Some("maplesyrup".to_string());
        options
    }

    fn with_priv(mut options: UsmOptions, protocol: &str) -> UsmOptions {
        options.priv_protocol = Some(protocol.to_string());
        options.priv_passphrase = Some("maplesyrup".to_string());
        options
    }

    /// RFC 3414 §A.3.1: passphrase "maplesyrup", MD5.
    #[test]
    fn md5_key_localization_matches_rfc3414_vector() {
        let key = AuthProtocol::Md5.localized_key(b"maplesyrup", &RFC_ENGINE_ID);
        assert_eq!(hex(&key), "526f5eed9fcce26f8964c2930787d82b");
    }

    /// RFC 3414 §A.3.2: passphrase "maplesyrup", SHA-1.
    #[test]
    fn sha1_key_localization_matches_rfc3414_vector() {
        let key = AuthProtocol::Sha1.localized_key(b"maplesyrup", &RFC_ENGINE_ID);
        assert_eq!(hex(&key), "6695febc9288e36282235fc7151f128497b38f3f");
    }

    #[test]
    fn digest_lengths_follow_rfc7860() {
        let lengths = [
            (AuthProtocol::Md5, 12),
            (AuthProtocol::Sha1, 12),
            (AuthProtocol::Sha224, 16),
            (AuthProtocol::Sha256, 24),
            (AuthProtocol::Sha384, 32),
            (AuthProtocol::Sha512, 48),
        ];
        for (protocol, length) in lengths {
            assert_eq!(protocol.tag_len(), length);
            assert_eq!(protocol.hmac(b"key", b"data").unwrap().len(), length);
        }
    }

    #[test]
    fn protocol_names_are_parsed_like_the_perl_options() {
        assert_eq!(AuthProtocol::parse("sha").unwrap(), AuthProtocol::Sha1);
        assert_eq!(AuthProtocol::parse("SHA256").unwrap(), AuthProtocol::Sha256);
        assert!(AuthProtocol::parse("sha3").is_err());
        assert_eq!(PrivProtocol::parse("aes").unwrap(), PrivProtocol::Aes128);
        assert_eq!(PrivProtocol::parse("DES").unwrap(), PrivProtocol::Des);
        assert_eq!(
            PrivProtocol::parse("aes192c").unwrap(),
            PrivProtocol::Aes192C
        );
        assert_eq!(PrivProtocol::parse("AES256").unwrap(), PrivProtocol::Aes256);
        let err = PrivProtocol::parse("3DES").unwrap_err().to_string();
        assert!(err.contains("privacy protocol '3DES'"), "got: {}", err);
    }

    #[test]
    fn short_keys_are_extended_with_blumenthal_or_reeder() {
        let engine_id = RFC_ENGINE_ID;
        let kul = AuthProtocol::Sha1.localized_key(b"maplesyrup", &engine_id);
        let user = |privacy: &str| {
            UsmUser::from_options(&with_priv(with_auth(options("u"), "SHA"), privacy)).unwrap()
        };

        let blumenthal = user("AES256").localize(&engine_id).privacy.unwrap().1;
        let mut expected = kul.clone();
        expected.extend_from_slice(&AuthProtocol::Sha1.digest(&kul));
        assert_eq!(blumenthal, expected[..32]);

        let reeder = user("AES256C").localize(&engine_id).privacy.unwrap().1;
        let mut expected = kul.clone();
        expected.extend_from_slice(&AuthProtocol::Sha1.localized_key(&kul, &engine_id));
        assert_eq!(reeder, expected[..32]);

        assert_eq!(
            user("AES192").localize(&engine_id).privacy.unwrap().1,
            blumenthal[..24]
        );
        assert_eq!(
            user("AES192C").localize(&engine_id).privacy.unwrap().1,
            reeder[..24]
        );
        assert_eq!(
            user("AES").localize(&engine_id).privacy.unwrap().1,
            kul[..16]
        );
    }

    #[test]
    fn long_digests_need_no_key_extension() {
        let user = |privacy: &str| {
            UsmUser::from_options(&with_priv(with_auth(options("u"), "SHA256"), privacy))
                .unwrap()
                .localize(&RFC_ENGINE_ID)
                .privacy
                .unwrap()
                .1
        };
        assert_eq!(user("AES256"), user("AES256C"));
    }

    #[test]
    fn options_are_validated() {
        let message =
            |options: UsmOptions| UsmUser::from_options(&options).unwrap_err().to_string();

        assert!(message(UsmOptions::default()).contains("--snmpv3-username"));
        assert!(message(with_priv(options("u"), "AES")).contains("requires authentication"));
        assert!(message(with_auth(options("u"), "FOO")).contains("authentication protocol 'FOO'"));

        let mut short = with_auth(options("u"), "SHA");
        short.auth_passphrase = Some("short".to_string());
        let error = message(short);
        assert!(error.contains("at least 8 bytes"), "got: {}", error);
        assert!(!error.contains("short"), "the passphrase leaks: {}", error);

        let mut alone = options("u");
        alone.auth_protocol = Some("SHA".to_string());
        assert!(message(alone).contains("requires --snmpv3-auth-passphrase"));

        let mut bad_id = options("u");
        bad_id.security_engine_id = Some("0x80zz".to_string());
        assert!(message(bad_id).contains("--snmpv3-security-engine-id"));

        let mut good_id = options("u");
        good_id.context_engine_id = Some("0x80001F88".to_string());
        assert_eq!(
            UsmUser::from_options(&good_id).unwrap().context_engine_id,
            Some(vec![0x80, 0x00, 0x1f, 0x88])
        );
    }

    #[test]
    fn empty_options_count_as_not_given() {
        let empty = || Some(String::new());
        let unset = |username: &str| UsmOptions {
            username: Some(username.to_string()),
            auth_protocol: empty(),
            auth_passphrase: empty(),
            priv_protocol: empty(),
            priv_passphrase: empty(),
            context_name: empty(),
            context_engine_id: empty(),
            security_engine_id: empty(),
        };

        let no_auth = UsmUser::from_options(&unset("u")).unwrap();
        assert_eq!(no_auth.level(), SecurityLevel::NoAuthNoPriv);
        assert_eq!(no_auth.context_engine_id, None);
        assert_eq!(no_auth.security_engine_id, None);

        let mut auth_only = unset("u");
        auth_only.auth_protocol = Some("SHA".to_string());
        auth_only.auth_passphrase = Some("maplesyrup".to_string());
        let auth_only = UsmUser::from_options(&auth_only).unwrap();
        assert_eq!(auth_only.level(), SecurityLevel::AuthNoPriv);

        let message =
            |options: UsmOptions| UsmUser::from_options(&options).unwrap_err().to_string();
        assert!(message(unset("")).contains("--snmpv3-username"));
        let mut no_passphrase = unset("u");
        no_passphrase.auth_protocol = Some("SHA".to_string());
        assert!(message(no_passphrase).contains("requires --snmpv3-auth-passphrase"));
    }

    #[test]
    fn passphrases_are_redacted_from_debug_output() {
        let user =
            UsmUser::from_options(&with_priv(with_auth(options("u"), "SHA"), "AES")).unwrap();
        let mut session = V3Session::new(user);
        session.set_engine(EngineParams {
            id: RFC_ENGINE_ID.to_vec(),
            boots: 1,
            time: 1,
        });
        let debug = format!("{:?}", session);
        assert!(!debug.contains("maplesyrup"), "got: {}", debug);
    }

    #[test]
    fn usm_stats_counters_are_recognized() {
        assert_eq!(
            UsmStat::from_oid("1.3.6.1.6.3.15.1.1.5.0"),
            Some(UsmStat::WrongDigests)
        );
        assert_eq!(
            UsmStat::from_oid(".1.3.6.1.6.3.15.1.1.2.0"),
            Some(UsmStat::NotInTimeWindows)
        );
        assert_eq!(UsmStat::from_oid("1.3.6.1.6.3.15.1.1.50.0"), None);
        assert_eq!(UsmStat::from_oid("1.3.6.1.2.1.1.1.0"), None);
        assert!(
            other_report_reason("1.3.6.1.6.3.11.2.1.3.0").contains("--snmpv3-context-engine-id")
        );
        assert!(other_report_reason("1.3.6.1.6.3.12.1.5.0").contains("unknown context"));
        assert_eq!(
            other_report_reason("1.3.6.1.4.1.1.0"),
            "report 1.3.6.1.4.1.1.0"
        );
    }

    fn roundtrip(protocol: PrivProtocol) {
        let key: Vec<u8> = (0..protocol.key_len() as u8).collect();
        let engine = EngineParams {
            id: vec![1, 2, 3],
            boots: 7,
            time: 1234,
        };
        // Not a multiple of 8, to exercise the DES padding
        let plaintext: Vec<u8> = (0..30u8).collect();
        let (ciphertext, salt) = encrypt(protocol, &key, &engine, &plaintext).unwrap();
        assert_ne!(ciphertext[..plaintext.len()], plaintext[..]);
        let decrypted = decrypt(protocol, &key, &engine, &salt, &ciphertext).unwrap();
        assert_eq!(decrypted[..plaintext.len()], plaintext[..]);
    }

    #[test]
    fn every_privacy_protocol_roundtrips() {
        for protocol in [
            PrivProtocol::Des,
            PrivProtocol::Aes128,
            PrivProtocol::Aes192,
            PrivProtocol::Aes192C,
            PrivProtocol::Aes256,
            PrivProtocol::Aes256C,
        ] {
            roundtrip(protocol);
        }
    }

    #[test]
    fn salts_are_unique_across_messages() {
        assert_ne!(next_salt(), next_salt());
    }

    /// A fake agent that shares the keys of the user: it answers the discovery with its engine
    /// parameters, the first authenticated request with a notInTimeWindows report when
    /// `time_window` is set, and the next ones with an empty response.
    struct FakeAgent {
        session: V3Session,
        time_window: bool,
        /// Answers without encryption, whatever the security level of the request.
        cleartext: bool,
        requests: usize,
    }

    impl FakeAgent {
        fn answer(&mut self, raw: &[u8]) -> Result<Vec<u8>> {
            self.requests += 1;
            let message = decode_message(raw)?;
            let message_id = i32::try_from(&message.global_data.message_id).unwrap();
            let request = engine_of(&message)?;
            let agent = self.session.current_engine();
            if request.id.is_empty() {
                return self.report(message_id, &agent, "1.3.6.1.6.3.15.1.1.4.0", false);
            }
            let received = self.session.open_message(raw, message)?;
            if self.time_window && request.boots == 0 {
                return self.report(message_id, &agent, "1.3.6.1.6.3.15.1.1.2.0", true);
            }
            let response = Pdus::Response(rasn_snmp::v2::Response(Pdu {
                request_id: match received.pdu {
                    Pdus::GetRequest(GetRequest(pdu)) => pdu.request_id,
                    _ => 0,
                },
                error_status: 0,
                error_index: 0,
                variable_bindings: vec![],
            }));
            if self.cleartext {
                let mut session = V3Session::new(self.session.user.clone());
                session.user.privacy = None;
                session.set_engine(agent.clone());
                return session.build_message(message_id, &agent, response);
            }
            self.session.build_message(message_id, &agent, response)
        }

        fn report(
            &self,
            message_id: i32,
            agent: &EngineParams,
            oid: &str,
            authenticated: bool,
        ) -> Result<Vec<u8>> {
            let report = Pdus::Report(rasn_snmp::v2::Report(Pdu {
                request_id: 0,
                error_status: 0,
                error_index: 0,
                variable_bindings: vec![rasn_snmp::v2::VarBind {
                    name: rasn::types::ObjectIdentifier::new_unchecked(
                        oid.split('.')
                            .map(|arc| arc.parse::<u32>().unwrap())
                            .collect::<Vec<_>>()
                            .into(),
                    ),
                    value: rasn_snmp::v2::VarBindValue::Unspecified,
                }],
            }));
            let mut session = V3Session::new(self.session.user.clone());
            if authenticated {
                // RFC 3414 §3.1: the notInTimeWindows report is authenticated, not encrypted
                session.user.privacy = None;
            } else {
                session.user.auth = None;
                session.user.privacy = None;
            }
            session.set_engine(agent.clone());
            session.build_message(message_id, agent, report)
        }
    }

    fn get_request() -> Pdus {
        Pdus::GetRequest(GetRequest(Pdu {
            request_id: 42,
            error_status: 0,
            error_index: 0,
            variable_bindings: vec![],
        }))
    }

    fn fake_agent(user: &UsmUser, time_window: bool) -> FakeAgent {
        let mut session = V3Session::new(user.clone());
        session.set_engine(EngineParams {
            id: RFC_ENGINE_ID.to_vec(),
            boots: 3,
            time: 1000,
        });
        FakeAgent {
            session,
            time_window,
            cleartext: false,
            requests: 0,
        }
    }

    #[test]
    fn a_request_goes_through_the_discovery() {
        for privacy in ["DES", "AES", "AES192", "AES256C"] {
            let user =
                UsmUser::from_options(&with_priv(with_auth(options("u"), "SHA"), privacy)).unwrap();
            let mut agent = fake_agent(&user, false);
            let mut session = V3Session::new(user);
            let response = session
                .request(get_request(), &mut replies(|raw| agent.answer(raw)), TARGET)
                .unwrap();
            assert!(
                matches!(response, Pdus::Response(rasn_snmp::v2::Response(ref pdu)) if pdu.request_id == 42),
                "{}: got {:?}",
                privacy,
                response
            );
            assert_eq!(agent.requests, 2, "{}: discovery then request", privacy);
        }
    }

    #[test]
    fn an_answer_sent_twice_is_ignored_the_second_time() {
        let user = UsmUser::from_options(&with_auth(options("u"), "SHA")).unwrap();
        let mut agent = fake_agent(&user, false);
        let mut session = V3Session::new(user);
        let mut transport = replies(|raw| agent.answer(raw));
        transport.twice = true;
        // the second copy of the discovery report comes before the response to the request
        let response = session
            .request(get_request(), &mut transport, TARGET)
            .unwrap();
        assert!(matches!(response, Pdus::Response(_)), "got {:?}", response);
    }

    #[test]
    fn a_silent_agent_is_a_timeout() {
        let user = UsmUser::from_options(&options("u")).unwrap();
        let mut session = V3Session::new(user);
        let error = session
            .request(get_request(), &mut Silent, TARGET)
            .unwrap_err()
            .to_string();
        assert!(error.contains("Timeout"), "got: {}", error);
    }

    #[test]
    fn a_known_engine_id_skips_the_discovery_and_synchronizes_the_time() {
        let mut options = with_priv(with_auth(options("u"), "SHA256"), "AES");
        options.security_engine_id = Some(hex(&RFC_ENGINE_ID));
        let user = UsmUser::from_options(&options).unwrap();
        let mut agent = fake_agent(&user, true);
        let mut session = V3Session::new(user);
        let response = session
            .request(get_request(), &mut replies(|raw| agent.answer(raw)), TARGET)
            .unwrap();
        assert!(matches!(response, Pdus::Response(_)), "got {:?}", response);
        assert_eq!(agent.requests, 2, "out-of-time request then request");
        assert_eq!(session.current_engine().boots, 3);
    }

    #[test]
    fn an_unencrypted_response_to_an_encrypted_request_is_rejected() {
        let user =
            UsmUser::from_options(&with_priv(with_auth(options("u"), "SHA"), "AES")).unwrap();
        let mut agent = fake_agent(&user, false);
        agent.cleartext = true;
        let mut session = V3Session::new(user);
        let error = session
            .request(get_request(), &mut replies(|raw| agent.answer(raw)), TARGET)
            .unwrap_err()
            .to_string();
        assert!(error.contains("unencrypted response"), "got: {}", error);
    }

    #[test]
    fn a_wrong_passphrase_is_reported() {
        let user = UsmUser::from_options(&with_auth(options("u"), "SHA")).unwrap();
        let agent = fake_agent(&user, false);
        let mut wrong = with_auth(options("u"), "SHA");
        wrong.auth_passphrase = Some("wrong-passphrase".to_string());
        let mut session = V3Session::new(UsmUser::from_options(&wrong).unwrap());
        // The agent of this test cannot check the digest: it rejects the request on its own
        let error = session
            .request(
                get_request(),
                &mut replies(|raw| {
                    let message = decode_message(raw)?;
                    let message_id = i32::try_from(&message.global_data.message_id).unwrap();
                    let engine = agent.session.current_engine();
                    if engine_of(&message)?.id.is_empty() {
                        agent.report(message_id, &engine, "1.3.6.1.6.3.15.1.1.4.0", false)
                    } else {
                        agent.report(message_id, &engine, "1.3.6.1.6.3.15.1.1.5.0", false)
                    }
                }),
                TARGET,
            )
            .unwrap_err()
            .to_string();
        assert!(error.contains("authentication failure"), "got: {}", error);
    }
}
