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

//! Core plugin logic: command definition, SNMP collection, metric evaluation, and status reporting.
//!
//! A [`Command`] is deserialized from JSON and describes what to collect via SNMP
//! and how to compute metrics from the collected values.  Calling [`Command::execute`]
//! performs the full pipeline and returns a [`CmdResult`] containing the Nagios-style
//! output string and the overall [`Status`].

extern crate regex;
extern crate serde;
extern crate serde_json;

pub mod error;

use self::error::Result;
use crate::{
    cache::{self, CacheOptions, Counters, Previous, Snapshot},
    compute::{
        Compute, Metric, Parser, ast::ExprResult, counter_calls, counter_ids, macros,
        threshold::Threshold,
    },
    output::{Output, OutputFormatter},
    overrides,
    snmp::{SnmpResult, snmp_bulk_walk, snmp_bulk_walk_with_labels, snmp_get},
};
use log::{debug, trace};
use regex::Regex;
use serde::Deserialize;
use std::collections::{BTreeMap, BTreeSet, HashMap};

/// A single metric data point, ready to be included in plugin output.
///
/// The `name` identifies the metric instance (e.g. `"0#memory_used"`).
/// `uom` is the unit of measurement string (e.g. `"B"`, `"%"`).
#[derive(Debug)]
pub struct Perfdata<'p> {
    pub name: String,
    pub value: f64,
    pub uom: &'p str,
    pub min: Option<f64>,
    pub max: Option<f64>,
    pub warning: Option<&'p str>,
    pub critical: Option<&'p str>,
    pub status: Option<Status>,
}

/// Nagios-compatible plugin exit status.
///
/// The numeric values match the Nagios/Centreon convention:
/// `0 = OK`, `1 = WARNING`, `2 = CRITICAL`, `3 = UNKNOWN`.
#[derive(Debug, Copy, Clone, PartialEq)]
pub enum Status {
    Ok = 0,
    Warning = 1,
    Critical = 2,
    Unknown = 3,
}
impl From<Status> for i32 {
    fn from(val: Status) -> Self {
        match val {
            Status::Ok => 0,
            Status::Warning => 1,
            Status::Critical => 2,
            Status::Unknown => 3,
        }
    }
}
impl From<Status> for String {
    fn from(val: Status) -> Self {
        match val {
            Status::Ok => "OK".to_string(),
            Status::Warning => "WARNING".to_string(),
            Status::Critical => "CRITICAL".to_string(),
            Status::Unknown => "UNKNOWN".to_string(),
        }
    }
}
impl std::str::FromStr for Status {
    type Err = error::Error;

    /// Parses a status from its textual form, case-insensitively
    /// (e.g. `"critical"`, `"CRITICAL"`).
    fn from_str(s: &str) -> Result<Self> {
        match s.trim().to_lowercase().as_str() {
            "ok" => Ok(Status::Ok),
            "warning" => Ok(Status::Warning),
            "critical" => Ok(Status::Critical),
            "unknown" => Ok(Status::Unknown),
            _ => Err(error::Error::InvalidStatus {
                value: s.to_string(),
            }),
        }
    }
}
impl Status {
    /// Returns the severity rank of the status, used to compare statuses.
    ///
    /// Severity order: `Ok < Warning < Unknown < Critical`.  It differs from the
    /// exit code (see `From<Status> for i32`), where `Critical` is 2 and `Unknown` is 3.
    fn severity(&self) -> u8 {
        match self {
            Status::Ok => 0,
            Status::Warning => 1,
            Status::Unknown => 2,
            Status::Critical => 3,
        }
    }

    /// Returns `true` if `self` is at least as severe as `other`.
    ///
    /// Severity order: `Ok < Warning < Unknown < Critical`.
    pub fn is_worse_than(&self, other: Status) -> bool {
        self.severity() >= other.severity()
    }
}

fn worst(a: Status, b: Status) -> Status {
    if a.severity() > b.severity() { a } else { b }
}

/// Version of the collection format this plugin understands.
///
/// Versioned independently of the plugin package: only a change breaking existing
/// collections increments it. Version 0 is the beta format and carries no stability
/// guarantee; the first stable format will be version 1.
pub const FORMAT_VERSION: u32 = 0;

/// Base URL the collection format schemas are published under.
const SCHEMA_BASE_URL: &str = "https://centreon.github.io/centreon-plugins/rs-collections/snmp";

/// URL of the published schema of the collection format this plugin supports.
pub fn schema_url() -> String {
    format!("{SCHEMA_BASE_URL}/v{FORMAT_VERSION}/rs-collection.schema.json")
}

/// Type of SNMP query to perform for a given OID.
#[derive(Deserialize, Debug)]
enum QueryType {
    /// Retrieve a single leaf OID value (`GetBulkRequest` with one OID).
    Get,
    /// Walk a subtree using repeated `GetBulkRequest` calls.
    Walk,
}

/// Description of a single SNMP collection entry as read from the JSON config.
#[derive(Deserialize, Debug)]
pub struct Snmp {
    /// Logical name used to reference collected values in compute expressions.
    name: String,
    /// The OID to query (may start with a leading `.`).
    oid: String,
    query: QueryType,
    /// Optional label map used by [`snmp_bulk_walk_with_labels`] to split
    /// a subtree walk into named sub-vectors.
    labels: Option<HashMap<String, String>>,
}

/// Groups all SNMP queries that must be executed before computing metrics.
#[derive(Deserialize, Debug)]
pub struct Collect {
    snmp: Vec<Snmp>,
}

/// Top-level plugin command deserialized from the JSON configuration file.
///
/// A `Command` ties together SNMP collection, metric computation, and output
/// formatting.  Use [`Command::execute`] to run the full pipeline.
#[derive(Deserialize, Debug)]
pub struct Command {
    /// Version of the collection format the file targets, checked against
    /// [`FORMAT_VERSION`] before anything is collected.  Read as an option so that
    /// a missing key is reported on its own rather than as a deserialization error.
    format_version: Option<u32>,
    collect: Collect,
    compute: Compute,
    #[serde(default = "default_output")]
    pub output: Output,
}

impl Command {
    /// Tells whether an expression reads a value collected by a walk, directly or through
    /// one of its labels (`{name.label}`), and so yields one value per instance of a table.
    fn reads_a_walk(&self, expr: &str) -> bool {
        macros(expr).any(|name| {
            self.collect.snmp.iter().any(|s| {
                matches!(s.query, QueryType::Walk)
                    && name
                        .strip_prefix(s.name.as_str())
                        .is_some_and(|rest| rest.is_empty() || rest.starts_with('.'))
            })
        })
    }

