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

//! SNMP protocol communication using get/walk operations, with SNMP v1, v2c or v3.
//!
//! Gets use a Get request on the exact OIDs, whatever the version. Walks use GetBulk requests
//! with SNMP v2c and v3. SNMP v1 has none: walks use GetNext requests, and an agent tells a
//! missing OID, or the end of its MIB, with the noSuchName error.
//!
//! Provides functions to query SNMP agents via UDP, parse responses,
//! and store results as vectors or scalars for metric computation.
//! A [`Session`] carries the credentials, and for SNMPv3 the engine discovered on the first
//! request, see [`usm`].
//!
//! Single values (`snmp_get`) are read with a Get request, so that each OID is
//! read exactly as given.
//! Walks (`snmp_bulk_walk`, `snmp_bulk_walk_with_labels`) issue repeated
//! GetBulk requests until the response leaves the requested subtree or the
//! agent signals `EndOfMibView`. All standard SNMP value types (INTEGER,
//! OCTET STRING, OBJECT IDENTIFIER, IpAddress, Counter32/64, Gauge32/Unsigned32,
//! TimeTicks, Opaque) are decoded; see `value_from_varbind`.

extern crate log;
extern crate rasn;
extern crate rasn_smi;
extern crate rasn_snmp;

pub mod usm;

use crate::{
    Error::InvalidOidParser,
    compute::ast::ExprResult,
    generic::error::{
        Error::{EmptyResponse, InvalidSnmpValue, NoSuchName, SnmpErrorStatus},
        Result,
    },
};
use log::warn;
use rasn::types::ObjectIdentifier;
use rasn_smi::v2::{ApplicationSyntax, ObjectSyntax, SimpleSyntax};
use rasn_snmp::{
    v2::{
        BulkPdu, GetBulkRequest, GetNextRequest, GetRequest, Pdu, Pdus, Report, Response, VarBind,
        VarBindValue,
    },
    v2c::Message,
    v3::VarBindValue::EndOfMibView,
};
use std::{collections::HashMap, convert::TryInto};

/// Largest UDP payload: an SNMP message must fit in one datagram.
const UDP_BUFFER_SIZE: usize = 65_535;

/// How long to wait for the agent to answer a request.
const REQUEST_TIMEOUT: std::time::Duration = std::time::Duration::from_millis(1000);

/// Max-repetitions of the GetBulk requests of a walk.
const WALK_MAX_REPETITIONS: u32 = 10;

/// Error status of an agent that does not hold an OID (RFC 1157 §4.1.2), or for SNMP v1 that
/// reached the end of its MIB with a GetNext request.
const NO_SUCH_NAME: u32 = 2;

/// The SNMP version and its credentials. No `Debug`: the community is a credential.
enum Protocol {
    V1 { community: String },
    V2c { community: String },
    V3(Box<usm::V3Session>),
}

/// How the messages reach the agent and come back.
pub(crate) trait Transport {
    /// Sends a datagram to the agent, which then has [`REQUEST_TIMEOUT`] to answer.
    fn send(&mut self, payload: &[u8]) -> Result<()>;

    /// The next datagram from the agent, or the receive error once the time to answer is over:
    /// the caller tells what a timeout means for its SNMP version.
    fn receive(&mut self) -> std::io::Result<Vec<u8>>;
}

/// The agent to query and how to talk to it. With SNMPv3, the engine discovered on the first
/// request is reused by the next ones.
///
/// The requests of one walk or one get share a socket, opened on the first one: see
/// [`Session::on_one_socket`].
pub struct Session {
    target: String,
    protocol: Protocol,
    transport: Option<Box<dyn Transport>>,
    request_id: i32,
}

impl Session {
    /// A session with an SNMP v1 agent.
    pub fn v1(target: &str, community: &str) -> Session {
        Session {
            target: target.to_string(),
            protocol: Protocol::V1 {
                community: community.to_string(),
            },
            transport: None,
            request_id: 0,
        }
    }

    /// A session with an SNMPv2c agent.
    pub fn v2c(target: &str, community: &str) -> Session {
        Session {
            target: target.to_string(),
            protocol: Protocol::V2c {
                community: community.to_string(),
            },
            transport: None,
            request_id: 0,
        }
    }

    /// A session with an SNMPv3 agent.
    pub fn v3(target: &str, user: usm::UsmUser) -> Session {
        Session {
            target: target.to_string(),
            protocol: Protocol::V3(Box::new(usm::V3Session::new(user))),
            transport: None,
            request_id: 0,
        }
    }

    /// Runs `operation`, one walk or one get, with its own socket, closed when it returns.
    fn on_one_socket<T>(&mut self, operation: impl FnOnce(&mut Session) -> Result<T>) -> Result<T> {
        self.transport = None;
        let result = operation(self);
        self.transport = None;
        result
    }

    /// Sends a request PDU and returns the PDU of the response.
    fn request(&mut self, mut pdu: Pdus) -> Result<Pdus> {
        let version = if self.is_v1() { 0 } else { 1 };
        let transport = match self.transport.take() {
            Some(transport) => transport,
            None => open_transport(&self.target)?,
        };
        let transport = self.transport.insert(transport).as_mut();
        match &mut self.protocol {
            Protocol::V1 { community } | Protocol::V2c { community } => {
                // request-id is between 0 and 2^31-1, like msgID (RFC 3412 §6)
                self.request_id = self.request_id.checked_add(1).unwrap_or(1);
                set_request_id(&mut pdu, self.request_id);
                let message = Message {
                    version: version.into(),
                    community: community.as_bytes().into(),
                    data: pdu,
                };
                community_request(transport, &self.target, &message, self.request_id)
            }
            Protocol::V3(session) => session.request(pdu, transport, &self.target),
        }
    }

    fn is_v1(&self) -> bool {
        matches!(self.protocol, Protocol::V1 { .. })
    }

    /// Requests the OIDs that follow `oid`, for a walk: a GetBulk request, or a GetNext request
    /// with SNMP v1.
    ///
    /// # Returns
    /// The response, or `None` when an SNMP v1 agent tells it reached the end of its MIB.
    fn walk_request(&mut self, oid: &[u32]) -> Result<Option<Pdus>> {
        let variable_bindings = vec![VarBind {
            name: ObjectIdentifier::new_unchecked(oid.to_vec().into()),
            value: VarBindValue::Unspecified,
        }];
        if !self.is_v1() {
            return self
                .request(Pdus::GetBulkRequest(GetBulkRequest(BulkPdu {
                    request_id: 1,
                    non_repeaters: 0,
                    max_repetitions: WALK_MAX_REPETITIONS,
                    variable_bindings,
                })))
                .map(Some);
        }
        let response = self.request(Pdus::GetNextRequest(GetNextRequest(Pdu {
            request_id: 1,
            error_status: 0,
            error_index: 0,
            variable_bindings,
        })))?;
        match error_status(&response) {
            Some((NO_SUCH_NAME, _)) => Ok(None),
            Some((status, index)) => Err(SnmpErrorStatus {
                status: error_status_name(status),
                index,
            }),
            None => Ok(Some(response)),
        }
    }
}

