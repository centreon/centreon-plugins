*** Settings ***
Documentation       Gitea REST API: cron mode (dates of the mock are relative to now)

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
cron ${tc}
    [Tags]    apps    gitea    restapi
    ${command}    Catenate
    ...    ${CMD}
    ...    --mode=cron
    ...    --api-token=token
    ...    ${extraoptions}

    Ctn Run Command And Check Result As Regexp    ${command}    ${expected_result}

    Examples:    tc    extraoptions    expected_result    --
    ...    1    ${EMPTY}
    ...    ^OK: All cron tasks are ok \\\\| 'archive_cleanup#cron.lastexecution.seconds'=720[0-9]s;;;0; 'archive_cleanup#cron.executions.count'=2;;;0; 'delete_inactive_accounts#cron.executions.count'=0;;;0; 'update_mirrors#cron.lastexecution.seconds'=54[0-9]s;;;0; 'update_mirrors#cron.executions.count'=120;;;0;$
    ...    2    --filter-name=update_mirrors --critical-last-execution=300
    ...    ^CRITICAL: Cron task 'update_mirrors' last execution: 9m( \\\\d+s)? ago \\\\| 'update_mirrors#cron.lastexecution.seconds'=54[0-9]s;;0:300;0; 'update_mirrors#cron.executions.count'=120;;;0;$
    ...    3    --filter-name=archive --filter-counters='^executions$' --warning-executions=10:
    ...    ^WARNING: Cron task 'archive_cleanup' executions: 2 \\\\| 'archive_cleanup#cron.executions.count'=2;10:;;0;$
    ...    4    --filter-name=nomatch
    ...    ^UNKNOWN: No cron task found \\\\(add --debug option to display returned content\\\\)$
