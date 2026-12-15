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

//! Overrides of collection fields given on the command line.
//!
//! An override writes a value at a path of the collection, such as
//! `output.ok` or `collect.snmp[storage].oid`. It is applied to the JSON document
//! before it is deserialized into a [`Command`](crate::generic::Command), so the
//! overridden collection goes through the same checks as the file itself.
//!
//! A path is a list of fields separated by dots. A field holding an array is
//! followed by the identifier of the element between brackets: the `name` of an
//! SNMP query, the `threshold-suffix` of a metric or an aggregation, its interface
//! with the command line. A metric or an aggregation without a suffix cannot be
//! overridden. The identifier extends to the closing bracket, so it may contain
//! dots (`collect.snmp[if.in].oid`). An override must designate a single element:
//! identifiers shared by several elements make it ambiguous, and
//! [`identifier_collisions`] reports them.
//!
//! Only the paths of [`ALLOWLIST`] can be overridden. Each of them declares the
//! type the command-line string is converted to and the check it must pass: the
//! fields that would let a command line break the plugin output or rename what the
//! expressions refer to are left out on purpose. The expressions computing a
//! metric or an aggregation can be overridden, within [`MAX_EXPRESSION_LEN`]
//! characters.
//!
//! The name of a metric or an aggregation is the exception, as it names the
//! perfdata. Its override only renames the perfdata: it is written to
//! [`PERFDATA_NAME_KEY`], so that the element keeps the identity the collection
//! gives it: the expressions keep referring to it as `{metrics.<name>}` or
//! `{aggregations.<name>}`, and the overrides keep designating it by its
//! `threshold-suffix`. A command line can thus pass every option of a renamed
//! element as it would without the renaming, such as
//! `--name-value=$NAME$ --uom-value=$UOM$`.

use crate::{
    compute::{check_expression, threshold::Threshold},
    generic::error::{Error, Result},
};
use serde_json::{Map, Number, Value};
use std::{collections::BTreeMap, fmt};

/// Key under which the overridden name of a metric or an aggregation is written:
/// the name of its perfdata, its `name` being left as the collection gives it.
pub const PERFDATA_NAME_KEY: &str = "#perfdata_name";

/// Minimum number of arcs of an overridden OID.
///
/// Walking a shorter OID (`1.3.6.1`) would go through most of the MIB of the
/// device. The shortest OID walked by the Perl plugins has 7 arcs.
const MIN_OID_ARCS: usize = 5;

/// Maximum length of an overridden expression.
///
/// The expressions of the collections shipped are under 100 characters. The bound
/// also limits the nesting of an expression, which the parser and the evaluation
/// go through recursively.
const MAX_EXPRESSION_LEN: usize = 512;

/// How the command-line string is converted and checked before being written.
#[derive(Debug, Clone, Copy, PartialEq)]
enum Kind {
    /// A message or a separator of the plugin output.
    Text,
    /// `true` or `false`.
    Bool,
    /// A finite number.
    Number,
    /// A numeric OID of at least [`MIN_OID_ARCS`] arcs.
    Oid,
    /// The unit of measurement of a perfdata.
    Uom,
    /// A threshold in the Nagios format.
    Threshold,
    /// The name of a metric or an aggregation, which names its perfdata.
    Name,
    /// An expression computing a value, such as `{cpu} / 100`.
    Expression,
}

/// A path that can be overridden from the command line.
struct Overridable {
    /// Path of the field, `[*]` standing for the identifier of an array element.
    path: &'static str,
    /// Type and check of the value.
    kind: Kind,
    /// Fields of the same object removed when this one is overridden, because
    /// they would take precedence over it.
    replaces: &'static [&'static str],
}

const fn field(path: &'static str, kind: Kind) -> Overridable {
    Overridable {
        path,
        kind,
        replaces: &[],
    }
}

/// The paths that can be overridden from the command line.
///
/// `output.instance_separator` is left out as long as the output does not use it.
const ALLOWLIST: &[Overridable] = &[
    field("output.ok", Kind::Text),
    field("output.detail_ok", Kind::Bool),
    field("output.warning", Kind::Text),
    field("output.detail_warning", Kind::Bool),
    field("output.critical", Kind::Text),
    field("output.detail_critical", Kind::Bool),
    field("output.unknown", Kind::Text),
    field("output.detail_unknown", Kind::Bool),
    field("output.no_data", Kind::Text),
    field("output.metric_separator", Kind::Text),
    field("collect.snmp[*].oid", Kind::Oid),
    field("compute.metrics[*].value", Kind::Expression),
    field("compute.metrics[*].min_expr", Kind::Expression),
    field("compute.metrics[*].max_expr", Kind::Expression),
    field("compute.metrics[*].name", Kind::Name),
    field("compute.metrics[*].uom", Kind::Uom),
    Overridable {
        path: "compute.metrics[*].min",
        kind: Kind::Number,
        replaces: &["min_expr"],
    },
    Overridable {
        path: "compute.metrics[*].max",
        kind: Kind::Number,
        replaces: &["max_expr"],
    },
    field("compute.metrics[*].warning", Kind::Threshold),
    field("compute.metrics[*].critical", Kind::Threshold),
    field("compute.aggregations[*].value", Kind::Expression),
    field("compute.aggregations[*].min_expr", Kind::Expression),
    field("compute.aggregations[*].max_expr", Kind::Expression),
    field("compute.aggregations[*].name", Kind::Name),
    field("compute.aggregations[*].uom", Kind::Uom),
    Overridable {
        path: "compute.aggregations[*].min",
        kind: Kind::Number,
        replaces: &["min_expr"],
    },
    Overridable {
        path: "compute.aggregations[*].max",
        kind: Kind::Number,
        replaces: &["max_expr"],
    },
    field("compute.aggregations[*].warning", Kind::Threshold),
    field("compute.aggregations[*].critical", Kind::Threshold),
];

