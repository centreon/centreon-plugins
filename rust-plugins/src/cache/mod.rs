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

//! Cache of the values collected by the previous execution, from which
//! `Delta()` and `Rate()` compute what happened between two executions.
//!
//! The cache is a JSON file holding, for every identifier a collection passes
//! to `Delta()` or `Rate()`, the value of each instance with its SNMP type,
//! and the time it was collected. All instances are kept, before any filter,
//! as filters select what is reported, not what is remembered.
//!
//! A counter that decreased between two executions is handled according to
//! its width:
//! - a Counter32 wrapped: it can do so between two checks, in 34 seconds at 1 Gbit/s, so the delta
//!   is `current + 2^32 - previous`;
//! - any other type was reset (device restart, counters cleared): a Counter64 needs decades to wrap
//!   even at 100 Gbit/s, so the delta is `current`, as the Perl plugins do. Wrapping it would
//!   report an absurd value.

use crate::snmp::{SnmpResult, ValueType};
use serde::{Deserialize, Serialize};
use std::{
    collections::{BTreeMap, BTreeSet},
    fs, io,
    path::{Path, PathBuf},
};

/// The directory of the cache files when `--cache-dir` is not given, shared
/// with the statefiles of the Perl plugins.
pub const DEFAULT_DIR: &str = "/var/lib/centreon/centplugins";

/// Every cache file name starts with it, so that it never matches the name of
/// a Perl plugin statefile stored in the same directory.
const FILE_PREFIX: &str = "rs-snmp_";

/// Version of the cache file layout. A file of another version is handled as
/// an unreadable one: it is replaced.
const CACHE_VERSION: u32 = 1;

/// The value a Counter32 wraps at.
const COUNTER32_MODULO: u64 = 1 << 32;

/// Where the cache of an execution is, and what time it is.
#[derive(Debug, Clone)]
pub struct CacheOptions {
    /// The cache file of this execution.
    pub path: PathBuf,
    /// The current time, in seconds since the Unix epoch.
    pub now: u64,
}

/// Returns `true` if `suffix` may be added to a cache file name: letters,
/// digits, `.`, `-` and `_` only, so that it cannot point outside the cache
/// directory.
pub fn is_valid_suffix(suffix: &str) -> bool {
    suffix
        .chars()
        .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_'))
}

/// Builds the path of the cache file of an execution.
///
/// The name holds the host and the port, readable for whoever looks into the
/// directory, and a hash of everything that makes two executions on the same
/// host distinct: the collection, as `collection` identifies it, and the
/// filters. Two services filtering different instances, or reading different
/// OIDs through the same collection, must not share a file, or each `Delta()`
/// would be computed since the execution of the other service. The SNMP community is
/// left out, as Perl does: it is a secret, and the same agent answers whatever
/// the community. `suffix` tells apart the remaining cases.
pub fn cache_path(
    dir: &Path,
    host: &str,
    port: u16,
    collection: &str,
    filter_in: &[String],
    filter_out: &[String],
    suffix: &str,
) -> PathBuf {
    let mut hash = Fnv1a::new();
    hash.write(collection.as_bytes());
    for filter in filter_in {
        hash.write(b"\0in\0");
        hash.write(filter.as_bytes());
    }
    for filter in filter_out {
        hash.write(b"\0out\0");
        hash.write(filter.as_bytes());
    }
    let host: String = host
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || matches!(c, '.' | '-') {
                c
            } else {
                '_'
            }
        })
        .collect();
    dir.join(format!(
        "{FILE_PREFIX}{host}_{port}_{:016x}{suffix}.json",
        hash.finish()
    ))
}

/// The 64-bit FNV-1a hash: the file name of a cache must not change from one
/// build of the plugin to the next, which the hasher of the standard library
/// does not guarantee. Collisions only need to be unlikely, not hard to forge.
struct Fnv1a(u64);

impl Fnv1a {
    fn new() -> Self {
        Fnv1a(0xcbf2_9ce4_8422_2325)
    }

    fn write(&mut self, bytes: &[u8]) {
        for byte in bytes {
            self.0 ^= u64::from(*byte);
            self.0 = self.0.wrapping_mul(0x0000_0100_0000_01b3);
        }
    }

    fn finish(&self) -> u64 {
        self.0
    }
}

/// The values collected by one execution, as stored in the cache file.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Snapshot {
    /// Layout version, see [`CACHE_VERSION`].
    version: u32,
    /// When the values were collected, in seconds since the Unix epoch.
    timestamp: u64,
    /// The values, by identifier then by instance index.
    values: BTreeMap<String, BTreeMap<String, ValueType>>,
}

