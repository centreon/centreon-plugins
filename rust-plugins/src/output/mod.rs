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

//! Formatting plugin output in Nagios/Centreon-compatible format.
//!
//! Produces output like: `STATUS message | metric1=value1;warn;crit;min;max metric2=...`

use crate::{
    compute::{Parser, ast::ExprResult},
    generic::{Perfdata, Status},
    snmp::SnmpResult,
};
use log::error;
use serde::Deserialize;

/// Configurable status messages and separators for plugin output.
#[derive(Deserialize, Debug)]
pub struct Output {
    /// Message template for OK status.
    #[serde(default = "default_ok")]
    pub ok: String,
    /// If true, include affected metrics in the OK message.
    #[serde(default = "default_bool_false")]
    detail_ok: bool,
    /// Message prefix for WARNING status.
    #[serde(default = "default_warning")]
    pub warning: String,
    /// If true, include affected metrics in the WARNING message.
    #[serde(default = "default_bool_true")]
    detail_warning: bool,
    /// Message prefix for CRITICAL status.
    #[serde(default = "default_critical")]
    pub critical: String,
    /// If true, include affected metrics in the CRITICAL message.
    #[serde(default = "default_bool_true")]
    detail_critical: bool,
    /// Message prefix for UNKNOWN status.
    #[serde(default = "default_unknown")]
    pub unknown: String,
    /// If true, include affected metrics in the UNKNOWN message.
    #[serde(default = "default_bool_true")]
    detail_unknown: bool,
    /// Message used when no metric is left once the filters are applied.
    /// The status name given by `--no-data-status` is prepended to it.
    #[serde(default = "default_no_data")]
    pub no_data: String,
    /// String used to separate metric instances in the detail message.
    // Not read yet: `build_detail` currently joins with `metric_separator`
    // for both purposes. Kept as a distinct, already-deserialized config
    // field for when that's split out.
    #[serde(default = "default_instance_separator")]
    #[allow(dead_code)]
    instance_separator: String,
    /// String used to separate individual metrics in perfdata.
    #[serde(default = "default_metric_separator")]
    metric_separator: String,
}

fn default_ok() -> String {
    "OK: Everything is ok ".to_string()
}
fn default_warning() -> String {
    "WARNING: ".to_string()
}
fn default_critical() -> String {
    "CRITICAL: ".to_string()
}
fn default_unknown() -> String {
    "UNKNOWN: ".to_string()
}
fn default_no_data() -> String {
    "No data matching the filters".to_string()
}
fn default_instance_separator() -> String {
    " - ".to_string()
}
fn default_metric_separator() -> String {
    ", ".to_string()
}
fn default_bool_false() -> bool {
    false
}
fn default_bool_true() -> bool {
    true
}

impl Output {
    /// Creates an `Output` with default Nagios-compatible messages and separators.
    pub fn new() -> Output {
        Output {
            ok: default_ok(),
            detail_ok: false,
            warning: default_warning(),
            detail_warning: true,
            critical: default_critical(),
            detail_critical: true,
            unknown: default_unknown(),
            detail_unknown: true,
            no_data: default_no_data(),
            instance_separator: default_instance_separator(),
            metric_separator: default_metric_separator(),
        }
    }
}

/// Formats plugin results into Nagios-compatible output string.
pub struct OutputFormatter<'a> {
    status: Status,
    collect: &'a Vec<SnmpResult>,
    metrics: &'a Vec<Perfdata<'a>>,
    output_formatter: &'a Output,
}

impl<'a> OutputFormatter<'a> {
    /// Creates a new formatter with the given status, metrics, and output configuration.
    pub fn new(
        status: Status,
        collect: &'a Vec<SnmpResult>,
        metrics: &'a Vec<Perfdata>,
        formatter: &'a Output,
    ) -> OutputFormatter<'a> {
        OutputFormatter {
            status,
            collect,
            metrics,
            output_formatter: formatter,
        }
    }

    /// Generates the complete Nagios-compatible output string.
    fn render(&self) -> String {
        let metrics = self
            .metrics
            .iter()
            .map(|m| {
                format!(
                    "{}={}{};{};{};{};{}",
                    m.name,
                    float_string(&m.value),
                    m.uom,
                    m.warning.unwrap_or(""),
                    m.critical.unwrap_or(""),
                    match m.min {
                        Some(min) => float_string(&min),
                        None => "".to_string(),
                    },
                    match m.max {
                        Some(max) => float_string(&max),
                        None => "".to_string(),
                    }
                )
            })
            .collect::<Vec<String>>()
            .join(" ");
        let output = self.output_formatter;
        let (text, detail) = match self.status {
            Status::Ok => (&output.ok, output.detail_ok),
            Status::Warning => (&output.warning, output.detail_warning),
            Status::Critical => (&output.critical, output.detail_critical),
            Status::Unknown => (&output.unknown, output.detail_unknown),
        };
        // the message of every status is a template, with or without the details
        let text = self.interpolate(text);
        let message = if detail {
            self.build_detail(&text)
        } else {
            text
        };
        format!("{} | {}", message, metrics)
    }

    /// Replaces the macros of the message `text` by their values.
    ///
    /// The text is kept as written when it cannot be evaluated, or when a macro
    /// holds several values, such as a metric with one value per instance.
    fn interpolate(&self, text: &str) -> String {
        match Parser::new(self.collect, false).eval_str(text) {
            Ok(ExprResult::Str(message)) => message,
            Ok(ExprResult::StrVector(mut messages)) if messages.len() == 1 => messages.remove(0),
            Ok(ExprResult::Empty) => String::new(),
            Ok(other) => {
                error!(
                    "Output message '{}' evaluated to {:?}, expected a single string",
                    text, other
                );
                text.to_string()
            }
            Err(err) => {
                error!("Error evaluating output message '{}': {:?}", text, err);
                text.to_string()
            }
        }
    }

    /// Builds a detailed message string including the prefix and metrics that
    /// triggered the current status.
    fn build_detail(&self, prefix: &str) -> String {
        let mut v = Vec::new();
        for m in self.metrics.iter() {
            if let Some(status) = m.status
                && status.is_worse_than(self.status)
            {
                v.push(std::format!(
                    "{} is {}{}",
                    m.name,
                    float_string(&m.value),
                    m.uom
                ));
            }
        }
        std::format!(
            "{}{}",
            prefix,
            v.join::<&str>(&self.output_formatter.metric_separator)
        )
    }
}