/// Fields of a metric or an aggregation that have a `--<field>-<suffix>` shortcut.
pub const ELEMENT_SHORTCUTS: &[&str] =
    &["warning", "critical", "value", "uom", "name", "min", "max"];

/// Returns the overridable fields whose path starts with `prefix`, such as
/// `compute.metrics[*].` or `output.`, in the order of the allowlist.
pub fn overridable_fields(prefix: &str) -> impl Iterator<Item = &'static str> + '_ {
    ALLOWLIST
        .iter()
        .filter_map(move |entry| entry.path.strip_prefix(prefix))
}

/// Returns the overridable paths, one per line, for the help and the error messages.
pub fn overridable_paths() -> String {
    ALLOWLIST
        .iter()
        .map(|entry| format!("    {}", entry.path))
        .collect::<Vec<_>>()
        .join("\n")
}

/// One field of a path, with the identifier of the element when it holds an array.
#[derive(Debug, Clone, PartialEq)]
struct Segment {
    name: String,
    key: Option<String>,
}

/// A path of the collection, such as `collect.snmp[storage].oid`.
#[derive(Debug, Clone, PartialEq)]
struct Path(Vec<Segment>);

impl fmt::Display for Path {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        for (i, segment) in self.0.iter().enumerate() {
            if i > 0 {
                f.write_str(".")?;
            }
            f.write_str(&segment.name)?;
            if let Some(key) = &segment.key {
                write!(f, "[{key}]")?;
            }
        }
        Ok(())
    }
}

impl Path {
    /// Parses a path such as `compute.metrics[storage.usage.bytes].uom`.
    fn parse(path: &str) -> std::result::Result<Path, String> {
        let mut segments = Vec::new();
        let mut rest = path;
        loop {
            let end = rest.find(['.', '[']).unwrap_or(rest.len());
            let name = &rest[..end];
            if name.is_empty()
                || !name
                    .chars()
                    .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-')
            {
                return Err(format!(
                    "'{path}' is not a valid path, such as 'output.ok' or 'collect.snmp[<name>].oid'"
                ));
            }
            rest = &rest[end..];
            let key = match rest.strip_prefix('[') {
                Some(after) => {
                    let close = after.find(']').ok_or_else(|| {
                        format!("'{path}' is not a valid path: missing closing bracket")
                    })?;
                    if close == 0 {
                        return Err(format!(
                            "'{path}' is not a valid path: empty identifier between brackets"
                        ));
                    }
                    let key = after[..close].to_string();
                    rest = &after[close + 1..];
                    Some(key)
                }
                None => None,
            };
            segments.push(Segment {
                name: name.to_string(),
                key,
            });
            if rest.is_empty() {
                return Ok(Path(segments));
            }
            rest = rest.strip_prefix('.').ok_or_else(|| {
                format!("'{path}' is not a valid path: expected a dot after a closing bracket")
            })?;
        }
    }

    /// Returns the allowlist entry this path is an instance of.
    fn overridable(&self) -> Option<&'static Overridable> {
        ALLOWLIST.iter().find(|entry| {
            Path::parse(entry.path).is_ok_and(|pattern| {
                pattern.0.len() == self.0.len()
                    && pattern
                        .0
                        .iter()
                        .zip(&self.0)
                        .all(|(p, s)| p.name == s.name && p.key.is_some() == s.key.is_some())
            })
        })
    }
}

/// A value to write at a path of the collection, built from the command line.
#[derive(Debug)]
pub struct Override {
    /// Command-line argument the override comes from, named by the error messages.
    origin: String,
    /// Candidate paths: together, they must designate exactly one field of the
    /// collection.
    paths: Vec<Path>,
    /// Fields removed next to the overridden one.
    replaces: &'static [&'static str],
    /// Type of the field, telling a renaming apart.
    kind: Kind,
    value: Value,
}

impl Override {
    /// Builds an override from a `--set <path>=<value>` argument.
    ///
    /// Returns `None` when the value is empty, so that an empty macro leaves the
    /// collection unchanged.
    ///
    /// # Errors
    /// Returns an error when the argument has no `=`, when the path is invalid or
    /// not overridable, or when the value does not fit the field.
    pub fn from_set(arg: &str) -> Result<Option<Override>> {
        let origin = format!("--set {arg}");
        let (path, value) = arg.split_once('=').ok_or_else(|| Error::InvalidOverride {
            arg: origin.clone(),
            reason: "expected <path>=<value>".to_string(),
        })?;
        let path = Path::parse(path).map_err(|reason| Error::InvalidOverride {
            arg: origin.clone(),
            reason,
        })?;
        Override::new(origin, vec![path], value)
    }

    /// Builds the override of a `--warning-<suffix>` or `--critical-<suffix>`
    /// argument: the threshold of the metric or aggregation identified by `suffix`.
    ///
    /// # Errors
    /// Returns an error when the threshold is invalid.
    pub fn threshold(level: &str, suffix: &str, value: &str) -> Result<Option<Override>> {
        Override::element(level, suffix, value)
    }

