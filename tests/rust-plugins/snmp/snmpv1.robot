*** Settings ***
Documentation       SNMP v1 support of centreon-plugin-rust-snmp.
...
...                 snmpsim answers SNMP v1 like a real v1 agent: Counter64 values do not exist (noSuchName
...                 on a Get, skipped by a GetNext), a GetBulk request gets no answer, and a missing OID makes
...                 the whole request fail with noSuchName. The same snmpsim instance serves v1, v2c and v3.
...
...                 Without a Counter64 value, a collection must give the same output with v1 and v2c, so the
...                 v1 output is compared with the v2c one instead of being written down.
...
...                 To run the suite against an snmpsim listening on another port:
...                 robot -v SNMPPORT:2025 tests/rust-plugins/snmp/snmpv1.robot

Resource            ${CURDIR}${/}..${/}..${/}resources/import.resource

Suite Setup         Ctn Generic Suite Setup
Suite Teardown      Ctn Generic Suite Teardown
Test Timeout        120s


*** Variables ***
${CGS_COLLECTIONS}      ${CURDIR}${/}..${/}..${/}..${/}rust-plugins${/}rs-collections
${TEST_COLLECTIONS}     ${CURDIR}${/}collections
${COMMUNITY}            os/linux/snmp/linux
${CMD}                  ${CENTREON_PLUGIN_RUST_SNMP} --hostname=${HOSTNAME} --port=${SNMPPORT}
${UPTIME_OK}            OK: Uptime: 2319.87s | system.uptime.seconds=2319.87s;;;0;


*** Test Cases ***
snmpv1-uptime ${tc}
    [Tags]    centreon-plugin-rust-snmp    snmpv1
    ${command}    Catenate
    ...    ${CMD}
    ...    -j ${CGS_COLLECTIONS}${/}applications-protocol-snmp${/}uptime.json
    ...    --snmp-community=${COMMUNITY}
    ...    ${options}

    Ctn Run Command Without Connector And Check Result As Strings    ${command}    ${UPTIME_OK}

    # 2: the version may be prefixed with 'v', as with the Perl plugins
    # 3, 4: the SNMPv3 options are ignored with SNMP v1, even invalid ones (4)
    Examples:
    ...    tc
    ...    options
    ...    --
    ...    1
    ...    --snmp-version=1
    ...    2
    ...    --snmp-version=v1
    ...    3
    ...    --snmp-version=1 --snmpv3-username=authpriv-sha-aes --snmpv3-auth-protocol=SHA --snmpv3-auth-passphrase=centreon-auth-key --snmpv3-priv-protocol=AES --snmpv3-priv-passphrase=centreon-priv-key --snmpv3-context-name=${COMMUNITY}
    ...    4
    ...    --snmp-version=1 --snmpv3-auth-protocol=FOO --snmpv3-auth-passphrase=short --snmpv3-priv-protocol=3DES --snmpv3-priv-passphrase=short --snmpv3-security-engine-id=nothex --snmpv3-context-engine-id=nothex --snmpv3-context-name=does/not/exist

snmpv1-same-as-v2c ${tc}
    [Tags]    centreon-plugin-rust-snmp    snmpv1
    # Get queries are sent as GetRequest and walks as GetNext requests: a GetBulk would get no
    # answer with SNMP v1
    Ctn Run Rust SNMP v1 And Compare With v2c    -j ${collection} --snmp-community=${COMMUNITY}

    # 10: a walk that reaches the end of the MIB, which SNMP v1 tells with noSuchName, and skips the
    # Counter64 columns of the table
    Examples:
    ...    tc
    ...    collection
    ...    --
    ...    1
    ...    ${CGS_COLLECTIONS}${/}applications-protocol-snmp${/}cpu.json
    ...    2
    ...    ${CGS_COLLECTIONS}${/}applications-protocol-snmp${/}processcount.json
    ...    3
    ...    ${CGS_COLLECTIONS}${/}applications-protocol-snmp${/}storage.json
    ...    4
    ...    ${CGS_COLLECTIONS}${/}applications-protocol-snmp${/}sysdesc.json
    ...    5
    ...    ${CGS_COLLECTIONS}${/}operatingsystems-linux-snmp${/}inodes.json
    ...    6
    ...    ${CGS_COLLECTIONS}${/}operatingsystems-linux-snmp${/}memory.json
    ...    7
    ...    ${CGS_COLLECTIONS}${/}operatingsystems-linux-snmp${/}swap.json
    ...    8
    ...    ${CGS_COLLECTIONS}${/}operatingsystems-windows-snmp${/}memory.json
    ...    9
    ...    ${CGS_COLLECTIONS}${/}applications-protocol-snmp${/}uptime.json --warning-seconds=1800
    ...    10
    ...    ${TEST_COLLECTIONS}${/}diskio.json

