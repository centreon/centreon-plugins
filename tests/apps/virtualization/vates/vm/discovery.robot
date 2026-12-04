*** Settings ***
Resource            ${CURDIR}${/}..${/}..${/}..${/}..${/}resources/import.resource

Suite Setup         Start Mockoon    ${MOCKOON_JSON}
Suite Teardown      Stop Mockoon
Test Timeout        120s


*** Variables ***
${MOCKOON_JSON}     ${CURDIR}${/}..${/}mockoon.json

${CMD}              ${CENTREON_PLUGINS} --plugin=apps::virtualization::vates::vm::plugin
...                 --password=C3POR2P2
...                 --username=obi-wan
...                 --mode=discovery
...                 --hostname=127.0.0.1
...                 --proto=http
...                 --port=3000


*** Test Cases ***
Discovery ${tc}
    [Tags]    apps    api    vmware    vsphere8    vm    discovery
    ${command}    Catenate    ${CMD} ${extra_options}

    Ctn Run Command Without Connector And Check Result As Regexp    ${command}    ${expected_result}

    Examples:    tc    extra_options    expected_result    --
    ...    1    ${EMPTY}
    ...    "discovered_items":2
    ...    2    --filter-power-states=Running
    ...    "discovered_items":1
    ...    3    --filter-power-states=Running
    ...    "host_name":"vates","host_uuid":"806ca3d4-a50f-43e7-b19a-9228b999028c"[^}]*"pool_name":"vates","pool_uuid":"00969214-df4d-83cb-78d5-bec9181903d4"[^}]*"vm_name":"XOA"
    ...    4    --filter-power-states=Halted
    ...    "host_name":"","host_uuid":""[^}]*"pool_name":"vates","pool_uuid":"00969214-df4d-83cb-78d5-bec9181903d4"[^}]*"vm_name":"deb13"
