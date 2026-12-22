*** Settings ***
Documentation       Proxmox VE REST API Mode Node Usage

Resource            ${CURDIR}${/}..${/}..${/}..${/}..${/}resources/import.resource

Suite Setup         Start Mockoon    ${MOCKOON_JSON}
Suite Teardown      Stop Mockoon
Test Timeout        120s


*** Variables ***
${MOCKOON_JSON}     ${CURDIR}${/}proxmox.mockoon.json
${HOSTNAME}         127.0.0.1
${APIPORT}          3000
${CMD}              ${CENTREON_PLUGINS}
...                 --plugin=apps::proxmox::ve::restapi::plugin
...                 --hostname=${HOSTNAME}
...                 --api-username=xx
...                 --api-password=xx
...                 --proto=http
...                 --port=${APIPORT}


*** Test Cases ***
NodeUsage ${tc}
    [Tags]    proxmox    api
    ${command}    Catenate
    ...    ${CMD}
    ...    --mode node-usage
    ...    ${extra_options}

    Ctn Run Command And Check Result As Strings    ${command}    ${expected_result}

    Examples:
    ...    tc
    ...    extraoptions
    ...    expected_result
    ...    --
    ...    1
    ...    ${EMPTY}
    ...    OK: All nodes are ok | 'node/centreon01-pm03#node.cpu.utilization.percentage'=2.82%;;;0;100 'node/centreon01-pm03#node.memory.usage.bytes'=8589934592B;;;0;34359738368 'node/centreon01-pm03#node.filesystem.usage.bytes'=10737418240B;;;0;107374182400 'node/centreon01-pm03#node.swap.usage.bytes'=1073741824B;;;0;8589934592 'node/centreon02-pm04#node.cpu.utilization.percentage'=63.15%;;;0;100 'node/centreon02-pm04#node.memory.usage.bytes'=51539607552B;;;0;68719476736 'node/centreon02-pm04#node.filesystem.usage.bytes'=42949672960B;;;0;107374182400
    ...    2
    ...    --include-name=centreon01-pm03
    ...    OK: Node 'node/centreon01-pm03' state : online, cpu usage: 2.82 %, memory total: 32.00 GB used: 8.00 GB (25.00%) free: 24.00 GB (75.00%), root filesystem total: 100.00 GB used: 10.00 GB (10.00%) free: 90.00 GB (90.00%), swap total: 8.00 GB used: 1.00 GB (12.50%) free: 7.00 GB (87.50%) | 'node/centreon01-pm03#node.cpu.utilization.percentage'=2.82%;;;0;100 'node/centreon01-pm03#node.memory.usage.bytes'=8589934592B;;;0;34359738368 'node/centreon01-pm03#node.filesystem.usage.bytes'=10737418240B;;;0;107374182400 'node/centreon01-pm03#node.swap.usage.bytes'=1073741824B;;;0;8589934592
    ...    3
    ...    --node-name=centreon02-pm04 --warning-cpu=50
    ...    WARNING: Node 'node/centreon02-pm04' cpu usage: 63.15 % | 'node/centreon02-pm04#node.cpu.utilization.percentage'=63.15%;0:50;;0;100 'node/centreon02-pm04#node.memory.usage.bytes'=51539607552B;;;0;68719476736 'node/centreon02-pm04#node.filesystem.usage.bytes'=42949672960B;;;0;107374182400
    ...    4
    ...    --node-name=centreon02-pm04 --critical-cpu=50
    ...    CRITICAL: Node 'node/centreon02-pm04' cpu usage: 63.15 % | 'node/centreon02-pm04#node.cpu.utilization.percentage'=63.15%;;0:50;0;100 'node/centreon02-pm04#node.memory.usage.bytes'=51539607552B;;;0;68719476736 'node/centreon02-pm04#node.filesystem.usage.bytes'=42949672960B;;;0;107374182400
    ...    5
    ...    --node-id=node/centreon01-pm03 --use-name
    ...    OK: Node 'centreon01-pm03' state : online, cpu usage: 2.82 %, memory total: 32.00 GB used: 8.00 GB (25.00%) free: 24.00 GB (75.00%), root filesystem total: 100.00 GB used: 10.00 GB (10.00%) free: 90.00 GB (90.00%), swap total: 8.00 GB used: 1.00 GB (12.50%) free: 7.00 GB (87.50%) | 'centreon01-pm03#node.cpu.utilization.percentage'=2.82%;;;0;100 'centreon01-pm03#node.memory.usage.bytes'=8589934592B;;;0;34359738368 'centreon01-pm03#node.filesystem.usage.bytes'=10737418240B;;;0;107374182400 'centreon01-pm03#node.swap.usage.bytes'=1073741824B;;;0;8589934592
    ...    6
    ...    --include-name=nonexistent
    ...    UNKNOWN: No node found.
    ...    7
    ...    --include-name=centreon01-pm03 --warning-node-status='\\\%{state} eq "online"'
    ...    WARNING: Node 'node/centreon01-pm03' state : online | 'node/centreon01-pm03#node.cpu.utilization.percentage'=2.82%;;;0;100 'node/centreon01-pm03#node.memory.usage.bytes'=8589934592B;;;0;34359738368 'node/centreon01-pm03#node.filesystem.usage.bytes'=10737418240B;;;0;107374182400 'node/centreon01-pm03#node.swap.usage.bytes'=1073741824B;;;0;8589934592
    ...    8
    ...    --critical-node-status='\\\%{name} eq "centreon02-pm04"'
    ...    CRITICAL: Node 'node/centreon02-pm04' state : online | 'node/centreon01-pm03#node.cpu.utilization.percentage'=2.82%;;;0;100 'node/centreon01-pm03#node.memory.usage.bytes'=8589934592B;;;0;34359738368 'node/centreon01-pm03#node.filesystem.usage.bytes'=10737418240B;;;0;107374182400 'node/centreon01-pm03#node.swap.usage.bytes'=1073741824B;;;0;8589934592 'node/centreon02-pm04#node.cpu.utilization.percentage'=63.15%;;;0;100 'node/centreon02-pm04#node.memory.usage.bytes'=51539607552B;;;0;68719476736 'node/centreon02-pm04#node.filesystem.usage.bytes'=42949672960B;;;0;107374182400