/// The error status and index of a response, when the agent sent an error.
fn error_status(pdu: &Pdus) -> Option<(u32, u32)> {
    match pdu {
        Pdus::Response(response) if response.0.error_status != 0 => {
            Some((response.0.error_status, response.0.error_index))
        }
        _ => None,
    }
}

/// The name of an SNMP error status (RFC 3416 §3).
fn error_status_name(status: u32) -> String {
    match status {
        1 => "tooBig".to_string(),
        NO_SUCH_NAME => "noSuchName".to_string(),
        3 => "badValue".to_string(),
        4 => "readOnly".to_string(),
        5 => "genErr".to_string(),
        other => other.to_string(),
    }
}

/// Retrieves the values of several OIDs with an SNMP v1 Get request.
///
/// An SNMP v1 agent fails the whole request with noSuchName when it does not hold one of the
/// OIDs, a Counter64 value included: the OID is left out and the request sent again, so that it
/// is ignored as an SNMP v2c agent would by answering noSuchObject. When the agent holds none
/// of them, the request fails: there is nothing to compute.
fn snmp_v1_get(session: &mut Session, oid_list: &[&str], names: &[&str]) -> Result<SnmpResult> {
    let mut wanted = oid_list
        .iter()
        .zip(names)
        .map(|(oid, name)| Ok((oid_to_vec(oid)?, *name)))
        .collect::<Result<Vec<(Vec<u32>, &str)>>>()?;
    let mut retval = SnmpResult::new(HashMap::new());
    let mut missing = Vec::new();
    while !wanted.is_empty() {
        let variable_bindings = wanted
            .iter()
            .map(|(oid, _)| VarBind {
                name: ObjectIdentifier::new_unchecked(oid.clone().into()),
                value: VarBindValue::Unspecified,
            })
            .collect();
        let response = session.request(Pdus::GetRequest(GetRequest(Pdu {
            request_id: 1,
            error_status: 0,
            error_index: 0,
            variable_bindings,
        })))?;
        match error_status(&response) {
            None => {
                let names: Vec<&str> = wanted.iter().map(|(_, name)| *name).collect();
                retval.build_response_with_names(response, "", &names, false)?;
                break;
            }
            Some((NO_SUCH_NAME, index)) if index >= 1 && index as usize <= wanted.len() => {
                let (oid, name) = wanted.remove(index as usize - 1);
                warn!(
                    "'{}': the agent does not hold the OID {:?}, or it is a 64-bit counter, which SNMP v1 cannot carry",
                    name, oid
                );
                missing.push(name);
            }
            Some((status, index)) => {
                return Err(SnmpErrorStatus {
                    status: error_status_name(status),
                    index,
                });
            }
        }
    }
    if wanted.is_empty() && !missing.is_empty() {
        // In the order of the collection, whatever order the agent reported them in
        let names = names
            .iter()
            .filter(|name| missing.contains(name))
            .copied()
            .collect::<Vec<&str>>();
        return Err(NoSuchName {
            names: names.join(", "),
        });
    }
    Ok(retval)
}

/// The SNMP value type decoded from a single OID's response.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ValueType {
    /// A 64-bit signed integer (covers INTEGER and TimeTicks).
    Integer(i64),
    /// A textual value (OCTET STRING, OBJECT IDENTIFIER, IpAddress, Opaque).
    String(String),
    /// A 64-bit unsigned counter (covers Counter32, Counter64, and
    /// Gauge32/Unsigned32 — none of these ever go negative or need signed
    /// arithmetic, so they share one representation).
    Counter64(u64),
}

impl ValueType {
    /// Converts this value to a float for storage in a numeric [`ExprResult`].
    ///
    /// Returns `None` for [`ValueType::String`]; callers must only reach this
    /// path for OIDs whose previously stored values were numeric.
    fn as_f64(&self) -> Option<f64> {
        match self {
            ValueType::Integer(i) => Some(*i as f64),
            ValueType::Counter64(i) => Some(*i as f64),
            ValueType::String(_) => None,
        }
    }
}

/// Decodes a single varbind's value into a [`ValueType`].
///
/// Returns `Ok(None)` for markers that carry no data (unset value, no such
/// object/instance, or end of MIB view) since these are legitimate responses
/// an SNMP agent can send, not decode failures.
fn value_from_varbind(value: &VarBindValue) -> Result<Option<ValueType>> {
    let value = match value {
        VarBindValue::Value(value) => value,
        _ => {
            warn!("SNMP varbind value is Empty, returning Ok(None)");
            return Ok(None);
        }
    };

    let typ = match value {
        ObjectSyntax::Simple(simple) => match simple {
            SimpleSyntax::Integer(i) => {
                ValueType::Integer(i.try_into().map_err(|e| InvalidSnmpValue {
                    detail: format!("integer value '{}' does not fit in 64 bits: {}", i, e),
                })?)
            }
            // SNMP OCTET STRINGs are not guaranteed to be valid UTF-8 (e.g. MAC
            // addresses), so lossily converting avoids failing the whole request.
            SimpleSyntax::String(s) => ValueType::String(String::from_utf8_lossy(s).into_owned()),
            SimpleSyntax::ObjectId(oid) => {
                ValueType::String(oid.iter().map(u32::to_string).collect::<Vec<_>>().join("."))
            }
        },
        ObjectSyntax::ApplicationWide(app) => match app {
            ApplicationSyntax::Address(ip) => {
                let bytes = &*ip.0;
                ValueType::String(format!(
                    "{}.{}.{}.{}",
                    bytes[0], bytes[1], bytes[2], bytes[3]
                ))
            }
            ApplicationSyntax::Counter(counter) => ValueType::Counter64(counter.0.into()),
            ApplicationSyntax::Ticks(time_ticks) => ValueType::Integer(time_ticks.0.into()),
            ApplicationSyntax::Arbitrary(opaque) => ValueType::String(
                opaque
                    .as_ref()
                    .iter()
                    .map(|b| format!("{:02x}", b))
                    .collect(),
            ),
            ApplicationSyntax::BigCounter(counter64) => ValueType::Counter64(counter64.0),
            ApplicationSyntax::Unsigned(gauge) => ValueType::Counter64(gauge.0.into()),
        },
    };
    Ok(Some(typ))
}

/// Result of an SNMP query operation.
///
/// Stores collected values keyed by name, and tracks the last OID
/// for walk-based operations.
///
/// Exemple of output of :
/// SnmpResult { last_oid: [1,3,6,1,2,1,25,],
///             items: {
///                "cpu": Vector( [
///                        6.0,
///                        6.0,
///            ])}}
#[derive(Debug)]
pub struct SnmpResult {
    /// Collected values from this SNMP query, indexed by OID name.
    pub items: HashMap<String, ExprResult>,
    last_oid: Vec<u32>,
}

