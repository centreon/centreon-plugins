*** Settings ***
Documentation       Delta() and Rate() of the Rust plugin: two executions on the data of
...                 counters-rs-t0 then counters-rs-t1, which differ by:
...                 - eth0 (index 2): ifHCInOctets +125000 (1 Mbit/s over 1 second),
...                 ifInErrors +7;
...                 - eth1 (index 3): ifHCInOctets reset from 614998 to 500, ifInOctets
...                 (Counter32) wrapped from 4294967000 to 704 (+1000).
...                 The Perl interfaces mode run on the same data is the reference.
...                 Rates depend on the elapsed time, counted in whole seconds: each
...                 execution starts at the beginning of a second, so that two
...                 consecutive executions are 1 second apart.

Resource            ${CURDIR}${/}..${/}..${/}..${/}resources/import.resource

Suite Setup         Ctn Generic Suite Setup
Suite Teardown      Ctn Generic Suite Teardown
Test Setup          Remove Cache Files
Test Teardown       Remove Cache Files
Test Timeout        120s


*** Variables ***
${CACHE_DIR}            /dev/shm
${T0}                   os/linux/snmp/counters-rs-t0
${T1}                   os/linux/snmp/counters-rs-t1

${PERL_CMD}             ${CENTREON_PLUGINS}
...                     --plugin=os::linux::snmp::plugin
...                     --mode=interfaces
...                     --hostname=${HOSTNAME}
...                     --snmp-port=${SNMPPORT}
...                     --snmp-version=2c
...                     --interface=2,3
...                     --add-traffic
...                     --add-errors
...                     --units-errors=delta
...                     --filter-perfdata='traffic_in|packets_error_in'
...                     --statefile-dir=${CACHE_DIR}

${RUST_CMD}             ${CENTREON_PLUGIN_RUST_SNMP}
...                     -j ${CURDIR}${/}counters-rs.json
...                     --hostname=${HOSTNAME}
...                     --port=${SNMPPORT}
...                     --filter-in='^eth[01]$'
...                     --cache-dir=${CACHE_DIR}

${FIRST_EXECUTION}      UNKNOWN: First execution, counters will be computed from the next check


*** Test Cases ***
Perl reference over two executions
    [Tags]    os    linux    centreon-plugin-rust-snmp
    Run At The Start Of A Second    ${PERL_CMD} --snmp-community=${T0}
    ${output}    Run At The Start Of A Second    ${PERL_CMD} --snmp-community=${T1}
    Should Be Equal As Strings
    ...    ${output}
    ...    OK: All interfaces are ok | 'traffic_in_eth0'=1000000.00b/s;;;0;1000000000 'packets_error_in_eth0'=7;;;0;0 'traffic_in_eth1'=4000.00b/s;;;0;1000000000 'packets_error_in_eth1'=0;;;0;0

Rust gives the same values as Perl over two executions
    [Tags]    os    linux    centreon-plugin-rust-snmp
    ${output}    Run At The Start Of A Second    ${RUST_CMD} --snmp-community=${T0}
    Should Start With    ${output}    ${FIRST_EXECUTION}\nCache file created: ${CACHE_DIR}${/}rs-snmp_
    ${output}    Run At The Start Of A Second    ${RUST_CMD} --snmp-community=${T1}
    # eth1: the Counter64 reset is counted from 0 as in Perl, the Counter32 wrap
    # gives its real delta, where Perl would count from 0 as well
    Should Be Equal As Strings
    ...    ${output}
    ...    OK: Everything is ok | 'eth0#interface.traffic.in.bitspersecond'=1000000b/s;;;0; 'eth1#interface.traffic.in.bitspersecond'=4000b/s;;;0; 'eth0#interface.packets.in.error.count'=7;;;0; 'eth1#interface.packets.in.error.count'=0;;;0; 'eth0#interface.octets.in.count'=0B;;;0; 'eth1#interface.octets.in.count'=1000B;;;0;
    ...    collapse_spaces=True

Rust reports a corrupt cache and resets it
    [Tags]    os    linux    centreon-plugin-rust-snmp
    Run    ${RUST_CMD} --snmp-community=${T0}
    ${files}    List Files In Directory    ${CACHE_DIR}    rs-snmp_${HOSTNAME}_${SNMPPORT}_*
    Create File    ${CACHE_DIR}${/}${files}[0]    garbage
    ${output}    Run    ${RUST_CMD} --snmp-community=${T1}
    Should Match Regexp
    ...    ${output}
    ...    ^UNKNOWN: Cache file '.*rs-snmp_.*\\.json' is unreadable \\(.*\\), it has been reset: counters will be computed from the next check$

Rust refuses a cache suffix that could leave the cache directory
    [Tags]    os    linux    centreon-plugin-rust-snmp
    Ctn Run Command Without Connector And Check Result As Strings
    ...    ${RUST_CMD} --snmp-community=${T0} --cache-suffix='x/../y'
    ...    UNKNOWN: Invalid --cache-suffix 'x/../y': only letters, digits, '.', '-' and '_' are allowed


*** Keywords ***
Run At The Start Of A Second
    [Documentation]    Waits for the beginning of the next second, then runs the command
    ...    and returns its output.
    [Arguments]    ${command}
    ${to_wait}    Evaluate    1 - time.time() % 1    modules=time
    Sleep    ${to_wait}
    ${output}    Run    ${command}
    ${output}    Strip String    ${output}
    RETURN    ${output}

Remove Cache Files
    [Documentation]    Removes the cache files of both plugins, so that every test starts
    ...    with a first execution.
    Remove Files
    ...    ${CACHE_DIR}${/}snmpstandard_${HOSTNAME}_${SNMPPORT}_interfaces_*
    ...    ${CACHE_DIR}${/}cache_snmpstandard_${HOSTNAME}_${SNMPPORT}_interfaces
    ...    ${CACHE_DIR}${/}rs-snmp_${HOSTNAME}_${SNMPPORT}_*