    /// Checks that this plugin supports the format version the collection targets.
    ///
    /// # Errors
    /// Returns an error when the collection declares no version, or one this plugin
    /// does not support.
    pub fn check_format_version(&self) -> Result<()> {
        match self.format_version {
            None => Err(error::Error::MissingFormatVersion {
                expected: FORMAT_VERSION,
            }),
            Some(found) if found != FORMAT_VERSION => Err(error::Error::UnsupportedFormatVersion {
                found,
                expected: FORMAT_VERSION,
            }),
            Some(_) => Ok(()),
        }
    }
}

fn default_output() -> Output {
    Output::new()
}

/// Result of executing a [`Command`].
#[derive(Debug)]
pub struct CmdResult {
    /// Overall plugin status (worst status across all metrics).
    pub status: Status,
    /// Nagios-compatible output string ready to be printed to stdout.
    pub output: String,
}

/// Creates the parser of an expression, with the previous execution if
/// `Delta()` and `Rate()` have one to compute from.
fn new_parser<'a>(
    collect: &'a Vec<SnmpResult>,
    check_format: bool,
    counters: Option<&'a Counters>,
) -> Parser<'a> {
    let parser = Parser::new(collect, check_format);
    match counters {
        Some(counters) => parser.with_counters(counters),
        None => parser,
    }
}

fn compute_status(value: &f64, warn: &Option<String>, crit: &Option<String>) -> Result<Status> {
    if let Some(c) = crit {
        let crit = Threshold::parse(c)?;
        if crit.in_alert(*value) {
            return Ok(Status::Critical);
        }
    }
    if let Some(w) = warn {
        let warn = Threshold::parse(w)?;
        if warn.in_alert(*value) {
            return Ok(Status::Warning);
        }
    }
    Ok(Status::Ok)
}

impl Command {
    /// Describes the SNMP queries of the collection, for the name of its cache
    /// file: a command line overriding an OID reads other values, which must
    /// not be compared with those of the collection as written.
    ///
    /// The labels are sorted, so that the description does not change from one
    /// execution to the next.
    #[must_use]
    pub fn collect_key(&self) -> String {
        let mut key = String::new();
        for query in &self.collect.snmp {
            let query_type = match query.query {
                QueryType::Get => "get",
                QueryType::Walk => "walk",
            };
            key.push_str(&format!("{}\0{}\0{}\0", query.name, query.oid, query_type));
            let labels: BTreeMap<_, _> = query.labels.iter().flatten().collect();
            for (oid, label) in labels {
                key.push_str(&format!("{}={}\0", oid, label));
            }
            key.push('\n');
        }
        key
    }

    /// Returns the identifiers the collection passes to `Delta()` or `Rate()`:
    /// those whose values must be kept for the next execution. A collection
    /// without any never reads nor writes a cache.
    fn counter_ids(&self) -> BTreeSet<String> {
        self.compute
            .metrics
            .iter()
            .chain(self.compute.aggregations.iter().flatten())
            .flat_map(|metric| {
                [
                    Some(&metric.value),
                    metric.min_expr.as_ref(),
                    metric.max_expr.as_ref(),
                ]
            })
            .flatten()
            .flat_map(|expr| counter_ids(expr))
            .collect()
    }

    /// Checks that `Delta()` and `Rate()` are only given values declared in the
    /// collect section.
    ///
    /// # Errors
    /// Returns an error naming the metric, the field and the identifier
    /// otherwise: the values of a misspelled identifier or a computed one are
    /// never collected, which would look like a table without any row and
    /// report a first execution forever.
    fn check_counter_args(&self) -> Result<()> {
        let mut declared = BTreeSet::new();
        for query in &self.collect.snmp {
            match &query.labels {
                // a labelled walk only gives its labelled values
                Some(labels) => declared.extend(
                    labels
                        .values()
                        .map(|label| format!("{}.{}", query.name, label)),
                ),
                None => {
                    declared.insert(query.name.clone());
                }
            }
        }
        let metrics = self.compute.metrics.iter().map(|m| ("Metric", m));
        let aggregations = self
            .compute
            .aggregations
            .iter()
            .flatten()
            .map(|m| ("Aggregation", m));
        for (kind, metric) in metrics.chain(aggregations) {
            let fields = [
                ("value", Some(&metric.value)),
                ("min_expr", metric.min_expr.as_ref()),
                ("max_expr", metric.max_expr.as_ref()),
            ];
            for (field, expr) in fields {
                let Some(expr) = expr else { continue };
                if let Some((func, id)) = counter_calls(expr)
                    .into_iter()
                    .find(|(_, id)| !declared.contains(id))
                {
                    return Err(error::Error::InvalidJSON {
                        message: format!(
                            "{} \"{}\", field \"{}\": {}() requires a value declared in the collect section: {{{}}} is not one",
                            kind, metric.name, field, func, id
                        ),
                    });
                }
            }
        }
        Ok(())
    }

    /// Reads the previous execution from the cache and stores the current one.
    ///
    /// Returns the previous execution to compute deltas from, or the result to
    /// report instead when there is none to compute from yet.
    ///
    /// # Errors
    /// Returns an error when the cache file cannot be written: every execution
    /// would otherwise look like the first one, and nobody would notice.
    fn load_counters(
        &self,
        collect: &[SnmpResult],
        ids: &BTreeSet<String>,
        cache: &CacheOptions,
    ) -> Result<std::result::Result<Counters, CmdResult>> {
        let path = cache.path.display().to_string();
        let current = Snapshot::from_collect(collect, ids, cache.now);
        let previous = cache::read(&cache.path);
        cache::write(&cache.path, &current).map_err(|source| error::Error::CacheWrite {
            path: path.clone(),
            source,
        })?;
        let unknown = |output: String| {
            Ok(Err(CmdResult {
                status: Status::Unknown,
                output,
            }))
        };
        match previous {
            Previous::Missing => unknown(format!(
                "UNKNOWN: First execution, counters will be computed from the next check\nCache file created: {}",
                path
            )),
            Previous::Unreadable(reason) => unknown(format!(
                "UNKNOWN: Cache file '{}' is unreadable ({}), it has been reset: counters will be computed from the next check",
                path, reason
            )),
            // every instance is new, e.g. the device renumbered its interfaces:
            // reporting no data at all would be misleading
            Previous::Found(previous) if !previous.has_previous_for(&current) => unknown(format!(
                "UNKNOWN: First execution, counters will be computed from the next check\nCache file updated: {}",
                path
            )),
            Previous::Found(previous) => Ok(Ok(Counters::new(previous, cache.now))),
        }
    }

