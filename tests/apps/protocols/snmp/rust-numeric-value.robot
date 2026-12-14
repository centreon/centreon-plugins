*** Settings ***
Documentation       centreon-plugin-rust-snmp: the generic collection single-numeric-value.json of
...                 centreon-plugin-applications-protocol-snmp-rs, reading a single numeric value
...                 as the numeric-value mode of apps::protocols::snmp::plugin does

Resource            ${CURDIR}${/}..${/}..${/}..${/}resources/import.resource

Suite Setup         Ctn Generic Suite Setup
Suite Teardown      Ctn Generic Suite Teardown
Test Timeout        120s


*** Variables ***
${COLLECTION}       ${CURDIR}${/}..${/}..${/}..${/}..${/}rust-plugins${/}rs-collections${/}applications-protocol-snmp${/}single-numeric-value.json


*** Test Cases ***
rust-numeric-value ${tc}
    [Tags]    snmp    centreon-plugin-rust-snmp
    ${command}    Catenate
    ...    ${CENTREON_PLUGIN_RUST_SNMP}
    ...    -j ${COLLECTION}
    ...    --hostname=${HOSTNAME}
    ...    --port=${SNMPPORT}
    ...    --snmp-version=${SNMPVERSION}
    ...    --snmp-community=apps/protocols/snmp/rust-numeric-value
    ...    ${extra_options}

    Ctn Run Command Without Connector And Check Result As Strings    ${command}    ${expected_result}

    Examples:
    ...    tc
    ...    extra_options
    ...    expected_result
    ...    --
    ...    1
    ...    ${EMPTY}
    ...    OK: current value is 123456 | value=123456;;;;
    # a table cell, whose OID does not end with .0, is read itself and not the next one
    ...    2
    ...    --oid-query=.1.3.6.1.4.1.4555.10.20.12.1.30000.27.1
    ...    OK: current value is 1234 | value=1234;;;;
    ...    3
    ...    --check-format
    ...    Check format of JSON file '${COLLECTION}' JSON is valid
    # an OID the device does not hold is not read as 0
    ...    4
    ...    --oid-query=.1.3.6.1.4.1.4555.10.20.12.1.30000.99.0
    ...    UNKNOWN: No value for the SNMP query 'query': the device does not hold the OID .1.3.6.1.4.1.4555.10.20.12.1.30000.99.0

rust-numeric-value-overrides ${tc}
    [Documentation]    the command line of the numeric-value mode, translated into overrides:
    ...    --oid, --format '%s kWh', --perfdata-unit 'kWh', --perfdata-name 'Energie'
    [Tags]    snmp    centreon-plugin-rust-snmp
    ${command}    Catenate
    ...    ${CENTREON_PLUGIN_RUST_SNMP}
    ...    -j ${COLLECTION}
    ...    --hostname=${HOSTNAME}
    ...    --port=${SNMPPORT}
    ...    --snmp-version=${SNMPVERSION}
    ...    --snmp-community=apps/protocols/snmp/rust-numeric-value
    ...    --oid-query=.1.3.6.1.4.1.4555.10.20.12.1.30000.27.1
    ...    --output-ok='OK: {query} kWh'
    ...    --set compute.metrics[metric].uom=kWh
    ...    --set compute.metrics[metric].name=Energie
    ...    ${extra_options}

    Ctn Run Command Without Connector And Check Result As Strings    ${command}    ${expected_result}

    Examples:
    ...    tc
    ...    extra_options
    ...    expected_result
    ...    --
    ...    1
    ...    ${EMPTY}
    ...    OK: 1234 kWh | Energie=1234kWh;;;;
    # the renamed metric keeps its threshold suffix
    ...    2
    ...    --warning-metric=1000
    ...    WARNING: Energie is 1234kWh | Energie=1234kWh;1000;;;
    ...    3
    ...    --set compute.metrics[metric].critical=1000
    ...    CRITICAL: Energie is 1234kWh | Energie=1234kWh;;1000;;
    # and the name the expressions know it by
    ...    4
    ...    --output-ok='OK: {metrics.value} kWh'
    ...    OK: 1234 kWh | Energie=1234kWh;;;;
    # a name that would break the perfdata
    ...    5
    ...    --set "compute.metrics[metric].name='Energie totale'"
    ...    UNKNOWN: Invalid override '--set compute.metrics[metric].name='Energie totale'': ''Energie totale'' is not a valid name: only letters, digits, '.', '_', '-' and '/' are allowed
    # the bounds of the perfdata, as --perfdata-min and --perfdata-max
    ...    6
    ...    --set compute.metrics[metric].min=0 --set compute.metrics[metric].max=100000
    ...    OK: 1234 kWh | Energie=1234kWh;;;0;100000
    # its new name names the perfdata only, it does not designate it
    ...    7
    ...    --set compute.metrics[Energie].critical=1000
    ...    UNKNOWN: Invalid override '--set compute.metrics[Energie].critical=1000': the collection has no compute.metrics[Energie].critical (see --list-counters)
    # a conversion of the value, here from kWh to MWh
    ...    8
    ...    --set 'compute.metrics[metric].value={query} / 1000' --set compute.metrics[metric].uom=MWh --output-ok='OK: {metrics.value} MWh'
    ...    OK: 1.23 MWh | Energie=1.23MWh;;;;

