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

//! Entry point for the Centreon SNMP plugin.
//!
//! Parses CLI arguments (hostname, port, SNMP credentials, filters, thresholds),
//! loads a JSON command definition, runs the SNMP collection and metric computation,
//! and prints Nagios-compatible output to stdout.
//!
//! # Usage
//! ```text
//! plugin -H <host> -p <port> -j <config.json> [--warning-<suffix> <value>] [--critical-<suffix> <value>]
//!        [--cache-dir <dir>] [--cache-suffix <text>]
//! ```

extern crate env_logger;
extern crate lalrpop_util;
extern crate lexopt;
extern crate log;
extern crate rasn;
extern crate rasn_smi;
extern crate rasn_snmp;
extern crate regex;
extern crate serde;
extern crate serde_json;
extern crate snafu;

mod cache;
mod compute;
mod generic;
mod output;
mod overrides;
mod snmp;

use cache::CacheOptions;
use env_logger::Env;
use generic::{Command, FORMAT_VERSION, Status, error::*, schema_url};
use lexopt::Arg;
use log::trace;
use overrides::Override;
use serde_json::Value;
use snmp::{
    Session,
    usm::{UsmOptions, UsmUser},
};
use std::{
    fs,
    path::{Path, PathBuf},
    time::{SystemTime, UNIX_EPOCH},
};

/// Deserializes a collection document into a [`Command`].
///
/// # Errors
/// Returns an error if the document does not describe a valid collection, or if the
/// collection targets a format version this plugin does not support.
fn value_to_command(document: Value) -> Result<Command, Error> {
    let command: Command = serde_json::from_value(document)?;
    // before anything else, so an incompatible collection is named as such instead of
    // failing later on a key that moved or disappeared
    command.check_format_version()?;
    Ok(command)
}

/// Deserializes the text of a collection file into a [`Command`].
///
/// # Errors
/// Returns an error if the JSON is malformed, if it does not describe a valid
/// collection, or if the collection targets an unsupported format version.
fn text_to_command(configuration: &str) -> Result<Command, Error> {
    let command: Command = serde_json::from_str(configuration)?;
    command.check_format_version()?;
    Ok(command)
}

/// Reports a collection file that cannot be read or is invalid, and exits.
///
/// With `--check-format`, an invalid collection exits with CRITICAL and an
/// unreadable file with UNKNOWN; otherwise both exit with UNKNOWN.
fn exit_invalid_collection(file: &str, error: &Error, check_format: bool) -> ! {
    // a file that cannot be read says nothing about the collection itself
    if !check_format || matches!(error, Error::Io { .. }) {
        println!("UNKNOWN: Cannot read JSON file '{}': {}", file, error);
        std::process::exit(Status::Unknown.into());
    }
    println!("JSON is INVALID: {}", error);
    std::process::exit(Status::Critical.into());
}

/// Exits when the collection is invalid as written, so that its own errors are
/// reported as such rather than blamed on the command-line overrides.
fn exit_if_invalid_as_written(file: &str, configuration: &str, check_format: bool) {
    if let Err(e) = text_to_command(configuration) {
        exit_invalid_collection(file, &e, check_format);
    }
}

/// Prints the message of an invalid command-line argument and exits with UNKNOWN.
fn exit_unknown(error: &Error) -> ! {
    println!("UNKNOWN: {}", error);
    std::process::exit(3);
}

/// Adds an override built from the command line, unless its value is empty.
fn push_override(overrides: &mut Vec<Override>, o: Result<Option<Override>, Error>) {
    match o {
        Ok(Some(o)) => overrides.push(o),
        Ok(None) => {}
        Err(e) => exit_unknown(&e),
    }
}