    /// Formats raw SNMP response for simple display
    fn format_raw_response(&self, collect: &[SnmpResult]) -> Result<CmdResult> {
        let mut lines = Vec::new();

        for result in collect.iter() {
            for (name, expr_result) in &result.items {
                for val in expr_result.values() {
                    lines.push(format!("{}: {}", name, val));
                }
            }
        }

        let output = if lines.len() <= 1 {
            format!(
                "OK: {}",
                lines.first().unwrap_or(&"No response".to_string())
            )
        } else {
            format!("OK: Response received\n{}", lines.join("\n"))
        };

        Ok(CmdResult {
            status: Status::Ok,
            output,
        })
    }

    /// Executes all configured SNMP queries (Get and Walk operations) and returns the results.
    fn execute_snmp_collect(
        &self,
        target: &str,
        version: &str,
        community: &str,
        check_format: bool,
    ) -> Result<Vec<SnmpResult>> {
        let mut collect: Vec<SnmpResult> = Vec::new();

        if check_format {
            // In check-format mode, don't make SNMP requests and initialize with dummy values.
            // Get queries return a single value; Walk queries return multiple values.
            for s in self.collect.snmp.iter() {
                let mut items = HashMap::new();
                let dummy = match s.query {
                    QueryType::Get => ExprResult::Vector(vec![0.0]),
                    QueryType::Walk => ExprResult::Vector(vec![0.0, 0.0]),
                };
                items.insert(s.name.clone(), dummy);
                if let Some(lab) = &s.labels {
                    for label_val in lab.values() {
                        let key = format!("{}.{}", s.name, label_val);
                        items.insert(key, ExprResult::Vector(vec![0.0, 0.0]));
                    }
                }
                collect.push(SnmpResult::new(items));
            }
            return Ok(collect);
        }
        let mut to_get = Vec::new();
        let mut get_name = Vec::new();
        for s in self.collect.snmp.iter() {
            match s.query {
                QueryType::Walk => {
                    if let Some(lab) = &s.labels {
                        let r = snmp_bulk_walk_with_labels(
                            target, version, community, &s.oid, &s.name, lab,
                        )?;
                        if !r.items.is_empty() {
                            collect.push(r);
                        }
                    } else {
                        let r = snmp_bulk_walk(target, version, community, &s.oid, &s.name)?;
                        if !r.items.is_empty() {
                            collect.push(r);
                        }
                    }
                }
                QueryType::Get => {
                    to_get.push(s.oid.as_str());
                    get_name.push(s.name.as_str());
                }
            }
        }

        if !to_get.is_empty() {
            let r = snmp_get(target, version, community, &to_get, &get_name)?;
            // a leaf the device does not hold would otherwise be computed as 0, a value
            // nobody could tell from a real one
            if let Some((name, oid)) = get_name
                .iter()
                .zip(&to_get)
                .find(|(name, _)| !r.items.contains_key(**name))
            {
                return Err(error::Error::NoSuchOid {
                    name: name.to_string(),
                    oid: oid.to_string(),
                });
            }
            collect.push(r);
        }
        if collect.is_empty() {
            return Err(error::Error::EmptyResponse {});
        }
        Ok(collect)
    }

