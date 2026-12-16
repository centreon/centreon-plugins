*** Settings ***
Documentation       Gitea REST API: actions-jobs mode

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
actions-jobs ${tc}
    [Tags]    apps    gitea    restapi
    ${command}    Catenate
    ...    ${CMD}
    ...    --mode=actions-jobs
    ...    --api-token=token
    ...    ${extraoptions}

    Ctn Run Command And Check Result As Strings    ${command}    ${expected_result}

    Examples:    tc    extraoptions    expected_result    --
    ...    1    ${EMPTY}
    ...    OK: Actions jobs waiting: 3, running: 1 | 'actions.jobs.waiting.count'=3;0:5;0:20;0; 'actions.jobs.running.count'=1;;;0;
    ...    2    --warning-jobs-waiting=2 --critical-jobs-running=0
    ...    CRITICAL: Actions jobs waiting: 3, running: 1 | 'actions.jobs.waiting.count'=3;0:2;0:20;0; 'actions.jobs.running.count'=1;;0:0;0;
    ...    3    --filter-counters='^jobs-waiting$' --critical-jobs-waiting=5
    ...    OK: Actions jobs waiting: 3 | 'actions.jobs.waiting.count'=3;0:5;0:5;0;
    ...    4    --warning-jobs-waiting='' --critical-jobs-waiting=''
    ...    OK: Actions jobs waiting: 3, running: 1 | 'actions.jobs.waiting.count'=3;;;0; 'actions.jobs.running.count'=1;;;0;
    ...    5    --warning-jobs-waiting=2
    ...    WARNING: Actions jobs waiting: 3 | 'actions.jobs.waiting.count'=3;0:2;0:20;0; 'actions.jobs.running.count'=1;;;0;