/// Opens the session that matches the SNMP version: with SNMP v1 and v2c the SNMPv3 options are
/// ignored, and with SNMPv3 the community is ignored, so that only the options of the selected
/// version can fail.
///
/// # Errors
/// Returns an error when the version is not supported, or when the SNMPv3 options are invalid.
fn open_session(
    target: &str,
    snmp_version: &str,
    community: &str,
    usm_options: &UsmOptions,
) -> Result<Session, Error> {
    // As in the Perl plugins, the version may be prefixed with 'v' and '2' means '2c'
    let version = snmp_version.trim();
    let version = version
        .strip_prefix(['v', 'V'])
        .unwrap_or(version)
        .to_ascii_lowercase();
    match version.as_str() {
        "1" => Ok(Session::v1(target, community)),
        "2" | "2c" => Ok(Session::v2c(target, community)),
        "3" => Ok(Session::v3(target, UsmUser::from_options(usm_options)?)),
        _ => Err(Error::UnsupportedSnmpVersion {
            version: snmp_version.to_string(),
        }),
    }
}

/// The SNMPv3 section of the help.
const SNMPV3_HELP: &str = "
SNMPv3 OPTIONS:
  --snmpv3-username <NAME>
        Security name of the user (required).
  --snmpv3-auth-protocol <PROTOCOL>
        Authentication protocol: MD5, SHA, SHA224, SHA256, SHA384 or SHA512.
        Without it, the requests are neither authenticated nor encrypted.
  --snmpv3-auth-passphrase <PASSPHRASE>
        Authentication passphrase, at least 8 characters.
  --snmpv3-priv-protocol <PROTOCOL>
        Privacy (encryption) protocol: DES, AES, AES192, AES192C, AES256 or AES256C
        (AES192/AES256: Blumenthal key extension, AES192C/AES256C: Reeder).
        Requires the authentication options.
  --snmpv3-priv-passphrase <PASSPHRASE>
        Privacy passphrase, at least 8 characters.
  --snmpv3-context-name <NAME>
        Context of the data to read, for an agent that holds several of them
        (e.g. one per VLAN or per virtual instance). Default: empty, the default
        context of the agent.
  --snmpv3-security-engine-id <HEX>
        Engine ID of the agent (its snmpEngineID.0 object, 1.3.6.1.6.3.10.2.1.1.0),
        in hexadecimal, e.g. 0x80001f8880a1b2c3d4. It identifies the agent, and
        the authentication and privacy keys are derived from it and the
        passphrases. By default the plugin discovers it with a first,
        unauthenticated request: giving it saves that request. A wrong value
        fails with 'unknown engine ID'.
  --snmpv3-context-engine-id <HEX>
        Engine ID of the SNMP entity that holds the data to read, in hexadecimal.
        Default: the engine ID of the agent, right for a device queried directly.
        Only needed through an SNMP proxy, which forwards the request to the
        entity with this engine ID.
";

/// Returns the absolute path of the collection file, so that the cache of a
/// collection does not depend on the directory the plugin is run from.
fn collection_path(file: &str) -> String {
    fs::canonicalize(file)
        .unwrap_or_else(|_| Path::new(file).to_path_buf())
        .display()
        .to_string()
}

fn main() -> Result<(), Error> {
    match std::panic::catch_unwind(snmp_plugin) {
        std::result::Result::Ok(plugin_result) => plugin_result,
        Err(e) => {
            let message = e
                .downcast_ref::<&str>()
                .map(|s| s.to_string())
                .or_else(|| e.downcast_ref::<String>().cloned())
                .unwrap_or_else(|| "unknown panic payload".to_string());
            println!(
                "Unexpected error : '{}' while executing the plugin, please use RUST_BACKTRACE=1 or PLUGIN_LOG=trace to find more information ",
                message
            );
            std::process::exit(3);
        }
    }
}