rust-numeric-value-shortcuts ${tc}
    [Documentation]    the same command line as rust-numeric-value-overrides, written with the
    ...    shortcuts of each field instead of --set
    [Tags]    snmp    centreon-plugin-rust-snmp
    ${command}    Catenate
    ...    ${CENTREON_PLUGIN_RUST_SNMP}
    ...    -j ${COLLECTION}
    ...    --hostname=${HOSTNAME}
    ...    --port=${SNMPPORT}
    ...    --snmp-version=${SNMPVERSION}
    ...    --snmp-community=apps/protocols/snmp/rust-numeric-value
    ...    --oid-query=.1.3.6.1.4.1.4555.10.20.12.1.30000.27.1
    ...    --output-ok='OK: {query} kWh'
    ...    --uom-metric=kWh
    ...    --name-metric=Energie
    ...    ${extra_options}

    Ctn Run Command Without Connector And Check Result As Strings    ${command}    ${expected_result}

    Examples:
    ...    tc
    ...    extra_options
    ...    expected_result
    ...    --
    ...    1
    ...    ${EMPTY}
    ...    OK: 1234 kWh | Energie=1234kWh;;;;
    # the renamed metric keeps its threshold suffix
    ...    2
    ...    --warning-metric=1000
    ...    WARNING: Energie is 1234kWh | Energie=1234kWh;1000;;;
    ...    3
    ...    --critical-metric=1000 --uom-metric=Wh
    ...    CRITICAL: Energie is 1234Wh | Energie=1234Wh;;1000;;
    # and the name the expressions know it by
    ...    4
    ...    --output-ok='OK: {metrics.value} kWh'
    ...    OK: 1234 kWh | Energie=1234kWh;;;;
    # a name or a unit that would break the perfdata
    ...    5
    ...    --name-metric='Energie totale'
    ...    UNKNOWN: Invalid override '--name-metric': 'Energie totale' is not a valid name: only letters, digits, '.', '_', '-' and '/' are allowed
    ...    6
    ...    --uom-metric='k Wh'
    ...    UNKNOWN: Invalid override '--uom-metric': 'k Wh' is not a valid unit: only letters, '%' and '/' are allowed
    # an unknown metric
    ...    7
    ...    --uom-unknown=kWh
    ...    UNKNOWN: Invalid override '--uom-unknown': the collection has no compute.metrics[unknown].uom or compute.aggregations[unknown].uom (see --list-counters)
    # the bounds of the perfdata, as --perfdata-min and --perfdata-max
    ...    8
    ...    --min-metric=0 --max-metric=100000
    ...    OK: 1234 kWh | Energie=1234kWh;;;0;100000
    ...    9
    ...    --max-metric=unlimited
    ...    UNKNOWN: Invalid override '--max-metric': 'unlimited' is not a number
    # its new name names the perfdata only, it does not designate it
    ...    10
    ...    --critical-Energie=1000
    ...    UNKNOWN: Invalid override '--critical-Energie': the collection has no compute.metrics[Energie].critical or compute.aggregations[Energie].critical (see --list-counters)
    # the format of the value in every status, as --format
    ...    11
    ...    --warning-metric=1000 --output-warning='WARNING: {query} kWh' --output-detail-warning=false
    ...    WARNING: 1234 kWh | Energie=1234kWh;1000;;;
    ...    12
    ...    --critical-metric=1000 --output-critical='CRITICAL: {query} kWh' --output-detail-critical=false
    ...    CRITICAL: 1234 kWh | Energie=1234kWh;;1000;;
    # the computation, here a conversion from kWh to MWh
    ...    13
    ...    --value-metric='{query} / 1000' --uom-metric=MWh --output-ok='OK: {metrics.value} MWh'
    ...    OK: 1.23 MWh | Energie=1.23MWh;;;;
    ...    14
    ...    --value-metric='{query} /'
    ...    UNKNOWN: Invalid override '--value-metric': '{query} /' is not a valid expression: unexpected end of expression