/// Retrieves the values of several OIDs in a single Get request.
///
/// Each OID is read as given: an OID that does not end with `.0`, such as a
/// table cell, is read itself and not the one following it. An OID the agent
/// does not hold is left out of the result, with SNMP v1 too (see [`snmp_v1_get`]).
///
/// # Arguments
/// * `session` - The agent and the credentials
/// * `oid_list` - OIDs to read
/// * `names` - Logical names (one per OID)
///
/// # Returns
/// The retrieved values indexed by name, or an error
pub fn snmp_get(session: &mut Session, oid_list: &[&str], names: &[&str]) -> Result<SnmpResult> {
    session.on_one_socket(|session| get(session, oid_list, names))
}

/// The body of [`snmp_get`], on the socket of the get.
fn get(session: &mut Session, oid_list: &[&str], names: &[&str]) -> Result<SnmpResult> {
    if session.is_v1() {
        return snmp_v1_get(session, oid_list, names);
    }
    let variable_bindings = oid_list
        .iter()
        .map(|oid| {
            Ok(VarBind {
                name: ObjectIdentifier::new_unchecked(oid_to_vec(oid)?.into()),
                value: VarBindValue::Unspecified,
            })
        })
        .collect::<Result<Vec<VarBind>>>()?;
    let response = session.request(Pdus::GetRequest(GetRequest(Pdu {
        request_id: 1,
        error_status: 0,
        error_index: 0,
        variable_bindings,
    })))?;
    if let Some((status, index)) = error_status(&response) {
        return Err(SnmpErrorStatus {
            status: error_status_name(status),
            index,
        });
    }
    if let Pdus::Response(answer) = &response {
        if answer.0.variable_bindings.len() != names.len() {
            return Err(InvalidSnmpValue {
                detail: format!(
                    "the agent answered {} variables to a request for {}",
                    answer.0.variable_bindings.len(),
                    names.len()
                ),
            });
        }
        for (var, name) in answer.0.variable_bindings.iter().zip(names) {
            if matches!(
                var.value,
                VarBindValue::NoSuchObject | VarBindValue::NoSuchInstance
            ) {
                warn!("'{}': the agent does not hold the OID {}", name, var.name);
            }
        }
    }
    let mut retval = SnmpResult::new(HashMap::new());
    retval.build_response_with_names(response, "", names, false)?;
    Ok(retval)
}

/// Walks a subtree of OIDs using repeated bulk requests (GetNext requests with SNMP v1) until
/// the subtree is exhausted.
///
/// Continues retrieving values until the response leaves the requested
/// subtree or the agent replies with `EndOfMibView` (noSuchName with SNMP v1). Any transport
/// failure (including a read timeout) is propagated as an `Err`, not a partial result.
///
/// # Arguments
/// * `session` - The agent and the credentials
/// * `oid` - The base OID to walk
/// * `snmp_name` - Logical name for collected values
///
/// # Returns
/// An [`SnmpResult`] containing all values under the specified OID
pub fn snmp_bulk_walk(session: &mut Session, oid: &str, snmp_name: &str) -> Result<SnmpResult> {
    session.on_one_socket(|session| walk(session, oid, snmp_name))
}

/// The body of [`snmp_bulk_walk`], on the socket of the walk.
fn walk(session: &mut Session, oid: &str, snmp_name: &str) -> Result<SnmpResult> {
    let oid_init = oid_to_vec(oid)?;
    let mut oid_tab = &oid_init;
    let mut retval = SnmpResult {
        items: HashMap::new(),
        last_oid: Vec::new(),
    };
    loop {
        let Some(decoded) = session.walk_request(oid_tab)? else {
            break;
        };
        let completed = retval.build_response(decoded, oid, snmp_name, true)?;

        if completed {
            break;
        }
        oid_tab = &retval.last_oid;
    }
    Ok(retval)
}

/// Walks a subtree and organizes results by label matches.
///
/// Used for tabular SNMP data where the last segment of an OID identifies
/// the column (labeled in the `labels` map), and values are organized per label.
/// Like [`snmp_bulk_walk`], it stops once the response leaves the requested
/// subtree or the agent tells it reached the end of its MIB.
///
/// # Arguments
/// * `session` - The agent and the credentials
/// * `oid` - The base OID to walk
/// * `snmp_name` - Logical name prefix for collected values
/// * `labels` - Map of label identifiers to logical names
///
/// # Returns
/// An [`SnmpResult`] with values organized by label as separate vectors
pub fn snmp_bulk_walk_with_labels(
    session: &mut Session,
    oid: &str,
    snmp_name: &str,
    labels: &HashMap<String, String>,
) -> Result<SnmpResult> {
    session.on_one_socket(|session| walk_with_labels(session, oid, snmp_name, labels))
}

/// The body of [`snmp_bulk_walk_with_labels`], on the socket of the walk.
fn walk_with_labels(
    session: &mut Session,
    oid: &str,
    snmp_name: &str,
    labels: &HashMap<String, String>,
) -> Result<SnmpResult> {
    let oid_init = oid_to_vec(oid)?;
    let mut oid_tab = &oid_init;
    let mut retval = SnmpResult {
        items: HashMap::new(),
        last_oid: Vec::new(),
    };
    loop {
        let Some(decoded) = session.walk_request(oid_tab)? else {
            break;
        };
        let completed = retval.build_response_with_labels(decoded, oid, snmp_name, labels, true)?;
        if completed {
            break;
        }
        oid_tab = &retval.last_oid;
    }
    Ok(retval)
}

impl SnmpResult {
    /// Creates a new `SnmpResult` with the given items map.
    pub fn new(items: HashMap<String, ExprResult>) -> SnmpResult {
        SnmpResult {
            items,
            last_oid: Vec::new(),
        }
    }

    /// Stores a decoded value under `key`, appending to the existing vector when
    /// this key has already been seen (walk operations collect one entry per OID).
    /// Return an error when the key previously held a String and inserting a number (and
    /// vice-versa) this would mean a single OID column changed SNMP type mid-collection, which
    /// indicates a malformed response.
    fn store(&mut self, key: String, typ: ValueType) -> Result<()> {
        match typ {
            ValueType::String(s) => match self.items.entry(key) {
                std::collections::hash_map::Entry::Occupied(mut e) => match e.get_mut() {
                    ExprResult::StrVector(v) => v.push(s),
                    _ => {
                        return Err(InvalidSnmpValue {
                            detail: "SNMP value type changed from numeric to string mid-collection"
                                .to_string(),
                        });
                    }
                },
                std::collections::hash_map::Entry::Vacant(e) => {
                    e.insert(ExprResult::StrVector(vec![s]));
                }
            },
            _ => {
                let value = typ.as_f64().ok_or_else(|| InvalidSnmpValue {
                    detail: "Expected a numeric SNMP value, got a string".to_string(),
                })?;
                match self.items.entry(key) {
                    std::collections::hash_map::Entry::Occupied(mut e) => match e.get_mut() {
                        ExprResult::Vector(v) => v.push(value),
                        _ => {
                            return Err(InvalidSnmpValue {
                                detail:
                                    "SNMP value type changed from string to numeric mid-collection"
                                        .to_string(),
                            });
                        }
                    },

                    std::collections::hash_map::Entry::Vacant(e) => {
                        e.insert(ExprResult::Vector(vec![value]));
                    }
                }
            }
        }
        Ok(())
    }

