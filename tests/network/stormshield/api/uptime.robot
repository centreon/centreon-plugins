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
...                 --mode=uptime
...                 --hostname=${HOSTNAME}
...                 --api-password=password
...                 --proto=http
...                 --port=${APIPORT}
...                 --timeout=5
...                 --statefile-dir=${STATEFILE_DIR}


*** Test Cases ***
uptime ${tc}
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
    ...    OK: uptime is: 30d 17h 36m 13s | 'system.uptime.seconds'=2655373s;;;0;
    ...    2
    ...    sns5-user
    ...    --add-system-info
    ...    OK: product: SN310, firmware: 4.8.0 - uptime is: 8h 27m 36s | 'system.uptime.seconds'=30456s;;;0;
    ...    3
    ...    sns5-user
    ...    --unit=h --warning-uptime=@0:10
    ...    WARNING: uptime is: 8h 27m 36s | 'system.uptime.hours'=8h;@0:10;;0;
