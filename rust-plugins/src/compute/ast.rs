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

//! Abstract syntax tree and expression evaluation.

use crate::{cache::Counters, snmp::SnmpResult};
use log::{info, trace, warn};
use std::str;

/// An expression node in the AST.
#[derive(Debug)]
pub enum Expr<'input> {
    /// A variable identifier (e.g., parsed from `{varname}`).
    Id(&'input [u8]),
    /// A numeric constant.
    Number(f64),
    /// Addition of two expressions.
    OpPlus(Box<Expr<'input>>, Box<Expr<'input>>),
    /// Subtraction of two expressions.
    OpMinus(Box<Expr<'input>>, Box<Expr<'input>>),
    /// Multiplication of two expressions.
    OpStar(Box<Expr<'input>>, Box<Expr<'input>>),
    /// Division of two expressions.
    OpSlash(Box<Expr<'input>>, Box<Expr<'input>>),
    /// A function call (e.g., `Average()`, `Min()`, `Max()`).
    Fn(Func, Box<Expr<'input>>),
}

/// Aggregation functions for collapsing vectors to scalars.
/// The names of the functions an expression can call, as written in a collection.
pub const FUNCTIONS: [&str; 5] = ["Average", "Delta", "Max", "Min", "Rate"];

/// Where `Delta()` and `Rate()` find the previous execution.
#[derive(Debug, Clone, Copy)]
pub enum CounterSource<'a> {
    /// No cache: these functions cannot be computed.
    Unavailable,
    /// `--check-format`: no cache is read, the functions evaluate their
    /// argument so that the rest of the expression can be checked.
    DryRun,
    /// The previous execution, read from the cache.
    Cache(&'a Counters),
}

#[derive(Debug)]
pub enum Func {
    /// Compute the arithmetic mean, skipping NaN values.
    Average,
    /// Compute the minimum value.
    Min,
    /// Compute the maximum value.
    Max,
    /// Compute the difference with the previous execution, per instance.
    Delta,
    /// Compute the difference with the previous execution per second, per instance.
    Rate,
}

/// Result of evaluating an expression: either a numeric value/vector or a string.
#[derive(Debug, PartialEq)]
pub enum ExprResult {
    /// A vector of floating-point values.
    Vector(Vec<f64>),
    /// A single floating-point scalar.
    Number(f64),
    /// A vector of strings.
    StrVector(Vec<String>),
    /// A single string.
    Str(String),
    /// No value (used as a sentinel during expression building).
    Empty,
}

impl std::ops::Add for ExprResult {
    type Output = Result<ExprResult, String>;

    fn add(self, other: Self) -> Self::Output {
        match (self, other) {
            (ExprResult::Number(a), ExprResult::Number(b)) => Ok(ExprResult::Number(a + b)),
            (ExprResult::Vector(a), ExprResult::Vector(b)) => {
                let len_a = a.len();
                let len_b = b.len();
                if len_a == len_b {
                    let mut result = Vec::with_capacity(len_a);
                    for i in 0..len_a {
                        result.push(a[i] + b[i]);
                    }
                    Ok(ExprResult::Vector(result))
                } else {
                    warn!(
                        "Trying to add to arrays of different lengths: {} and {}",
                        len_a, len_b
                    );
                    if len_a > len_b {
                        let mut result = a;
                        for (idx, value) in b.iter().enumerate() {
                            result[idx] += value;
                        }
                        Ok(ExprResult::Vector(result))
                    } else {
                        let mut result = b;
                        for (idx, value) in a.iter().enumerate() {
                            result[idx] += value;
                        }
                        Ok(ExprResult::Vector(result))
                    }
                }
            }
            (ExprResult::Number(a), ExprResult::Vector(b)) => {
                let mut result = b;
                for value in result.iter_mut() {
                    *value += a;
                }
                Ok(ExprResult::Vector(result))
            }
            (ExprResult::Vector(a), ExprResult::Number(b)) => {
                let mut result = a;
                for value in result.iter_mut() {
                    *value += b;
                }
                Ok(ExprResult::Vector(result))
            }
            _ => {
                Err("Cannot add these expression results: expected numbers or vectors".to_string())
            }
        }
    }
}

impl std::ops::Sub for ExprResult {
    type Output = Result<ExprResult, String>;

    fn sub(self, other: Self) -> Self::Output {
        match (self, other) {
            (ExprResult::Number(a), ExprResult::Number(b)) => Ok(ExprResult::Number(a - b)),
            (ExprResult::Vector(a), ExprResult::Vector(b)) => {
                let len_a = a.len();
                let len_b = b.len();
                if len_a == len_b {
                    let mut result = Vec::with_capacity(len_a);
                    for i in 0..len_a {
                        result.push(a[i] - b[i]);
                    }
                    Ok(ExprResult::Vector(result))
                } else {
                    warn!(
                        "Trying to subtract arrays of different lengths: {} and {}",
                        len_a, len_b
                    );
                    if len_a > len_b {
                        let mut result = a;
                        for (idx, value) in b.iter().enumerate() {
                            result[idx] -= value;
                        }
                        Ok(ExprResult::Vector(result))
                    } else {
                        let mut result = b;
                        for (idx, value) in result.iter_mut().enumerate() {
                            if idx < a.len() {
                                *value = a[idx] - *value;
                            } else {
                                *value = -*value;
                            }
                        }
                        Ok(ExprResult::Vector(result))
                    }
                }
            }
            (ExprResult::Number(a), ExprResult::Vector(b)) => {
                let mut result = vec![0_f64; b.len()];
                for (idx, value) in result.iter_mut().enumerate() {
                    *value = a - b[idx];
                }
                Ok(ExprResult::Vector(result))
            }
            (ExprResult::Vector(a), ExprResult::Number(b)) => {
                let mut result = a;
                for value in result.iter_mut() {
                    *value -= b;
                }
                Ok(ExprResult::Vector(result))
            }
            _ => Err(
                "Cannot subtract these expression results: expected numbers or vectors".to_string(),
            ),
        }
    }
}

impl std::ops::Mul for ExprResult {
    type Output = Result<ExprResult, String>;

    fn mul(self, other: Self) -> Self::Output {
        match (self, other) {
            (ExprResult::Number(a), ExprResult::Number(b)) => Ok(ExprResult::Number(a * b)),
            (ExprResult::Vector(a), ExprResult::Vector(b)) => {
                let len_a = a.len();
                let len_b = b.len();
                if len_a == len_b {
                    let mut result = Vec::with_capacity(len_a);
                    for i in 0..len_a {
                        result.push(a[i] * b[i]);
                    }
                    Ok(ExprResult::Vector(result))
                } else {
                    warn!(
                        "Trying to multiply arrays of different lengths: {} and {}",
                        len_a, len_b
                    );
                    if len_a > len_b {
                        let mut result = a;
                        for (idx, value) in b.iter().enumerate() {
                            result[idx] *= value;
                        }
                        Ok(ExprResult::Vector(result))
                    } else {
                        let mut result = b;
                        for (idx, value) in a.iter().enumerate() {
                            result[idx] *= value;
                        }
                        Ok(ExprResult::Vector(result))
                    }
                }
            }
            (ExprResult::Number(a), ExprResult::Vector(b)) => {
                let mut result = b.clone();
                for value in result.iter_mut() {
                    *value *= a;
                }
                Ok(ExprResult::Vector(result))
            }
            (ExprResult::Vector(a), ExprResult::Number(b)) => {
                let mut result = a.clone();
                for value in result.iter_mut() {
                    *value *= b;
                }
                Ok(ExprResult::Vector(result))
            }
            _ => Err(
                "Cannot multiply these expression results: expected numbers or vectors".to_string(),
            ),
        }
    }
}

impl std::ops::Div for ExprResult {
    type Output = Result<ExprResult, String>;

    fn div(self, other: Self) -> Self::Output {
        match (self, other) {
            (ExprResult::Number(a), ExprResult::Number(b)) => Ok(ExprResult::Number(a / b)),
            (ExprResult::Vector(a), ExprResult::Vector(b)) => {
                let len_a = a.len();
                let len_b = b.len();
                if len_a == len_b {
                    let mut result = Vec::with_capacity(len_a);
                    for i in 0..len_a {
                        result.push(a[i] / b[i]);
                    }
                    Ok(ExprResult::Vector(result))
                } else {
                    warn!(
                        "Trying to divide arrays of different lengths: {} and {}",
                        len_a, len_b
                    );
                    if len_a > len_b {
                        let mut result = a;
                        for (idx, value) in b.iter().enumerate() {
                            result[idx] /= value;
                        }
                        Ok(ExprResult::Vector(result))
                    } else {
                        let mut result = b;
                        for (idx, value) in result.iter_mut().enumerate() {
                            if idx < a.len() {
                                *value = a[idx] / *value;
                            } else {
                                *value = 1_f64 / *value;
                            }
                        }
                        Ok(ExprResult::Vector(result))
                    }
                }
            }
            (ExprResult::Number(a), ExprResult::Vector(b)) => {
                let mut result = vec![0_f64; b.len()];
                for (idx, value) in result.iter_mut().enumerate() {
                    *value = a / b[idx];
                }
                Ok(ExprResult::Vector(result))
            }
            (ExprResult::Vector(a), ExprResult::Number(b)) => {
                let mut result = a;
                for value in result.iter_mut() {
                    *value /= b;
                }
                Ok(ExprResult::Vector(result))
            }
            _ => Err(
                "Cannot divide these expression results: expected numbers or vectors".to_string(),
            ),
        }
    }
}

impl ExprResult {
    /// Concatenates `other` into `self` for string interpolation.
    ///
    /// When `self` is a string vector and `other` is a numeric vector, converts
    /// the numbers to strings before concatenation, padding to match lengths
    /// where necessary.
    pub fn join(&mut self, other: &ExprResult) -> Result<(), String> {
        trace!("[join] self: {:?} - other: {:?}", self, other);
        match self {
            ExprResult::Empty => match other {
                ExprResult::StrVector(vv) => {
                    *self = ExprResult::StrVector(vv.clone());
                }
                ExprResult::Str(s) => {
                    *self = ExprResult::Str(s.clone());
                }
                ExprResult::Vector(vv) => {
                    *self =
                        ExprResult::StrVector(vv.iter().map(crate::output::float_string).collect());
                }
                _ => return Err("Unable to join objects others than strings".to_string()),
            },
            ExprResult::StrVector(v) => match other {
                ExprResult::StrVector(vv) => {
                    if v.len() != vv.len() {
                        warn!(
                            "Trying to join arrays of different lengths: {} and {}",
                            v.len(),
                            vv.len()
                        );
                        if v.len() < vv.len() {
                            v.resize(vv.len(), "".to_string());
                        }
                    }
                    for (key, value) in v.iter_mut().enumerate() {
                        value.push_str(vv.get(key).unwrap_or(&"".to_string()));
                    }
                }
                ExprResult::Vector(vv) => {
                    if v.len() != vv.len() {
                        warn!(
                            "Trying to join arrays of different lengths: {} and {}",
                            v.len(),
                            vv.len()
                        );
                        if v.len() < vv.len() {
                            v.resize(vv.len(), "".to_string());
                        }
                    }
                    for (key, value) in v.iter_mut().enumerate() {
                        if let Some(val) = vv.get(key) {
                            value.push_str(&val.to_string());
                        }
                    }
                }
                ExprResult::Str(s) => {
                    *v = v.iter().map(|a| format!("{}{}", a, s)).collect();
                }
                _ => return Err("Unable to join objects others than strings".to_string()),
            },
            ExprResult::Str(s) => match other {
                ExprResult::StrVector(vv) => {
                    *self =
                        ExprResult::StrVector(vv.iter().map(|a| format!("{}{}", s, a)).collect());
                }
                ExprResult::Vector(vv) => {
                    *self =
                        ExprResult::StrVector(vv.iter().map(|a| format!("{}{}", s, a)).collect());
                }
                ExprResult::Str(ss) => {
                    *s = format!("{}{}", s, ss);
                }
                ExprResult::Number(n) => {
                    trace!("[join] n: {:?}", n);
                    *s = format!("{}{}", s, crate::output::float_string(n));
                }
                _ => return Err("Unable to join objects others than strings".to_string()),
            },
            _ => {
                return Err("Unable to join objects that are not strings".to_string());
            }
        }
        Ok(())
    }

    pub fn values(&self) -> Vec<String> {
        match self {
            ExprResult::Vector(v) => v.iter().map(ToString::to_string).collect(),
            ExprResult::Number(v) => vec![v.to_string()],
            ExprResult::Str(v) => vec![v.clone()],
            ExprResult::StrVector(v) => v.clone(),
            ExprResult::Empty => Vec::new(),
        }
    }
}

impl<'input> Expr<'input> {
    /// Check that all macros exist in the collected results
    pub fn validate_macros(&self, collect: &Vec<SnmpResult>) -> Result<(), String> {
        match self {
            Expr::Id(key) => {
                let k = str::from_utf8(key)
                    .map_err(|_| "Error reading a macro : invalid utf8 string")?;
                for result in collect {
                    if result.items.contains_key(k) {
                        return Ok(());
                    }
                }
                Err(format!("Undefined macro in expression: {{{}}}", k))
            }
            Expr::Number(_) => Ok(()),
            Expr::OpPlus(left, right)
            | Expr::OpMinus(left, right)
            | Expr::OpStar(left, right)
            | Expr::OpSlash(left, right) => {
                left.validate_macros(collect)?;
                right.validate_macros(collect)?;
                Ok(())
            }
            Expr::Fn(_, expr) => expr.validate_macros(collect),
        }
    }

    /// Adds to `calls` each identifier this expression passes to `Delta()` or
    /// `Rate()`, with the name of the function.
    pub fn counter_calls(&self, calls: &mut Vec<(&'static str, String)>) {
        match self {
            Expr::Fn(func @ (Func::Delta | Func::Rate), arg) => {
                if let Expr::Id(key) = arg.as_ref() {
                    let name = if matches!(func, Func::Delta) {
                        "Delta"
                    } else {
                        "Rate"
                    };
                    calls.push((name, String::from_utf8_lossy(key).into_owned()));
                }
            }
            Expr::Fn(_, arg) => arg.counter_calls(calls),
            Expr::OpPlus(left, right)
            | Expr::OpMinus(left, right)
            | Expr::OpStar(left, right)
            | Expr::OpSlash(left, right) => {
                left.counter_calls(calls);
                right.counter_calls(calls);
            }
            Expr::Id(_) | Expr::Number(_) => {}
        }
    }

    /// Recursively evaluates this expression against the collected SNMP results,
    /// without the previous execution: `Delta()` and `Rate()` fail.
    #[cfg(test)]
    pub fn eval(&self, collect: &Vec<SnmpResult>) -> Result<ExprResult, String> {
        self.eval_with(collect, CounterSource::Unavailable)
    }

    /// Recursively evaluates this expression against the collected SNMP results.
    ///
    /// Resolves identifiers by searching through the `collect` vector, applies
    /// operators element-wise for vectors, and evaluates functions, taking the
    /// previous execution needed by `Delta()` and `Rate()` from `counters`.
    pub fn eval_with(
        &self,
        collect: &Vec<SnmpResult>,
        counters: CounterSource,
    ) -> Result<ExprResult, String> {
        match self {
            Expr::Number(n) => Ok(ExprResult::Number(*n)),
            Expr::Id(key) => {
                let k = str::from_utf8(key)
                    .map_err(|_| "Error while eval() an expression : invalid utf8 string")?;
                for result in collect {
                    match result.items.get(k) {
                        Some(item) => match item {
                            ExprResult::Vector(n) => {
                                if n.len() == 1 {
                                    info!("ID '{}' has value {}", k, n[0]);
                                    return Ok(ExprResult::Number(n[0]));
                                } else {
                                    info!("ID '{}' has value {:?}", k, n);
                                    return Ok(ExprResult::Vector(n.clone()));
                                }
                            }
                            _ => {
                                return Err(format!(
                                    "Macro '{{{}}}' does not hold a numeric value",
                                    k
                                ));
                            }
                        },
                        None => continue,
                    }
                }
                Ok(ExprResult::Number(0.0))
            }
            Expr::OpPlus(left, right) => {
                left.eval_with(collect, counters)? + right.eval_with(collect, counters)?
            }
            Expr::OpMinus(left, right) => {
                left.eval_with(collect, counters)? - right.eval_with(collect, counters)?
            }
            Expr::OpStar(left, right) => {
                left.eval_with(collect, counters)? * right.eval_with(collect, counters)?
            }
            Expr::OpSlash(left, right) => {
                left.eval_with(collect, counters)? / right.eval_with(collect, counters)?
            }
            Expr::Fn(func @ (Func::Delta | Func::Rate), expr) => {
                eval_counter(func, expr, collect, counters)
            }
            Expr::Fn(func, expr) => {
                let v = expr.eval_with(collect, counters)?;
                match func {
                    Func::Average => match v {
                        ExprResult::Number(n) => Ok(ExprResult::Number(n)),
                        ExprResult::Vector(v) => {
                            let mut sum = 0.0;
                            let mut count = 0;
                            for value in v {
                                if !value.is_nan() {
                                    sum += value;
                                    count += 1;
                                }
                            }
                            if count > 0 {
                                Ok(ExprResult::Number(sum / count as f64))
                            } else {
                                Ok(ExprResult::Number(f64::NAN))
                            }
                        }
                        _ => Err("Average() requires a number or a vector".to_string()),
                    },
                    Func::Min => match v {
                        ExprResult::Number(n) => Ok(ExprResult::Number(n)),
                        ExprResult::Vector(v) => {
                            let min = v.iter().cloned().fold(f64::INFINITY, f64::min);
                            Ok(ExprResult::Number(min))
                        }
                        _ => Err("Min() requires a number or a vector".to_string()),
                    },
                    Func::Max => match v {
                        ExprResult::Number(n) => Ok(ExprResult::Number(n)),
                        ExprResult::Vector(v) => {
                            let max = v.iter().cloned().fold(f64::NEG_INFINITY, f64::max);
                            Ok(ExprResult::Number(max))
                        }
                        _ => Err("Max() requires a number or a vector".to_string()),
                    },
                    Func::Delta | Func::Rate => Err(format!("{:?}() is evaluated apart", func)),
                }
            }
        }
    }

    /// Returns the byte representation of an identifier expression, or a default error message.
    #[allow(dead_code)]
    pub fn eval_as_str(&self) -> &[u8] {
        if let Expr::Id(id) = self {
            id
        } else {
            b"Bad value"
        }
    }
}

/// Evaluates `Delta({id})` or `Rate({id})`: for each instance of `id`, the
/// difference with the previous execution (per second for `Rate`), or NaN when
/// the instance has no previous value yet. A single instance gives a number,
/// as a plain identifier does.
fn eval_counter(
    func: &Func,
    arg: &Expr,
    collect: &Vec<SnmpResult>,
    counters: CounterSource,
) -> Result<ExprResult, String> {
    let name = if matches!(func, Func::Delta) {
        "Delta"
    } else {
        "Rate"
    };
    let Expr::Id(key) = arg else {
        return Err(format!("{}() requires an identifier such as {{x}}", name));
    };
    let counters = match counters {
        CounterSource::DryRun => return arg.eval_with(collect, counters),
        CounterSource::Unavailable => {
            return Err(format!("{}() cannot be computed without a cache", name));
        }
        CounterSource::Cache(counters) => counters,
    };
    let key = str::from_utf8(key).map_err(|_| "Error reading a macro : invalid utf8 string")?;
    let samples = match collect.iter().find_map(|result| result.samples.get(key)) {
        Some(samples) => samples,
        None if collect.iter().any(|result| result.items.contains_key(key)) => {
            return Err(format!(
                "{}() requires a numeric value collected from the device: {{{}}} is not one",
                name, key
            ));
        }
        // nothing collected for this identifier: no instance to report
        None => return Ok(ExprResult::Vector(Vec::new())),
    };
    let mut values = counters.deltas(key, samples);
    if matches!(func, Func::Rate) {
        let elapsed = counters.elapsed() as f64;
        values.iter_mut().for_each(|value| *value /= elapsed);
    }
    info!("{}({{{}}}) has value {:?}", name, key, values);
    match values.as_slice() {
        [value] => Ok(ExprResult::Number(*value)),
        _ => Ok(ExprResult::Vector(values)),
    }
}