    /// Processes one bulk response page: stores each variable's decoded value
    /// and, for walk operations, detects when the response has moved past the
    /// requested subtree.
    ///
    /// `key_for` maps a variable (by index and full OID name) to the key(s) its
    /// value should be stored under; returning an empty vector skips it.
    ///
    /// # Returns
    /// `true` if the walk should terminate (for walk operations)
    fn process_response(
        &mut self,
        decoded: Pdus,
        oid: &str,
        walk: bool,
        mut key_for: impl FnMut(usize, &str) -> Vec<String>,
    ) -> Result<bool> {
        let mut completed = false;
        // the names received have no leading dot, unlike the OIDs a collection may declare
        let oid = oid.strip_prefix('.').unwrap_or(oid);

        if let Pdus::Response(resp) = &decoded {
            for (idx, var) in resp.0.variable_bindings.iter().enumerate() {
                let name = var.name.to_string();
                self.last_oid = oid_to_vec(&name)?;

                if walk && (!name.starts_with(oid) || var.value.eq(&EndOfMibView)) {
                    completed = true;
                    break;
                }

                let Some(typ) = value_from_varbind(&var.value)? else {
                    continue;
                };

                for key in key_for(idx, &name) {
                    self.store(key, typ.clone())?;
                }
            }
        }
        Ok(completed)
    }

    /// Parses an SNMP response and organizes values by label: the last segment
    /// of each OID identifies the column, and matching values are stored under
    /// `{snmp_name}.{label}`.
    fn build_response_with_labels(
        &mut self,
        decoded: Pdus,
        oid: &str,
        snmp_name: &str,
        labels: &HashMap<String, String>,
        walk: bool,
    ) -> Result<bool> {
        self.process_response(decoded, oid, walk, |_idx, name| {
            let prefix = name.rfind('.').map_or(name, |i| &name[..i]);
            labels
                .iter()
                .filter(|(label, _)| prefix.ends_with(label.as_str()))
                .map(|(_, out_name)| format!("{}.{}", snmp_name, out_name))
                .collect()
        })
    }

    /// Parses an SNMP response from a get request, storing each variable under
    /// its corresponding entry in `names`.
    fn build_response_with_names(
        &mut self,
        decoded: Pdus,
        oid: &str,
        names: &[&str],
        walk: bool,
    ) -> Result<bool> {
        self.process_response(decoded, oid, walk, |idx, _name| {
            vec![names[idx].to_string()]
        })
    }

    /// Parses an SNMP response and stores every variable's value under a single
    /// logical name (used for plain walks).
    fn build_response(
        &mut self,
        decoded: Pdus,
        oid: &str,
        snmp_name: &str,
        walk: bool,
    ) -> Result<bool> {
        self.process_response(decoded, oid, walk, |_idx, _name| {
            vec![snmp_name.to_string()]
        })
    }
}

/// Helper function to parse a numerical oid and return a vector containing the list of id composing
/// the oid.
///
/// # Arguments
/// * `oid` - string in the form '.1.3.6.1.2', the first dot being optional.
///
/// # Returns
/// An array of unsigned numbers representing the oid, or an error if the oid
/// is empty or one of its parts is not a number.
fn oid_to_vec(oid: &str) -> Result<Vec<u32>> {
    let mut oid_u32: Vec<u32> = vec![];
    if oid.is_empty() {
        return Err(InvalidOidParser {
            oid: "no value given".to_string(),
        });
    }
    for id in oid.split('.').skip_while(|d| d.is_empty()) {
        // OIDs are generally given starting with a '.' so the first digit may be empty
        oid_u32.push(id.parse::<u32>().map_err(|_| InvalidOidParser {
            oid: oid.to_string(),
        })?);
    }
    Ok(oid_u32)
}

/// A UDP socket connected to the agent.
struct UdpTransport {
    socket: std::net::UdpSocket,
    /// When the agent has to have answered the last request
    deadline: std::time::Instant,
}

impl UdpTransport {
    fn open(target: &str) -> Result<UdpTransport> {
        let socket = std::net::UdpSocket::bind("0.0.0.0:0")?;
        socket.connect(target)?;
        Ok(UdpTransport {
            socket,
            deadline: std::time::Instant::now(),
        })
    }
}

impl Transport for UdpTransport {
    fn send(&mut self, payload: &[u8]) -> Result<()> {
        use crate::generic::error::Error::IncompleteSnmpPduSend;

        let sent = self.socket.send(payload)?;
        if sent != payload.len() {
            return Err(IncompleteSnmpPduSend {
                sent,
                expected: payload.len(),
            });
        }
        self.deadline = std::time::Instant::now() + REQUEST_TIMEOUT;
        Ok(())
    }

    fn receive(&mut self) -> std::io::Result<Vec<u8>> {
        use log::info;

        // At least a millisecond: a zero timeout is refused, and once the time is over the
        // timeout must still come from the socket, whose error the messages show
        let remaining = self
            .deadline
            .saturating_duration_since(std::time::Instant::now())
            .max(std::time::Duration::from_millis(1));
        self.socket.set_read_timeout(Some(remaining))?;
        let mut buf = [0u8; UDP_BUFFER_SIZE];
        info!("waiting to receive data from {:?}", self.socket.peer_addr());
        let received = self.socket.recv(&mut buf)?;
        info!("Received {} bytes", received);
        Ok(buf[..received].to_vec())
    }
}

/// Opens the transport of a walk or a get. In tests, an in-memory fake agent answers instead
/// (see `tests::FakeAgent`), so that the request/response loops run without a network.
#[cfg(not(test))]
fn open_transport(target: &str) -> Result<Box<dyn Transport>> {
    Ok(Box::new(UdpTransport::open(target)?))
}
#[cfg(test)]
fn open_transport(_target: &str) -> Result<Box<dyn Transport>> {
    tests::open_fake_agent()
}

/// Sets the request-id of a request PDU.
fn set_request_id(pdu: &mut Pdus, request_id: i32) {
    match pdu {
        Pdus::GetRequest(GetRequest(pdu)) | Pdus::GetNextRequest(GetNextRequest(pdu)) => {
            pdu.request_id = request_id;
        }
        Pdus::GetBulkRequest(GetBulkRequest(pdu)) => pdu.request_id = request_id,
        _ => {}
    }
}

/// The request-id of a response PDU, `None` for a PDU that answers no request.
fn response_request_id(pdu: &Pdus) -> Option<i32> {
    match pdu {
        Pdus::Response(Response(pdu)) | Pdus::Report(Report(pdu)) => Some(pdu.request_id),
        _ => None,
    }
}