impl Snapshot {
    /// Takes the values of the identifiers `ids` from the collected results.
    pub fn from_collect(collect: &[SnmpResult], ids: &BTreeSet<String>, now: u64) -> Snapshot {
        let mut values = BTreeMap::new();
        for id in ids {
            if let Some(samples) = collect.iter().find_map(|result| result.samples.get(id)) {
                let instances = samples
                    .iter()
                    .map(|sample| (sample.index.clone(), sample.value.clone()))
                    .collect();
                values.insert(id.clone(), instances);
            }
        }
        Snapshot {
            version: CACHE_VERSION,
            timestamp: now,
            values,
        }
    }

    /// Returns `true` if at least one instance of `current` has a previous
    /// value in `self` that a delta can be computed from.
    pub fn has_previous_for(&self, current: &Snapshot) -> bool {
        current.values.iter().any(|(id, instances)| {
            instances
                .iter()
                .any(|(index, value)| self.previous(id, index, value).is_some())
        })
    }

    /// Returns the previous value of the instance `index` of `id`, if it has
    /// one of the same type as `current`. A value whose type changed (an agent
    /// moving from Counter32 to Counter64) has no usable previous value.
    fn previous(&self, id: &str, index: &str, current: &ValueType) -> Option<&ValueType> {
        self.values
            .get(id)
            .and_then(|instances| instances.get(index))
            .filter(|previous| std::mem::discriminant(*previous) == std::mem::discriminant(current))
    }
}

/// What the cache file holds.
#[derive(Debug)]
pub enum Previous {
    /// There is no cache file yet: this is the first execution.
    Missing,
    /// The cache file cannot be read or parsed; the reason is given.
    Unreadable(String),
    /// The values of the previous execution.
    Found(Snapshot),
}

/// Reads the cache file at `path`.
pub fn read(path: &Path) -> Previous {
    let content = match fs::read_to_string(path) {
        Ok(content) => content,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Previous::Missing,
        Err(e) => return Previous::Unreadable(e.to_string()),
    };
    match serde_json::from_str::<Snapshot>(&content) {
        Ok(snapshot) if snapshot.version == CACHE_VERSION => Previous::Found(snapshot),
        Ok(snapshot) => Previous::Unreadable(format!(
            "unsupported cache version {}, expected {}",
            snapshot.version, CACHE_VERSION
        )),
        Err(e) => Previous::Unreadable(e.to_string()),
    }
}

/// Writes `snapshot` to the cache file at `path`.
///
/// The content is written to a temporary file of the same directory, then
/// renamed over the cache file: a rename within a file system is atomic, so
/// an execution running at the same time reads either the old file or the new
/// one, never a truncated one.
pub fn write(path: &Path, snapshot: &Snapshot) -> io::Result<()> {
    let content = serde_json::to_string(snapshot).map_err(io::Error::other)?;
    let mut temporary = path.as_os_str().to_owned();
    temporary.push(format!(".{}.tmp", std::process::id()));
    let temporary = PathBuf::from(temporary);
    fs::write(&temporary, content)?;
    fs::rename(&temporary, path).inspect_err(|_| {
        let _ = fs::remove_file(&temporary);
    })
}

/// The previous execution and the time elapsed since, from which `Delta()`
/// and `Rate()` are computed.
#[derive(Debug)]
pub struct Counters {
    previous: Snapshot,
    elapsed: u64,
}

impl Counters {
    /// Pairs the previous execution with the current time. The elapsed time is
    /// counted in whole seconds, and as 1 second when the clock did not move
    /// forward, as the Perl plugins do.
    pub fn new(previous: Snapshot, now: u64) -> Counters {
        let elapsed = now.saturating_sub(previous.timestamp).max(1);
        Counters { previous, elapsed }
    }

    /// Returns the seconds elapsed since the previous execution.
    pub fn elapsed(&self) -> u64 {
        self.elapsed
    }

    /// Returns the delta of each sample of `id` since the previous execution,
    /// in the order of `samples`, or NaN for an instance without a usable
    /// previous value (new instance, type changed, non-numeric value).
    pub fn deltas(&self, id: &str, samples: &[crate::snmp::Sample]) -> Vec<f64> {
        samples
            .iter()
            .map(|sample| {
                self.previous
                    .previous(id, &sample.index, &sample.value)
                    .and_then(|previous| delta(previous, &sample.value))
                    .unwrap_or(f64::NAN)
            })
            .collect()
    }
}

