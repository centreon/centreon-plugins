*** Settings ***
Documentation       Check local Windows certificates.

Resource            ${CURDIR}${/}..${/}..${/}..${/}resources/import.resource

Suite Setup         Ctn Generic Suite Setup
Suite Teardown      Ctn Generic Suite Teardown
Test Timeout        120s


*** Variables ***
${CMD}      ${CENTREON_PLUGINS} --plugin=os::windows::local::plugin --mode=certificates --no-ps --command=cat


*** Test Cases ***
certificates ${tc}
    [Tags]    os    windows
    ${command}    Catenate
    ...    ${CMD}
    ...    --command-options=${CURDIR}/${file}
    ...    ${extra_options}

    Ctn Run Command And Check Result As Strings    ${command}    ${expected_result}

    Examples:
    ...    tc
    ...    file
    ...    extra_options
    ...    expected_result
    ...    --
    ...    1
    ...    certificates.json
    ...    ${EMPTY}
    ...    OK: number of certificates: 2 - All certificates are ok | 'certificates.detected.count'=2;;;0; 'CN=server1.example.com#certificate.expires.seconds'=0s;;;0; 'CN=server2.example.com#certificate.expires.seconds'=0s;;;0;
    ...    2
    ...    certificates.json
    ...    --filter-path=My --critical-certificate-expires=1:
    ...    CRITICAL: Certificate 'CN=server1.example.com' [path: Microsoft.PowerShell.Security\\\\Certificate::LocalMachine\\\\My] expired | 'certificates.detected.count'=1;;;0; 'CN=server1.example.com#certificate.expires.seconds'=0s;;1:;0;
    ...    3
    ...    certificates.json
    ...    --filter-subject=absent
    ...    OK: number of certificates: 0 | 'certificates.detected.count'=0;;;0;
    ...    4
    ...    certificates_none.json
    ...    ${EMPTY}
    ...    OK: number of certificates: 0 | 'certificates.detected.count'=0;;;0;
    ...    5
    ...    certificates_none.json
    ...    --critical-certificates-detected=1:
    ...    CRITICAL: number of certificates: 0 | 'certificates.detected.count'=0;;1:;0;