    /// Executes the complete plugin pipeline: SNMP collection, metric computation, filtering, and
    /// output formatting.
    ///
    /// # Arguments
    /// * `target` - The target address in "host:port" format
    /// * `version` - SNMP version string (e.g., "2c")
    /// * `community` - SNMP community string
    /// * `filter_in` - Regex patterns; metrics matching any pattern are kept (empty = keep all)
    /// * `filter_out` - Regex patterns; metrics matching any pattern are excluded
    /// * `check_format` - Dry-run mode ( validate macros )
    /// * `check_response` - Display raw SNMP response without metrics computation
    /// * `no_data_status` - Status to report when no metric is left once the filters are applied
    /// * `cache` - The cache file of `Delta()` and `Rate()`, and the current time
    ///
    /// # Returns
    /// A [`CmdResult`] containing the overall [`Status`] and Nagios-compatible output string.
    #[allow(clippy::too_many_arguments)]
    pub fn execute(
        &self,
        target: &str,
        version: &str,
        community: &str,
        filter_in: &[String],
        filter_out: &[String],
        check_format: bool,
        check_response: bool,
        no_data_status: Status,
        cache: &CacheOptions,
    ) -> Result<CmdResult> {
        self.check_counter_args()?;
        let mut collect = self.execute_snmp_collect(target, version, community, check_format)?;

        if check_response {
            return self.format_raw_response(&collect);
        }

        let ids = self.counter_ids();
        let counters = if ids.is_empty() || check_format {
            None
        } else {
            match self.load_counters(&collect, &ids, cache)? {
                Ok(counters) => Some(counters),
                Err(result) => return Ok(result),
            }
        };
        // an instance without a previous value yet has no metric on this execution
        let skip =
            |metric: &Metric, value: f64| value.is_nan() && !counter_ids(&metric.value).is_empty();
        let mut metrics = vec![];
        let mut my_res = SnmpResult::new(HashMap::new());
        let mut status = Status::Ok;

        // Prepare filters
        let mut re_in: Vec<Regex> = Vec::new();
        for f in filter_in.iter() {
            let re = Regex::new(f)?;
            re_in.push(re);
        }

        let mut re_out: Vec<Regex> = Vec::new();
        for f in filter_out.iter() {
            let re = Regex::new(f)?;
            re_out.push(re);
        }

        for metric in self.compute.metrics.iter() {
            let value = &metric.value;
            let parser = new_parser(&collect, check_format, counters.as_ref());
            let value = parser.eval(value).map_err(|e| error::Error::InvalidJSON {
                message: format!("Metric \"{}\", field \"value\": {}", metric.name, e),
            })?;
            let min = if let Some(min_expr) = metric.min_expr.as_ref() {
                parser
                    .eval(min_expr)
                    .map_err(|e| error::Error::InvalidJSON {
                        message: format!("Metric \"{}\", field \"min_expr\": {}", metric.name, e),
                    })?
            } else if let Some(min_value) = metric.min {
                ExprResult::Number(min_value)
            } else {
                ExprResult::Empty
            };
            let max = if let Some(max_expr) = metric.max_expr.as_ref() {
                parser
                    .eval(max_expr)
                    .map_err(|e| error::Error::InvalidJSON {
                        message: format!("Metric \"{}\", field \"max_expr\": {}", metric.name, e),
                    })?
            } else if let Some(max_value) = metric.max {
                ExprResult::Number(max_value)
            } else {
                ExprResult::Empty
            };

            let compute_threshold = |idx: usize, expr: &ExprResult| match &expr {
                ExprResult::Number(value) => Some(*value),
                ExprResult::Vector(v) => v.get(idx).copied(),
                _ => None,
            };
            match &value {
                ExprResult::Vector(v) => {
                    let prefix_str = match &metric.prefix {
                        Some(prefix) => {
                            parser
                                .eval_str(prefix)
                                .map_err(|e| error::Error::InvalidJSON {
                                    message: format!(
                                        "Metric \"{}\", field \"prefix\": {}",
                                        metric.name, e
                                    ),
                                })?
                        }
                        None => ExprResult::Empty,
                    };
                    for (i, item) in v.iter().enumerate() {
                        // first, compose the instance name
                        let instance_name = match &prefix_str {
                            ExprResult::StrVector(v) => v.get(i).cloned().unwrap_or_default(),
                            ExprResult::Str(s) => s.to_string(),
                            // each metric numbers its own instances, as the rows of the table
                            ExprResult::Empty => i.to_string(),
                            _ => {
                                return Err(error::Error::InvalidJSON {
                                    message: format!(
                                        "Metric \"{}\": field \"prefix\" must evaluate to a string",
                                        metric.name
                                    ),
                                });
                            }
                        };
                        // then apply filters exclusion and inclusion filters
                        if !re_out.is_empty() && re_out.iter().any(|re| re.is_match(&instance_name))
                        {
                            continue;
                        }
                        if !re_in.is_empty() && !re_in.iter().any(|re| re.is_match(&instance_name))
                        {
                            continue;
                        }
                        if skip(metric, *item) {
                            continue;
                        }
                        // and now concatenate to form the full perfdata
                        let name = format!("'{}#{}'", instance_name, metric.perfdata_name());
                        let current_status =
                            compute_status(item, &metric.warning, &metric.critical)?;
                        status = worst(status, current_status);
                        let w = metric.warning.as_deref();
                        let c = metric.critical.as_deref();
                        let m = Perfdata {
                            name,
                            value: *item,
                            uom: &metric.uom,
                            min: compute_threshold(i, &min),
                            max: compute_threshold(i, &max),
                            warning: w,
                            critical: c,
                            status: Some(current_status),
                        };
                        trace!("New metric '{}' with value {:?}", m.name, m.value);
                        metrics.push(m);
                    }
                }
                ExprResult::Number(s) => {
                    // a value read from a table keeps its instance, even when the table
                    // has a single row; a leaf read by a Get has none to tell apart, so it
                    // is named after the metric alone
                    let instance = match &metric.prefix {
                        Some(prefix) => Some(prefix.to_string()),
                        None if self.reads_a_walk(&metric.value) => Some("0".to_string()),
                        None => None,
                    };
                    let with_instance = |name: &str| match &instance {
                        Some(instance) => format!("{instance}#{name}"),
                        None => name.to_string(),
                    };
                    // filtered on the name of the collection, so that a filter given on
                    // the command line does not depend on a renaming
                    let filtered = with_instance(&metric.name);
                    if !re_in.is_empty() {
                        // If one filter is matched, we keep the metric
                        if !re_in.iter().any(|re| re.is_match(&filtered)) {
                            continue;
                        }
                    }
                    if !re_out.is_empty() && re_out.iter().any(|re| re.is_match(&filtered)) {
                        continue;
                    }
                    if skip(metric, *s) {
                        continue;
                    }
                    let name = with_instance(metric.perfdata_name());
                    let current_status = compute_status(s, &metric.warning, &metric.critical)?;
                    status = worst(status, current_status);
                    let w = metric.warning.as_deref();
                    let c = metric.critical.as_deref();
                    let m = Perfdata {
                        name,
                        value: *s,
                        uom: &metric.uom,
                        min: compute_threshold(0, &min),
                        max: compute_threshold(0, &max),
                        warning: w,
                        critical: c,
                        status: Some(current_status),
                    };
                    trace!("New metric '{}' with value {:?}", m.name, m.value);
                    metrics.push(m);
                }
                _ => {
                    return Err(error::Error::InvalidJSON {
                        message: format!(
                            "Metric \"{}\": field \"value\" must evaluate to a number or a vector",
                            metric.name
                        ),
                    });
                }
            }
            let key = format!("metrics.{}", metric.name);
            debug!("New ID '{}' with content: {:?}", key, value);
            my_res.items.insert(key, value);
        }

        // Nothing left to report: every instance has been discarded by the filters
        // (or none was collected at all). Aggregations are skipped on purpose, as they
        // would be computed on values that have just been filtered out.
        if !self.compute.metrics.is_empty() && metrics.is_empty() {
            debug!(
                "No metric left, reporting the no-data status {:?}",
                no_data_status
            );
            let status_str: String = no_data_status.into();
            return Ok(CmdResult {
                status: no_data_status,
                output: format!("{}: {}", status_str, self.output.no_data),
            });
        }

        collect.push(my_res);
        if let Some(aggregations) = self.compute.aggregations.as_ref() {
            let mut my_res = SnmpResult::new(HashMap::new());
            for metric in aggregations {
                let value = &metric.value;
                let parser = new_parser(&collect, check_format, counters.as_ref());
                let max = if let Some(max_expr) = metric.max_expr.as_ref() {
                    let res = parser
                        .eval(max_expr)
                        .map_err(|e| error::Error::InvalidJSON {
                            message: format!(
                                "Aggregation \"{}\", field \"max_expr\": {}",
                                metric.name, e
                            ),
                        })?;
                    Some(match res {
                        ExprResult::Number(v) => v,
                        ExprResult::Vector(v) => {
                            if v.len() != 1 {
                                return Err(error::Error::InvalidJSON {
                                    message: format!(
                                        "Aggregation \"{}\": field \"max_expr\" must evaluate to a single value, got {}",
                                        metric.name,
                                        v.len()
                                    ),
                                });
                            }
                            v[0]
                        }
                        _ => {
                            return Err(error::Error::InvalidJSON {
                                message: format!(
                                    "Aggregation \"{}\": field \"max_expr\" must evaluate to a number or a vector",
                                    metric.name
                                ),
                            });
                        }
                    })
                } else {
                    metric.max
                };
                let min = if let Some(min_expr) = metric.min_expr.as_ref() {
                    let res = parser
                        .eval(min_expr)
                        .map_err(|e| error::Error::InvalidJSON {
                            message: format!(
                                "Aggregation \"{}\", field \"min_expr\": {}",
                                metric.name, e
                            ),
                        })?;
                    Some(match res {
                        ExprResult::Number(v) => v,
                        ExprResult::Vector(v) => {
                            if v.len() != 1 {
                                return Err(error::Error::InvalidJSON {
                                    message: format!(
                                        "Aggregation \"{}\": field \"min_expr\" must evaluate to a single value, got {}",
                                        metric.name,
                                        v.len()
                                    ),
                                });
                            }
                            v[0]
                        }
                        _ => {
                            return Err(error::Error::InvalidJSON {
                                message: format!(
                                    "Aggregation \"{}\": field \"min_expr\" must evaluate to a number or a vector",
                                    metric.name
                                ),
                            });
                        }
                    })
                } else {
                    metric.min
                };
                let value = parser.eval(value).map_err(|e| error::Error::InvalidJSON {
                    message: format!("Aggregation \"{}\", field \"value\": {}", metric.name, e),
                })?;
                match &value {
                    ExprResult::Vector(v) => {
                        for (i, item) in v.iter().enumerate() {
                            if skip(metric, *item) {
                                continue;
                            }
                            let name = match &metric.prefix {
                                Some(prefix) => {
                                    format!("{:?}#{}", prefix, metric.perfdata_name())
                                }
                                None => format!("{}#{}", i, metric.perfdata_name()),
                            };
                            let current_status =
                                compute_status(item, &metric.warning, &metric.critical)?;
                            status = worst(status, current_status);
                            let w = metric.warning.as_deref();
                            let c = metric.critical.as_deref();
                            let m = Perfdata {
                                name,
                                value: *item,
                                uom: &metric.uom,
                                min,
                                max,
                                warning: w,
                                critical: c,
                                status: Some(current_status),
                            };
                            trace!("New metric '{}' with value {:?}", m.name, m.value);
                            metrics.push(m);
                        }
                    }
                    ExprResult::Number(s) if skip(metric, *s) => {}
                    ExprResult::Number(s) => {
                        let name = metric.perfdata_name();
                        let current_status = compute_status(s, &metric.warning, &metric.critical)?;
                        status = worst(status, current_status);
                        let w = metric.warning.as_deref();
                        let c = metric.critical.as_deref();
                        let m = Perfdata {
                            name: name.to_string(),
                            value: *s,
                            uom: &metric.uom,
                            min,
                            max,
                            warning: w,
                            critical: c,
                            status: Some(current_status),
                        };
                        trace!("New metric '{}' with value {:?}", m.name, m.value);
                        metrics.push(m);
                    }
                    _ => {
                        return Err(error::Error::InvalidJSON {
                            message: format!(
                                "Aggregation \"{}\": field \"value\" must evaluate to a number or a vector",
                                metric.name
                            ),
                        });
                    }
                }
                let key = format!("aggregations.{}", metric.name);
                debug!("New ID '{}' with content: {:?}", key, value);
                my_res.items.insert(key, value);
            }
            collect.push(my_res);
        }

        debug!("collect: {:#?}", collect);
        trace!("metrics: {:#?}", metrics);
        let output_formatter = OutputFormatter::new(status, &collect, &metrics, &self.output);
        let output = output_formatter.to_string();
        Ok(CmdResult { status, output })
    }

