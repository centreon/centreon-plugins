*** Settings ***
Documentation       centreon-plugin-rust-snmp: override collection fields from the command line

Resource            ${CURDIR}${/}..${/}..${/}..${/}resources/import.resource

Suite Setup         Ctn Generic Suite Setup
Suite Teardown      Ctn Generic Suite Teardown
Test Timeout        120s


*** Variables ***
${CGS_COLLECTIONS}      ${CURDIR}${/}..${/}..${/}..${/}..${/}rust-plugins${/}rs-collections${/}applications-protocol-snmp


*** Test Cases ***
cgs-overrides ${tc}
    [Tags]    snmp    centreon-plugin-rust-snmp
    ${command}    Catenate
    ...    ${CENTREON_PLUGIN_RUST_SNMP}
    ...    -j ${CGS_COLLECTIONS}${/}cpu.json
    ...    --hostname=${HOSTNAME}
    ...    --port=${SNMPPORT}
    ...    --snmp-version=${SNMPVERSION}
    ...    --snmp-community=apps/protocols/snmp/rust-options-overrides
    ...    ${extra_options}

    Ctn Run Command Without Connector And Check Result As Strings    ${command}    ${expected_result}

    Examples:
    ...    tc
    ...    extra_options
    ...    expected_result
    ...    --
    ...    1
    ...    ${EMPTY}
    ...    OK: avg.cpu.usage.percent is 26% | '0#core.cpu.usage.percent'=2%;;;0;100 '1#core.cpu.usage.percent'=50%;;;0;100 avg.cpu.usage.percent=26%;;;0;100
    ...    2
    ...    --oid-cpu=1.3.6.1.4.1.99999.1.1
    ...    OK: avg.cpu.usage.percent is 80% | '0#core.cpu.usage.percent'=70%;;;0;100 '1#core.cpu.usage.percent'=90%;;;0;100 avg.cpu.usage.percent=80%;;;0;100
    ...    3
    ...    --set collect.snmp[cpu].oid=.1.3.6.1.4.1.99999.1.1 --critical-average=75
    ...    CRITICAL: avg.cpu.usage.percent is 80% | '0#core.cpu.usage.percent'=70%;;;0;100 '1#core.cpu.usage.percent'=90%;;;0;100 avg.cpu.usage.percent=80%;;75;0;100
    ...    4
    ...    --oid-cpu=1.3.6.1.4.1.99999.1.1.9
    ...    UNKNOWN: Empty response from the server. Does the community have sufficient permissions ?
    ...    5
    ...    --output-ok='CPU fine'
    ...    CPU fine | '0#core.cpu.usage.percent'=2%;;;0;100 '1#core.cpu.usage.percent'=50%;;;0;100 avg.cpu.usage.percent=26%;;;0;100
    ...    6
    ...    --warning-average=20
    ...    WARNING: avg.cpu.usage.percent is 26% | '0#core.cpu.usage.percent'=2%;;;0;100 '1#core.cpu.usage.percent'=50%;;;0;100 avg.cpu.usage.percent=26%;20;;0;100
    ...    7
    ...    --critical-core=40 --output-critical='CPU overloaded' --output-detail-critical=false
    ...    CPU overloaded | '0#core.cpu.usage.percent'=2%;;40;0;100 '1#core.cpu.usage.percent'=50%;;40;0;100 avg.cpu.usage.percent=26%;;;0;100
    ...    8
    ...    --set compute.aggregations[average].max=200 --set compute.aggregations[average].uom=pct
    ...    OK: avg.cpu.usage.percent is 26% | '0#core.cpu.usage.percent'=2%;;;0;100 '1#core.cpu.usage.percent'=50%;;;0;100 avg.cpu.usage.percent=26pct;;;0;200
    ...    9
    ...    --set compute.metrics[core].warning=10 --warning-core=60
    ...    OK: avg.cpu.usage.percent is 26% | '0#core.cpu.usage.percent'=2%;60;;0;100 '1#core.cpu.usage.percent'=50%;60;;0;100 avg.cpu.usage.percent=26%;;;0;100
    ...    10
    ...    --warning-average= --output-ok=
    ...    OK: avg.cpu.usage.percent is 26% | '0#core.cpu.usage.percent'=2%;;;0;100 '1#core.cpu.usage.percent'=50%;;;0;100 avg.cpu.usage.percent=26%;;;0;100
    ...    11
    ...    --check-format --oid-cpu=.1.3.6.1.2.1.25.3.3.1.2 --warning-core=80
    ...    Check format of JSON file '${CGS_COLLECTIONS}${/}cpu.json'\nOverride applied: collect.snmp[cpu].oid = ".1.3.6.1.2.1.25.3.3.1.2"\nOverride applied: compute.metrics[core].warning = "80"\nJSON is valid
    ...    12
    ...    --list-counters --output-detail-ok=true
    ...    SNMP queries:\n${SPACE}${SPACE}cpu: Walk 1.3.6.1.2.1.25.3.3.1.2 (OID can be overridden using options: --oid-cpu=<OID> or --set collect.snmp[cpu].oid=<OID>)\nMetrics:\n${SPACE}${SPACE}core.cpu.usage.percent (threshold suffix: core)\n${SPACE}${SPACE}${SPACE}${SPACE}can be overridden using options: --warning-core, --critical-core, --value-core, --uom-core, --name-core, --min-core, --max-core\n${SPACE}${SPACE}${SPACE}${SPACE}or using: --set compute.metrics[core].<field>=<VALUE>, where <field> is one of: value, min_expr, max_expr, name, uom, min, max, warning, critical\nAggregations:\n${SPACE}${SPACE}avg.cpu.usage.percent (threshold suffix: average)\n${SPACE}${SPACE}${SPACE}${SPACE}can be overridden using options: --warning-average, --critical-average, --value-average, --uom-average, --name-average, --min-average, --max-average\n${SPACE}${SPACE}${SPACE}${SPACE}or using: --set compute.aggregations[average].<field>=<VALUE>, where <field> is one of: value, min_expr, max_expr, name, uom, min, max, warning, critical\nOutput:\n${SPACE}${SPACE}can be overridden using options: --output-ok, --output-detail-ok, --output-warning, --output-detail-warning, --output-critical, --output-detail-critical, --output-unknown, --output-detail-unknown, --output-no-data, --output-metric-separator\n${SPACE}${SPACE}or using: --set output.<field>=<VALUE>, where <field> is one of: ok, detail_ok, warning, detail_warning, critical, detail_critical, unknown, detail_unknown, no_data, metric_separator\nMacros:\n${SPACE}${SPACE}in compute.metrics (value, prefix, min_expr, max_expr), the following macros may be used: {cpu} (per instance)\n${SPACE}${SPACE}in compute.aggregations, the following macros may be used: {cpu} (per instance), {metrics.core.cpu.usage.percent} (per instance)\n${SPACE}${SPACE}in output, the following macros may be used: {cpu} (per instance), {metrics.core.cpu.usage.percent} (per instance), {aggregations.avg.cpu.usage.percent}\nApplied overrides:\n${SPACE}${SPACE}output.detail_ok = true\nTips:\n${SPACE}${SPACE}- Macros designate a metric or an aggregation by its name, options by its threshold suffix.\n${SPACE}${SPACE}- A macro holding one value per instance is left as written in the output messages.\n${SPACE}${SPACE}- An option given an empty value changes nothing, so that a service template can pass every macro.\n${SPACE}${SPACE}- --check-format and --list-counters show the overrides applied by the options given along with them.
    ...    13
    ...    --warning-foo=1
    ...    UNKNOWN: Invalid override '--warning-foo': the collection has no compute.metrics[foo].warning or compute.aggregations[foo].warning (see --list-counters)
    ...    14
    ...    --oid-unknown=1.3.6.1.4.1.99999.1.1
    ...    UNKNOWN: Invalid override '--oid-unknown': the collection has no collect.snmp[unknown].oid (see --list-counters)
    ...    15
    ...    --oid-cpu=1.3.6.1
    ...    UNKNOWN: Invalid override '--oid-cpu': '1.3.6.1' is not a numeric OID of at least 5 arcs, such as 1.3.6.1.2.1.25.2.3.1
    ...    16
    ...    --output-ok='OK | fake=1'
    ...    UNKNOWN: Invalid override '--output-ok': the plugin output cannot contain '|' or line breaks
    ...    17
    ...    --set output.detail_ok=maybe
    ...    UNKNOWN: Invalid override '--set output.detail_ok=maybe': 'maybe' is not a boolean: expected true or false
    ...    18
    ...    --warning-average=10:5
    ...    UNKNOWN: Invalid override '--warning-average': Threshold: The start value 10 must be less than the end value 5
    ...    19
    ...    --set 'compute.metrics[core].uom=B;1'
    ...    UNKNOWN: Invalid override '--set compute.metrics[core].uom=B;1': 'B;1' is not a valid unit: only letters, '%' and '/' are allowed
    ...    20
    ...    --set output.ok
    ...    UNKNOWN: Invalid override '--set output.ok': expected <path>=<value>
    # --set changes the OID of a query
    ...    21
    ...    --set collect.snmp[cpu].oid=1.3.6.1.4.1.99999.1.1
    ...    OK: avg.cpu.usage.percent is 80% | '0#core.cpu.usage.percent'=70%;;;0;100 '1#core.cpu.usage.percent'=90%;;;0;100 avg.cpu.usage.percent=80%;;;0;100
    # --set changes a text of the output, which can refer to the computed values
    ...    22
    ...    --set 'output.ok=CPU is fine: {aggregations.avg.cpu.usage.percent}% on average'
    ...    CPU is fine: 26% on average | '0#core.cpu.usage.percent'=2%;;;0;100 '1#core.cpu.usage.percent'=50%;;;0;100 avg.cpu.usage.percent=26%;;;0;100
    # the texts of the other statuses are templates too, followed by the details of
    # the metrics out of their thresholds unless the matching detail_* is false
    ...    23
    ...    --warning-core=40 --set 'output.warning=CPU busy, {aggregations.avg.cpu.usage.percent}% on average: '
    ...    CPU busy, 26% on average: '1#core.cpu.usage.percent' is 50% | '0#core.cpu.usage.percent'=2%;40;;0;100 '1#core.cpu.usage.percent'=50%;40;;0;100 avg.cpu.usage.percent=26%;;;0;100
    ...    24
    ...    --critical-average=20 --set 'output.critical=CPU overloaded: {aggregations.avg.cpu.usage.percent}% on average' --set output.detail_critical=false
    ...    CPU overloaded: 26% on average | '0#core.cpu.usage.percent'=2%;;;0;100 '1#core.cpu.usage.percent'=50%;;;0;100 avg.cpu.usage.percent=26%;;20;0;100
    # with detail_ok, the OK text is followed by the details of every metric
    ...    25
    ...    --set 'output.ok=CPU OK, {aggregations.avg.cpu.usage.percent}% on average: ' --set output.detail_ok=true
    ...    CPU OK, 26% on average: '0#core.cpu.usage.percent' is 2%, '1#core.cpu.usage.percent' is 50%, avg.cpu.usage.percent is 26% | '0#core.cpu.usage.percent'=2%;;;0;100 '1#core.cpu.usage.percent'=50%;;;0;100 avg.cpu.usage.percent=26%;;;0;100
    # the shortcuts of the output reach every status
    ...    26
    ...    --critical-core=40 --output-critical='CRITICAL: {aggregations.avg.cpu.usage.percent}% on average' --output-detail-critical=false
    ...    CRITICAL: 26% on average | '0#core.cpu.usage.percent'=2%;;40;0;100 '1#core.cpu.usage.percent'=50%;;40;0;100 avg.cpu.usage.percent=26%;;;0;100
    # --set changes the expressions computing a metric or an aggregation
    ...    27
    ...    --set 'compute.aggregations[average].value=Max({cpu})' --critical-average=45
    ...    CRITICAL: avg.cpu.usage.percent is 50% | '0#core.cpu.usage.percent'=2%;;;0;100 '1#core.cpu.usage.percent'=50%;;;0;100 avg.cpu.usage.percent=50%;;45;0;100
    ...    28
    ...    --set 'compute.metrics[core].value={cpu} / 2'
    ...    OK: avg.cpu.usage.percent is 26% | '0#core.cpu.usage.percent'=1%;;;0;100 '1#core.cpu.usage.percent'=25%;;;0;100 avg.cpu.usage.percent=26%;;;0;100
    ...    29
    ...    --set 'compute.aggregations[average].max_expr=Max({cpu}) * 3'
    ...    OK: avg.cpu.usage.percent is 26% | '0#core.cpu.usage.percent'=2%;;;0;100 '1#core.cpu.usage.percent'=50%;;;0;100 avg.cpu.usage.percent=26%;;;0;150
    # an expression is checked when the command line is read, its macros once the
    # collection is loaded
    ...    30
    ...    --set 'compute.aggregations[average].value=Max({cpu}'
    ...    UNKNOWN: Invalid override '--set compute.aggregations[average].value=Max({cpu}': 'Max({cpu}' is not a valid expression: unexpected end of expression
    ...    31
    ...    --set 'compute.aggregations[average].value=Max({undefined})'
    ...    UNKNOWN: Invalid collection once the command-line overrides are applied: Aggregation "avg.cpu.usage.percent", field "value": Undefined macro in expression: {undefined}

