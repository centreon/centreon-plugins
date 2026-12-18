*** Settings ***
Documentation       Get queries of centreon-plugin-rust-snmp with SNMP v2c and v3.
...
...                 Get queries are sent as a GetRequest on the exact OIDs: an OID the agent does not hold is
...                 reported, instead of taking the value of the next object of the MIB.
...
...                 To run the suite against an snmpsim listening on another port:
...                 robot -v SNMPPORT:2025 tests/rust-plugins/snmp/get.robot

Resource            ${CURDIR}${/}..${/}..${/}resources/import.resource

Suite Setup         Ctn Generic Suite Setup
Suite Teardown      Ctn Generic Suite Teardown
Test Timeout        120s


*** Variables ***
${TEST_COLLECTIONS}     ${CURDIR}${/}collections
${LINUX}                os/linux/snmp/linux
${CMD}                  ${CENTREON_PLUGIN_RUST_SNMP} --hostname=${HOSTNAME} --port=${SNMPPORT}
${V2C}                  --snmp-version=2c --snmp-community=
${V3}                   --snmp-version=3 --snmpv3-username=noauthnopriv --snmpv3-context-name=


*** Test Cases ***
get-missing-oid ${tc}
    [Tags]    centreon-plugin-rust-snmp    snmpv2c    snmpv3
    # The OID hrStorageSize.0 does not exist: the next object of the MIB, hrStorageSize.1, must not
    # be taken for it
    ${command}    Catenate
    ...    ${CMD}
    ...    -j ${TEST_COLLECTIONS}${/}missing-numeric-oid.json
    ...    ${version}${LINUX}

    Ctn Run Command Without Connector And Check Result As Strings
    ...    ${command}
    ...    UNKNOWN: No value for the SNMP query 'hrStorageSizeX': the device does not hold the OID .1.3.6.1.2.1.25.2.3.1.5.0

    Examples:    tc    version    --
    ...    1    ${V2C}
    ...    2    ${V3}
