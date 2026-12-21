*** Settings ***
Documentation     Database MySQL replication mode, with a mocked DBI serving MySQL 8.4, 8.0 and MariaDB replication data.

Resource          ${CURDIR}${/}..${/}..${/}resources/import.resource

Suite Setup       Ctn Generic Suite Setup
Suite Teardown    Ctn Generic Suite Teardown
Test Timeout      120s


*** Variables ***
${INJECT_PERL}    -I${CURDIR}
${CMD}            ${CENTREON_PLUGINS}
...               --plugin=database::mysql::plugin
...               --mode=replication
...               --username=centreon
...               --password=centreon


*** Test Cases ***
Replication ${tc}
    [Tags]    database    mysql
    ${OLD_PERL5OPT}=    Get Environment Variable    PERL5OPT    default=
    Set Environment Variable    PERL5OPT    ${INJECT_PERL} ${OLD_PERL5OPT}
    Set Environment Variable    MOCK_DBI_DATA_FILE    ${CURDIR}${/}replication-mock-data.pl

    ${command}=    Catenate
    ...    ${CMD}
    ...    ${extra_options}

    Ctn Run Command Without Connector And Check Result As Strings    ${command}    ${expected_result}

    Examples:
    ...    tc
    ...    extra_options
    ...    expected_result
    ...    --
    ...    1
    ...    --multiple --host=mysql84-src --port=3306 --host=mysql84-rep --port=3306
    ...    OK: number of slave instances running: 1 - All database instances are ok | 'instance.slaves.running.count'=1;;;0;2 'mysql:host=mysql84-rep;port=3306#instance.slave.latency.seconds'=0s;;;;
    ...    2
    ...    --multiple --host=mysql84-src --port=3306 --host=mysql84-rep-broken --port=3306
    ...    CRITICAL: database instance 'mysql:host=mysql84-rep-broken;port=3306' replication status: connectIssueToMaster | 'instance.slaves.running.count'=1;;;0;2
    ...    3
    ...    --multiple --host=mysql84-src --port=3306 --host=mysql84-rep-inprogress --port=3306
    ...    WARNING: database instance 'mysql:host=mysql84-rep-inprogress;port=3306' replication status: inProgress | 'instance.slaves.running.count'=1;;;0;2 'mysql:host=mysql84-rep-inprogress;port=3306#instance.slave.latency.seconds'=0s;;;;
    ...    4
    ...    --multiple --host=mysql84-src --port=3306 --host=mysql84-rep-lag --port=3306 --warning-slave-latency=60
    ...    WARNING: database instance 'mysql:host=mysql84-rep-lag;port=3306' slave has 120 seconds latency behind master | 'instance.slaves.running.count'=1;;;0;2 'mysql:host=mysql84-rep-lag;port=3306#instance.slave.latency.seconds'=120s;0:60;;;
    ...    5
    ...    --multiple --host=mysql80-src --port=3306 --host=mysql80-rep --port=3306
    ...    OK: number of slave instances running: 1 - All database instances are ok | 'instance.slaves.running.count'=1;;;0;2 'mysql:host=mysql80-rep;port=3306#instance.slave.latency.seconds'=0s;;;;
    ...    6
    ...    --multiple --host=mysql8021-src --port=3306 --host=mysql8021-rep --port=3306
    ...    OK: number of slave instances running: 1 - All database instances are ok | 'instance.slaves.running.count'=1;;;0;2 'mysql:host=mysql8021-rep;port=3306#instance.slave.latency.seconds'=0s;;;;
    ...    7
    ...    --multiple --host=mysql8021-src --port=3306 --host=mysql8021-rep-broken --port=3306
    ...    CRITICAL: database instance 'mysql:host=mysql8021-rep-broken;port=3306' replication status: connectIssueToMaster | 'instance.slaves.running.count'=1;;;0;2
    ...    8
    ...    --multiple --host=mariadb-src --port=3306 --host=mariadb-rep --port=3306
    ...    OK: number of slave instances running: 1 - All database instances are ok | 'instance.slaves.running.count'=1;;;0;2 'mysql:host=mariadb-rep;port=3306#instance.slave.latency.seconds'=0s;;;;
    ...    9
    ...    --multiple --host=mysql84-src --port=3306 --host=unknown-host --port=3306
    ...    CRITICAL: database instance 'mysql:host=unknown-host;port=3306' connection status: error [error message: Cannot connect: Can't connect to MySQL server on 'unknown-host' (111)] | 'instance.slaves.running.count'=0;;;0;2
    ...    10
    ...    --host=mysql84-src
    ...    UNKNOWN: Need to use --multiple options.
    ...    11
    ...    --multiple --host=mysql84-src
    ...    UNKNOWN: Need to specify two MySQL Server.
