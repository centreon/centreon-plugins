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
...                 --mode=ha
...                 --hostname=${HOSTNAME}
...                 --api-password=password
...                 --proto=http
...                 --port=${APIPORT}
...                 --timeout=5
...                 --statefile-dir=${STATEFILE_DIR}


*** Test Cases ***
ha ${tc}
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
    ...    UNKNOWN: Command error: HA non-initialized
