*** Settings ***
Documentation       Gitea REST API: health mode

Resource            ${CURDIR}${/}..${/}..${/}..${/}resources${/}import.resource

Suite Setup         Start Mockoon    ${MOCKOON_JSON}
Suite Teardown      Stop Mockoon
Test Timeout        120s


*** Variables ***
${MOCKOON_JSON}     ${CURDIR}${/}gitea.mockoon.json

${CMD}              ${CENTREON_PLUGINS}
...                 --plugin=apps::gitea::restapi::plugin
...                 --custommode=api
...                 --hostname=${HOSTNAME}
...                 --port=${APIPORT}
...                 --proto=http


*** Test Cases ***
health ${tc}
    [Tags]    apps    gitea    restapi
    ${command}    Catenate
    ...    ${CMD}
    ...    --mode=health
    ...    --api-token=token
    ...    ${extraoptions}

    Ctn Run Command And Check Result As Strings    ${command}    ${expected_result}

    Examples:    tc    extraoptions    expected_result    --
    ...    1    ${EMPTY}
    ...    OK: Health status: pass - All checks are ok
    ...    2    --url-path=/fail/api/v1
    ...    CRITICAL: Health status: fail - Check 'database:ping' status: fail WARNING: Check 'cache:ping' status: warn
    ...    3    --url-path=/fail/api/v1 --filter-name=cache
    ...    CRITICAL: Health status: fail WARNING: Check 'cache:ping' status: warn
    ...    4    --url-path=/fail/api/v1 --critical-status='' --critical-check-status='\\\%{output} =~ /refused/'
    ...    CRITICAL: Check 'database:ping' status: fail WARNING: Check 'cache:ping' status: warn
    ...    5    --url-path=/fail/api/v1 --filter-counters='^status$' --critical-status='' --warning-status='\\\%{status} ne "pass"'
    ...    WARNING: Health status: fail

health without token
    [Tags]    apps    gitea    restapi
    ${command}    Catenate
    ...    ${CMD}
    ...    --mode=health

    Ctn Run Command And Check Result As Strings    ${command}    OK: Health status: pass - All checks are ok