cgs-overrides-not-allowed ${tc}
    [Tags]    snmp    centreon-plugin-rust-snmp
    ${command}    Catenate
    ...    ${CENTREON_PLUGIN_RUST_SNMP}
    ...    -j ${CGS_COLLECTIONS}${/}cpu.json
    ...    --hostname=${HOSTNAME}
    ...    --port=${SNMPPORT}
    ...    --snmp-version=${SNMPVERSION}
    ...    --snmp-community=apps/protocols/snmp/rust-options-overrides
    ...    --set ${path}=x

    Ctn Run Command Without Connector And Check Result As Regexp
    ...    ${command}
    ...    ^UNKNOWN: Invalid override '--set [^']+=x': [^ ]+ cannot be overridden from the command line[.] Overridable paths:

    Examples:
    ...    tc
    ...    path
    ...    --
    ...    1
    ...    format_version
    ...    2
    ...    collect.snmp[cpu].name
    ...    3
    ...    collect.snmp[cpu].query
    ...    4
    ...    compute.metrics[core].prefix
    ...    5
    ...    compute.metrics[core].threshold-suffix
    ...    6
    ...    output.instance_separator

cgs-overrides-collision ${tc}
    [Tags]    snmp    centreon-plugin-rust-snmp
    ${command}    Catenate
    ...    ${CENTREON_PLUGIN_RUST_SNMP}
    ...    -j ${CURDIR}${/}rust-options-overrides-collision.json
    ...    --hostname=${HOSTNAME}
    ...    --port=${SNMPPORT}
    ...    --snmp-version=${SNMPVERSION}
    ...    --snmp-community=apps/protocols/snmp/rust-options-overrides
    ...    ${extra_options}

    Ctn Run Command Without Connector And Check Result As Strings    ${command}    ${expected_result}

    Examples:
    ...    tc
    ...    extra_options
    ...    expected_result
    ...    --
    ...    1
    ...    --check-format
    ...    Check format of JSON file '${CURDIR}${/}rust-options-overrides-collision.json'\nWARNING: 'usage' designates several elements (compute.metrics[core.cpu.usage.percent], compute.aggregations[usage]): the command-line overrides using it will be refused. You should change one of these labels to make it unambiguous\nJSON is valid
    ...    2
    ...    --warning-usage=10
    ...    UNKNOWN: Invalid override '--warning-usage': it designates several elements (compute.metrics[core.cpu.usage.percent], compute.aggregations[usage]): the collection must give them different identifiers
    ...    3
    ...    --set compute.aggregations[usage].warning=10
    ...    WARNING: usage is 26% | '0#core.cpu.usage.percent'=2%;;;; '1#core.cpu.usage.percent'=50%;;;; usage=26%;10;;;
    ...    4
    ...    --set compute.metrics[usage].warning=10
    ...    WARNING: '1#core.cpu.usage.percent' is 50% | '0#core.cpu.usage.percent'=2%;10;;; '1#core.cpu.usage.percent'=50%;10;;; usage=26%;;;;
    # the name of an element never designates it
    ...    5
    ...    --warning-core.cpu.usage.percent=10
    ...    UNKNOWN: Invalid override '--warning-core.cpu.usage.percent': the collection has no compute.metrics[core.cpu.usage.percent].warning or compute.aggregations[core.cpu.usage.percent].warning (see --list-counters)