snmpv1-missing-oid ${tc}
    [Tags]    centreon-plugin-rust-snmp    snmpv1
    # An OID that the agent does not hold fails the whole SNMP v1 request with noSuchName: it is left
    # out and the request sent again, so that the query is reported as with SNMP v2c
    ${command}    Catenate
    ...    ${CMD}
    ...    -j ${TEST_COLLECTIONS}${/}${collection}
    ...    --snmp-community=${COMMUNITY}
    ...    --snmp-version=${version}

    Ctn Run Command Without Connector And Check Result As Strings
    ...    ${command}
    ...    UNKNOWN: No value for the SNMP query '${name}': the device does not hold the OID ${oid}

    Examples:    tc    version    collection    name    oid    --
    ...    1    1    missing-oids.json    doesNotExist    .1.3.6.1.2.1.25.1.99.0
    ...    2    2c    missing-oids.json    doesNotExist    .1.3.6.1.2.1.25.1.99.0
    # an OID that does not exist is not given the value of the next object of the MIB
    ...    3    1    missing-numeric-oid.json    hrStorageSizeX    .1.3.6.1.2.1.25.2.3.1.5.0
    ...    4    2c    missing-numeric-oid.json    hrStorageSizeX    .1.3.6.1.2.1.25.2.3.1.5.0

snmpv1-counter64 ${tc}
    [Tags]    centreon-plugin-rust-snmp    snmpv1
    # SNMP v1 cannot carry Counter64 values: a collection made of them only cannot compute
    # anything
    ${command}    Catenate
    ...    ${CMD}
    ...    -j ${CGS_COLLECTIONS}${/}operatingsystems-linux-snmp${/}${collection}
    ...    --snmp-community=${COMMUNITY}
    ...    --snmp-version=1

    Ctn Run Command Without Connector And Check Result As Regexp
    ...    ${command}
    ...    ^UNKNOWN: The agent holds none of the requested OIDs [(]${oid_names}(?:[)])[.] Note that SNMP v1 cannot carry 64-bit counters$

    Examples:    tc    collection    oid_names    --
    ...    1    memory-64.json    memTotalReal, memAvailReal, memBuffer, memCached
    ...    2    swap-64.json    memTotalSwap, memAvailSwap

snmpv1-wrong-community
    [Tags]    centreon-plugin-rust-snmp    snmpv1
    ${command}    Catenate
    ...    ${CMD}
    ...    -j ${CGS_COLLECTIONS}${/}applications-protocol-snmp${/}uptime.json
    ...    --snmp-community=does/not/exist
    ...    --snmp-version=1

    Ctn Run Command Without Connector And Check Result As Regexp
    ...    ${command}
    ...    ^UNKNOWN: Could not connect to .*:${SNMPPORT} is the hostname and the snmp community correct


*** Keywords ***
Ctn Run Rust SNMP v1 And Compare With v2c
    [Documentation]    Check that a command gives the same output with SNMP v1 and v2c, and that it succeeds.
    [Arguments]    ${options}
    ${output_v2c}    Run    ${CMD} ${options} --snmp-version=2c
    ${output_v2c}    Strip String    ${output_v2c}
    Should Not Match Regexp
    ...    ${output_v2c}
    ...    ^UNKNOWN
    ...    The SNMP v2c reference fails:\n${CMD} ${options} --snmp-version=2c\n\nObtained:\n${output_v2c}\n
    ...    values=False
    ${output_v1}    Run    ${CMD} ${options} --snmp-version=1
    ${output_v1}    Strip String    ${output_v1}
    Should Be Equal As Strings
    ...    ${output_v1}
    ...    ${output_v2c}
    ...    SNMP v1 and v2c outputs differ for:\n${CMD} ${options}\n\nSNMP v1:\n${output_v1}\n\nSNMP v2c:\n${output_v2c}\n
    ...    values=False