    /// Builds the override of a `--<field>-<id>` argument, such as `--value-<id>`,
    /// `--uom-<id>`, `--name-<id>`, `--min-<id>` or `--max-<id>`: the field `field` of the metric
    /// or aggregation whose threshold suffix is `id`.
    ///
    /// # Errors
    /// Returns an error when the field is not overridable or the value does not fit it.
    pub fn element(field: &str, id: &str, value: &str) -> Result<Option<Override>> {
        let paths = ["metrics", "aggregations"]
            .iter()
            .map(|array| {
                Path(vec![
                    Segment {
                        name: "compute".to_string(),
                        key: None,
                    },
                    Segment {
                        name: array.to_string(),
                        key: Some(id.to_string()),
                    },
                    Segment {
                        name: field.to_string(),
                        key: None,
                    },
                ])
            })
            .collect();
        Override::new(format!("--{field}-{id}"), paths, value)
    }

    /// Builds the override of an `--oid-<name>` argument: the OID of the SNMP
    /// query named `name`.
    ///
    /// # Errors
    /// Returns an error when the OID is invalid.
    pub fn oid(name: &str, value: &str) -> Result<Option<Override>> {
        let path = Path(vec![
            Segment {
                name: "collect".to_string(),
                key: None,
            },
            Segment {
                name: "snmp".to_string(),
                key: Some(name.to_string()),
            },
            Segment {
                name: "oid".to_string(),
                key: None,
            },
        ]);
        Override::new(format!("--oid-{name}"), vec![path], value)
    }

    /// Builds the override of an `--output-<field>` argument, the dashes of
    /// `field` standing for the underscores of the JSON field.
    ///
    /// # Errors
    /// Returns an error when the field is not overridable or the value does not fit it.
    pub fn output(field: &str, value: &str) -> Result<Option<Override>> {
        let path = Path(vec![
            Segment {
                name: "output".to_string(),
                key: None,
            },
            Segment {
                name: field.replace('-', "_"),
                key: None,
            },
        ]);
        Override::new(format!("--output-{field}"), vec![path], value)
    }

    /// Tells whether the override replaces an expression of the computation,
    /// whose macros are only known once the collection is loaded.
    #[must_use]
    pub fn sets_expression(&self) -> bool {
        self.kind == Kind::Expression
    }

    fn new(origin: String, paths: Vec<Path>, raw: &str) -> Result<Option<Override>> {
        let mut entry: Option<&'static Overridable> = None;
        for path in &paths {
            match path.overridable() {
                Some(found) if entry.is_none_or(|e| e.kind == found.kind) => entry = Some(found),
                _ => {
                    return Err(Error::InvalidOverride {
                        arg: origin,
                        reason: format!(
                            "{path} cannot be overridden from the command line. Overridable paths:\n{}",
                            overridable_paths()
                        ),
                    });
                }
            }
        }
        let Some(entry) = entry else {
            return Ok(None);
        };
        if raw.is_empty() {
            return Ok(None);
        }
        let value = convert(entry.kind, raw).map_err(|reason| Error::InvalidOverride {
            arg: origin.clone(),
            reason,
        })?;
        Ok(Some(Override {
            origin,
            paths,
            replaces: entry.replaces,
            kind: entry.kind,
            value,
        }))
    }
}

/// Converts the command-line string to the JSON value of a field of type `kind`.
fn convert(kind: Kind, raw: &str) -> std::result::Result<Value, String> {
    match kind {
        Kind::Text => {
            // a '|' would start the perfdata and a line break the long output,
            // letting the value forge metrics or statuses
            if raw.contains(['|', '\n', '\r']) {
                Err("the plugin output cannot contain '|' or line breaks".to_string())
            } else {
                Ok(Value::String(raw.to_string()))
            }
        }
        Kind::Bool => match raw.trim().to_lowercase().as_str() {
            "true" | "1" => Ok(Value::Bool(true)),
            "false" | "0" => Ok(Value::Bool(false)),
            _ => Err(format!("'{raw}' is not a boolean: expected true or false")),
        },
        Kind::Number => raw
            .trim()
            .parse::<f64>()
            .ok()
            .and_then(Number::from_f64)
            .map(Value::Number)
            .ok_or_else(|| format!("'{raw}' is not a number")),
        Kind::Oid => {
            let arcs: Vec<&str> = raw.strip_prefix('.').unwrap_or(raw).split('.').collect();
            if arcs
                .iter()
                .all(|arc| !arc.is_empty() && arc.chars().all(|c| c.is_ascii_digit()))
                && arcs.len() >= MIN_OID_ARCS
            {
                Ok(Value::String(raw.to_string()))
            } else {
                Err(format!(
                    "'{raw}' is not a numeric OID of at least {MIN_OID_ARCS} arcs, such as 1.3.6.1.2.1.25.2.3.1"
                ))
            }
        }
        Kind::Uom => {
            if raw
                .chars()
                .all(|c| c.is_ascii_alphabetic() || c == '%' || c == '/')
            {
                Ok(Value::String(raw.to_string()))
            } else {
                Err(format!(
                    "'{raw}' is not a valid unit: only letters, '%' and '/' are allowed"
                ))
            }
        }
        Kind::Name => {
            // the perfdata label is quoted and followed by '=': none of these, and
            // no space, so that it never needs quoting either
            if raw
                .chars()
                .all(|c| c.is_alphanumeric() || matches!(c, '.' | '_' | '-' | '/'))
            {
                Ok(Value::String(raw.to_string()))
            } else {
                Err(format!(
                    "'{raw}' is not a valid name: only letters, digits, '.', '_', '-' and '/' are allowed"
                ))
            }
        }
        Kind::Expression => {
            if raw.chars().count() > MAX_EXPRESSION_LEN {
                return Err(format!(
                    "the expression is longer than {MAX_EXPRESSION_LEN} characters"
                ));
            }
            check_expression(raw)
                .map(|()| Value::String(raw.to_string()))
                .map_err(|e| format!("'{raw}' is not a valid expression: {e}"))
        }
        Kind::Threshold => Threshold::parse(raw)
            .map(|_| Value::String(raw.to_string()))
            .map_err(|e| e.to_string()),
    }
}