rust-numeric-value-dotted-name ${tc}
    [Documentation]    a name made of several dot-separated parts, as the metrics of the Perl plugins
    [Tags]    snmp    centreon-plugin-rust-snmp
    ${command}    Catenate
    ...    ${CENTREON_PLUGIN_RUST_SNMP}
    ...    -j ${COLLECTION}
    ...    --hostname=${HOSTNAME}
    ...    --port=${SNMPPORT}
    ...    --snmp-version=${SNMPVERSION}
    ...    --snmp-community=apps/protocols/snmp/rust-numeric-value
    ...    --oid-query=.1.3.6.1.4.1.4555.10.20.12.1.30000.27.1
    ...    --uom-metric=kWh
    ...    ${extra_options}

    Ctn Run Command Without Connector And Check Result As Strings    ${command}    ${expected_result}

    Examples:
    ...    tc
    ...    extra_options
    ...    expected_result
    ...    --
    ...    1
    ...    --name-metric=power_supply.energy.kilowatthour
    ...    OK: current value is 1234 | power_supply.energy.kilowatthour=1234kWh;;;;
    ...    2
    ...    --set compute.metrics[metric].name=power_supply.energy.kilowatthour
    ...    OK: current value is 1234 | power_supply.energy.kilowatthour=1234kWh;;;;
    # the options keep designating the metric by its threshold suffix,
    # before as after the renaming
    ...    3
    ...    --name-metric=power_supply.energy.kilowatthour --warning-metric=1000
    ...    WARNING: power_supply.energy.kilowatthour is 1234kWh | power_supply.energy.kilowatthour=1234kWh;1000;;;
    ...    4
    ...    --warning-metric=1000 --name-metric=power_supply.energy.kilowatthour
    ...    WARNING: power_supply.energy.kilowatthour is 1234kWh | power_supply.energy.kilowatthour=1234kWh;1000;;;
    ...    5
    ...    --name-metric=power_supply.energy.kilowatthour --set compute.metrics[metric].critical=1000 --max-metric=5000
    ...    CRITICAL: power_supply.energy.kilowatthour is 1234kWh | power_supply.energy.kilowatthour=1234kWh;;1000;;5000
    ...    6
    ...    --name-metric=power_supply.energy.kilowatthour --output-ok='OK: {metrics.value} kWh'
    ...    OK: 1234 kWh | power_supply.energy.kilowatthour=1234kWh;;;;
    # the new name does not designate it
    ...    7
    ...    --name-metric=power_supply.energy.kilowatthour --warning-power_supply.energy.kilowatthour=1000
    ...    UNKNOWN: Invalid override '--warning-power_supply.energy.kilowatthour': the collection has no compute.metrics[power_supply.energy.kilowatthour].warning or compute.aggregations[power_supply.energy.kilowatthour].warning (see --list-counters)

