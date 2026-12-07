*** Settings ***
Resource          ${CURDIR}${/}..${/}..${/}..${/}resources/import.resource

Suite Setup       Start Mockoon    ${MOCKOON_JSON}
Suite Teardown    Stop Mockoon
Test Setup        Remove File    ${STATEFILE_DIR}${/}stormshield_*
Test Timeout      120s


*** Variables ***
${MOCKOON_JSON}     ${CURDIR}${/}Mockoon.json
${STATEFILE_DIR}    /dev/shm

${cmd}              ${CENTREON_PLUGINS}
...                 --plugin=network::stormshield::api::plugin
...                 --custommode=api
...                 --mode=memory
...                 --hostname=${HOSTNAME}
...                 --api-password=password
...                 --proto=http
...                 --port=${APIPORT}
...                 --timeout=5
...                 --statefile-dir=${STATEFILE_DIR}


*** Test Cases ***
memory ${tc}
    [Tags]    network    api
    ${command}    Catenate
    ...    ${cmd}
    ...    --api-username=${username}
    ...    ${extraoptions}

    Ctn Run Command And Check Result As Strings    ${command}    ${expected_result}

    Examples:
    ...    tc
    ...    username
    ...    extraoptions
    ...    expected_result
    ...    --
    ...    1
    ...    sns4-user
    ...    ${EMPTY}
    ...    OK: Memory usage protected host: 1.00 %, fragmented: 0.00 %, connections: 0.00 %, icmp: 0.00 %, data tracking: 0.00 %, dynamic: 4.00 %, ether state: 0.00 % | 'memory.protected_host.percentage'=1.00%;;;0;100 'memory.fragmented.percentage'=0.00%;;;0;100 'memory.connections.percentage'=0.00%;;;0;100 'memory.icmp.percentage'=0.00%;;;0;100 'memory.data_tracking.percentage'=0.00%;;;0;100 'memory.dynamic.percentage'=4.00%;;;0;100 'memory.ether_state.percentage'=0.00%;;;0;100
    ...    2
    ...    sns5-user
    ...    ${EMPTY}
    ...    OK: Memory usage protected host: 2.00 %, fragmented: 0.00 %, connections: 0.00 %, icmp: 2.00 %, data tracking: 0.00 %, dynamic: 2.00 %, ether state: 0.00 %, socket: 0.00 % | 'memory.protected_host.percentage'=2.00%;;;0;100 'memory.fragmented.percentage'=0.00%;;;0;100 'memory.connections.percentage'=0.00%;;;0;100 'memory.icmp.percentage'=2.00%;;;0;100 'memory.data_tracking.percentage'=0.00%;;;0;100 'memory.dynamic.percentage'=2.00%;;;0;100 'memory.ether_state.percentage'=0.00%;;;0;100 'memory.socket.percentage'=0.00%;;;0;100
    ...    3
    ...    sns5-user
    ...    --warning-host=1 --critical-socket=@0:0
    ...    CRITICAL: Memory usage protected host: 2.00 %, socket: 0.00 % | 'memory.protected_host.percentage'=2.00%;0:1;;0;100 'memory.fragmented.percentage'=0.00%;;;0;100 'memory.connections.percentage'=0.00%;;;0;100 'memory.icmp.percentage'=2.00%;;;0;100 'memory.data_tracking.percentage'=0.00%;;;0;100 'memory.dynamic.percentage'=2.00%;;;0;100 'memory.ether_state.percentage'=0.00%;;;0;100 'memory.socket.percentage'=0.00%;;@0:0;0;100
    ...    4
    ...    bad-mem-user
    ...    ${EMPTY}
    ...    UNKNOWN: Unexpected memory format: 3 values