/// Returns what happened between `previous` and `current`, two values of the
/// same type, according to the rules given in the module documentation.
fn delta(previous: &ValueType, current: &ValueType) -> Option<f64> {
    match (previous, current) {
        (ValueType::Counter32(previous), ValueType::Counter32(current)) => {
            Some(if current >= previous {
                (current - previous) as f64
            } else {
                (current + COUNTER32_MODULO).saturating_sub(*previous) as f64
            })
        }
        (ValueType::Counter64(previous), ValueType::Counter64(current))
        | (ValueType::Gauge32(previous), ValueType::Gauge32(current)) => {
            Some(if current >= previous {
                (current - previous) as f64
            } else {
                *current as f64
            })
        }
        (ValueType::Integer(previous), ValueType::Integer(current)) => {
            Some(if current >= previous {
                current.abs_diff(*previous) as f64
            } else {
                *current as f64
            })
        }
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::snmp::Sample;
    use std::collections::HashMap;

    fn sample(index: &str, value: ValueType) -> Sample {
        Sample {
            index: index.to_string(),
            value,
        }
    }

    fn snapshot(timestamp: u64, values: &[(&str, &str, ValueType)]) -> Snapshot {
        let mut map: BTreeMap<String, BTreeMap<String, ValueType>> = BTreeMap::new();
        for (id, index, value) in values {
            map.entry(id.to_string())
                .or_default()
                .insert(index.to_string(), value.clone());
        }
        Snapshot {
            version: CACHE_VERSION,
            timestamp,
            values: map,
        }
    }

    /// A directory of its own for each test, removed by the test.
    fn test_dir(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "rs-snmp-cache-test-{}-{}",
            name,
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn counter32_that_decreased_wrapped() {
        assert_eq!(
            delta(
                &ValueType::Counter32(4_294_967_000),
                &ValueType::Counter32(704)
            ),
            Some(1000.0)
        );
    }

    #[test]
    fn counter64_that_decreased_was_reset() {
        assert_eq!(
            delta(&ValueType::Counter64(5_000), &ValueType::Counter64(300)),
            Some(300.0)
        );
    }

    #[test]
    fn gauge_and_integer_that_decreased_were_reset() {
        assert_eq!(
            delta(&ValueType::Gauge32(5_000), &ValueType::Gauge32(300)),
            Some(300.0)
        );
        assert_eq!(
            delta(&ValueType::Integer(5_000), &ValueType::Integer(300)),
            Some(300.0)
        );
    }

    #[test]
    fn counter_that_increased_gives_the_difference() {
        assert_eq!(
            delta(&ValueType::Counter32(100), &ValueType::Counter32(350)),
            Some(250.0)
        );
        assert_eq!(
            delta(&ValueType::Integer(-10), &ValueType::Integer(5)),
            Some(15.0)
        );
    }

    #[test]
    fn counter64_delta_is_exact_above_the_precision_of_a_float() {
        let previous = (1_u64 << 60) + 1;
        assert_eq!(
            delta(
                &ValueType::Counter64(previous),
                &ValueType::Counter64(previous + 3)
            ),
            Some(3.0)
        );
    }

    #[test]
    fn deltas_match_instances_by_index_not_by_position() {
        let previous = snapshot(
            100,
            &[
                ("in", "1", ValueType::Counter64(10)),
                ("in", "2", ValueType::Counter64(20)),
                ("in", "3", ValueType::Counter64(30)),
            ],
        );
        let counters = Counters::new(previous, 400);
        // instance 2 disappeared, instance 4 appeared
        let current = [
            sample("1", ValueType::Counter64(15)),
            sample("3", ValueType::Counter64(39)),
            sample("4", ValueType::Counter64(40)),
        ];
        let deltas = counters.deltas("in", &current);
        assert_eq!(deltas[0], 5.0);
        assert_eq!(deltas[1], 9.0);
        assert!(deltas[2].is_nan());
    }

    #[test]
    fn deltas_ignore_a_previous_value_of_another_type() {
        let previous = snapshot(100, &[("in", "1", ValueType::Counter32(10))]);
        let counters = Counters::new(previous, 400);
        let deltas = counters.deltas("in", &[sample("1", ValueType::Counter64(15))]);
        assert!(deltas[0].is_nan());
    }

    #[test]
    fn elapsed_counts_at_least_one_second() {
        assert_eq!(Counters::new(snapshot(100, &[]), 400).elapsed(), 300);
        assert_eq!(Counters::new(snapshot(100, &[]), 100).elapsed(), 1);
        assert_eq!(Counters::new(snapshot(500, &[]), 100).elapsed(), 1);
    }

    #[test]
    fn snapshot_keeps_only_the_requested_identifiers() {
        let mut result = SnmpResult::new(HashMap::new());
        result
            .samples
            .insert("in".to_string(), vec![sample("1", ValueType::Counter32(7))]);
        result.samples.insert(
            "other".to_string(),
            vec![sample("1", ValueType::Integer(1))],
        );
        let ids = BTreeSet::from(["in".to_string()]);
        let current = Snapshot::from_collect(&[result], &ids, 42);
        assert_eq!(
            current,
            snapshot(42, &[("in", "1", ValueType::Counter32(7))])
        );
    }

    #[test]
    fn has_previous_for_needs_one_matching_instance() {
        let previous = snapshot(1, &[("in", "1", ValueType::Counter64(1))]);
        let same = snapshot(2, &[("in", "1", ValueType::Counter64(2))]);
        let renumbered = snapshot(2, &[("in", "9", ValueType::Counter64(2))]);
        assert!(previous.has_previous_for(&same));
        assert!(!previous.has_previous_for(&renumbered));
    }

    #[test]
    fn cache_file_round_trip_keeps_64_bit_values() {
        let dir = test_dir("round-trip");
        let path = dir.join("cache.json");
        let written = snapshot(
            1_700_000_000,
            &[
                ("in", "1", ValueType::Counter64(u64::MAX)),
                ("in", "2", ValueType::Counter32(1)),
            ],
        );
        write(&path, &written).unwrap();
        match read(&path) {
            Previous::Found(read) => assert_eq!(read, written),
            other => panic!("expected the written snapshot, got {:?}", other),
        }
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn missing_cache_file_is_a_first_execution() {
        let dir = test_dir("missing");
        assert!(matches!(read(&dir.join("none.json")), Previous::Missing));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn corrupt_cache_file_is_unreadable() {
        let dir = test_dir("corrupt");
        let path = dir.join("cache.json");
        fs::write(&path, "not json").unwrap();
        match read(&path) {
            Previous::Unreadable(reason) => assert!(reason.contains("expected"), "{reason}"),
            other => panic!("expected an unreadable cache, got {:?}", other),
        }
        fs::write(&path, r#"{"version":99,"timestamp":1,"values":{}}"#).unwrap();
        assert!(matches!(read(&path), Previous::Unreadable(_)));
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn write_into_a_missing_directory_fails() {
        let dir = test_dir("unwritable");
        let path = dir.join("no-such-dir").join("cache.json");
        assert!(write(&path, &snapshot(1, &[])).is_err());
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn cache_file_name_starts_with_the_rust_prefix_and_ends_with_the_suffix() {
        let path = cache_path(
            Path::new("/cache"),
            "10.0.0.1",
            161,
            "/usr/lib/centreon/plugins/rs-collections/x/traffic.json",
            &[],
            &[],
            "autodiscovery",
        );
        let name = path.file_name().unwrap().to_str().unwrap();
        assert!(name.starts_with("rs-snmp_10.0.0.1_161_"), "{name}");
        assert!(name.ends_with("autodiscovery.json"), "{name}");
        assert_eq!(path.parent().unwrap(), Path::new("/cache"));
    }

    #[test]
    fn cache_file_name_depends_on_collection_and_filters() {
        let name = |collection: &str, filter_in: &[String], filter_out: &[String]| {
            cache_path(
                Path::new("/c"),
                "h",
                161,
                collection,
                filter_in,
                filter_out,
                "",
            )
        };
        let base = name("/a.json", &[], &[]);
        assert_eq!(base, name("/a.json", &[], &[]));
        assert_ne!(base, name("/b.json", &[], &[]));
        assert_ne!(base, name("/a.json", &["eth0".to_string()], &[]));
        assert_ne!(
            name("/a.json", &["eth0".to_string()], &[]),
            name("/a.json", &[], &["eth0".to_string()])
        );
    }

    #[test]
    fn cache_file_name_keeps_a_host_from_leaving_the_directory() {
        let path = cache_path(Path::new("/c"), "../x/y", 161, "/a.json", &[], &[], "");
        assert_eq!(path.parent().unwrap(), Path::new("/c"));
        let ipv6 = cache_path(Path::new("/c"), "fe80::1", 161, "/a.json", &[], &[], "");
        assert!(
            ipv6.to_str().unwrap().contains("rs-snmp_fe80__1_161_"),
            "{ipv6:?}"
        );
    }

    #[test]
    fn suffix_accepts_letters_digits_dot_dash_underscore_only() {
        assert!(is_valid_suffix(""));
        assert!(is_valid_suffix("autodiscovery_v2.1-a"));
        assert!(!is_valid_suffix("x/../y"));
        assert!(!is_valid_suffix("a b"));
    }
}