rust-numeric-value-service-template ${tc}
    [Documentation]    the command proposed for a generic service template: every field comes
    ...    from a service macro, and a macro left empty keeps the value of the collection
    [Tags]    snmp    centreon-plugin-rust-snmp
    ${command}    Catenate
    ...    ${CENTREON_PLUGIN_RUST_SNMP}
    ...    --json=${COLLECTION}
    ...    --hostname=${HOSTNAME}
    ...    --port=${SNMPPORT}
    ...    --snmp-version=${SNMPVERSION}
    ...    --snmp-community=apps/protocols/snmp/rust-numeric-value
    ...    --oid-query='${oid}'
    ...    --value-metric='${expression}'
    ...    --name-metric='${metric_name}'
    ...    --uom-metric='${metric_uom}'
    ...    --warning-metric='${warning}'
    ...    --critical-metric='${critical}'
    ...    --output-ok='${output}'

    Ctn Run Command Without Connector And Check Result As Strings    ${command}    ${expected_result}

    Examples:
    ...    tc
    ...    oid
    ...    expression
    ...    metric_name
    ...    metric_uom
    ...    warning
    ...    critical
    ...    output
    ...    expected_result
    ...    --
    # every macro left empty: the collection as shipped
    ...    1
    ...    ${EMPTY}
    ...    ${EMPTY}
    ...    ${EMPTY}
    ...    ${EMPTY}
    ...    ${EMPTY}
    ...    ${EMPTY}
    ...    ${EMPTY}
    ...    OK: current value is 123456 | value=123456;;;;
    ...    2
    ...    .1.3.6.1.4.1.4555.10.20.12.1.30000.27.1
    ...    ${EMPTY}
    ...    ${EMPTY}
    ...    ${EMPTY}
    ...    ${EMPTY}
    ...    ${EMPTY}
    ...    ${EMPTY}
    ...    OK: current value is 1234 | value=1234;;;;
    ...    3
    ...    .1.3.6.1.4.1.4555.10.20.12.1.30000.27.1
    ...    ${EMPTY}
    ...    power.energy.kilowatthour
    ...    kWh
    ...    ${EMPTY}
    ...    ${EMPTY}
    ...    OK: {metrics.value} kWh
    ...    OK: 1234 kWh | power.energy.kilowatthour=1234kWh;;;;
    ...    4
    ...    .1.3.6.1.4.1.4555.10.20.12.1.30000.27.1
    ...    ${EMPTY}
    ...    power.energy.kilowatthour
    ...    kWh
    ...    1000
    ...    2000
    ...    OK: {metrics.value} kWh
    ...    WARNING: power.energy.kilowatthour is 1234kWh | power.energy.kilowatthour=1234kWh;1000;2000;;
    ...    5
    ...    .1.3.6.1.4.1.4555.10.20.12.1.30000.27.1
    ...    ${EMPTY}
    ...    power.energy.kilowatthour
    ...    kWh
    ...    ${EMPTY}
    ...    1000
    ...    OK: {metrics.value} kWh
    ...    CRITICAL: power.energy.kilowatthour is 1234kWh | power.energy.kilowatthour=1234kWh;;1000;;
    # the raw value converted, here from Wh to kWh: thresholds, perfdata and message follow it
    ...    6
    ...    .1.3.6.1.4.1.4555.10.20.12.1.30000.27.1
    ...    {query} / 1000
    ...    power.energy.kilowatthour
    ...    kWh
    ...    1
    ...    ${EMPTY}
    ...    ${EMPTY}
    ...    WARNING: power.energy.kilowatthour is 1.23kWh | power.energy.kilowatthour=1.23kWh;1;;;
    ...    7
    ...    .1.3.6.1.4.1.4555.10.20.12.1.30000.27.1
    ...    {query} / 1000
    ...    ${EMPTY}
    ...    ${EMPTY}
    ...    ${EMPTY}
    ...    ${EMPTY}
    ...    ${EMPTY}
    ...    OK: current value is 1.23 | value=1.23;;;;
