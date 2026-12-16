*** Settings ***
Documentation       centreon-plugin-rust-snmp: numbering of the instances of a table read by a walk,
...                 when the metrics have no prefix

Resource            ${CURDIR}${/}..${/}..${/}..${/}resources/import.resource

Suite Setup         Ctn Generic Suite Setup
Suite Teardown      Ctn Generic Suite Teardown
Test Timeout        120s


*** Variables ***
${COLLECTION}       ${CURDIR}${/}rust-instances.json


*** Test Cases ***
rust-instances ${tc}
    [Documentation]    every metric and aggregation numbers its own instances from 0, as the
    ...    rows of the table, whatever the elements computed before it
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
    ...    OK: energy is read | '0#energy'=1234;;;; '1#energy'=9999;;;; '0#double'=2468;;;; '1#double'=19998;;;; 0#total=1235;;;; 1#total=10000;;;;
    ...    2
    ...    --warning-double=5000
    ...    WARNING: '1#double' is 19998 | '0#energy'=1234;;;; '1#energy'=9999;;;; '0#double'=2468;5000;;; '1#double'=19998;5000;;; 0#total=1235;;;; 1#total=10000;;;;
    # a table with a single row keeps the instance of its row
    ...    3
    ...    --oid-energy=.1.3.6.1.2.1.1.3
    ...    OK: energy is read | 0#energy=123456;;;; 0#double=246912;;;; total=123457;;;;
