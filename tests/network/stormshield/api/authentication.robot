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
...                 --mode=vpn-tunnels
...                 --filter-counters='tunnels-total'
...                 --hostname=${HOSTNAME}
...                 --api-password=password
...                 --proto=http
...                 --port=${APIPORT}
...                 --timeout=5
...                 --statefile-dir=${STATEFILE_DIR}


*** Test Cases ***
authentication ${tc}
    [Documentation]    Session cookie is NETASQ_sslclient up to SNS v4 and SNS_sslclient since SNS v5
    [Tags]    network    api
    ${command}    Catenate
    ...    ${cmd}
    ...    --api-username=${username}

    Ctn Run Command And Check Result As Strings    ${command}    ${expected_result}

    Examples:    tc    username    expected_result    --
    ...    1    sns4-user    OK: Total VPN tunnels: 22 | 'vpn.tunnels.total.count'=22;;;0;
    ...    2    sns5-user    OK: Total VPN tunnels: 22 | 'vpn.tunnels.total.count'=22;;;0;
    ...    3    nocookie-usr    UNKNOWN: Cannot get cookie
    ...    4    too-many-ses    UNKNOWN: Can't get serverd session: Too many sessions opened