/// Sends an SNMP v1 or v2c message and returns the PDU of the response. A datagram that answers
/// another request, late or sent twice by the agent, is ignored.
fn community_request(
    transport: &mut dyn Transport,
    target: &str,
    message: &Message<Pdus>,
    request_id: i32,
) -> Result<Pdus> {
    use crate::generic::error::Error::{
        FailedToConnectToHost, InvalidSnmpPduDecode, InvalidSnmpPduEncode,
    };
    use log::trace;

    let encoded: Vec<u8> = rasn::der::encode(message).map_err(|_| InvalidSnmpPduEncode {})?;
    transport.send(&encoded)?;
    loop {
        let answer = transport.receive().map_err(|e| FailedToConnectToHost {
            url: target.to_string(),
            os: e.to_string(),
        })?;
        if answer.is_empty() {
            return Err(EmptyResponse {});
        }
        let response: Message<Pdus> =
            rasn::ber::decode(&answer).map_err(|e| InvalidSnmpPduDecode { err: e.to_string() })?;
        trace!("Received an snmp answer : {:?}", response);
        if response_request_id(&response.data) == Some(request_id) {
            return Ok(response.data);
        }
        trace!("ignoring a datagram that answers another request");
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use rasn::types::{FixedOctetString, Integer, OctetString};
    // `ApplicationSyntax`'s fields (Counter32, Unsigned32, IpAddress, TimeTicks)
    // are type aliases, and tuple structs can't be constructed through an
    // alias, so tests build values via the concrete v1 types instead.
    use rasn_smi::{
        v1::{Counter, Gauge, IpAddress, TimeTicks},
        v2::{Counter64, ToOpaque},
    };
    use std::{cell::Cell, collections::VecDeque};

    thread_local! {
        /// Transports opened by the tests that run on this thread.
        static OPENED: Cell<usize> = const { Cell::new(0) };
    }

    /// The transport of the tests: answers each request with [`fake_snmp_agent`], through the
    /// BER encoding of a real agent.
    #[derive(Default)]
    pub(super) struct FakeAgent {
        answers: VecDeque<Vec<u8>>,
    }

    impl Transport for FakeAgent {
        fn send(&mut self, payload: &[u8]) -> Result<()> {
            use crate::generic::error::Error::{InvalidSnmpPduDecode, InvalidSnmpPduEncode};

            let request: Message<Pdus> = rasn::ber::decode(payload)
                .map_err(|e| InvalidSnmpPduDecode { err: e.to_string() })?;
            let answer = fake_snmp_agent(request)?;
            self.answers
                .push_back(rasn::der::encode(&answer).map_err(|_| InvalidSnmpPduEncode {})?);
            Ok(())
        }

        fn receive(&mut self) -> std::io::Result<Vec<u8>> {
            self.answers
                .pop_front()
                .ok_or_else(|| std::io::ErrorKind::WouldBlock.into())
        }
    }

    pub(super) fn open_fake_agent() -> Result<Box<dyn Transport>> {
        OPENED.with(|opened| opened.set(opened.get() + 1));
        Ok(Box::<FakeAgent>::default())
    }

    /// Base OID for a fake table with more rows (12) than `max_repetitions`
    /// (hardcoded to 10 in `snmp_bulk_walk`), so a walk over it forces two
    /// GetBulk round trips. The agent ends the walk the way a real device
    /// would: by returning the next OID in the tree, which lies outside this
    /// subtree.
    const CPU_TABLE_OID: &str = "1.3.6.1.2.1.25.3.3.1.2";
    const CPU_TABLE_LEN: i64 = 12;
    const CPU_TABLE_NEXT_OID: &str = "1.3.6.1.2.1.25.3.3.2.1";

    /// Base OID for a fake table that ends with `EndOfMibView` instead of an
    /// out-of-subtree OID, exercising the other walk-termination path.
    const SHORT_TABLE_OID: &str = "1.3.6.1.4.1.99999.1";
    const SHORT_TABLE_LEN: i64 = 2;

    /// Sentinel OID whose requests simulate a transport failure.
    const TRANSPORT_ERROR_OID: &str = "1.2.3.4";

    fn session() -> Session {
        Session::v2c("test:161", "public")
    }

    fn integer_varbind(oid: &str, value: i64) -> VarBind {
        VarBind {
            name: ObjectIdentifier::new_unchecked(oid_to_vec(oid).unwrap().into()),
            value: VarBindValue::Value(ObjectSyntax::Simple(SimpleSyntax::Integer(value.into()))),
        }
    }

    /// Values held by the fake agent for Get requests: two scalars, and the
    /// cells of `SHORT_TABLE_OID` with the values a walk over it returns.
    const GET_VALUES: &[(&str, i64)] = &[
        ("1.3.6.1.2.1.1.3.0", 100),
        ("1.3.6.1.2.1.1.5.0", 200),
        ("1.3.6.1.4.1.99999.1.1", 10),
        ("1.3.6.1.4.1.99999.1.2", 20),
    ];

    /// Prefix of OIDs that the fake agent does not hold.
    const MISSING_OID: &str = "1.3.6.1.4.1.99999.9";

    /// A fake SNMP agent: returns canned rows so that the request/response loops
    /// can be exercised without a real network. The scenario is picked purely
    /// from the request, so tests stay deterministic and safe to run in parallel.
    /// With SNMP v1, it answers no GetBulk request, and tells a missing OID or the
    /// end of the MIB with noSuchName, as a v1 agent does.
    pub(super) fn fake_snmp_agent(message: Message<Pdus>) -> Result<Message<Pdus>> {
        let v1 = message.version == 0.into();
        let (request_id, requested_vbs, max_repetitions) = match message.data {
            Pdus::GetRequest(GetRequest(request)) => return fake_get(request, &message.version),
            Pdus::GetBulkRequest(GetBulkRequest(request)) if !v1 => (
                request.request_id,
                request.variable_bindings,
                request.max_repetitions as i64,
            ),
            Pdus::GetNextRequest(GetNextRequest(request)) if v1 => {
                (request.request_id, request.variable_bindings, 1)
            }
            // A v1 agent does not answer a GetBulk request
            _ => return Err(EmptyResponse {}),
        };
        let requested_str = requested_vbs[0].name.to_string();

        if requested_str.starts_with(TRANSPORT_ERROR_OID) {
            return Err(EmptyResponse {});
        }

        let response = |error_status: u32, error_index: u32, variable_bindings: Vec<VarBind>| {
            Ok(Message {
                version: message.version.clone(),
                community: "public".as_bytes().into(),
                data: Pdus::Response(Response(Pdu {
                    request_id,
                    error_status,
                    error_index,
                    variable_bindings,
                })),
            })
        };

        let (table_prefix, table_len, out_of_subtree): (&str, i64, Option<(&str, i64)>) =
            if requested_str.starts_with(CPU_TABLE_OID) {
                (
                    CPU_TABLE_OID,
                    CPU_TABLE_LEN,
                    Some((CPU_TABLE_NEXT_OID, 999)),
                )
            } else if requested_str.starts_with(SHORT_TABLE_OID) {
                (SHORT_TABLE_OID, SHORT_TABLE_LEN, None)
            } else {
                (requested_str.as_str(), 0, None)
            };

        let requested = oid_to_vec(&requested_str)?;
        let mut variable_bindings = vec![];
        for i in 1..=table_len {
            let oid = format!("{}.{}", table_prefix, i);
            if oid_to_vec(&oid)? > requested && (variable_bindings.len() as i64) < max_repetitions {
                variable_bindings.push(integer_varbind(&oid, i * 10));
            }
        }
        if (variable_bindings.len() as i64) < max_repetitions {
            match out_of_subtree {
                Some((oid, value)) => variable_bindings.push(integer_varbind(oid, value)),
                // The end of the whole MIB, not just this subtree: v1 has no
                // EndOfMibView and answers noSuchName instead
                None if v1 => return response(NO_SUCH_NAME, 1, requested_vbs),
                // A real agent fills unused repetitions with EndOfMibView once
                // it reaches the end of its whole MIB, not just this subtree.
                None => variable_bindings.push(VarBind {
                    name: ObjectIdentifier::new_unchecked(requested.into()),
                    value: VarBindValue::EndOfMibView,
                }),
            }
        }

        response(0, 0, variable_bindings)
    }

    fn session_v1() -> Session {
        Session::v1("test:161", "public")
    }

    #[test]
    fn a_walk_or_a_get_uses_one_socket() {
        let opened = || OPENED.with(Cell::get);
        let before = opened();
        let mut session = session();
        // two GetBulk requests
        snmp_bulk_walk(&mut session, CPU_TABLE_OID, "cpu").unwrap();
        assert_eq!(opened() - before, 1);
        // one GetNext request per row
        snmp_bulk_walk(&mut session_v1(), CPU_TABLE_OID, "cpu").unwrap();
        assert_eq!(opened() - before, 2);
        snmp_get(&mut session, &["1.3.6.1.2.1.1.3.0"], &["uptime"]).unwrap();
        assert_eq!(opened() - before, 3);
        assert!(session.transport.is_none());
    }

    #[test]
    fn the_udp_transport_receives_the_answer_then_times_out() {
        let agent = std::net::UdpSocket::bind("127.0.0.1:0").unwrap();
        let mut transport = UdpTransport::open(&agent.local_addr().unwrap().to_string()).unwrap();
        transport.send(b"request").unwrap();
        let mut buf = [0u8; 16];
        let (received, from) = agent.recv_from(&mut buf).unwrap();
        assert_eq!(&buf[..received], b"request");
        agent.send_to(b"answer", from).unwrap();

        assert_eq!(transport.receive().unwrap(), b"answer");
        let start = std::time::Instant::now();
        let error = transport.receive().unwrap_err();
        assert!(
            matches!(
                error.kind(),
                std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut
            ),
            "got: {}",
            error
        );
        assert!(start.elapsed() < REQUEST_TIMEOUT * 2);
    }

    #[test]
    fn a_datagram_that_answers_another_request_is_ignored() {
        let mut stale = response_message(vec![("1.3.6.1.2.1.1.5.0", 999)]);
        if let Pdus::Response(Response(pdu)) = &mut stale.data {
            pdu.request_id = 7;
        }
        let mut agent = FakeAgent::default();
        agent.answers.push_back(rasn::der::encode(&stale).unwrap());
        let mut session = session();
        session.transport = Some(Box::new(agent));

        let result = get(&mut session, &["1.3.6.1.2.1.1.5.0"], &["name"]).unwrap();
        assert_eq!(
            result.items.get("name").unwrap(),
            &ExprResult::Vector(vec![200.0])
        );
    }

    #[test]
    fn snmp_v1_walks_with_getnext_until_the_end_of_the_mib() {
        // one GetNext per row, the fake v1 agent answers no GetBulk
        let result = snmp_bulk_walk(&mut session_v1(), CPU_TABLE_OID, "cpu").unwrap();
        assert_eq!(
            result.items.get("cpu").unwrap(),
            &ExprResult::Vector((1..=CPU_TABLE_LEN).map(|i| (i * 10) as f64).collect())
        );

        // the end of the MIB is told with noSuchName
        let mut labels = HashMap::new();
        labels.insert("1".to_string(), "val".to_string());
        let result =
            snmp_bulk_walk_with_labels(&mut session_v1(), SHORT_TABLE_OID, "short", &labels)
                .unwrap();
        assert_eq!(
            result.items.get("short.val").unwrap(),
            &ExprResult::Vector(vec![10.0, 20.0])
        );
    }

    #[test]
    fn snmp_v1_get_leaves_out_the_oids_the_agent_does_not_hold() {
        let missing = format!("{}.1.0", MISSING_OID);
        let result = snmp_get(
            &mut session_v1(),
            &["1.3.6.1.2.1.1.3.0", missing.as_str(), "1.3.6.1.2.1.1.5.0"],
            &["uptime", "missing", "name"],
        )
        .unwrap();
        assert_eq!(
            result.items.get("uptime").unwrap(),
            &ExprResult::Vector(vec![100.0])
        );
        assert_eq!(
            result.items.get("name").unwrap(),
            &ExprResult::Vector(vec![200.0])
        );
        assert!(!result.items.contains_key("missing"));

        // the agent holds none of them
        let other = format!("{}.2.0", MISSING_OID);
        let error = snmp_get(
            &mut session_v1(),
            &[missing.as_str(), other.as_str()],
            &["first", "second"],
        )
        .unwrap_err()
        .to_string();
        assert!(error.contains("(first, second)"), "got: {}", error);
    }

    /// Answers a Get request as a real agent does: with the value of each OID
    /// requested, as requested, or `noSuchObject` when it does not hold it. An
    /// SNMP v1 agent fails the whole request with noSuchName instead.
    fn fake_get(request: Pdu, version: &Integer) -> Result<Message<Pdus>> {
        let mut variable_bindings = Vec::new();
        let mut error = (0, 0);
        for (index, vb) in request.variable_bindings.iter().enumerate() {
            let oid = vb.name.to_string();
            if oid.starts_with(TRANSPORT_ERROR_OID) {
                return Err(EmptyResponse {});
            }
            match GET_VALUES.iter().find(|(known, _)| *known == oid) {
                Some((_, value)) => variable_bindings.push(integer_varbind(&oid, *value)),
                None if *version == 0.into() => {
                    error = (NO_SUCH_NAME, index as u32 + 1);
                    break;
                }
                None => variable_bindings.push(VarBind {
                    name: vb.name.clone(),
                    value: VarBindValue::NoSuchObject,
                }),
            }
        }
        if error.0 != 0 {
            variable_bindings = request.variable_bindings.clone();
        }
        Ok(Message {
            version: version.clone(),
            community: "public".as_bytes().into(),
            data: Pdus::Response(Response(Pdu {
                request_id: request.request_id,
                error_status: error.0,
                error_index: error.1,
                variable_bindings,
            })),
        })
    }

    #[test]
    fn test_snmp_bulk_walk() {
        // collects every row across multiple bulk pages
        let result = snmp_bulk_walk(&mut session(), CPU_TABLE_OID, "cpu").unwrap();

        match result.items.get("cpu").unwrap() {
            ExprResult::Vector(v) => assert_eq!(
                v,
                &(1..=CPU_TABLE_LEN)
                    .map(|i| (i * 10) as f64)
                    .collect::<Vec<_>>()
            ),
            other => panic!("expected a numeric vector, got {:?}", other),
        }

        // terminates on end of mib view
        let result = snmp_bulk_walk(&mut session(), SHORT_TABLE_OID, "short").unwrap();

        match result.items.get("short").unwrap() {
            ExprResult::Vector(v) => assert_eq!(v, &vec![10.0, 20.0]),
            other => panic!("expected a numeric vector, got {:?}", other),
        }

        //propagates transport errors
        let result = snmp_bulk_walk(&mut session(), TRANSPORT_ERROR_OID, "x");
        assert!(result.is_err());
    }

    #[test]
    fn a_walk_of_an_oid_with_a_leading_dot_collects_the_subtree() {
        let oid = format!(".{CPU_TABLE_OID}");
        let result = snmp_bulk_walk(&mut session(), &oid, "cpu").unwrap();

        match result.items.get("cpu").unwrap() {
            ExprResult::Vector(v) => assert_eq!(v.len(), CPU_TABLE_LEN as usize),
            other => panic!("expected a numeric vector, got {:?}", other),
        }
    }

    #[test]
    fn test_snmp_get() {
        // fetches several distinct OIDs in a single round trip, each as given:
        // the trailing .0 of a scalar is kept
        let result = snmp_get(
            &mut session(),
            &["1.3.6.1.2.1.1.3.0", ".1.3.6.1.2.1.1.5.0"],
            &["uptime", "name"],
        )
        .unwrap();

        assert_eq!(
            result.items.get("uptime").unwrap(),
            &ExprResult::Vector(vec![100.0])
        );
        assert_eq!(
            result.items.get("name").unwrap(),
            &ExprResult::Vector(vec![200.0])
        );

        // propagates transport errors
        let result = snmp_get(&mut session(), &[TRANSPORT_ERROR_OID], &["x"]);
        assert!(result.is_err());

        // propagates invalid-oid errors before any network call
        let result = snmp_get(&mut session(), &[""], &["x"]);
        assert!(result.is_err());
    }

    #[test]
    fn a_get_of_a_table_cell_reads_that_cell_and_not_the_next_one() {
        let result = snmp_get(&mut session(), &["1.3.6.1.4.1.99999.1.1"], &["cell"]).unwrap();

        assert_eq!(
            result.items.get("cell").unwrap(),
            &ExprResult::Vector(vec![10.0])
        );
    }

    #[test]
    fn a_get_of_an_oid_the_agent_does_not_hold_leaves_it_out() {
        // the agent answers noSuchObject: the OID is left out, and the next object in the MIB is
        // never taken for it
        let missing = format!("{}.1.0", MISSING_OID);
        let result = snmp_get(
            &mut session(),
            &[
                "1.3.6.1.2.1.1.3.0",
                "1.3.6.1.2.1.1.3",
                missing.as_str(),
                "1.3.6.1.2.1.1.5.0",
            ],
            &["uptime", "parent", "missing", "name"],
        )
        .unwrap();
        assert_eq!(
            result.items.get("uptime").unwrap(),
            &ExprResult::Vector(vec![100.0])
        );
        assert_eq!(
            result.items.get("name").unwrap(),
            &ExprResult::Vector(vec![200.0])
        );
        assert!(!result.items.contains_key("parent"));
        assert!(!result.items.contains_key("missing"));

        // the agent holds none of them: the caller reports the queries left without a value
        let other = format!("{}.2.0", MISSING_OID);
        let result = snmp_get(
            &mut session(),
            &[missing.as_str(), other.as_str()],
            &["first", "second"],
        )
        .unwrap();
        assert!(result.items.is_empty());
    }

    #[test]
    fn test_snmp_bulk_walk_with_labels() {
        // collects every row across multiple bulk pages, grouped by label
        let mut labels = HashMap::new();
        // label contain the oid last number as key and the name of the property as value.
        labels.insert("2".to_string(), "core".to_string());
        let result =
            snmp_bulk_walk_with_labels(&mut session(), CPU_TABLE_OID, "cpu", &labels).unwrap();
        match result.items.get("cpu.core").unwrap() {
            ExprResult::Vector(v) => assert_eq!(
                v,
                &(1..=CPU_TABLE_LEN)
                    .map(|i| (i * 10) as f64)
                    .collect::<Vec<_>>()
            ),
            other => panic!("expected a numeric vector, got {:?}", other),
        }

        // terminates on end of mib view
        let mut labels = HashMap::new();
        labels.insert("1".to_string(), "val".to_string());
        let result =
            snmp_bulk_walk_with_labels(&mut session(), SHORT_TABLE_OID, "short", &labels).unwrap();

        match result.items.get("short.val").unwrap() {
            ExprResult::Vector(v) => assert_eq!(v, &vec![10.0, 20.0]),
            other => panic!("expected a numeric vector, got {:?}", other),
        }

        // propagates transport errors
        let result = snmp_bulk_walk_with_labels(&mut session(), TRANSPORT_ERROR_OID, "x", &labels);
        assert!(result.is_err());

        // propagates invalid-oid errors before any network call
        let result = snmp_bulk_walk_with_labels(&mut session(), "", "x", &labels);
        assert!(result.is_err());
    }

    #[test]
    fn test_oid_to_vec() {
        let ok_tests_cases = vec![
            (
                "1.3.6.1.2.1.25.3.3.1.2",
                vec![1, 3, 6, 1, 2, 1, 25, 3, 3, 1, 2],
            ),
            ("1.3.6.4444", vec![1, 3, 6, 4444]),
            ("1.3.6.1", vec![1, 3, 6, 1]),
            (".1.3.6.1", vec![1, 3, 6, 1]),
        ];
        for (input, output) in ok_tests_cases {
            let result = oid_to_vec(input);
            assert_eq!(result.unwrap(), output);
        }

        let fail_tests_cases = vec![
            ".1..3.6.1",
            ".1.3.6.1.",
            ".1.string.6.1.",
            ".1,3,6.1.",
            "notAnOid",
            "",
        ];
        for input in fail_tests_cases {
            let result = oid_to_vec(input);
            assert!(result.is_err());
        }
    }

    #[test]
    fn value_from_varbind_returns_none_for_data_less_markers() {
        // These are legitimate agent responses (unset value, no such
        // object/instance, end of MIB view), not decode failures: they must
        // not error and must not panic.
        for marker in [
            VarBindValue::Unspecified,
            VarBindValue::NoSuchObject,
            VarBindValue::NoSuchInstance,
            VarBindValue::EndOfMibView,
        ] {
            assert_eq!(value_from_varbind(&marker).unwrap(), None);
        }
    }

    #[test]
    fn value_from_varbind_decodes_integer() {
        let value = VarBindValue::Value(ObjectSyntax::Simple(SimpleSyntax::Integer(
            Integer::from(42i64),
        )));
        assert_eq!(
            value_from_varbind(&value).unwrap(),
            Some(ValueType::Integer(42))
        );
    }

    #[test]
    fn value_from_varbind_rejects_an_integer_too_large_for_i64() {
        let value = VarBindValue::Value(ObjectSyntax::Simple(SimpleSyntax::Integer(
            Integer::from(u128::MAX),
        )));
        assert!(matches!(
            value_from_varbind(&value),
            Err(InvalidSnmpValue { .. })
        ));
    }

    #[test]
    fn value_from_varbind_lossily_decodes_non_utf8_octet_strings() {
        // Real devices put binary data (e.g. MAC addresses) in OCTET STRINGs,
        // so this must never panic like `String::from_utf8(..).unwrap()` would.
        let bytes = vec![0xC3, 0x28];
        let expected = String::from_utf8_lossy(&bytes).into_owned();
        let octets: OctetString = bytes.into();
        let value = VarBindValue::Value(ObjectSyntax::Simple(SimpleSyntax::String(octets)));
        assert_eq!(
            value_from_varbind(&value).unwrap(),
            Some(ValueType::String(expected))
        );
    }

    #[test]
    fn value_from_varbind_decodes_object_id_as_dotted_string() {
        let oid = ObjectIdentifier::new_unchecked(vec![1u32, 3, 6, 1].into());
        let value = VarBindValue::Value(ObjectSyntax::Simple(SimpleSyntax::ObjectId(oid)));
        assert_eq!(
            value_from_varbind(&value).unwrap(),
            Some(ValueType::String("1.3.6.1".to_string()))
        );
    }

    #[test]
    fn value_from_varbind_decodes_every_application_wide_type() {
        let ip = IpAddress(FixedOctetString::from([192u8, 168, 1, 1]));
        let cases = vec![
            (
                ApplicationSyntax::Address(ip),
                ValueType::String("192.168.1.1".to_string()),
            ),
            (
                ApplicationSyntax::Counter(Counter(4_000_000_000)),
                ValueType::Counter64(4_000_000_000),
            ),
            (
                ApplicationSyntax::Ticks(TimeTicks(12345)),
                ValueType::Integer(12345),
            ),
            (
                ApplicationSyntax::BigCounter(Counter64(u64::MAX)),
                ValueType::Counter64(u64::MAX),
            ),
            (
                ApplicationSyntax::Unsigned(Gauge(999)),
                ValueType::Counter64(999),
            ),
        ];
        for (app, expected) in cases {
            let value = VarBindValue::Value(ObjectSyntax::ApplicationWide(app));
            assert_eq!(value_from_varbind(&value).unwrap(), Some(expected));
        }
    }

    #[test]
    fn value_from_varbind_decodes_arbitrary_as_a_hex_string() {
        let opaque = OctetString::from(vec![0xDE, 0xAD, 0xBE, 0xEF])
            .to_opaque()
            .unwrap();
        let raw_len = opaque.as_ref().len();
        let value = VarBindValue::Value(ObjectSyntax::ApplicationWide(
            ApplicationSyntax::Arbitrary(opaque),
        ));
        match value_from_varbind(&value).unwrap() {
            Some(ValueType::String(s)) => assert_eq!(s.len(), raw_len * 2),
            other => panic!("expected a hex string, got {:?}", other),
        }
    }

    #[test]
    fn store_accumulates_numeric_values_under_the_same_key() {
        let mut result = SnmpResult::new(HashMap::new());
        result
            .store("k".to_string(), ValueType::Integer(1))
            .unwrap();
        result
            .store("k".to_string(), ValueType::Counter64(2))
            .unwrap();

        assert_eq!(
            result.items.get("k").unwrap(),
            &ExprResult::Vector(vec![1.0, 2.0])
        );
    }

    #[test]
    fn store_accumulates_string_values_under_the_same_key() {
        let mut result = SnmpResult::new(HashMap::new());
        result
            .store("k".to_string(), ValueType::String("a".to_string()))
            .unwrap();

        result
            .store("k".to_string(), ValueType::String("b".to_string()))
            .unwrap();
        assert_eq!(
            result.items.get("k").unwrap(),
            &ExprResult::StrVector(vec!["a".to_string(), "b".to_string()])
        );
    }

    #[test]
    fn store_return_err_when_a_key_switches_from_numeric_to_string() {
        let mut result = SnmpResult::new(HashMap::new());

        result
            .store("k".to_string(), ValueType::Integer(1))
            .unwrap();
        // store fail when inserting string after integer in the same key
        assert!(
            result
                .store("k".to_string(), ValueType::String("oops".to_string()))
                .is_err()
        );
    }

    #[test]
    fn store_return_err_when_a_key_switches_from_string_to_numeric() {
        let mut result = SnmpResult::new(HashMap::new());
        result
            .store("k".to_string(), ValueType::String("oops".to_string()))
            .unwrap();
        // store fail when inserting string after integer in the same key
        assert!(
            result
                .store("k".to_string(), ValueType::Integer(1))
                .is_err()
        );
    }

    // ---- build_response_with_names / build_response_with_labels --------

    fn response_message(vars: Vec<(&str, i64)>) -> Message<Pdus> {
        Message {
            version: 1.into(),
            community: "public".as_bytes().into(),
            data: Pdus::Response(Response(Pdu {
                request_id: 1,
                error_status: 0,
                error_index: 0,
                variable_bindings: vars
                    .into_iter()
                    .map(|(oid, value)| integer_varbind(oid, value))
                    .collect(),
            })),
        }
    }

    #[test]
    fn build_response_with_names_maps_each_varbind_to_its_name() {
        let mut result = SnmpResult::new(HashMap::new());
        let decoded = response_message(vec![("1.3.6.1.2.1.1.3.0", 1), ("1.3.6.1.2.1.1.9.0", 2)]);

        let completed = result
            .build_response_with_names(decoded.data, "", &["uptime", "count"], false)
            .unwrap();

        assert!(!completed);
        assert_eq!(
            result.items.get("uptime").unwrap(),
            &ExprResult::Vector(vec![1.0])
        );
        assert_eq!(
            result.items.get("count").unwrap(),
            &ExprResult::Vector(vec![2.0])
        );
    }

    #[test]
    fn build_response_with_labels_groups_values_by_matching_suffix() {
        let mut result = SnmpResult::new(HashMap::new());
        // Simulates an interface table: column .10 is "in", column .16 is "out".
        let decoded = response_message(vec![
            ("1.3.6.1.2.1.2.2.1.10.1", 100),
            ("1.3.6.1.2.1.2.2.1.16.1", 200),
        ]);
        let mut labels = HashMap::new();
        labels.insert("10".to_string(), "in".to_string());
        labels.insert("16".to_string(), "out".to_string());

        let completed = result
            .build_response_with_labels(decoded.data, "1.3.6.1.2.1.2.2.1", "iface", &labels, false)
            .unwrap();

        assert!(!completed);
        assert_eq!(
            result.items.get("iface.in").unwrap(),
            &ExprResult::Vector(vec![100.0])
        );
        assert_eq!(
            result.items.get("iface.out").unwrap(),
            &ExprResult::Vector(vec![200.0])
        );
    }
}
