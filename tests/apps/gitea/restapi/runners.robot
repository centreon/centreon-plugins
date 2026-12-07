*** Settings ***
Documentation       Gitea REST API: runners and list-runners modes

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
runners ${tc}
    [Tags]    apps    gitea    restapi
    ${command}    Catenate
    ...    ${CMD}
    ...    --mode=runners
    ...    --api-token=token
    ...    ${extraoptions}

    Ctn Run Command And Check Result As Strings    ${command}    ${expected_result}

    Examples:    tc    extraoptions    expected_result    --
    ...    1    ${EMPTY}
    ...    CRITICAL: Runner 'runner-03' status: offline | 'runners.total.count'=4;;;0; 'runners.online.count'=2;;1:;0; 'runners.offline.count'=2;;;0; 'runners.busy.count'=1;;;0; 'runners.disabled.count'=1;;;0;
    ...    2    --filter-id='^1$'
    ...    OK: Runners total: 1, online: 1, offline: 0, busy: 0, disabled: 0 - Runner 'runner-01' status: online | 'runners.total.count'=1;;;0; 'runners.online.count'=1;;1:;0; 'runners.offline.count'=0;;;0; 'runners.busy.count'=0;;;0; 'runners.disabled.count'=0;;;0;
    ...    3    --filter-name=runner-03
    ...    CRITICAL: Runners online: 0 - Runner 'runner-03' status: offline | 'runners.total.count'=1;;;0; 'runners.online.count'=0;;1:;0; 'runners.offline.count'=1;;;0; 'runners.busy.count'=0;;;0; 'runners.disabled.count'=0;;;0;
    ...    4    --filter-label=ubuntu --warning-status='\\\%{busy} eq "yes"'
    ...    WARNING: Runner 'runner-02' status: online | 'runners.total.count'=2;;;0; 'runners.online.count'=2;;1:;0; 'runners.offline.count'=0;;;0; 'runners.busy.count'=1;;;0; 'runners.disabled.count'=0;;;0;
    ...    5    --critical-status='' --filter-counters='^runners-' --critical-runners-offline=1 --warning-runners-online=3:
    ...    CRITICAL: Runners online: 2, offline: 2 | 'runners.total.count'=4;;;0; 'runners.online.count'=2;3:;1:;0; 'runners.offline.count'=2;;0:1;0; 'runners.busy.count'=1;;;0; 'runners.disabled.count'=1;;;0;
    ...    6    --filter-name=nomatch
    ...    UNKNOWN: No runner found (add --debug option to display returned content)
    ...    7    --filter-name='^runner-01$' --filter-counters='^status$'
    ...    OK: Runner 'runner-01' status: online
    ...    8    --filter-name='^runner-04$' --filter-counters='^status$'
    ...    OK: Runner 'runner-04' status: offline

runners bad token
    [Tags]    apps    gitea    restapi
    ${command}    Catenate
    ...    ${CMD}
    ...    --mode=runners
    ...    --api-token=badtoken

    Ctn Run Command And Check Result As Strings    ${command}    UNKNOWN: API request failed: HTTP 401 Unauthorized

list-runners ${tc}
    [Tags]    apps    gitea    restapi
    ${command}    Catenate
    ...    ${CMD}
    ...    --mode=list-runners
    ...    --api-token=token
    ...    ${extraoptions}

    Ctn Run Command And Check Result As Strings    ${command}    ${expected_result}

    Examples:    tc    extraoptions    expected_result    --
    ...    1    ${EMPTY}
    ...    List runners: [id: 1] [name: runner-01] [status: online] [busy: no] [disabled: no] [ephemeral: no] [labels: ubuntu-latest,docker] [id: 2] [name: runner-02] [status: online] [busy: yes] [disabled: no] [ephemeral: no] [labels: ubuntu-latest] [id: 3] [name: runner-03] [status: offline] [busy: no] [disabled: no] [ephemeral: no] [labels: arm64] [id: 4] [name: runner-04] [status: offline] [busy: no] [disabled: yes] [ephemeral: yes] [labels: ]
    ...    2    --disco-show
    ...    <?xml version="1.0" encoding="utf-8"?> <data> <label busy="no" disabled="no" ephemeral="no" id="1" labels="ubuntu-latest,docker" name="runner-01" status="online"/> <label busy="yes" disabled="no" ephemeral="no" id="2" labels="ubuntu-latest" name="runner-02" status="online"/> <label busy="no" disabled="no" ephemeral="no" id="3" labels="arm64" name="runner-03" status="offline"/> <label busy="no" disabled="yes" ephemeral="yes" id="4" labels="" name="runner-04" status="offline"/> </data>
    ...    3    --disco-format
    ...    <?xml version="1.0" encoding="utf-8"?> <data> <element>id</element> <element>name</element> <element>status</element> <element>busy</element> <element>disabled</element> <element>ephemeral</element> <element>labels</element> </data>
    ...    4    --filter-name=runner-0[12] --disco-show
    ...    <?xml version="1.0" encoding="utf-8"?> <data> <label busy="no" disabled="no" ephemeral="no" id="1" labels="ubuntu-latest,docker" name="runner-01" status="online"/> <label busy="yes" disabled="no" ephemeral="no" id="2" labels="ubuntu-latest" name="runner-02" status="online"/> </data>