impl<'a> std::fmt::Display for OutputFormatter<'a> {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}", self.render())
    }
}

/// Converts a floating point number to a string with two decimal places,
/// removing trailing zeros and the decimal point if necessary.
/// This is useful for formatting metrics in a more human-readable way.
///
/// For example:
/// ```
/// let val = 40.009;
/// let formatted = float_string(&val);
/// // assert_eq!(formatted, "40.01");
/// let val = 40.0;
/// let formatted = float_string(&val);
/// // assert_eq!(formatted, "40");
/// ```
pub fn float_string(val: &f64) -> String {
    let mut s = format!("{:.2}", val);
    while s.ends_with('0') {
        s.pop();
    }
    if s.ends_with('.') {
        s.pop();
    }
    s
}

#[cfg(test)]
mod test {
    use super::{Output, OutputFormatter};
    use crate::{
        compute::ast::ExprResult,
        generic::{Perfdata, Status},
        snmp::SnmpResult,
    };
    use std::collections::HashMap;

    fn collect() -> Vec<SnmpResult> {
        let mut items = HashMap::new();
        items.insert("aggregations.avg".to_string(), ExprResult::Number(26.0));
        items.insert(
            "metrics.core".to_string(),
            ExprResult::Vector(vec![2.0, 50.0]),
        );
        vec![SnmpResult::new(items)]
    }

    fn metrics() -> Vec<Perfdata<'static>> {
        [
            ("0#core", 2.0, Status::Ok),
            ("1#core", 50.0, Status::Warning),
        ]
        .into_iter()
        .map(|(name, value, status)| Perfdata {
            name: name.to_string(),
            value,
            uom: "%",
            min: None,
            max: None,
            warning: Some("40"),
            critical: None,
            status: Some(status),
        })
        .collect()
    }

    fn render(status: Status, output: &Output) -> String {
        let collect = collect();
        let metrics = metrics();
        OutputFormatter::new(status, &collect, &metrics, output).to_string()
    }

    #[test]
    fn the_message_of_every_status_is_a_template() {
        let mut output = Output::new();
        output.ok = "OK: average {aggregations.avg}%".to_string();
        output.warning = "WARNING: average {aggregations.avg}%, ".to_string();
        output.critical = "CRITICAL: average {aggregations.avg}%".to_string();
        output.detail_critical = false;
        let perfdata = "| 0#core=2%;40;;; 1#core=50%;40;;;";
        assert_eq!(
            render(Status::Ok, &output),
            format!("OK: average 26% {perfdata}")
        );
        assert_eq!(
            render(Status::Warning, &output),
            format!("WARNING: average 26%, 1#core is 50% {perfdata}")
        );
        assert_eq!(
            render(Status::Critical, &output),
            format!("CRITICAL: average 26% {perfdata}")
        );

        output.ok = "OK: average {aggregations.avg}% - ".to_string();
        output.detail_ok = true;
        assert_eq!(
            render(Status::Ok, &output),
            format!("OK: average 26% - 0#core is 2%, 1#core is 50% {perfdata}")
        );
    }

    #[test]
    fn a_message_that_cannot_be_evaluated_is_kept_as_written() {
        let mut output = Output::new();
        // one value per instance
        output.critical = "CRITICAL: {metrics.core}".to_string();
        output.detail_critical = false;
        assert!(render(Status::Critical, &output).starts_with("CRITICAL: {metrics.core} |"));
    }

    #[test]
    fn test_float_string() {
        use super::float_string;

        let f = f64::default();
        assert_eq!(float_string(&40.0), "40");
        assert_eq!(float_string(&40.00), "40");
        assert_eq!(float_string(&40.001), "40");
        assert_eq!(float_string(&40.009), "40.01");

        assert_eq!(float_string(&40.01), "40.01");
        assert_eq!(float_string(&40.104), "40.1");

        assert_eq!(float_string(&f), "0");
        assert_eq!(float_string(&9999999.999), "10000000");
    }
}
