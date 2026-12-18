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

use snafu::prelude::Snafu;
use std::io;

#[derive(Debug, Snafu)]
#[snafu(visibility(pub))]
pub enum Error {
    #[snafu(display(
        "Threshold: This syntax is a shortcut of '0:{value}', so {value} must be greater than 0."
    ))]
    NegativeSimpleThreshold { value: f64 },

    #[snafu(display(
        "Threshold: The start value {} must be less than the end value {}",
        start,
        end
    ))]
    BadThresholdRange { start: f64, end: f64 },

    #[snafu(display("Threshold: The threshold syntax must follow '[@]start:end'"))]
    BadThreshold,

    #[snafu(display("Unknown argument: {arg}\nUse --help to display available options"))]
    UnknownArgument { arg: String },

    #[snafu(display("Invalid override '{arg}': {reason}"))]
    InvalidOverride { arg: String, reason: String },

    #[snafu(display(
        "Invalid status '{}': expected one of OK, WARNING, CRITICAL, UNKNOWN",
        value
    ))]
    InvalidStatus { value: String },

    #[snafu(display("{message}"))]
    InvalidJSON { message: String },

    #[snafu(display(
        "The collection declares no format version: add \"format_version\": {} to it",
        expected
    ))]
    MissingFormatVersion { expected: u32 },

    #[snafu(display(
        "The collection targets the format version {found}, this plugin only supports the version {expected}. Upgrade the plugin, or use a collection written for the version {expected}."
    ))]
    UnsupportedFormatVersion { found: u32, expected: u32 },

    #[snafu(display("Could not parse oid {}", oid))]
    InvalidOidParser { oid: String },

    #[snafu(display("Could not encode Snmp PDU received from server"))]
    InvalidSnmpPduEncode {},

    #[snafu(display("Could not decode Snmp PDU received from server : {}", err))]
    InvalidSnmpPduDecode { err: String },

    #[snafu(display("Could not send the whole Snmp PDU: {sent} bytes sent out of {expected}"))]
    IncompleteSnmpPduSend { sent: usize, expected: usize },

    #[snafu(display("Could not decode a value in the Snmp response : {}", detail))]
    InvalidSnmpValue { detail: String },

    #[snafu(display("Expected Type : {} for snmp oid", detail))]
    InvalidSnmpType { detail: String },

    #[snafu(display(
        "Empty response from the server. Does the community have sufficient permissions ?"
    ))]
    EmptyResponse {},

    #[snafu(display(
        "No value for the SNMP query '{name}': the device does not hold the OID {oid}"
    ))]
    NoSuchOid { name: String, oid: String },
    #[snafu(display(
        "Could not connect to {} is the hostname and the snmp community correct ? {}",
        url,
        os
    ))]
    FailedToConnectToHost { url: String, os: String },

    #[snafu(display(
        "Timeout: no response from {}. Check the hostname, the port, the SNMPv3 security level and the context name",
        url
    ))]
    NoResponse { url: String },

    #[snafu(display(
        "The agent answered with the error {} on the variable {}",
        status,
        index
    ))]
    SnmpErrorStatus { status: String, index: u32 },

    #[snafu(display(
        "The agent holds none of the requested OIDs ({}). Note that SNMP v1 cannot carry 64-bit counters",
        names
    ))]
    NoSuchName { names: String },

    #[snafu(display("Unsupported SNMP version '{}' (supported: 1, 2c, 3)", version))]
    UnsupportedSnmpVersion { version: String },

    #[snafu(display("SNMPv3: {}", message))]
    UsmUsage { message: String },

    #[snafu(display("SNMPv3: unsupported {} (supported: {})", what, supported))]
    UsmUnsupported {
        what: String,
        supported: &'static str,
    },

    #[snafu(display("SNMPv3: the agent rejected the request: {}", reason))]
    UsmReport { reason: String },

    #[snafu(display("SNMPv3: {}", reason))]
    UsmFailure { reason: String },

    #[snafu(display("Cannot write cache file '{}': {}", path, source))]
    CacheWrite { path: String, source: io::Error },

    #[snafu(display(
        "Invalid --cache-suffix '{}': only letters, digits, '.', '-' and '_' are allowed",
        value
    ))]
    InvalidCacheSuffix { value: String },

    #[snafu(transparent)]
    Io { source: io::Error },
    #[snafu(transparent)]
    Lexopt { source: lexopt::Error },

    #[snafu(transparent)]
    SerdeJson { source: serde_json::Error },

    #[snafu(transparent)]
    Regex { source: regex::Error },
}

impl From<std::ffi::OsString> for Error {
    fn from(value: std::ffi::OsString) -> Self {
        //let val = value.into_string().unwrap_or_else(|_| "Invalid UTF-8".to_string());
        Error::Lexopt {
            source: lexopt::Error::NonUnicodeValue(value),
        }
    }
}

pub type Result<T, E = Error> = std::result::Result<T, E>;
