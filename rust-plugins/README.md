# centreon-plugin-rust-snmp

`centreon-plugin-rust-snmp` is a generic SNMP plugin written in Rust. It is currently in **beta**.

The binary itself contains no monitoring logic for a given device. It reads a JSON file, called a
**collection**, which describes what to query, how to compute metrics and statuses, and how to
format the output. Adding or changing a check therefore means editing a collection: no
compilation is needed for that. Compiling is only needed to work on the engine itself.

User documentation:

- [Rust collections (how-to guide)](https://docs.centreon.com/pp/integrations/plugin-packs/getting-started/how-to-guides/rust-collections/)
- [Generic SNMP (Rust) connector](https://docs.centreon.com/pp/integrations/plugin-packs/procedures/applications-protocol-snmp-rs/)

# Prerequisites

To compile this project you have to install the Rust language. You can find
the installation instructions [here](https://www.rust-lang.org/tools/install).

Once done, you can compile it by running:

```bash
cargo build
```

# Static linking

`cargo build` links the binary against the glibc of your own machine. If the binary is purposed to
run on various distributions, a binary built against a recent glibc will fail to run on an older one.
The CI therefore links statically against musl instead, and so should you if you plan to deploy the binary you compile on various platforms. The build command in that case is:

```bash
rustup target add x86_64-unknown-linux-musl
cargo build --release --target x86_64-unknown-linux-musl
```

Use that command to reproduce a release binary locally. The CI fails the build if the produced
binary still carries a dynamic dependency.

A statically linked musl binary does not use the glibc Name Service Switch (NSS). Host names are
resolved by the musl resolver, which reads `/etc/hosts` and `/etc/resolv.conf` only, so the
`nsswitch.conf` backends such as sssd, LDAP or mDNS are ignored, unlike with the Perl plugins.
Targets given as IP addresses are unaffected, and so are host names resolvable through plain DNS.

# Running the plugin

From the sources:

```bash
cargo run -- -H localhost -v 2c -c public \
    --json rs-collections/applications-protocol-snmp/uptime.json
```

Once packaged, the binary is installed in `/usr/lib/centreon/plugins/` and the collections are
shipped by dedicated packages (for example `centreon-plugin-applications-protocol-snmp-rs`) into
`/usr/lib/centreon/plugins/rs-collections/<pack>/`:

```bash
/usr/lib/centreon/plugins/centreon-plugin-rust-snmp -H 10.0.0.1 -v 2c -c my-snmp-community \
    --json /usr/lib/centreon/plugins/rs-collections/applications-protocol-snmp/uptime.json
```

With SNMPv3, the options specific to this version all start with `--snmpv3-`:

```bash
/usr/lib/centreon/plugins/centreon-plugin-rust-snmp -H 10.0.0.1 --snmp-version=3 \
    --snmpv3-username=my-user --snmpv3-auth-protocol=SHA256 --snmpv3-auth-passphrase='my-auth-passphrase' \
    --snmpv3-priv-protocol=AES --snmpv3-priv-passphrase='my-priv-passphrase' \
    --json /usr/lib/centreon/plugins/rs-collections/applications-protocol-snmp/uptime.json
```

- `--snmpv3-auth-protocol`: `MD5`, `SHA`, `SHA224`, `SHA256`, `SHA384` or `SHA512`;
- `--snmpv3-priv-protocol`: `DES`, `AES`, `AES192`, `AES192C`, `AES256` or `AES256C`. `AES192` and
  `AES256` extend the key with the Blumenthal method (net-snmp `AES-192`/`AES-256`), `AES192C`
  and `AES256C` with the Reeder method (net-snmp `AES-192-C`/`AES-256-C`, Cisco). Both give the
  same key with a long enough authentication digest (SHA256 and above);
- `--snmpv3-context-name`: the context of the data to read, for an agent that holds several of
  them (e.g. one per VLAN); empty by default, the default context of the agent;
- `--snmpv3-security-engine-id`: the engine ID of the agent (its `snmpEngineID.0` object), in
  hexadecimal. It identifies the agent, and the authentication and privacy keys are derived from
  it and the passphrases. By default the plugin discovers it with a first, unauthenticated
  request: giving it saves that request;
- `--snmpv3-context-engine-id`: the engine ID of the SNMP entity that holds the data to read, in
  hexadecimal. It defaults to the engine ID of the agent, right for a device queried directly,
  and is only needed through an SNMP proxy, which forwards the request to that entity.

The SNMPv3 options are ignored when the SNMP version is not 3, and `--snmp-community` is ignored
with SNMPv3.

`Get` queries are sent together in one Get request, on the exact OIDs: an OID that the agent
does not hold is never given the value of the next object of the MIB, the plugin exits UNKNOWN
naming the query.

With SNMP v1 (`--snmp-version=1`), walks use GetNext requests instead of GetBulk ones, so they
need one round trip per value. SNMP v1 cannot carry 64-bit counters: the agent does not hold
them for a `Get` query, and a walk skips them.

## Deltas between two executions

A collection computes what happened since the previous check with `Delta({x})`, the difference
for each instance of the collected value `{x}`, and `Rate({x})`, the same per second:

```json
{ "name": "interface.traffic.in.bitspersecond", "prefix": "{ifName}",
  "value": "Rate({ifHCInOctets}) * 8", "uom": "b/s", "min": 0 }
```

The previous values are kept in a cache file, the equivalent of the Perl plugins' statefiles:

- it is stored in `/var/lib/centreon/centplugins`, or in the directory given by `--cache-dir`;
- its name is `rs-snmp_<host>_<port>_<hash><suffix>.json`, where the hash covers the collection,
  its SNMP queries once the command-line overrides are applied (an overridden OID gets its own
  file) and the `--filter-in`/`--filter-out` filters, and the suffix is the one given by
  `--cache-suffix` (letters, digits, `.`, `-`, `_`). The SNMP community is not part of the name:
  two services using the same collection on the same host with different communities, such as
  Cisco `community@vlan` views, must be told apart with `--cache-suffix`.

Values are matched by instance index. A Counter32 that decreased has wrapped; any other value
that decreased was reset (device restart, counters cleared), and its delta is its current value.
The first execution reports `UNKNOWN`, as does a cache file that cannot be read (it is then
reset) or written. An instance without a previous value has no metric until the next execution.

## Debugging a collection

Useful options when writing or debugging a collection:

- `--check-format`: check the validity of the JSON file and exit, with the monitoring exit
  statuses: `0` valid, `1` valid with warnings, `2` invalid, `3` file not readable
- `--check-response`: display the raw SNMP response
- `--list-counters`: list the SNMP queries, metrics and aggregations of the collection, the options
  overriding them, and the macros each section can read
- `--help`: list all options

# Collections

The collections maintained by Centreon are in the [`rs-collections/`](rs-collections/) directory,
one subdirectory per pack.

The format is specified as a JSON schema:
`https://centreon.github.io/centreon-plugins/rs-collections/snmp/v0/rs-collection.schema.json`.
Referencing it in the `$schema` field enables completion and validation in most editors.
The full description of the format is in the
[how-to guide](https://docs.centreon.com/pp/integrations/plugin-packs/getting-started/how-to-guides/rust-collections/).

A collection describes three stages, run in this order:

1. `collect`: the SNMP queries sent to the device
2. `compute`: the metrics and aggregations computed from the collected values
3. `output`: how the result is displayed for each status

Example, `rs-collections/applications-protocol-snmp/uptime.json`:

```json
{
  "$schema": "https://centreon.github.io/centreon-plugins/rs-collections/snmp/v0/rs-collection.schema.json",
  "format_version": 0,
  "collect": {
    "snmp": [
      {
        "name": "hrSystemUptime",
        "oid": ".1.3.6.1.2.1.25.1.1.0",
        "query": "Get"
      }
    ]
  },
  "compute": {
    "metrics": [],
    "aggregations": [
      {
        "name": "system.uptime.seconds",
        "value": "{hrSystemUptime} / 100",
        "uom": "s",
        "min": 0,
        "threshold-suffix": "seconds"
      }
    ]
  },
  "output": {
    "ok": "OK: Uptime: {aggregations.system.uptime.seconds}s",
    "warning": "WARNING: ",
    "detail_warning": true,
    "critical": "CRITICAL: ",
    "detail_critical": true
  }
}
```

The `threshold-suffix` field defines the threshold options of the metric: here,
`--warning-seconds` and `--critical-seconds`.

For a table (`"query": "Walk"`) with one metric per instance and an aggregation over all
instances, see `rs-collections/applications-protocol-snmp/cpu.json`.

## Adapting a collection from the command line

A collection can be adapted for a single run without editing its file. A single generic
collection can thus serve many services, each command passing its own OID, unit, output or
thresholds, typically from service macros. For example, the generic collection
`applications-protocol-snmp/single-numeric-value.json` reads one value, as the Perl
`numeric-value` mode does (by default `sysUpTime`, `.1.3.6.1.2.1.1.3.0`). Its SNMP query is named
`query`, and its metric is named `value`, with the threshold suffix `metric`:

```bash
centreon-plugin-rust-snmp -H 10.0.0.1 -c my-snmp-community \
    --json /usr/lib/centreon/plugins/rs-collections/applications-protocol-snmp/single-numeric-value.json \
    --oid-query=.1.3.6.1.4.1.4555.10.20.12.1.30000.27.1 \
    --output-ok='OK: {metrics.value} kWh' \
    --uom-metric=kWh \
    --name-metric=power.energy.kilowatthour \
    --warning-metric=1000
```

Metrics and aggregations are designated by their `threshold-suffix`, SNMP queries by their
`name`. Inside the collection, in the expressions and the output, a metric or an aggregation is
designated by its `name` instead (`{metrics.<name>}`, `{aggregations.<name>}`): the name identifies
it in the collection, the suffix names its options. Neither changes when its perfdata is renamed.
`--list-counters` lists, for a collection, every option with its suffix, `--set` paths included,
and the macros each section can read.

| Option                                      | Changes                                                                                    |
| ------------------------------------------- | ------------------------------------------------------------------------------------------ |
| `--warning-<suffix>`, `--critical-<suffix>` | thresholds of a metric or an aggregation                                                   |
| `--value-<suffix>`                          | the expression computing it, such as `--value-metric='{query} / 10'`                       |
| `--uom-<suffix>`                            | its unit                                                                                   |
| `--min-<suffix>`, `--max-<suffix>`          | the bounds of its perfdata                                                                 |
| `--name-<suffix>`                           | the name of its perfdata                                                                   |
| `--oid-<name>`                              | the OID of an SNMP query                                                                   |
| `--output-<field>`                          | a text of the output, such as `--output-ok`, `--output-critical` or `--output-detail-ok`   |
| `--set <path>=<value>`                      | any of these fields, by its path in the collection: `--set 'compute.metrics[bytes].uom=B'` |
| `--set compute.<array>[<suffix>].min_expr=` | the expression computing a bound of its perfdata, or `max_expr`                            |

`--help` lists the paths accepted by `--set`.

- An empty value changes nothing, so that a command can pass a macro left empty.
- Renaming a metric only changes the name of its perfdata: the other options keep designating it
  by its suffix, and the output keeps referring to it by the name of the collection. A command
  can thus offer `--name-metric=$_SERVICEPERFNAME$ --uom-metric=$_SERVICEUOM$` whether the name is
  overridden or not. A name already used by another perfdata is refused.
- When an option is given several times, the last one wins.
- The computation can be changed too, for example to convert a value:
  `--value-metric='{query} / 1000'`. Renaming its perfdata with
  `--name-<suffix>` then keeps it apart from the values of the collection in the graphs.
- Values are checked: units, names, numbers, thresholds, OIDs and expressions must be valid,
  expressions are limited to 512 characters and their macros must exist, and output texts cannot
  contain `|` or line breaks. The SNMP queries themselves cannot be changed, except their OID.
- An option designating nothing is an error. So is a suffix shared by several elements, which
  `--check-format` reports as a warning.
- `--check-format` and `--list-counters` display the changes applied.

Since an empty value changes nothing, a generic service template can pass every field as a service
macro, and each service fills in only the ones it needs. For example, with the host template of the
`applications-protocol-snmp-rs` pack, whose `$_HOSTSNMP_EXTRA_OPTIONS$` holds the options of the
Rust plugin, such as `--port`:

```bash
$CENTREONPLUGINS$/centreon-plugin-rust-snmp -H '$HOSTADDRESS$' -c '$_HOSTSNMPCOMMUNITY$' \
    -v '$_HOSTSNMPVERSION$' $_HOSTSNMP_EXTRA_OPTIONS$ \
    --json '$CENTREONPLUGINS$/rs-collections/applications-protocol-snmp/single-numeric-value.json' \
    --oid-query='$_SERVICEOID$' --value-metric='$_SERVICEEXPRESSION$' \
    --name-metric='$_SERVICEPERFDATA_NAME$' --uom-metric='$_SERVICEPERFDATA_UNIT$' \
    --warning-metric='$_SERVICEWARNING$' --critical-metric='$_SERVICECRITICAL$' \
    --output-ok='$_SERVICEOUTPUT_OK$' $_SERVICEEXTRA_OPTIONS$
```

`$_SERVICEEXPRESSION$` computes the value from the raw one, `{query}`: for example, `{query} / 10`
divides it by ten. Thresholds, perfdata and the default message apply to the computed value. A
message of its own, in `$_SERVICEOUTPUT_OK$`, refers to it as `{metrics.value}`:
`OK: {metrics.value} kWh`.

# Development

## Toolchains

`rust-toolchain.toml` pins the stable toolchain used to build, lint and test
the plugin, the same as the CI. rustup installs and selects it automatically
for any `cargo` command run in this directory.

Formatting is the exception: `rustfmt.toml` relies on options only available
on the nightly channel, so the code is formatted with the dated nightly named
in `rustfmt-toolchain.txt`, the same as the CI and the git hooks:

```bash
rustup toolchain install "$(< rustfmt-toolchain.txt)" --profile minimal --component rustfmt
cargo "+$(< rustfmt-toolchain.txt)" fmt
```

To move to a newer nightly, change that file only, then reformat with it.

## Quality gate

Before opening a pull request touching `rust-plugins/`, run the following command or
enable githooks (recommended):

```bash
./scripts/check.sh
```

`scripts/check.sh` is the single definition of the checks: the `lint` and
`build` jobs of `.github/workflows/generic-plugins.yml` and the git hook call
it too. It runs every check by default (`Cargo.lock` consistency, formatting,
`clippy --all-targets -D warnings`, `cargo test --all-targets`), or only the
ones given as arguments:

```bash
./scripts/check.sh fmt clippy
```

## No panic in production code

A panic reachable from untrusted input (a malformed JSON definition, a
malicious SNMP response) turns a reportable `UNKNOWN` into a plugin crash.
`Cargo.toml` therefore enables, under `[lints.clippy]`, the clippy lints that
forbid `.unwrap()`, `.expect()`, `panic!`, `todo!`, `unimplemented!`,
`unreachable!` and assertions in functions returning a `Result`. Being clippy
lints, they run wherever clippy runs: CI, git hook and `scripts/check.sh`.

Test code is exempted by `clippy.toml`. When a call genuinely cannot fail,
state why with `#[expect(clippy::expect_used, reason = "...")]`.

With the repository's git hooks (`git config core.hooksPath .githooks`), the
`Cargo.lock`, formatting and clippy checks also run on commit, depending on the
staged files.