    /// Describes the collection for `--list-counters`: its SNMP queries, metrics and
    /// aggregations with the command-line options that override them, the options of
    /// the output, the macros each section of the collection can read, the overrides
    /// `applied` from the command line, then tips on reading the list.
    #[must_use]
    pub fn list_counters(&self, applied: &[String]) -> String {
        let mut lines = vec!["SNMP queries:".to_string()];
        for snmp in &self.collect.snmp {
            lines.push(format!(
                "  {}: {:?} {} (OID can be overridden using options: --oid-{}=<OID> or --set collect.snmp[{}].oid=<OID>)",
                snmp.name, snmp.query, snmp.oid, snmp.name, snmp.name
            ));
        }
        let aggregations = self.compute.aggregations.as_deref().unwrap_or_default();
        for (title, array, elements) in [
            ("Metrics:", "metrics", self.compute.metrics.as_slice()),
            ("Aggregations:", "aggregations", aggregations),
        ] {
            if !elements.is_empty() {
                lines.push(title.to_string());
                lines.extend(elements.iter().flat_map(|e| element_lines(array, e)));
            }
        }
        let output_fields: Vec<_> = overrides::overridable_fields("output.").collect();
        lines.push("Output:".to_string());
        lines.push(format!(
            "  can be overridden using options: {}",
            output_fields
                .iter()
                .map(|field| format!("--output-{}", field.replace('_', "-")))
                .collect::<Vec<_>>()
                .join(", ")
        ));
        lines.push(format!(
            "  or using: --set output.<field>=<VALUE>, where <field> is one of: {}",
            output_fields.join(", ")
        ));

        // the macros available grow along the run: the collected values, then the
        // metrics, then the aggregations, which the output reads all together
        let collected = self.collected_macros();
        let metrics: Vec<String> = self
            .compute
            .metrics
            .iter()
            .map(|m| {
                let per_instance = m.prefix.is_some() || self.reads_a_walk(&m.value);
                with_instances(format!("{{metrics.{}}}", m.name), per_instance)
            })
            .collect();
        let aggregated: Vec<String> = aggregations
            .iter()
            .map(|m| format!("{{aggregations.{}}}", m.name))
            .collect();
        lines.push("Macros:".to_string());
        if !metrics.is_empty() {
            lines.push(format!(
                "  in compute.metrics (value, prefix, min_expr, max_expr), the following macros may be used: {}",
                collected.join(", ")
            ));
        }
        if !aggregations.is_empty() {
            lines.push(format!(
                "  in compute.aggregations, the following macros may be used: {}",
                [collected.as_slice(), &metrics].concat().join(", ")
            ));
        }
        lines.push(format!(
            "  in output, the following macros may be used: {}",
            [collected.as_slice(), &metrics, &aggregated]
                .concat()
                .join(", ")
        ));
        if !applied.is_empty() {
            lines.push("Applied overrides:".to_string());
            lines.extend(applied.iter().map(|line| format!("  {line}")));
        }
        lines.extend(TIPS.iter().map(|tip| tip.to_string()));
        lines.iter().map(|line| format!("{line}\n")).collect()
    }