/// Applies the overrides, in order, to the collection document.
///
/// Returns one line per value written, such as `output.ok = "All good"`.
///
/// # Errors
/// Returns an error when an override designates nothing in the collection (an
/// unknown SNMP query name or threshold suffix), or several elements
/// sharing the same identifier. The document is left as it was before that override.
/// A renaming is also refused when the new name is already the perfdata name of
/// another element.
pub fn apply(document: &mut Value, overrides: &[Override]) -> Result<Vec<String>> {
    let mut applied = Vec::new();
    for o in overrides {
        // written on a copy, kept only when the override designates a single field
        let mut candidate = document.clone();
        let mut written = Vec::new();
        for path in &o.paths {
            write(
                &mut candidate,
                &path.0,
                o,
                String::new(),
                None,
                &mut written,
            );
        }
        match written.as_slice() {
            [] => {
                let paths: Vec<String> = o.paths.iter().map(Path::to_string).collect();
                return Err(Error::InvalidOverride {
                    arg: o.origin.clone(),
                    reason: format!(
                        "the collection has no {} (see --list-counters)",
                        paths.join(" or ")
                    ),
                });
            }
            [single] => {
                if o.kind == Kind::Name {
                    perfdata_name_check(&candidate, o)?;
                }
                applied.push(format!("{} = {}", single.location, o.value));
            }
            several => {
                let elements: Vec<&str> = several
                    .iter()
                    .filter_map(|w| w.element.as_deref())
                    .collect();
                return Err(Error::InvalidOverride {
                    arg: o.origin.clone(),
                    reason: format!(
                        "it designates several elements ({}): the collection must give them different identifiers",
                        elements.join(", ")
                    ),
                });
            }
        }
        *document = candidate;
    }
    Ok(applied)
}

/// Returns the name of the perfdata of a metric or an aggregation: its overridden
/// name, or else its `name`.
fn perfdata_name(element: &Value) -> Option<&str> {
    element
        .get(PERFDATA_NAME_KEY)
        .or_else(|| element.get("name"))
        .and_then(Value::as_str)
}

/// Refuses the renaming by `o` when, in `candidate`, the collection once renamed,
/// its new name is also the perfdata name of another element.
fn perfdata_name_check(candidate: &Value, o: &Override) -> Result<()> {
    let new = o.value.as_str();
    let named = ["metrics", "aggregations"]
        .iter()
        .filter_map(|array| candidate.get("compute")?.get(array)?.as_array())
        .flatten()
        .filter(|element| perfdata_name(element) == new)
        .count();
    if named > 1 {
        return Err(Error::InvalidOverride {
            arg: o.origin.clone(),
            reason: format!(
                "{} is already the perfdata name of another element (see --list-counters)",
                o.value
            ),
        });
    }
    Ok(())
}

/// A field written by an override.
struct Written {
    /// Path of the field, with the identifier given on the command line.
    location: String,
    /// Array element holding the field, designated by its own name.
    element: Option<String>,
}

/// Writes the value of `o` at `path` under `node`, pushing every field written to
/// `written`. `prefix` is the location of `node`, `element` the array element it
/// belongs to.
fn write(
    node: &mut Value,
    path: &[Segment],
    o: &Override,
    prefix: String,
    element: Option<String>,
    written: &mut Vec<Written>,
) {
    let (Some((first, rest)), Some(object)) = (path.split_first(), node.as_object_mut()) else {
        return;
    };
    let location = if prefix.is_empty() {
        first.name.clone()
    } else {
        format!("{prefix}.{}", first.name)
    };
    match &first.key {
        None if rest.is_empty() => {
            // a name is the one of the perfdata, the element keeping its own
            let key = if o.kind == Kind::Name {
                PERFDATA_NAME_KEY.to_string()
            } else {
                first.name.clone()
            };
            object.insert(key, o.value.clone());
            for replaced in o.replaces {
                object.remove(*replaced);
            }
            written.push(Written { location, element });
        }
        None => {
            // created when missing, as the whole output section is optional
            let child = object
                .entry(first.name.clone())
                .or_insert_with(|| Value::Object(Map::new()));
            write(child, rest, o, location, element, written);
        }
        Some(key) => {
            let Some(Value::Array(elements)) = object.get_mut(&first.name) else {
                return;
            };
            let id = identifier_field(&first.name);
            for item in elements
                .iter_mut()
                .filter(|e| e.get(id).and_then(Value::as_str) == Some(key.as_str()))
            {
                let name = item.get("name").and_then(Value::as_str).unwrap_or(key);
                let designated = format!("{location}[{name}]");
                write(
                    item,
                    rest,
                    o,
                    format!("{location}[{key}]"),
                    Some(designated),
                    written,
                );
            }
        }
    }
}