fn snmp_plugin() -> Result<(), Error> {
    env_logger::Builder::from_env(
        Env::default()
            .default_filter_or("info")
            .filter("PLUGIN_LOG"),
    )
    .init();

    use lexopt::prelude::*;
    let mut parser = lexopt::Parser::from_env();
    let mut hostname = "localhost".to_string();
    let mut port = 161;
    let mut snmp_version = "2c".to_string();
    let mut snmp_community = "public".to_string();
    let mut usm_options = UsmOptions::default();
    let mut filter_in = Vec::new();
    let mut filter_out = Vec::new();
    let mut no_data_status = Status::Unknown;
    let mut check_format = false;
    let mut check_response = false;
    let mut list_counters = false;
    let mut cache_dir = PathBuf::from(cache::DEFAULT_DIR);
    let mut cache_suffix = String::new();
    let mut json_file: Option<String> = None;
    // applied in the order of the command line, so the last one wins
    let mut overrides: Vec<Override> = Vec::new();
    loop {
        let arg = parser.next();
        match arg {
            Ok(arg) => match arg {
                Some(arg) => match arg {
                    Short('H') | Long("hostname") => {
                        hostname = parser.value()?.into_string()?;
                        trace!("hostname: {:}", hostname);
                    }
                    Short('p') | Long("port") => {
                        port = parser.value()?.parse::<u16>()?;
                        trace!("port: {}", port);
                    }
                    Short('j') | Long("json") => {
                        let json = parser.value()?.into_string()?;
                        json_file = Some(json);
                        trace!("json file: {:?}", json_file);
                    }
                    Short('v') | Long("snmp-version") => {
                        snmp_version = parser.value()?.into_string()?;
                        trace!("snmp_version: {}", snmp_version);
                    }
                    Short('c') | Long("snmp-community") => {
                        // For backward compatibility 'public' is used when the SNMP community is
                        // empty
                        let s = parser.value()?.into_string()?;
                        if !s.is_empty() {
                            snmp_community = s;
                            trace!("snmp_community: {}", snmp_community);
                        }
                    }
                    // The SNMPv3 options are only checked when the version is 3, and never
                    // traced: two of them are passphrases
                    Long("snmpv3-username") => {
                        usm_options.username = Some(parser.value()?.into_string()?);
                    }
                    Long("snmpv3-auth-protocol") => {
                        usm_options.auth_protocol = Some(parser.value()?.into_string()?);
                    }
                    Long("snmpv3-auth-passphrase") => {
                        usm_options.auth_passphrase = Some(parser.value()?.into_string()?);
                    }
                    Long("snmpv3-priv-protocol") => {
                        usm_options.priv_protocol = Some(parser.value()?.into_string()?);
                    }
                    Long("snmpv3-priv-passphrase") => {
                        usm_options.priv_passphrase = Some(parser.value()?.into_string()?);
                    }
                    Long("snmpv3-context-name") => {
                        usm_options.context_name = Some(parser.value()?.into_string()?);
                    }
                    Long("snmpv3-context-engine-id") => {
                        usm_options.context_engine_id = Some(parser.value()?.into_string()?);
                    }
                    Long("snmpv3-security-engine-id") => {
                        usm_options.security_engine_id = Some(parser.value()?.into_string()?);
                    }
                    Short('i') | Long("filter-in") => {
                        let f = parser.value()?.into_string()?;
                        trace!("New filter_in: {}", f);
                        filter_in.push(f);
                    }
                    Short('o') | Long("filter-out") => {
                        let f = parser.value()?.into_string()?;
                        trace!("New filter_out: {}", f);
                        filter_out.push(f);
                    }
                    Long("no-data-status") => {
                        let s = parser.value()?.into_string()?;
                        no_data_status = s.parse::<Status>().unwrap_or_else(|e| {
                            println!("UNKNOWN: {}", e);
                            std::process::exit(3);
                        });
                        trace!("no_data_status: {:?}", no_data_status);
                    }
                    Long("cache-dir") => {
                        cache_dir = PathBuf::from(parser.value()?);
                        trace!("cache_dir: {:?}", cache_dir);
                    }
                    Long("cache-suffix") => {
                        cache_suffix = parser.value()?.into_string()?;
                        if !cache::is_valid_suffix(&cache_suffix) {
                            println!(
                                "UNKNOWN: {}",
                                Error::InvalidCacheSuffix {
                                    value: cache_suffix
                                }
                            );
                            std::process::exit(3);
                        }
                        trace!("cache_suffix: {}", cache_suffix);
                    }
                    Short('h') | Long("help") => {
                        let prog = std::env::args()
                            .next()
                            .unwrap_or_else(|| "plugin".to_string());
                        println!("Usage: {} [OPTIONS]\n", prog);
                        println!("OPTIONS:");
                        println!(
                            "  -H, --hostname <HOST>            Hostname or IP address (default: localhost)"
                        );
                        println!("  -p, --port <PORT>                SNMP port (default: 161)");
                        println!(
                            "  -v, --snmp-version <VERSION>     SNMP version: 1, 2c or 3 (default: 2c)"
                        );
                        println!(
                            "  -c, --snmp-community <COMMUNITY> SNMP community, SNMP v1 and v2c only (default: public)"
                        );
                        println!(
                            "  -j, --json <FILE>                JSON command definition file (required)"
                        );
                        println!(
                            "  -i, --filter-in <FILTER>         Include filter (can be used multiple times)"
                        );
                        println!(
                            "  -o, --filter-out <FILTER>        Exclude filter (can be used multiple times)"
                        );
                        println!(
                            "  --no-data-status <STATUS>        Status when the filters keep no data: OK, WARNING, CRITICAL or UNKNOWN (default: UNKNOWN)"
                        );
                        println!(
                            "  --cache-dir <DIR>                Directory of the cache files used by Delta() and Rate(), the equivalent of the Perl plugins' statefiles (default: {})",
                            cache::DEFAULT_DIR
                        );
                        println!(
                            "  --cache-suffix <TEXT>            Text added to the cache file name, to keep apart services that would otherwise share it (letters, digits, '.', '-', '_')"
                        );
                        println!(
                            "  --warning-<SUFFIX> <VALUE>       Warning threshold of the metric with this threshold suffix"
                        );
                        println!(
                            "  --critical-<SUFFIX> <VALUE>      Critical threshold of the metric with this threshold suffix"
                        );
                        println!(
                            "  --value-<SUFFIX> <EXPRESSION>    Expression computing the metric (e.g. '{{query}} / 10')"
                        );
                        println!("  --uom-<SUFFIX> <UOM>             Unit of the metric");
                        println!(
                            "  --name-<SUFFIX> <NAME>           New name of the metric, in its perfdata"
                        );
                        println!(
                            "  --min-<SUFFIX> <NUMBER>          Minimum of the metric, in its perfdata"
                        );
                        println!(
                            "  --max-<SUFFIX> <NUMBER>          Maximum of the metric, in its perfdata"
                        );
                        println!(
                            "  --oid-<NAME> <OID>               OID of the SNMP query named NAME in the collection"
                        );
                        println!(
                            "  --output-<FIELD> <VALUE>         Field of the output section (e.g. --output-ok, --output-detail-ok)"
                        );
                        println!(
                            "  --set <PATH>=<VALUE>             Override a field of the collection (can be used multiple times)"
                        );
                        println!(
                            "                                   An empty value leaves the field unchanged. Overridable paths\n                                   ([<id>]: name of the SNMP query, threshold suffix of the metric):"
                        );
                        println!(
                            "{}",
                            overrides::overridable_paths()
                                .replace("    ", "                                     ")
                        );
                        println!(
                            "  --check-format                   Check JSON file validity and exit\n                                   (0: valid, 1: valid with warnings, 2: invalid, 3: unreadable file)"
                        );
                        println!("  --check-response                 Display raw SNMP response");
                        println!(
                            "  --list-counters                  List the SNMP queries, metrics and aggregations of the collection,\n                                   the options overriding them and the macros each section can read"
                        );
                        println!(
                            "  -V, --version                    Print the plugin version and the collection format it supports"
                        );
                        println!("  -h, --help                       Print this help message");
                        print!("{}", SNMPV3_HELP);
                        std::process::exit(0);
                    }
                    Short('V') | Long("version") => {
                        println!("{} {}", env!("CARGO_PKG_NAME"), env!("CARGO_PKG_VERSION"));
                        println!("Supported collection format version: {}", FORMAT_VERSION);
                        println!("Schema: {}", schema_url());
                        // a 0 major is what semantic versioning calls an unstable release, so
                        // the notice goes away on its own the day the crate reaches 1.0.0
                        if env!("CARGO_PKG_VERSION_MAJOR") == "0" {
                            println!(
                                "Beta release: no stability guarantee, the collection format may still change in a way that breaks existing collections."
                            );
                        }
                        std::process::exit(0);
                    }
                    Long("set") => {
                        let arg = parser.value()?.into_string()?;
                        trace!("New override: {}", arg);
                        push_override(&mut overrides, Override::from_set(&arg));
                    }
                    Long("check-format") => {
                        check_format = true;
                    }
                    Long("check-response") => {
                        check_response = true;
                    }
                    Long("list-counters") => {
                        list_counters = true;
                    }
                    t => match t {
                        Arg::Long(name) if name.starts_with("warning-") => {
                            let suffix = name[8..].to_string();
                            let value = parser.value()?.into_string()?;
                            trace!("Warning stored for metric '{}'", suffix);
                            push_override(
                                &mut overrides,
                                Override::threshold("warning", &suffix, &value),
                            );
                        }
                        Arg::Long(name) if name.starts_with("critical-") => {
                            let suffix = name[9..].to_string();
                            let value = parser.value()?.into_string()?;
                            trace!("Critical stored for metric '{}'", suffix);
                            push_override(
                                &mut overrides,
                                Override::threshold("critical", &suffix, &value),
                            );
                        }
                        Arg::Long(name)
                            if overrides::ELEMENT_SHORTCUTS.iter().any(|field| {
                                name.strip_prefix(field)
                                    .is_some_and(|id| id.starts_with('-'))
                            }) =>
                        {
                            let (field, id) = name
                                .split_once('-')
                                .map(|(f, i)| (f.to_string(), i.to_string()))
                                .unwrap_or_default();
                            let value = parser.value()?.into_string()?;
                            push_override(&mut overrides, Override::element(&field, &id, &value));
                        }
                        Arg::Long(name) if name.starts_with("oid-") => {
                            let suffix = name[4..].to_string();
                            let value = parser.value()?.into_string()?;
                            push_override(&mut overrides, Override::oid(&suffix, &value));
                        }
                        Arg::Long(name) if name.starts_with("output-") => {
                            let suffix = name[7..].to_string();
                            let value = parser.value()?.into_string()?;
                            push_override(&mut overrides, Override::output(&suffix, &value));
                        }
                        Arg::Long(name) => {
                            println!(
                                "UNKNOWN: {}",
                                Error::UnknownArgument {
                                    arg: format!("--{}", name),
                                }
                            );
                            std::process::exit(3);
                        }
                        Arg::Short(c) => {
                            println!(
                                "UNKNOWN: {}",
                                Error::UnknownArgument {
                                    arg: format!("-{}", c),
                                }
                            );
                            std::process::exit(3);
                        }
                        _ => {}
                    },
                },
                None => {
                    break;
                }
            },
            Err(err) => {
                println!("UNKNOWN: {}", err);
                std::process::exit(3);
            }
        }
    }
    let Some(file) = json_file else {
        println!("JSON file is required (use -j or --json argument)");
        std::process::exit(3);
    };
    if check_format {
        println!("Check format of JSON file '{}'", file);
    }
    let configuration = fs::read_to_string(&file)
        .unwrap_or_else(|e| exit_invalid_collection(&file, &Error::from(e), check_format));
    // with --check-format, the exit status follows the monitoring convention:
    // 0 valid, 1 valid with warnings, 2 invalid, 3 not checked (unreadable file,
    // bad command line)
    let mut format_warnings = 0;
    let (cmd, applied) = if overrides.is_empty() && !check_format {
        // the usual run: the collection is deserialized once, as written
        let cmd = text_to_command(&configuration)
            .unwrap_or_else(|e| exit_invalid_collection(&file, &e, false));
        (cmd, Vec::new())
    } else {
        let mut document: serde_json::Value = serde_json::from_str(&configuration)
            .unwrap_or_else(|e| exit_invalid_collection(&file, &Error::from(e), check_format));
        if check_format {
            exit_if_invalid_as_written(&file, &configuration, true);
            // reported on the collection as written, whatever the overrides given
            for warning in overrides::identifier_collisions(&document) {
                println!("WARNING: {}", warning);
                format_warnings += 1;
            }
        }
        // the collection as written is only checked again when the overrides
        // fail, which spares a deserialization to the runs that succeed
        let applied = overrides::apply(&mut document, &overrides).unwrap_or_else(|e| {
            exit_if_invalid_as_written(&file, &configuration, check_format);
            exit_unknown(&e)
        });
        let cmd = value_to_command(document).unwrap_or_else(|e| {
            exit_if_invalid_as_written(&file, &configuration, check_format);
            println!(
                "UNKNOWN: Invalid collection once the command-line overrides are applied: {}",
                e
            );
            std::process::exit(3);
        });
        (cmd, applied)
    };
    if check_format {
        for line in &applied {
            println!("Override applied: {}", line);
        }
    }

    if list_counters {
        print!("{}", cmd.list_counters(&applied));
        std::process::exit(0);
    }

    let url = format!("{}:{}", hostname, port);
    // --check-format sends no request: the SNMP options are not checked
    let mut session = if check_format {
        Session::v2c(&url, &snmp_community)
    } else {
        open_session(&url, &snmp_version, &snmp_community, &usm_options).unwrap_or_else(|e| {
            println!("UNKNOWN: {}", e);
            std::process::exit(3);
        })
    };
    let cache = CacheOptions {
        path: cache::cache_path(
            &cache_dir,
            &hostname,
            port,
            &format!("{}\n{}", collection_path(&file), cmd.collect_key()),
            &filter_in,
            &filter_out,
            &cache_suffix,
        ),
        // a clock before 1970 only makes the first delta use 1 second
        now: SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_or(0, |elapsed| elapsed.as_secs()),
    };

    // an overridden expression is checked as --check-format checks the collection,
    // so that an unknown macro is reported instead of being computed as 0
    if !check_format
        && overrides.iter().any(Override::sets_expression)
        && let Err(e) = cmd.execute(
            // check mode sends no request
            &mut Session::v2c(&url, &snmp_community),
            &[],
            &[],
            true,
            false,
            no_data_status,
            &cache,
        )
    {
        println!(
            "UNKNOWN: Invalid collection once the command-line overrides are applied: {}",
            e
        );
        std::process::exit(Status::Unknown.into());
    }

    let result = cmd
        .execute(
            &mut session,
            &filter_in,
            &filter_out,
            check_format,
            check_response,
            no_data_status,
            &cache,
        )
        .unwrap_or_else(|e| {
            if check_format {
                println!("JSON is INVALID: {}", e);
                std::process::exit(Status::Critical.into());
            }
            println!("UNKNOWN: {}", e);
            std::process::exit(Status::Unknown.into());
        });

    if check_format {
        println!("JSON is valid");
        if format_warnings > 0 {
            std::process::exit(Status::Warning.into());
        }
    } else {
        println!("{}", result.output);
        std::process::exit(result.status.into());
    }

    Ok(())
}