    /// Returns the macros of the collected values: one per SNMP query, or one per
    /// label of a labeled walk (`{name.label}`), labels sorted by name.
    fn collected_macros(&self) -> Vec<String> {
        self.collect
            .snmp
            .iter()
            .flat_map(|snmp| {
                let per_instance = matches!(snmp.query, QueryType::Walk);
                let mut names: Vec<String> = match &snmp.labels {
                    Some(labels) => labels
                        .values()
                        .map(|label| format!("{}.{}", snmp.name, label))
                        .collect(),
                    None => vec![snmp.name.clone()],
                };
                names.sort();
                names
                    .into_iter()
                    .map(move |name| with_instances(format!("{{{name}}}"), per_instance))
            })
            .collect()
    }
}

/// Closes the `--list-counters` output with the rules its lines rely on.
const TIPS: &[&str] = &[
    "Tips:",
    "  - Macros designate a metric or an aggregation by its name, options by its threshold suffix.",
    "  - A macro holding one value per instance is left as written in the output messages.",
    "  - An option given an empty value changes nothing, so that a service template can pass every macro.",
    "  - --check-format and --list-counters show the overrides applied by the options given along with them.",
];

/// Marks a macro holding one value per instance of a table.
fn with_instances(name: String, per_instance: bool) -> String {
    if per_instance {
        format!("{name} (per instance)")
    } else {
        name
    }
}

