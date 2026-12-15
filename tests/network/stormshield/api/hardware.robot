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
...                 --mode=hardware
...                 --hostname=${HOSTNAME}
...                 --api-password=password
...                 --proto=http
...                 --port=${APIPORT}
...                 --timeout=5
...                 --statefile-dir=${STATEFILE_DIR}


*** Test Cases ***
hardware ${tc}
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
    ...    OK: All 3 components are ok [3/3 temperatures]. | 'system#hardware.temperature.celsius'=70C;;;; 'cpu1#hardware.temperature.celsius'=70C;;;; 'cpu2#hardware.temperature.celsius'=70C;;;; 'hardware.temperature.count'=3;;;;
    ...    2
    ...    sns48-lab-us
    ...    ${EMPTY}
    ...    OK: All 1 components are ok [0/1 temperatures]. | 'hardware.temperature.count'=0;;;;
    ...    3
    ...    sns4-user
    ...    --warning=temperature,.*,60
    ...    WARNING: Temperature 'system' is 70 celsius - Temperature 'cpu1' is 70 celsius - Temperature 'cpu2' is 70 celsius | 'system#hardware.temperature.celsius'=70C;0:60;;; 'cpu1#hardware.temperature.celsius'=70C;0:60;;; 'cpu2#hardware.temperature.celsius'=70C;0:60;;; 'hardware.temperature.count'=3;;;;
