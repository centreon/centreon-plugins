*** Settings ***
Documentation       Check the names returned by list-storages when the file system and storage indexes are different

Resource            ${CURDIR}${/}..${/}resources/import.resource

Suite Setup         Ctn Generic Suite Setup
Suite Teardown      Ctn Generic Suite Teardown
Test Timeout        120s


*** Variables ***
${CMD}      ${CENTREON_PLUGINS} --plugin=os::linux::snmp::plugin


*** Test Cases ***
list-storages-display ${tc}
    [Tags]    snmp_standard    storage
    ${command}    Catenate
    ...    ${CMD}
    ...    --mode=list-storages
    ...    --hostname=${HOSTNAME}
    ...    --snmp-version=${SNMPVERSION}
    ...    --snmp-port=${SNMPPORT}
    ...    --snmp-community=snmp_standard/list-storages-display
    ...    --snmp-timeout=1
    ...    ${extra_options}

    Ctn Run Command Without Connector And Check Result As Strings    ${command}    ${expected_result}

    Examples:
    ...    tc
    ...    extra_options
    ...    expected_result
    ...    --
    ...    1
    ...    ${EMPTY}
    ...    List storage: 'system volume' [size = 4096000000B] [id = 1] 'data volume' [size = 8192000000B] [id = 2] 'backup volume' [size = 12288000000B] [id = 3]
    ...    2
    ...    --oid-filter=hrStorageDescr --oid-display=hrFSMountPoint
    ...    List storage: '/' [size = 4096000000B] [id = 1] '/data' [size = 8192000000B] [id = 2] '/backup' [size = 12288000000B] [id = 3]
    ...    3
    ...    --oid-filter=hrFSMountPoint --oid-display=hrStorageDescr
    ...    List storage: 'system volume' [size = 4096000000B] [id = 1] 'data volume' [size = 8192000000B] [id = 2] 'backup volume' [size = 12288000000B] [id = 3]
    ...    4
    ...    --oid-filter=hrFSMountPoint --oid-display=hrFSMountPoint
    ...    List storage: '/' [size = 4096000000B] [id = 1] '/data' [size = 8192000000B] [id = 2] '/backup' [size = 12288000000B] [id = 3]
    ...    5
    ...    --name --storage='data volume' --oid-filter=hrStorageDescr --oid-display=hrFSMountPoint
    ...    List storage: '/data' [size = 8192000000B] [id = 2]
    ...    6
    ...    --storage=2 --oid-display=hrFSMountPoint
    ...    List storage: '/data' [size = 8192000000B] [id = 2]