/// Describes a metric or an aggregation for `--list-counters`: its name, the
/// perfdata name given on the command line if any, then its shortcuts and the
/// fields `--set` overrides, all designating it by its threshold suffix.
fn element_lines(array: &str, metric: &Metric) -> Vec<String> {
    let renamed = match &metric.perfdata_name {
        Some(perfdata_name) => format!(" [perfdata renamed to: {perfdata_name}]"),
        None => String::new(),
    };
    let Some(suffix) = metric.threshold_suffix.as_deref() else {
        return vec![format!(
            "  {}{renamed} (no threshold suffix: cannot be overridden)",
            metric.name
        )];
    };
    let fields: Vec<_> = overrides::overridable_fields(&format!("compute.{array}[*].")).collect();
    vec![
        format!("  {}{renamed} (threshold suffix: {suffix})", metric.name),
        format!(
            "    can be overridden using options: {}",
            overrides::ELEMENT_SHORTCUTS
                .iter()
                .map(|field| format!("--{field}-{suffix}"))
                .collect::<Vec<_>>()
                .join(", ")
        ),
        format!(
            "    or using: --set compute.{array}[{suffix}].<field>=<VALUE>, where <field> is one of: {}",
            fields.join(", ")
        ),
    ]
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{fs, path::PathBuf};

    /// A walk of the fake agent of the snmp tests: 12 INTEGER instances,
    /// indexes 1 to 12, valued 10 times their index.
    const COUNTER_COLLECTION: &str = r#"{
        "format_version": 0,
        "collect": { "snmp": [
            { "name": "cpu", "oid": "1.3.6.1.2.1.25.3.3.1.2", "query": "Walk" }
        ] },
        "compute": { "metrics": [
            { "name": "delta", "value": "Delta({cpu})" },
            { "name": "rate", "value": "Rate({cpu})" }
        ] }
    }"#;

    const PLAIN_COLLECTION: &str = r#"{
        "format_version": 0,
        "collect": { "snmp": [
            { "name": "cpu", "oid": "1.3.6.1.2.1.25.3.3.1.2", "query": "Walk" }
        ] },
        "compute": { "metrics": [ { "name": "cpu", "value": "{cpu}" } ] }
    }"#;

    #[test]
    fn collect_key_changes_with_an_oid_and_not_with_the_order_of_labels() {
        let command = |collect: &str| -> Command {
            serde_json::from_str(&format!(
                r#"{{ "format_version": 0, "collect": {{ "snmp": [ {collect} ] }},
                     "compute": {{ "metrics": [] }} }}"#
            ))
            .unwrap()
        };
        let labels = |first: &str, second: &str| {
            command(&format!(
                r#"{{ "name": "s", "oid": "1.3.6.1.2.1.25.2.3.1", "query": "Walk",
                     "labels": {{ {first}, {second} }} }}"#
            ))
            .collect_key()
        };
        assert_eq!(
            labels(r#""2": "type""#, r#""3": "descr""#),
            labels(r#""3": "descr""#, r#""2": "type""#)
        );

        let walk = |oid: &str| {
            command(&format!(
                r#"{{ "name": "cpu", "oid": "{oid}", "query": "Walk" }}"#
            ))
            .collect_key()
        };
        assert_eq!(
            walk("1.3.6.1.2.1.25.3.3.1.2"),
            walk("1.3.6.1.2.1.25.3.3.1.2")
        );
        assert_ne!(
            walk("1.3.6.1.2.1.25.3.3.1.2"),
            walk("1.3.6.1.2.1.25.3.3.1.3")
        );
    }

    /// A directory of its own for each test, removed by [`TestCache::drop`].
    struct TestCache {
        dir: PathBuf,
        options: CacheOptions,
    }

    impl TestCache {
        fn new(name: &str) -> TestCache {
            let dir = std::env::temp_dir().join(format!(
                "rs-snmp-execute-test-{}-{}",
                name,
                std::process::id()
            ));
            let _ = fs::remove_dir_all(&dir);
            fs::create_dir_all(&dir).unwrap();
            let options = CacheOptions {
                path: dir.join("cache.json"),
                now: 1_000,
            };
            TestCache { dir, options }
        }
    }

    impl Drop for TestCache {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.dir);
        }
    }

    fn run(collection: &str, check_format: bool, cache: &CacheOptions) -> Result<CmdResult> {
        let command: Command = serde_json::from_str(collection).unwrap();
        command.execute(
            "test:161",
            "2c",
            "public",
            &[],
            &[],
            check_format,
            false,
            Status::Unknown,
            cache,
        )
    }

    #[test]
    fn collection_without_counters_creates_no_cache() {
        let cache = TestCache::new("plain");
        let result = run(PLAIN_COLLECTION, false, &cache.options).unwrap();
        assert_eq!(result.status, Status::Ok);
        assert!(!cache.options.path.exists());
    }

    #[test]
    fn first_execution_reports_unknown_and_creates_the_cache() {
        let cache = TestCache::new("first");
        let result = run(COUNTER_COLLECTION, false, &cache.options).unwrap();
        assert_eq!(result.status, Status::Unknown);
        assert_eq!(
            result.output,
            format!(
                "UNKNOWN: First execution, counters will be computed from the next check\nCache file created: {}",
                cache.options.path.display()
            )
        );
        assert!(cache.options.path.exists());
    }

    #[test]
    fn second_execution_computes_delta_and_rate_per_instance() {
        let cache = TestCache::new("second");
        // 10 seconds ago, instance 1 was at 4 and instance 2 at 20; instance 3
        // is unknown to the cache and has no metric yet
        fs::write(
            &cache.options.path,
            r#"{"version":1,"timestamp":990,"values":{"cpu":{
                "1":{"type":"integer","value":4},
                "2":{"type":"integer","value":20}}}}"#,
        )
        .unwrap();
        let result = run(COUNTER_COLLECTION, false, &cache.options).unwrap();
        assert_eq!(result.status, Status::Ok, "{}", result.output);
        assert!(result.output.contains("'0#delta'=6;"), "{}", result.output);
        assert!(result.output.contains("'1#delta'=0;"), "{}", result.output);
        assert!(result.output.contains("'0#rate'=0.6;"), "{}", result.output);
        assert!(!result.output.contains("'2#delta'"), "{}", result.output);
    }

    #[test]
    fn instances_all_unknown_to_the_cache_report_a_first_execution() {
        let cache = TestCache::new("renumbered");
        fs::write(
            &cache.options.path,
            r#"{"version":1,"timestamp":990,"values":{"cpu":{"99":{"type":"integer","value":4}}}}"#,
        )
        .unwrap();
        let result = run(COUNTER_COLLECTION, false, &cache.options).unwrap();
        assert_eq!(result.status, Status::Unknown);
        assert!(
            result.output.ends_with(&format!(
                "Cache file updated: {}",
                cache.options.path.display()
            )),
            "{}",
            result.output
        );
    }

    #[test]
    fn corrupt_cache_is_reported_and_reset() {
        let cache = TestCache::new("corrupt");
        fs::write(&cache.options.path, "garbage").unwrap();
        let result = run(COUNTER_COLLECTION, false, &cache.options).unwrap();
        assert_eq!(result.status, Status::Unknown);
        assert!(
            result.output.starts_with(&format!(
                "UNKNOWN: Cache file '{}' is unreadable (",
                cache.options.path.display()
            )),
            "{}",
            result.output
        );
        assert!(
            result
                .output
                .ends_with("), it has been reset: counters will be computed from the next check"),
            "{}",
            result.output
        );
        // the next execution computes normally
        let result = run(COUNTER_COLLECTION, false, &cache.options).unwrap();
        assert_eq!(result.status, Status::Ok, "{}", result.output);
    }

    #[test]
    fn cache_that_cannot_be_written_is_an_error() {
        let cache = TestCache::new("unwritable");
        let options = CacheOptions {
            path: cache.dir.join("missing-dir").join("cache.json"),
            now: 1_000,
        };
        match run(COUNTER_COLLECTION, false, &options) {
            Err(e) => assert!(
                e.to_string().starts_with(&format!(
                    "Cannot write cache file '{}': ",
                    options.path.display()
                )),
                "{e}"
            ),
            Ok(result) => panic!("expected an error, got {:?}", result),
        }
    }

    #[test]
    fn check_format_accepts_counters_without_touching_the_cache() {
        let cache = TestCache::new("check-format");
        let result = run(COUNTER_COLLECTION, true, &cache.options).unwrap();
        assert_ne!(result.status, Status::Unknown, "{}", result.output);
        assert!(!cache.options.path.exists());
    }

    #[test]
    fn counter_on_a_computed_value_is_an_invalid_collection() {
        let collection = COUNTER_COLLECTION.replace(
            r#"{ "name": "rate", "value": "Rate({cpu})" }
        ] }"#,
            r#"{ "name": "rate", "value": "Rate({cpu})" }
        ], "aggregations": [ { "name": "bad", "value": "Delta({metrics.delta})" } ] }"#,
        );
        assert_ne!(collection, COUNTER_COLLECTION);
        for check_format in [false, true] {
            let cache = TestCache::new(&format!("computed-{check_format}"));
            match run(&collection, check_format, &cache.options) {
                Err(e) => assert_eq!(
                    e.to_string(),
                    "Aggregation \"bad\", field \"value\": Delta() requires a value declared in the collect section: {metrics.delta} is not one"
                ),
                Ok(result) => panic!("expected an error, got {:?}", result),
            }
            assert!(!cache.options.path.exists());
        }
    }

    #[test]
    fn a_misspelled_counter_is_an_invalid_collection_on_every_execution() {
        // the only counter of the collection: nothing would ever be collected
        // for it, and every execution would report a first execution
        let collection = COUNTER_COLLECTION
            .replace(r#""Delta({cpu})""#, r#""Delta({cpus})""#)
            .replace(r#""Rate({cpu})""#, r#""{cpu}""#);
        let cache = TestCache::new("misspelled");
        for _ in 0..2 {
            match run(&collection, false, &cache.options) {
                Err(e) => assert_eq!(
                    e.to_string(),
                    "Metric \"delta\", field \"value\": Delta() requires a value declared in the collect section: {cpus} is not one"
                ),
                Ok(result) => panic!("expected an error, got {:?}", result),
            }
        }
        assert!(!cache.options.path.exists());
    }

    #[test]
    fn a_counter_on_a_labelled_walk_names_the_label() {
        let collection = |arg: &str| {
            format!(
                r#"{{
                "format_version": 0,
                "collect": {{ "snmp": [
                    {{ "name": "cpu", "oid": "1.3.6.1.2.1.25.3.3.1", "query": "Walk",
                       "labels": {{ "2": "load" }} }}
                ] }},
                "compute": {{ "metrics": [ {{ "name": "delta", "value": "Delta({{{arg}}})" }} ] }}
            }}"#
            )
        };
        let cache = TestCache::new("labelled");
        assert!(run(&collection("cpu.load"), true, &cache.options).is_ok());
        match run(&collection("cpu"), true, &cache.options) {
            Err(e) => assert!(e.to_string().ends_with("{cpu} is not one"), "{e}"),
            Ok(result) => panic!("expected an error, got {:?}", result),
        }
    }

    #[test]
    fn the_advertised_schema_url_is_the_one_the_supported_format_publishes() {
        // the schema of the format this plugin enforces has to be the one the URL points
        // at, so that --version cannot send anyone to another format's reference
        let path = format!(
            "{}/schema/v{}/rs-collection.schema.json",
            env!("CARGO_MANIFEST_DIR"),
            FORMAT_VERSION
        );
        let schema: serde_json::Value = serde_json::from_str(
            &std::fs::read_to_string(&path).unwrap_or_else(|e| panic!("{path}: {e}")),
        )
        .unwrap_or_else(|e| panic!("{path}: {e}"));

        assert_eq!(schema["$id"].as_str(), Some(schema_url().as_str()));
    }

    #[test]
    fn only_the_values_of_a_walk_are_instances_of_a_table() {
        let command: Command = serde_json::from_str(
            r#"{
                "format_version": 0,
                "collect": { "snmp": [
                    { "name": "uptime", "oid": ".1.3.6.1.2.1.1.3.0", "query": "Get" },
                    { "name": "cpu", "oid": ".1.3.6.1.2.1.25.3.3.1.2", "query": "Walk" },
                    { "name": "storage", "oid": ".1.3.6.1.2.1.25.2.3.1", "query": "Walk",
                      "labels": { "6": "used" } }
                ] },
                "compute": { "metrics": [] }
            }"#,
        )
        .unwrap();

        assert!(!command.reads_a_walk("{uptime} / 100"));
        assert!(!command.reads_a_walk("42"));
        assert!(command.reads_a_walk("{uptime} + {cpu}"));
        assert!(command.reads_a_walk("{storage.used}"));
        // a name that only starts like the one of a walk is another macro
        assert!(!command.reads_a_walk("{cpus}"));
    }

    #[test]
    fn status_exit_codes_follow_the_monitoring_plugins_guidelines() {
        let codes: Vec<i32> = vec![
            Status::Ok.into(),
            Status::Warning.into(),
            Status::Critical.into(),
            Status::Unknown.into(),
        ];
        assert_eq!(codes, vec![0, 1, 2, 3]);
    }

    #[test]
    fn worst_ranks_critical_above_unknown() {
        assert_eq!(worst(Status::Ok, Status::Warning), Status::Warning);
        assert_eq!(worst(Status::Warning, Status::Unknown), Status::Unknown);
        assert_eq!(worst(Status::Unknown, Status::Critical), Status::Critical);
        assert_eq!(worst(Status::Critical, Status::Unknown), Status::Critical);
    }

    #[test]
    fn status_is_parsed_from_its_textual_form_whatever_the_case() {
        assert_eq!("ok".parse::<Status>().unwrap(), Status::Ok);
        assert_eq!("Warning".parse::<Status>().unwrap(), Status::Warning);
        assert_eq!("CRITICAL".parse::<Status>().unwrap(), Status::Critical);
        assert_eq!(" unknown ".parse::<Status>().unwrap(), Status::Unknown);
    }

    #[test]
    fn parsing_an_unsupported_status_returns_an_error() {
        let err = "pending".parse::<Status>().unwrap_err();
        assert!(matches!(
            err,
            error::Error::InvalidStatus { ref value } if value == "pending"
        ));
    }

    #[test]
    fn the_counters_list_the_options_and_the_macros_of_each_section() {
        let command: Command = serde_json::from_str(
            r#"{
                "format_version": 0,
                "collect": { "snmp": [
                    { "name": "uptime", "oid": ".1.3.6.1.2.1.1.3.0", "query": "Get" },
                    { "name": "storage", "oid": ".1.3.6.1.2.1.25.2.3.1", "query": "Walk",
                      "labels": { "6": "used", "5": "size" } }
                ] },
                "compute": {
                    "metrics": [
                        { "name": "storage.usage.bytes", "value": "{storage.used}",
                          "threshold-suffix": "bytes" },
                        { "name": "uptime.seconds", "value": "{uptime} / 100" }
                    ],
                    "aggregations": [
                        { "name": "total.bytes", "value": "Sum({metrics.storage.usage.bytes})",
                          "threshold-suffix": "total" }
                    ]
                }
            }"#,
        )
        .unwrap();
        let listed = command.list_counters(&["output.ok = \"done\"".to_string()]);
        let expected: Vec<&str> = vec![
            "SNMP queries:",
            "  uptime: Get .1.3.6.1.2.1.1.3.0 (OID can be overridden using options: --oid-uptime=<OID> or --set collect.snmp[uptime].oid=<OID>)",
            "  storage: Walk .1.3.6.1.2.1.25.2.3.1 (OID can be overridden using options: --oid-storage=<OID> or --set collect.snmp[storage].oid=<OID>)",
            "Metrics:",
            "  storage.usage.bytes (threshold suffix: bytes)",
            "    can be overridden using options: --warning-bytes, --critical-bytes, --value-bytes, --uom-bytes, --name-bytes, --min-bytes, --max-bytes",
            "    or using: --set compute.metrics[bytes].<field>=<VALUE>, where <field> is one of: value, min_expr, max_expr, name, uom, min, max, warning, critical",
            "  uptime.seconds (no threshold suffix: cannot be overridden)",
            "Aggregations:",
            "  total.bytes (threshold suffix: total)",
            "    can be overridden using options: --warning-total, --critical-total, --value-total, --uom-total, --name-total, --min-total, --max-total",
            "    or using: --set compute.aggregations[total].<field>=<VALUE>, where <field> is one of: value, min_expr, max_expr, name, uom, min, max, warning, critical",
            "Output:",
            "  can be overridden using options: --output-ok, --output-detail-ok, --output-warning, --output-detail-warning, --output-critical, --output-detail-critical, --output-unknown, --output-detail-unknown, --output-no-data, --output-metric-separator",
            "  or using: --set output.<field>=<VALUE>, where <field> is one of: ok, detail_ok, warning, detail_warning, critical, detail_critical, unknown, detail_unknown, no_data, metric_separator",
            "Macros:",
            "  in compute.metrics (value, prefix, min_expr, max_expr), the following macros may be used: {uptime}, {storage.size} (per instance), {storage.used} (per instance)",
            "  in compute.aggregations, the following macros may be used: {uptime}, {storage.size} (per instance), {storage.used} (per instance), {metrics.storage.usage.bytes} (per instance), {metrics.uptime.seconds}",
            "  in output, the following macros may be used: {uptime}, {storage.size} (per instance), {storage.used} (per instance), {metrics.storage.usage.bytes} (per instance), {metrics.uptime.seconds}, {aggregations.total.bytes}",
            "Applied overrides:",
            "  output.ok = \"done\"",
        ];
        let tips: Vec<&str> = TIPS.to_vec();
        assert_eq!(
            listed.lines().collect::<Vec<_>>(),
            [expected, tips].concat()
        );
    }
}