/// Returns one warning per identifier designating several elements of the
/// collection: the overrides using it would be refused as ambiguous.
///
/// SNMP queries are identified by their `name`. Metrics and aggregations are
/// identified together by their `threshold-suffix`, since the overrides of an
/// element, such as `--warning-<suffix>`, look in both arrays.
pub fn identifier_collisions(document: &Value) -> Vec<String> {
    let groups: [(&str, &[&str]); 2] = [
        ("collect", &["snmp"]),
        ("compute", &["metrics", "aggregations"]),
    ];
    let mut warnings = Vec::new();
    for (section, arrays) in groups {
        let mut designated: BTreeMap<&str, Vec<String>> = BTreeMap::new();
        for array in arrays {
            let Some(elements) = document
                .get(section)
                .and_then(|s| s.get(array))
                .and_then(Value::as_array)
            else {
                continue;
            };
            for (index, element) in elements.iter().enumerate() {
                let location = match element.get("name").and_then(Value::as_str) {
                    Some(name) => format!("{section}.{array}[{name}]"),
                    None => format!("{section}.{array} #{index}"),
                };
                if let Some(id) = element.get(identifier_field(array)).and_then(Value::as_str) {
                    designated.entry(id).or_default().push(location.clone());
                }
            }
        }
        warnings.extend(
            designated
                .into_iter()
                .filter(|(_, locations)| locations.len() > 1)
                .map(|(id, locations)| {
                    format!(
                        "'{id}' designates several elements ({}): the command-line overrides using it will be refused. You should change one of these labels to make it unambiguous",
                        locations.join(", ")
                    )
                }),
        );
    }
    warnings
}

