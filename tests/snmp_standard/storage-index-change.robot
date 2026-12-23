*** Settings ***
Documentation       Check that the storage cache is reloaded when the agent renumbers the storage indexes

Resource            ${CURDIR}${/}..${/}resources/import.resource

Suite Setup         Ctn Generic Suite Setup
Suite Teardown      Ctn Generic Suite Teardown
Test Timeout        120s


*** Variables ***
${CMD}      ${CENTREON_PLUGINS} --plugin=os::linux::snmp::plugin


*** Test Cases ***
storage-index-change ${tc}
    [Tags]    snmp_standard    storage
    # The first run builds the cache, the second one reads another set of indexes with the same cache
    ${command}    Catenate
    ...    ${CMD}
    ...    --mode=storage
    ...    --hostname=${HOSTNAME}
    ...    --snmp-version=${SNMPVERSION}
    ...    --snmp-port=${SNMPPORT}
    ...    --snmp-timeout=1
    ...    --statefile-suffix=storage-index-change-${tc}
    ...    --warning-usage=80
    ...    --critical-usage=90
    ...    ${extra_options}

    Run    ${command} --snmp-community=snmp_standard/storage-index-before
    Ctn Run Command And Check Result As Strings
    ...    ${command} --snmp-community=snmp_standard/${second_run}
    ...    ${expected_result}

    Examples:
    ...    tc
    ...    second_run
    ...    extra_options
    ...    expected_result
    ...    --
    ...    1
    ...    storage-index-before
    ...    --name --storage=/data
    ...    OK: Storage '/data' Usage Total: 3.81 GB Used: 1.14 GB (30.00%) Free: 2.67 GB (70.00%) | 'count'=1;;;0; 'used'=1228800000B;0:3276800000;0:3686400000;0;4096000000
    ...    2
    ...    storage-index-renumbered
    ...    --name --storage=/data
    ...    OK: Storage '/data' Usage Total: 3.81 GB Used: 1.14 GB (30.00%) Free: 2.67 GB (70.00%) | 'count'=1;;;0; 'used'=1228800000B;0:3276800000;0:3686400000;0;4096000000
    ...    3
    ...    storage-index-renumbered
    ...    --name --storage=/backup
    ...    CRITICAL: Storage '/backup' Usage Total: 3.81 GB Used: 3.62 GB (95.00%) Free: 195.31 MB (5.00%) | 'count'=1;;;0; 'used'=3891200000B;0:3276800000;0:3686400000;0;4096000000
    ...    4
    ...    storage-index-renumbered
    ...    ${EMPTY}
    ...    CRITICAL: Storage '/backup' Usage Total: 3.81 GB Used: 3.62 GB (95.00%) Free: 195.31 MB (5.00%) | 'count'=3;;;0; 'used_/'=819200000B;0:3276800000;0:3686400000;0;4096000000 'used_/data'=1228800000B;0:3276800000;0:3686400000;0;4096000000 'used_/backup'=3891200000B;0:3276800000;0:3686400000;0;4096000000
    ...    5
    ...    storage-index-renumbered
    ...    --name --storage=/data --oid-filter=hrFSMountPoint --oid-display=hrFSMountPoint
    ...    OK: Storage '/data' Usage Total: 3.81 GB Used: 1.14 GB (30.00%) Free: 2.67 GB (70.00%) | 'count'=1;;;0; 'used'=1228800000B;0:3276800000;0:3686400000;0;4096000000
    ...    6
    ...    storage-index-renumbered
    ...    --name --storage=/data --add-access
    ...    OK: Storage '/data' Usage Total: 3.81 GB Used: 1.14 GB (30.00%) Free: 2.67 GB (70.00%), Access: readWrite | 'count'=1;;;0; 'used'=1228800000B;0:3276800000;0:3686400000;0;4096000000 '_/data'=1;;;1;2
    ...    7
    ...    storage-index-removed
    ...    --name --storage=/data
    ...    UNKNOWN: No storage found. Can be: filters, cache file.
