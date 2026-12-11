*** Settings ***
Documentation       centreon-plugin-rust-snmp: generic collection reading a single numeric value,
...                 as the numeric-value mode of apps::protocols::snmp::plugin does

Resource            ${CURDIR}${/}..${/}..${/}..${/}resources/import.resource

Suite Setup         Ctn Generic Suite Setup
Suite Teardown      Ctn Generic Suite Teardown
Test Timeout        120s


*** Variables ***
${COLLECTION}       ${CURDIR}${/}rust-numeric-value.json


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
    ...    --oid-value=.1.3.6.1.4.1.4555.10.20.12.1.30000.27.1
    ...    OK: current value is 1234 | value=1234;;;;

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
    ...    --oid-value=.1.3.6.1.4.1.4555.10.20.12.1.30000.27.1
    ...    --output-ok='OK: {value} kWh'
    ...    --set compute.aggregations[value].uom=kWh
    ...    --set compute.aggregations[value].name=Energie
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
    # the renamed aggregation keeps its threshold suffix
    ...    2
    ...    --warning-value=1000
    ...    WARNING: Energie is 1234kWh | Energie=1234kWh;1000;;;
    ...    3
    ...    --set compute.aggregations[value].critical=1000
    ...    CRITICAL: Energie is 1234kWh | Energie=1234kWh;;1000;;
    # and the name the expressions know it by
    ...    4
    ...    --output-ok='OK: {aggregations.value} kWh'
    ...    OK: 1234 kWh | Energie=1234kWh;;;;
    # a name that would break the perfdata
    ...    5
    ...    --set "compute.aggregations[value].name='Energie totale'"
    ...    UNKNOWN: Invalid override '--set compute.aggregations[value].name='Energie totale'': ''Energie totale'' is not a valid name: only letters, digits, '.', '_', '-' and '/' are allowed
    # the bounds of the perfdata, as --perfdata-min and --perfdata-max
    ...    6
    ...    --set compute.aggregations[value].min=0 --set compute.aggregations[value].max=100000
    ...    OK: 1234 kWh | Energie=1234kWh;;;0;100000
    # its new name names the perfdata only, it does not designate it
    ...    7
    ...    --set compute.aggregations[Energie].critical=1000
    ...    UNKNOWN: Invalid override '--set compute.aggregations[Energie].critical=1000': the collection has no compute.aggregations[Energie].critical (see --list-counters)
    # a conversion of the value, here from kWh to MWh
    ...    8
    ...    --set 'compute.aggregations[value].value={value} / 1000' --set compute.aggregations[value].uom=MWh --output-ok='OK: {aggregations.value} MWh'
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
    ...    --oid-value=.1.3.6.1.4.1.4555.10.20.12.1.30000.27.1
    ...    --output-ok='OK: {value} kWh'
    ...    --uom-value=kWh
    ...    --name-value=Energie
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
    # the renamed aggregation keeps its threshold suffix
    ...    2
    ...    --warning-value=1000
    ...    WARNING: Energie is 1234kWh | Energie=1234kWh;1000;;;
    ...    3
    ...    --critical-value=1000 --uom-value=Wh
    ...    CRITICAL: Energie is 1234Wh | Energie=1234Wh;;1000;;
    # and the name the expressions know it by
    ...    4
    ...    --output-ok='OK: {aggregations.value} kWh'
    ...    OK: 1234 kWh | Energie=1234kWh;;;;
    # a name or a unit that would break the perfdata
    ...    5
    ...    --name-value='Energie totale'
    ...    UNKNOWN: Invalid override '--name-value': 'Energie totale' is not a valid name: only letters, digits, '.', '_', '-' and '/' are allowed
    ...    6
    ...    --uom-value='k Wh'
    ...    UNKNOWN: Invalid override '--uom-value': 'k Wh' is not a valid unit: only letters, '%' and '/' are allowed
    # an unknown metric
    ...    7
    ...    --uom-unknown=kWh
    ...    UNKNOWN: Invalid override '--uom-unknown': the collection has no compute.metrics[unknown].uom or compute.aggregations[unknown].uom (see --list-counters)
    # the bounds of the perfdata, as --perfdata-min and --perfdata-max
    ...    8
    ...    --min-value=0 --max-value=100000
    ...    OK: 1234 kWh | Energie=1234kWh;;;0;100000
    ...    9
    ...    --max-value=unlimited
    ...    UNKNOWN: Invalid override '--max-value': 'unlimited' is not a number
    # its new name names the perfdata only, it does not designate it
    ...    10
    ...    --critical-Energie=1000
    ...    UNKNOWN: Invalid override '--critical-Energie': the collection has no compute.metrics[Energie].critical or compute.aggregations[Energie].critical (see --list-counters)
    # the format of the value in every status, as --format
    ...    11
    ...    --warning-value=1000 --output-warning='WARNING: {value} kWh' --output-detail-warning=false
    ...    WARNING: 1234 kWh | Energie=1234kWh;1000;;;
    ...    12
    ...    --critical-value=1000 --output-critical='CRITICAL: {value} kWh' --output-detail-critical=false
    ...    CRITICAL: 1234 kWh | Energie=1234kWh;;1000;;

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
    ...    --oid-value=.1.3.6.1.4.1.4555.10.20.12.1.30000.27.1
    ...    --uom-value=kWh
    ...    ${extra_options}

    Ctn Run Command Without Connector And Check Result As Strings    ${command}    ${expected_result}

    Examples:
    ...    tc
    ...    extra_options
    ...    expected_result
    ...    --
    ...    1
    ...    --name-value=power_supply.energy.kilowatthour
    ...    OK: current value is 1234 | power_supply.energy.kilowatthour=1234kWh;;;;
    ...    2
    ...    --set compute.aggregations[value].name=power_supply.energy.kilowatthour
    ...    OK: current value is 1234 | power_supply.energy.kilowatthour=1234kWh;;;;
    # the options keep designating the aggregation by its threshold suffix,
    # before as after the renaming
    ...    3
    ...    --name-value=power_supply.energy.kilowatthour --warning-value=1000
    ...    WARNING: power_supply.energy.kilowatthour is 1234kWh | power_supply.energy.kilowatthour=1234kWh;1000;;;
    ...    4
    ...    --warning-value=1000 --name-value=power_supply.energy.kilowatthour
    ...    WARNING: power_supply.energy.kilowatthour is 1234kWh | power_supply.energy.kilowatthour=1234kWh;1000;;;
    ...    5
    ...    --name-value=power_supply.energy.kilowatthour --set compute.aggregations[value].critical=1000 --max-value=5000
    ...    CRITICAL: power_supply.energy.kilowatthour is 1234kWh | power_supply.energy.kilowatthour=1234kWh;;1000;;5000
    ...    6
    ...    --name-value=power_supply.energy.kilowatthour --output-ok='OK: {aggregations.value} kWh'
    ...    OK: 1234 kWh | power_supply.energy.kilowatthour=1234kWh;;;;
    # the new name does not designate it
    ...    7
    ...    --name-value=power_supply.energy.kilowatthour --warning-power_supply.energy.kilowatthour=1000
    ...    UNKNOWN: Invalid override '--warning-power_supply.energy.kilowatthour': the collection has no compute.metrics[power_supply.energy.kilowatthour].warning or compute.aggregations[power_supply.energy.kilowatthour].warning (see --list-counters)