cgs-check-format-exit-status ${tc}
    [Tags]    snmp    centreon-plugin-rust-snmp
    ${result}    Run Process
    ...    ${CENTREON_PLUGIN_RUST_SNMP}
    ...    -j    ${json_file}
    ...    --check-format

    Should Be Equal As Integers
    ...    ${result.rc}
    ...    ${expected_rc}
    ...    Wrong exit status for '${json_file}':\n${result.stdout}

    Examples:
    ...    tc
    ...    json_file
    ...    expected_rc
    ...    --
    ...    1
    ...    ${CGS_COLLECTIONS}${/}cpu.json
    ...    0
    ...    2
    ...    ${CURDIR}${/}rust-options-overrides-collision.json
    ...    1
    ...    3
    ...    ${CURDIR}${/}rust-options-overrides-invalid.json
    ...    2
    ...    4
    ...    ${CURDIR}${/}rust-options-overrides-nonexistent.json
    ...    3

cgs-overrides-rename ${tc}
    [Documentation]    renaming an element renames its perfdata only: the options keep designating it
    ...    by its threshold suffix, in any order, and the expressions keep referring to it
    ...    by its name
    [Tags]    snmp    centreon-plugin-rust-snmp
    ${command}    Catenate
    ...    ${CENTREON_PLUGIN_RUST_SNMP}
    ...    -j ${CGS_COLLECTIONS}${/}cpu.json
    ...    --hostname=${HOSTNAME}
    ...    --port=${SNMPPORT}
    ...    --snmp-version=${SNMPVERSION}
    ...    --snmp-community=apps/protocols/snmp/rust-options-overrides
    ...    ${extra_options}

    Ctn Run Command Without Connector And Check Result As Strings    ${command}    ${expected_result}

    Examples:
    ...    tc
    ...    extra_options
    ...    expected_result
    ...    --
    # designated by its threshold suffix, before or after its renaming
    ...    1
    ...    --name-core=cpu.load --warning-core=10
    ...    WARNING: '1#cpu.load' is 50% | '0#cpu.load'=2%;10;;0;100 '1#cpu.load'=50%;10;;0;100 avg.cpu.usage.percent=26%;;;0;100
    ...    2
    ...    --warning-core=10 --name-core=cpu.load
    ...    WARNING: '1#cpu.load' is 50% | '0#cpu.load'=2%;10;;0;100 '1#cpu.load'=50%;10;;0;100 avg.cpu.usage.percent=26%;;;0;100
    ...    3
    ...    --name-core=cpu.load --set compute.metrics[core].critical=40
    ...    CRITICAL: '1#cpu.load' is 50% | '0#cpu.load'=2%;;40;0;100 '1#cpu.load'=50%;;40;0;100 avg.cpu.usage.percent=26%;;;0;100
    # the output keeps referring to a renamed aggregation by its name
    ...    4
    ...    --name-average=cpu.average
    ...    OK: avg.cpu.usage.percent is 26% | '0#core.cpu.usage.percent'=2%;;;0;100 '1#core.cpu.usage.percent'=50%;;;0;100 cpu.average=26%;;;0;100
    ...    5
    ...    --name-average=cpu.average --warning-average=20
    ...    WARNING: cpu.average is 26% | '0#core.cpu.usage.percent'=2%;;;0;100 '1#core.cpu.usage.percent'=50%;;;0;100 cpu.average=26%;20;;0;100
    # the new name designates nothing
    ...    6
    ...    --name-core=cpu.load --warning-cpu.load=10
    ...    UNKNOWN: Invalid override '--warning-cpu.load': the collection has no compute.metrics[cpu.load].warning or compute.aggregations[cpu.load].warning (see --list-counters)
    # two elements cannot report the same perfdata name
    ...    7
    ...    --name-average=core.cpu.usage.percent
    ...    UNKNOWN: Invalid override '--name-average': "core.cpu.usage.percent" is already the perfdata name of another element (see --list-counters)
    # neither does its name in the collection
    ...    8
    ...    --name-core=cpu.load --warning-core.cpu.usage.percent=10
    ...    UNKNOWN: Invalid override '--warning-core.cpu.usage.percent': the collection has no compute.metrics[core.cpu.usage.percent].warning or compute.aggregations[core.cpu.usage.percent].warning (see --list-counters)