/// Returns the field identifying the elements of the array `array`: the `name`
/// of an SNMP query, the `threshold-suffix` of a metric or an aggregation.
fn identifier_field(array: &str) -> &'static str {
    match array {
        "metrics" | "aggregations" => "threshold-suffix",
        _ => "name",
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn collection() -> Value {
        json!({
            "format_version": 0,
            "collect": {
                "snmp": [
                    {"name": "storage", "oid": "1.3.6.1.2.1.25.2.3.1", "query": "Walk"}
                ]
            },
            "compute": {
                "metrics": [
                    {
                        "name": "storage.usage.bytes",
                        "value": "{storage.used}",
                        "max_expr": "{storage.size}",
                        "threshold-suffix": "bytes"
                    },
                    {"name": "storage.usage.percent", "value": "1", "threshold-suffix": "prct"}
                ],
                "aggregations": [
                    {"name": "uptime", "value": "1", "threshold-suffix": "seconds"}
                ]
            }
        })
    }

    fn apply_one(document: &mut Value, o: Result<Option<Override>>) -> Result<Vec<String>> {
        let o = o.unwrap().unwrap();
        apply(document, &[o])
    }

    #[test]
    fn a_path_is_split_into_fields_and_identifiers() {
        let path = Path::parse("compute.metrics[storage.usage.bytes].uom").unwrap();
        assert_eq!(path.0.len(), 3);
        assert_eq!(path.0[1].key.as_deref(), Some("storage.usage.bytes"));
        assert_eq!(path.to_string(), "compute.metrics[storage.usage.bytes].uom");
    }

    #[test]
    fn malformed_paths_are_rejected() {
        for path in [
            "",
            "output.",
            ".ok",
            "collect.snmp[storage.oid",
            "collect.snmp[].oid",
            "collect.snmp[storage]oid",
            "output ok",
        ] {
            assert!(Path::parse(path).is_err(), "{path}");
        }
    }

    #[test]
    fn an_output_message_is_set_and_the_section_created_when_missing() {
        let mut document = collection();
        let applied = apply_one(&mut document, Override::from_set("output.ok=All good")).unwrap();
        assert_eq!(document["output"]["ok"], "All good");
        assert_eq!(applied, vec![r#"output.ok = "All good""#]);
    }

    #[test]
    fn the_value_may_contain_an_equal_sign() {
        let mut document = collection();
        apply_one(&mut document, Override::from_set("output.ok=a=b")).unwrap();
        assert_eq!(document["output"]["ok"], "a=b");
    }

    #[test]
    fn output_fields_take_the_type_of_the_allowlist() {
        let mut document = collection();
        apply_one(&mut document, Override::output("detail-ok", "TRUE")).unwrap();
        apply_one(&mut document, Override::output("warning", "123")).unwrap();
        assert_eq!(document["output"]["detail_ok"], true);
        assert_eq!(document["output"]["warning"], "123");
        assert!(Override::output("detail-ok", "yes please").is_err());
    }

    #[test]
    fn output_texts_cannot_forge_perfdata_or_lines() {
        for value in ["OK | fake=1", "OK\nCRITICAL", "OK\r"] {
            assert!(Override::output("ok", value).is_err(), "{value:?}");
        }
    }

    #[test]
    fn an_snmp_query_is_found_by_its_name() {
        let mut document = collection();
        let applied = apply_one(
            &mut document,
            Override::oid("storage", ".1.3.6.1.4.1.2021.9"),
        )
        .unwrap();
        assert_eq!(document["collect"]["snmp"][0]["oid"], ".1.3.6.1.4.1.2021.9");
        assert_eq!(
            applied,
            vec![r#"collect.snmp[storage].oid = ".1.3.6.1.4.1.2021.9""#]
        );
    }

    #[test]
    fn oids_must_be_numeric_and_deep_enough() {
        assert!(Override::oid("storage", "1.3.6.1.2").unwrap().is_some());
        for oid in [
            "1.3.6.1",
            ".1.3.6.1",
            "1.3.6.1.a.1",
            "1.3..6.1.2",
            "1.3.6.1.2.",
        ] {
            assert!(Override::oid("storage", oid).is_err(), "{oid}");
        }
    }

    #[test]
    fn a_metric_is_found_by_its_threshold_suffix_and_not_by_its_name() {
        let mut document = collection();
        apply_one(
            &mut document,
            Override::from_set("compute.metrics[prct].uom=%"),
        )
        .unwrap();
        assert_eq!(document["compute"]["metrics"][1]["uom"], "%");

        for o in [
            Override::from_set("compute.metrics[storage.usage.bytes].uom=B"),
            Override::threshold("warning", "storage.usage.bytes", "10"),
        ] {
            let message = apply_one(&mut document, o).unwrap_err().to_string();
            assert!(message.contains("the collection has no"), "{message}");
        }
    }

    #[test]
    fn an_element_without_threshold_suffix_cannot_be_overridden() {
        let mut document = collection();
        document["compute"]["aggregations"][0]
            .as_object_mut()
            .unwrap()
            .remove("threshold-suffix");
        let message = apply_one(&mut document, Override::element("uom", "uptime", "s"))
            .unwrap_err()
            .to_string();
        assert!(message.contains("the collection has no"), "{message}");
    }

    #[test]
    fn overriding_a_bound_removes_the_expression_that_would_take_precedence() {
        let mut document = collection();
        apply_one(
            &mut document,
            Override::from_set("compute.metrics[bytes].max=1024"),
        )
        .unwrap();
        assert_eq!(document["compute"]["metrics"][0]["max"], 1024.0);
        assert!(document["compute"]["metrics"][0].get("max_expr").is_none());
    }

    #[test]
    fn units_cannot_break_the_perfdata() {
        assert!(Override::from_set("compute.metrics[bytes].uom=B/s").is_ok());
        for uom in ["B;1", "B'", "B s", "B|"] {
            assert!(
                Override::from_set(&format!("compute.metrics[bytes].uom={uom}")).is_err(),
                "{uom}"
            );
        }
    }

    #[test]
    fn a_threshold_reaches_a_metric_or_an_aggregation() {
        let mut document = collection();
        let applied =
            apply_one(&mut document, Override::threshold("warning", "prct", "80")).unwrap();
        assert_eq!(applied, vec![r#"compute.metrics[prct].warning = "80""#]);
        let applied = apply_one(
            &mut document,
            Override::threshold("critical", "seconds", "@0:60"),
        )
        .unwrap();
        assert_eq!(
            applied,
            vec![r#"compute.aggregations[seconds].critical = "@0:60""#]
        );
    }

    #[test]
    fn invalid_thresholds_are_rejected_when_parsing_the_command_line() {
        assert!(Override::threshold("warning", "prct", "10:5").is_err());
        assert!(Override::threshold("warning", "prct", "abc").is_err());
    }

    #[test]
    fn an_override_designating_nothing_is_an_error() {
        for o in [
            Override::threshold("warning", "unknown", "80"),
            Override::oid("unknown", "1.3.6.1.2.1"),
            Override::from_set("compute.aggregations[prct].uom=%"),
        ] {
            let err = apply_one(&mut collection(), o).unwrap_err();
            assert!(matches!(err, Error::InvalidOverride { .. }), "{err}");
        }
    }

    #[test]
    fn fields_outside_the_allowlist_cannot_be_overridden() {
        for arg in [
            "format_version=1",
            "collect.snmp[storage].name=other",
            "collect.snmp[storage].query=Get",
            "compute.metrics[bytes].threshold-suffix=other",
            "compute.metrics[bytes].prefix=other",
            "output.instance_separator=/",
            "output.ok.text=a",
        ] {
            assert!(Override::from_set(arg).is_err(), "{arg}");
        }
        assert!(Override::output("unknown-field", "a").is_err());
        assert!(Override::from_set("output.ok").is_err());
    }

    #[test]
    fn the_expressions_of_the_computation_can_be_overridden() {
        let mut document = collection();
        let overrides = [
            Override::from_set("compute.aggregations[seconds].value={uptime} / 100"),
            Override::from_set("compute.metrics[bytes].max_expr={storage.size} * 2"),
            Override::from_set("compute.metrics[prct].min_expr=Min({storage.used})"),
        ];
        let overrides: Vec<Override> = overrides.into_iter().map(|o| o.unwrap().unwrap()).collect();
        assert!(overrides.iter().all(Override::sets_expression));
        apply(&mut document, &overrides).unwrap();
        assert_eq!(
            document["compute"]["aggregations"][0]["value"],
            "{uptime} / 100"
        );
        assert_eq!(
            document["compute"]["metrics"][0]["max_expr"],
            "{storage.size} * 2"
        );
        assert_eq!(
            document["compute"]["metrics"][1]["min_expr"],
            "Min({storage.used})"
        );
        assert!(
            !Override::threshold("warning", "bytes", "1")
                .unwrap()
                .unwrap()
                .sets_expression()
        );
    }

    #[test]
    fn invalid_or_too_long_expressions_are_rejected() {
        for (expression, reason) in [
            ("Max({cpu}", "unexpected end of expression"),
            ("{cpu} ** 2", "unexpected token at position 8"),
            ("{cpu} # 2", "invalid character"),
        ] {
            let message = Override::from_set(&format!("compute.metrics[bytes].value={expression}"))
                .unwrap_err()
                .to_string();
            assert!(message.contains(reason), "{expression}: {message}");
        }
        let nested = format!("{}1{}", "(".repeat(255), ")".repeat(255));
        assert!(Override::from_set(&format!("compute.metrics[bytes].value={nested}")).is_ok());
        let message = Override::from_set(&format!("compute.metrics[bytes].value=({nested})"))
            .unwrap_err()
            .to_string();
        assert!(message.contains("longer than 512 characters"), "{message}");
    }

    #[test]
    fn an_empty_value_leaves_the_collection_unchanged() {
        assert!(Override::from_set("output.ok=").unwrap().is_none());
        assert!(
            Override::threshold("warning", "unknown", "")
                .unwrap()
                .is_none()
        );
        assert!(Override::oid("storage", "").unwrap().is_none());
        // the path is still checked
        assert!(Override::from_set("format_version=").is_err());
    }

    #[test]
    fn overrides_apply_in_order_the_last_one_wins() {
        let mut document = collection();
        let overrides: Vec<Override> = ["output.ok=first", "output.ok=second"]
            .iter()
            .map(|arg| Override::from_set(arg).unwrap().unwrap())
            .collect();
        apply(&mut document, &overrides).unwrap();
        assert_eq!(document["output"]["ok"], "second");
    }

    fn colliding_collection() -> Value {
        json!({
            "format_version": 0,
            "collect": {
                "snmp": [
                    {"name": "cpu", "oid": "1.3.6.1.2.1.25.3.3.1.2", "query": "Walk"},
                    {"name": "cpu", "oid": "1.3.6.1.4.1.2021.11", "query": "Walk"}
                ]
            },
            "compute": {
                "metrics": [
                    {"name": "core", "value": "{cpu}", "threshold-suffix": "usage"},
                    {"name": "self", "value": "{cpu}", "threshold-suffix": "self"}
                ],
                "aggregations": [
                    {"name": "average", "value": "Average({cpu})", "threshold-suffix": "usage"}
                ]
            }
        })
    }

    #[test]
    fn an_override_designating_several_elements_is_refused_and_changes_nothing() {
        let mut document = colliding_collection();
        let err = apply_one(&mut document, Override::threshold("warning", "usage", "80"))
            .unwrap_err()
            .to_string();
        assert!(
            err.contains("compute.metrics[core], compute.aggregations[average]"),
            "{err}"
        );
        assert_eq!(document, colliding_collection());

        let err = apply_one(&mut document, Override::oid("cpu", "1.3.6.1.2.1.1"))
            .unwrap_err()
            .to_string();
        assert!(err.contains("several elements"), "{err}");
        assert_eq!(document, colliding_collection());
    }

    #[test]
    fn a_suffix_equal_to_the_name_of_another_element_is_not_ambiguous() {
        let mut document = colliding_collection();
        document["compute"]["metrics"][1]["threshold-suffix"] = json!("core");
        assert_eq!(identifier_collisions(&document).len(), 2);
        apply_one(&mut document, Override::threshold("critical", "core", "90")).unwrap();
        assert_eq!(document["compute"]["metrics"][1]["critical"], "90");
        assert!(document["compute"]["metrics"][0].get("critical").is_none());
    }

    #[test]
    fn identifiers_designating_several_elements_are_reported() {
        assert_eq!(
            identifier_collisions(&colliding_collection()),
            vec![
                "'cpu' designates several elements (collect.snmp[cpu], collect.snmp[cpu]): the command-line overrides using it will be refused. You should change one of these labels to make it unambiguous",
                "'usage' designates several elements (compute.metrics[core], compute.aggregations[average]): the command-line overrides using it will be refused. You should change one of these labels to make it unambiguous",
            ]
        );
        assert!(identifier_collisions(&collection()).is_empty());
    }

    #[test]
    fn renaming_an_element_renames_its_perfdata_only() {
        let mut document = collection();
        let applied = apply_one(
            &mut document,
            Override::from_set("compute.aggregations[seconds].name=Energie"),
        )
        .unwrap();
        let aggregation = &document["compute"]["aggregations"][0];
        assert_eq!(aggregation[PERFDATA_NAME_KEY], "Energie");
        assert_eq!(aggregation["name"], "uptime");
        assert_eq!(
            applied,
            vec![r#"compute.aggregations[seconds].name = "Energie""#]
        );

        apply_one(
            &mut document,
            Override::from_set("compute.metrics[prct].name=disk.used"),
        )
        .unwrap();
        assert_eq!(
            document["compute"]["metrics"][1][PERFDATA_NAME_KEY],
            "disk.used"
        );
    }

    #[test]
    fn a_renamed_element_keeps_its_threshold_suffix_in_any_order() {
        let rename = || Override::element("name", "bytes", "used").unwrap().unwrap();
        let unit = || Override::element("uom", "bytes", "B").unwrap().unwrap();
        let threshold = || {
            Override::threshold("warning", "bytes", "10")
                .unwrap()
                .unwrap()
        };
        for overrides in [
            [rename(), unit(), threshold()],
            [unit(), threshold(), rename()],
        ] {
            let mut document = collection();
            apply(&mut document, &overrides).unwrap();
            let metric = &document["compute"]["metrics"][0];
            assert_eq!(metric["uom"], "B");
            assert_eq!(metric["warning"], "10");
            assert_eq!(metric[PERFDATA_NAME_KEY], "used");
        }
    }

    #[test]
    fn the_new_name_does_not_designate_the_element() {
        let mut document = collection();
        let overrides = [
            Override::element("name", "bytes", "used").unwrap().unwrap(),
            Override::threshold("critical", "used", "20")
                .unwrap()
                .unwrap(),
        ];
        let message = apply(&mut document, &overrides).unwrap_err().to_string();
        assert!(message.contains("the collection has no"), "{message}");
    }

    #[test]
    fn names_cannot_break_the_perfdata() {
        for name in ["", "a b", "a'b", "a=b", "a|b", "a;b", "a{b}"] {
            let o = Override::from_set(&format!("compute.metrics[bytes].name={name}"));
            if name.is_empty() {
                assert!(o.unwrap().is_none());
            } else {
                assert!(o.is_err(), "{name:?}");
            }
        }
        assert!(Override::from_set("compute.metrics[bytes].name=Énergie_2/s").is_ok());
    }

    #[test]
    fn a_perfdata_name_already_used_is_refused() {
        // the name of another element, or the new name of another element
        for overrides in [
            vec![Override::element("name", "bytes", "uptime")],
            vec![
                Override::element("name", "prct", "used"),
                Override::element("name", "bytes", "used"),
            ],
        ] {
            let overrides: Vec<Override> =
                overrides.into_iter().map(|o| o.unwrap().unwrap()).collect();
            let mut document = collection();
            let message = apply(&mut document, &overrides).unwrap_err().to_string();
            assert!(message.contains("already the perfdata name"), "{message}");
        }

        // a suffix is no perfdata name
        let mut document = collection();
        apply_one(&mut document, Override::element("name", "bytes", "prct")).unwrap();
    }

    #[test]
    fn an_element_the_collection_refers_to_can_be_renamed() {
        let mut document = collection();
        document["output"] = json!({"ok": "OK: {aggregations.uptime}s"});
        apply_one(
            &mut document,
            Override::from_set("compute.aggregations[seconds].name=Energie"),
        )
        .unwrap();
        assert_eq!(document["compute"]["aggregations"][0]["name"], "uptime");
    }

    #[test]
    fn renaming_an_element_to_its_own_name_is_accepted() {
        let mut document = collection();
        apply_one(
            &mut document,
            Override::from_set("compute.aggregations[seconds].name=uptime"),
        )
        .unwrap();
        assert_eq!(
            document["compute"]["aggregations"][0][PERFDATA_NAME_KEY],
            "uptime"
        );
    }

    #[test]
    fn the_unit_and_the_name_have_shortcuts_reaching_a_metric_or_an_aggregation() {
        let mut document = collection();
        let overrides = [
            Override::element("uom", "seconds", "kWh").unwrap().unwrap(),
            Override::element("name", "seconds", "Energie")
                .unwrap()
                .unwrap(),
            Override::element("uom", "prct", "%").unwrap().unwrap(),
        ];
        let applied = apply(&mut document, &overrides).unwrap();
        assert_eq!(document["compute"]["aggregations"][0]["uom"], "kWh");
        assert_eq!(
            document["compute"]["aggregations"][0][PERFDATA_NAME_KEY],
            "Energie"
        );
        assert_eq!(document["compute"]["metrics"][1]["uom"], "%");
        assert_eq!(
            applied[1],
            r#"compute.aggregations[seconds].name = "Energie""#
        );

        assert!(Override::element("uom", "seconds", "k Wh").is_err());
        assert!(Override::element("name", "seconds", "a b").is_err());
        assert!(Override::element("prefix", "seconds", "a").is_err());
    }

    #[test]
    fn the_expression_of_an_element_has_a_shortcut() {
        let mut document = collection();
        let applied = apply_one(
            &mut document,
            Override::element("value", "seconds", "{uptime} / 10"),
        )
        .unwrap();
        assert_eq!(
            applied,
            vec![r#"compute.aggregations[seconds].value = "{uptime} / 10""#]
        );
        assert_eq!(
            document["compute"]["aggregations"][0]["value"],
            "{uptime} / 10"
        );

        assert!(Override::element("value", "seconds", "{uptime} /").is_err());
        assert!(Override::element("value", "seconds", "").unwrap().is_none());
    }

    #[test]
    fn the_bounds_have_shortcuts_replacing_their_expressions() {
        let mut document = collection();
        let overrides = [
            Override::element("min", "bytes", "0").unwrap().unwrap(),
            Override::element("max", "bytes", "100.5").unwrap().unwrap(),
        ];
        let applied = apply(&mut document, &overrides).unwrap();
        let metric = &document["compute"]["metrics"][0];
        assert_eq!(metric["min"], 0.0);
        assert_eq!(metric["max"], 100.5);
        assert!(metric.get("max_expr").is_none());
        assert_eq!(applied[1], "compute.metrics[bytes].max = 100.5");

        assert!(Override::element("max", "bytes", "a lot").is_err());
    }
}
