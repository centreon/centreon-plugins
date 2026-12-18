*** Settings ***
Documentation       SNMPv3 support of centreon-plugin-rust-snmp.
...
...                 The SNMPv3 USM users are declared in resources/snmp/snmpsim-v3-users.args and must be
...                 loaded by snmpsim, along with a fixed engine ID (see tests/README.md):
...
...                 snmpsim-command-responder --v3-engine-id=80001f88804345454e5452454f4e
...                 --data-dir=./tests --agent-udpv4-endpoint=127.0.0.1:2024
...                 --args-from-file=tests/resources/snmp/snmpsim-v3-users.args
...
...                 With SNMPv3, snmpsim selects the data file from the context name instead of the
...                 community. The same snmpsim instance keeps answering SNMP v1/v2c requests, so the
...                 SNMP v1 tests can reuse it.
...
...                 User names follow <security level>-<auth protocol>-<priv protocol>, with the
...                 protocol names of the plugin options (AES192/AES256: Blumenthal key extension,
...                 AES192C/AES256C: Reeder key extension, as in net-snmp and the Perl plugins).
...
...                 To run the suite against an snmpsim listening on another port:
...                 robot -v SNMPPORT:2025 tests/rust-plugins/snmp/snmpv3.robot

Resource            ${CURDIR}${/}..${/}..${/}resources/import.resource

Suite Setup         Ctn Generic Suite Setup
Suite Teardown      Ctn Generic Suite Teardown
Test Timeout        120s


*** Variables ***
${CGS_COLLECTIONS}      ${CURDIR}${/}..${/}..${/}..${/}rust-plugins${/}rs-collections${/}applications-protocol-snmp
${V3_ENGINE_ID}         80001f88804345454e5452454f4e
${V3_CONTEXT}           os/linux/snmp/linux
${V3_AUTH_KEY}          centreon-auth-key
${V3_PRIV_KEY}          centreon-priv-key
${CMD}                  ${CENTREON_PLUGIN_RUST_SNMP} -j ${CGS_COLLECTIONS}${/}uptime.json --hostname=${HOSTNAME} --port=${SNMPPORT} --snmp-version=3
# Same output as with SNMP v2c and the community os/linux/snmp/linux
${UPTIME_OK}            OK: Uptime: 2319.87s | system.uptime.seconds=2319.87s;;;0;


*** Test Cases ***
snmpv3-noauthnopriv
    [Tags]    centreon-plugin-rust-snmp    snmpv3    noauthnopriv
    ${command}    Catenate
    ...    ${CMD}
    ...    --snmpv3-username=noauthnopriv
    ...    --snmpv3-context-name=${V3_CONTEXT}

    Ctn Run Command Without Connector And Check Result As Strings    ${command}    ${UPTIME_OK}

snmpv3-authnopriv ${tc}
    [Tags]    centreon-plugin-rust-snmp    snmpv3    authnopriv
    ${command}    Catenate
    ...    ${CMD}
    ...    --snmpv3-username=authnopriv-${user_suffix}
    ...    --snmpv3-auth-protocol=${authprotocol}
    ...    --snmpv3-auth-passphrase=${V3_AUTH_KEY}
    ...    --snmpv3-context-name=${V3_CONTEXT}

    Ctn Run Command Without Connector And Check Result As Strings    ${command}    ${UPTIME_OK}

    Examples:    tc    user_suffix    authprotocol    --
    ...    1    md5    MD5
    ...    2    sha    SHA
    ...    3    sha224    SHA224
    ...    4    sha256    SHA256
    ...    5    sha384    SHA384
    ...    6    sha512    SHA512

snmpv3-authpriv ${tc}
    [Tags]    centreon-plugin-rust-snmp    snmpv3    authpriv
    ${command}    Catenate
    ...    ${CMD}
    ...    --snmpv3-username=authpriv-${user_suffix}
    ...    --snmpv3-auth-protocol=${authprotocol}
    ...    --snmpv3-auth-passphrase=${V3_AUTH_KEY}
    ...    --snmpv3-priv-protocol=${privprotocol}
    ...    --snmpv3-priv-passphrase=${V3_PRIV_KEY}
    ...    --snmpv3-context-name=${V3_CONTEXT}

    Ctn Run Command Without Connector And Check Result As Strings    ${command}    ${UPTIME_OK}

    # With an authentication digest shorter than the privacy key (MD5, SHA, SHA224 with AES256,
    # MD5, SHA with AES192), the key must be extended: these rows tell Blumenthal from Reeder.
    Examples:    tc    user_suffix    authprotocol    privprotocol    --
    ...    1    md5-des    MD5    DES
    ...    2    md5-aes    MD5    AES
    ...    3    md5-aes192    MD5    AES192
    ...    4    md5-aes192c    MD5    AES192C
    ...    5    md5-aes256    MD5    AES256
    ...    6    md5-aes256c    MD5    AES256C
    ...    7    sha-des    SHA    DES
    ...    8    sha-aes    SHA    AES
    ...    9    sha-aes192    SHA    AES192
    ...    10    sha-aes192c    SHA    AES192C
    ...    11    sha-aes256    SHA    AES256
    ...    12    sha-aes256c    SHA    AES256C
    ...    13    sha224-des    SHA224    DES
    ...    14    sha224-aes    SHA224    AES
    ...    15    sha224-aes192    SHA224    AES192
    ...    16    sha224-aes192c    SHA224    AES192C
    ...    17    sha224-aes256    SHA224    AES256
    ...    18    sha224-aes256c    SHA224    AES256C
    ...    19    sha256-des    SHA256    DES
    ...    20    sha256-aes    SHA256    AES
    ...    21    sha256-aes192    SHA256    AES192
    ...    22    sha256-aes192c    SHA256    AES192C
    ...    23    sha256-aes256    SHA256    AES256
    ...    24    sha256-aes256c    SHA256    AES256C
    ...    25    sha384-des    SHA384    DES
    ...    26    sha384-aes    SHA384    AES
    ...    27    sha384-aes192    SHA384    AES192
    ...    28    sha384-aes192c    SHA384    AES192C
    ...    29    sha384-aes256    SHA384    AES256
    ...    30    sha384-aes256c    SHA384    AES256C
    ...    31    sha512-des    SHA512    DES
    ...    32    sha512-aes    SHA512    AES
    ...    33    sha512-aes192    SHA512    AES192
    ...    34    sha512-aes192c    SHA512    AES192C
    ...    35    sha512-aes256    SHA512    AES256
    ...    36    sha512-aes256c    SHA512    AES256C

snmpv3-collections ${tc}
    [Tags]    centreon-plugin-rust-snmp    snmpv3    authpriv
    # Get and Walk queries, thresholds, and a walk whose responses are larger than with v2c
    ${command}    Catenate
    ...    ${CENTREON_PLUGIN_RUST_SNMP}
    ...    -j ${CGS_COLLECTIONS}${/}${collection}
    ...    --hostname=${HOSTNAME}
    ...    --port=${SNMPPORT}
    ...    --snmp-version=3
    ...    --snmpv3-username=authpriv-sha256-aes256c
    ...    --snmpv3-auth-protocol=SHA256
    ...    --snmpv3-auth-passphrase=${V3_AUTH_KEY}
    ...    --snmpv3-priv-protocol=AES256C
    ...    --snmpv3-priv-passphrase=${V3_PRIV_KEY}
    ...    --snmpv3-context-name=${V3_CONTEXT}
    ...    ${extra_options}

    Ctn Run Command Without Connector And Check Result As Strings    ${command}    ${expected_result}

    Examples:
    ...    tc
    ...    collection
    ...    extra_options
    ...    expected_result
    ...    --
    ...    1
    ...    uptime.json
    ...    --warning-seconds=1800
    ...    WARNING: system.uptime.seconds is 2319.87s | system.uptime.seconds=2319.87s;1800;;0;
    ...    2
    ...    uptime.json
    ...    --critical-seconds=1800
    ...    CRITICAL: system.uptime.seconds is 2319.87s | system.uptime.seconds=2319.87s;;1800;0;
    ...    3
    ...    cpu.json
    ...    ${EMPTY}
    ...    OK: avg.cpu.usage.percent is 6% | '0#core.cpu.usage.percent'=6%;;;0;100 '1#core.cpu.usage.percent'=6%;;;0;100 avg.cpu.usage.percent=6%;;;0;100
    ...    4
    ...    storage.json
    ...    ${EMPTY}
    ...    All storages are OK | 'Physical memory#storage.usage.bytes'=1296941056B;;;0;2062598144 'Virtual memory#storage.usage.bytes'=1296941056B;;;0;2062598144 'Memory buffers#storage.usage.bytes'=37601280B;;;0;2062598144 'Cached memory#storage.usage.bytes'=523030528B;;;0;523030528 'Shared memory#storage.usage.bytes'=30310400B;;;0;30310400 'Swap space#storage.usage.bytes'=0B;;;0;0 'Available memory#storage.usage.bytes'=0B;;;0;1143980032 '/run#storage.usage.bytes'=532480B;;;0;206262272 '/#storage.usage.bytes'=7394013184B;;;0;105088212992 '/dev/shm#storage.usage.bytes'=0B;;;0;1031299072 '/run/lock#storage.usage.bytes'=0B;;;0;5242880 '/run/user/0#storage.usage.bytes'=0B;;;0;206258176 'Physical memory#storage.usage.percent'=62.88%;;;0;100 'Virtual memory#storage.usage.percent'=62.88%;;;0;100 'Memory buffers#storage.usage.percent'=1.82%;;;0;100 'Cached memory#storage.usage.percent'=100%;;;0;100 'Shared memory#storage.usage.percent'=100%;;;0;100 'Swap space#storage.usage.percent'=NaN%;;;0;100 'Available memory#storage.usage.percent'=0%;;;0;100 '/run#storage.usage.percent'=0.26%;;;0;100 '/#storage.usage.percent'=7.04%;;;0;100 '/dev/shm#storage.usage.percent'=0%;;;0;100 '/run/lock#storage.usage.percent'=0%;;;0;100 '/run/user/0#storage.usage.percent'=0%;;;0;100

snmpv3-options ${tc}
    [Tags]    centreon-plugin-rust-snmp    snmpv3    options
    ${command}    Catenate
    ...    ${CENTREON_PLUGIN_RUST_SNMP}
    ...    -j ${CGS_COLLECTIONS}${/}uptime.json
    ...    --hostname=${HOSTNAME}
    ...    --port=${SNMPPORT}
    ...    ${options}

    Ctn Run Command Without Connector And Check Result As Strings    ${command}    ${UPTIME_OK}

    # 1: passphrases with shell and URL special characters
    # 2: engine ID known in advance, no discovery
    # 4, 5: the SNMPv3 options are ignored when the version is not 3, even invalid ones (5)
    # 6: conversely, the community is ignored with SNMPv3
    # 7, 8: empty options count as not given, as in a command built from unset macros
    Examples:
    ...    tc
    ...    options
    ...    --
    ...    1
    ...    --snmp-version=3 --snmpv3-username=authpriv-special-chars --snmpv3-auth-protocol=SHA256 --snmpv3-auth-passphrase='Ce#tre@n!Auth$Key' --snmpv3-priv-protocol=AES --snmpv3-priv-passphrase='Ce#tre@n!Priv$Key' --snmpv3-context-name=${V3_CONTEXT}
    ...    2
    ...    --snmp-version=3 --snmpv3-username=authpriv-sha-aes --snmpv3-auth-protocol=SHA --snmpv3-auth-passphrase=${V3_AUTH_KEY} --snmpv3-priv-protocol=AES --snmpv3-priv-passphrase=${V3_PRIV_KEY} --snmpv3-security-engine-id=${V3_ENGINE_ID} --snmpv3-context-name=${V3_CONTEXT}
    ...    3
    ...    --snmp-version=3 --snmpv3-username=noauthnopriv --snmpv3-context-engine-id=${V3_ENGINE_ID} --snmpv3-context-name=${V3_CONTEXT}
    ...    4
    ...    --snmp-version=2c --snmp-community=${V3_CONTEXT} --snmpv3-username=authpriv-sha-aes --snmpv3-auth-protocol=SHA --snmpv3-auth-passphrase=${V3_AUTH_KEY} --snmpv3-priv-protocol=AES --snmpv3-priv-passphrase=${V3_PRIV_KEY}
    ...    5
    ...    --snmp-version=2c --snmp-community=${V3_CONTEXT} --snmpv3-auth-protocol=FOO --snmpv3-auth-passphrase=short --snmpv3-priv-protocol=3DES --snmpv3-priv-passphrase=short --snmpv3-security-engine-id=nothex --snmpv3-context-engine-id=nothex --snmpv3-context-name=does/not/exist
    ...    6
    ...    --snmp-version=3 --snmp-community=bad-community --snmpv3-username=authpriv-sha-aes --snmpv3-auth-protocol=SHA --snmpv3-auth-passphrase=${V3_AUTH_KEY} --snmpv3-priv-protocol=AES --snmpv3-priv-passphrase=${V3_PRIV_KEY} --snmpv3-context-name=${V3_CONTEXT}
    ...    7
    ...    --snmp-version=3 --snmp-community='' --snmpv3-username=noauthnopriv --snmpv3-auth-protocol='' --snmpv3-auth-passphrase='' --snmpv3-priv-protocol='' --snmpv3-priv-passphrase='' --snmpv3-security-engine-id='' --snmpv3-context-engine-id='' --snmpv3-context-name=${V3_CONTEXT}
    ...    8
    ...    --snmp-version=3 --snmpv3-username=authnopriv-sha --snmpv3-auth-protocol=SHA --snmpv3-auth-passphrase=${V3_AUTH_KEY} --snmpv3-priv-protocol='' --snmpv3-priv-passphrase='' --snmpv3-context-name=${V3_CONTEXT}

snmpv3-agent-errors ${tc}
    [Tags]    centreon-plugin-rust-snmp    snmpv3    errors
    # The agent rejects the request (report PDU) or does not answer: the plugin must exit UNKNOWN
    # with an explicit reason, and never print a passphrase.
    ${command}    Catenate
    ...    ${CMD}
    ...    ${options}

    Ctn Run Rust SNMPv3 Command And Check Error    ${command}    ${expected_regexp}

    # 5: Blumenthal instead of Reeder key extension
    # 7: security level lower than the one of the user
    # 8: security level higher than the one of the user, the agent drops the request
    # 9, 10: no data behind the context, the agent does not answer
    # 11: pysnmp before 7.1.36 answers unknown user name instead of unknown engine ID
    Examples:
    ...    tc
    ...    options
    ...    expected_regexp
    ...    --
    ...    1
    ...    --snmpv3-username=authnopriv-sha --snmpv3-auth-protocol=SHA --snmpv3-auth-passphrase=wrong-auth-key --snmpv3-context-name=${V3_CONTEXT}
    ...    ^UNKNOWN: .*authentication failure
    ...    2
    ...    --snmpv3-username=authnopriv-sha --snmpv3-auth-protocol=MD5 --snmpv3-auth-passphrase=${V3_AUTH_KEY} --snmpv3-context-name=${V3_CONTEXT}
    ...    ^UNKNOWN: .*authentication failure
    ...    3
    ...    --snmpv3-username=authpriv-sha-aes --snmpv3-auth-protocol=SHA --snmpv3-auth-passphrase=${V3_AUTH_KEY} --snmpv3-priv-protocol=AES --snmpv3-priv-passphrase=wrong-priv-key --snmpv3-context-name=${V3_CONTEXT}
    ...    ^UNKNOWN: .*decryption error
    ...    4
    ...    --snmpv3-username=authpriv-sha-aes --snmpv3-auth-protocol=SHA --snmpv3-auth-passphrase=${V3_AUTH_KEY} --snmpv3-priv-protocol=DES --snmpv3-priv-passphrase=${V3_PRIV_KEY} --snmpv3-context-name=${V3_CONTEXT}
    ...    ^UNKNOWN: .*decryption error
    ...    5
    ...    --snmpv3-username=authpriv-sha-aes256c --snmpv3-auth-protocol=SHA --snmpv3-auth-passphrase=${V3_AUTH_KEY} --snmpv3-priv-protocol=AES256 --snmpv3-priv-passphrase=${V3_PRIV_KEY} --snmpv3-context-name=${V3_CONTEXT}
    ...    ^UNKNOWN: .*decryption error
    ...    6
    ...    --snmpv3-username=unknown-user --snmpv3-context-name=${V3_CONTEXT}
    ...    ^UNKNOWN: .*unknown user name
    ...    7
    ...    --snmpv3-username=authpriv-sha-aes --snmpv3-auth-protocol=SHA --snmpv3-auth-passphrase=${V3_AUTH_KEY} --snmpv3-context-name=${V3_CONTEXT}
    ...    ^UNKNOWN: .*unsupported security level
    ...    8
    ...    --snmpv3-username=authnopriv-sha --snmpv3-auth-protocol=SHA --snmpv3-auth-passphrase=${V3_AUTH_KEY} --snmpv3-priv-protocol=AES --snmpv3-priv-passphrase=${V3_PRIV_KEY} --snmpv3-context-name=${V3_CONTEXT}
    ...    ^UNKNOWN: .*(timeout|no response)
    ...    9
    ...    --snmpv3-username=noauthnopriv
    ...    ^UNKNOWN: .*(timeout|no response)
    ...    10
    ...    --snmpv3-username=noauthnopriv --snmpv3-context-name=does/not/exist
    ...    ^UNKNOWN: .*(timeout|no response)
    ...    11
    ...    --snmpv3-username=authnopriv-sha --snmpv3-auth-protocol=SHA --snmpv3-auth-passphrase=${V3_AUTH_KEY} --snmpv3-security-engine-id=80001f8880deadbeef --snmpv3-context-name=${V3_CONTEXT}
    ...    ^UNKNOWN: .*(timeout|no response|unknown engine ID|unknown user name)
    ...    12
    ...    --snmpv3-username=noauthnopriv --snmpv3-context-engine-id=80001f8880deadbeef --snmpv3-context-name=${V3_CONTEXT}
    ...    ^UNKNOWN: .*context engine ID

snmpv3-usage-errors ${tc}
    [Tags]    centreon-plugin-rust-snmp    snmpv3    errors
    # Invalid combinations of options, rejected before anything is sent
    ${command}    Catenate
    ...    ${CMD}
    ...    ${options}

    Ctn Run Rust SNMPv3 Command And Check Error    ${command}    ${expected_regexp}

    # 4: 3DES is offered by some agents, but neither by net-snmp nor by the Perl plugins
    # 5, 6: RFC 3414 passphrases of at least 8 characters
    # 7: privacy requires authentication
    # 8, 9: a protocol without its passphrase
    # 10: unsupported SNMP version (overrides --snmp-version=3)
    # 11, 12: an empty value is a missing option
    Examples:
    ...    tc
    ...    options
    ...    expected_regexp
    ...    --
    ...    1
    ...    --snmpv3-context-name=${V3_CONTEXT}
    ...    ^UNKNOWN: .*(username|security name)
    ...    2
    ...    --snmpv3-username=authnopriv-sha --snmpv3-auth-protocol=FOO --snmpv3-auth-passphrase=${V3_AUTH_KEY} --snmpv3-context-name=${V3_CONTEXT}
    ...    ^UNKNOWN: .*authentication protocol
    ...    3
    ...    --snmpv3-username=authpriv-sha-aes --snmpv3-auth-protocol=SHA --snmpv3-auth-passphrase=${V3_AUTH_KEY} --snmpv3-priv-protocol=FOO --snmpv3-priv-passphrase=${V3_PRIV_KEY} --snmpv3-context-name=${V3_CONTEXT}
    ...    ^UNKNOWN: .*privacy protocol
    ...    4
    ...    --snmpv3-username=authpriv-sha-aes --snmpv3-auth-protocol=SHA --snmpv3-auth-passphrase=${V3_AUTH_KEY} --snmpv3-priv-protocol=3DES --snmpv3-priv-passphrase=${V3_PRIV_KEY} --snmpv3-context-name=${V3_CONTEXT}
    ...    ^UNKNOWN: .*privacy protocol
    ...    5
    ...    --snmpv3-username=authnopriv-sha --snmpv3-auth-protocol=SHA --snmpv3-auth-passphrase=short --snmpv3-context-name=${V3_CONTEXT}
    ...    ^UNKNOWN: .*passphrase
    ...    6
    ...    --snmpv3-username=authpriv-sha-aes --snmpv3-auth-protocol=SHA --snmpv3-auth-passphrase=${V3_AUTH_KEY} --snmpv3-priv-protocol=AES --snmpv3-priv-passphrase=short --snmpv3-context-name=${V3_CONTEXT}
    ...    ^UNKNOWN: .*passphrase
    ...    7
    ...    --snmpv3-username=authpriv-sha-aes --snmpv3-priv-protocol=AES --snmpv3-priv-passphrase=${V3_PRIV_KEY} --snmpv3-context-name=${V3_CONTEXT}
    ...    ^UNKNOWN: .*auth
    ...    8
    ...    --snmpv3-username=authnopriv-sha --snmpv3-auth-protocol=SHA --snmpv3-context-name=${V3_CONTEXT}
    ...    ^UNKNOWN: .*passphrase
    ...    9
    ...    --snmpv3-username=authpriv-sha-aes --snmpv3-auth-protocol=SHA --snmpv3-auth-passphrase=${V3_AUTH_KEY} --snmpv3-priv-protocol=AES --snmpv3-context-name=${V3_CONTEXT}
    ...    ^UNKNOWN: .*passphrase
    ...    10
    ...    --snmp-version=4 --snmp-community=${V3_CONTEXT}
    ...    ^UNKNOWN: .*version
    ...    11
    ...    --snmpv3-username='' --snmpv3-context-name=${V3_CONTEXT}
    ...    ^UNKNOWN: .*(username|security name)
    ...    12
    ...    --snmpv3-username=authnopriv-sha --snmpv3-auth-protocol=SHA --snmpv3-auth-passphrase='' --snmpv3-context-name=${V3_CONTEXT}
    ...    ^UNKNOWN: .*passphrase


*** Keywords ***
Ctn Run Rust SNMPv3 Command And Check Error
    [Documentation]    Check the output against a case-insensitive regexp, and that no passphrase leaks.
    [Arguments]    ${command}    ${expected_regexp}
    ${output}    Run    ${command}
    ${output}    Strip String    ${output}
    Should Match Regexp
    ...    ${output}
    ...    ${expected_regexp}
    ...    Wrong output result for command:\n${command}\n\nObtained:\n${output}\n\nExpected regular expression:\n${expected_regexp}\n
    ...    values=False
    ...    flags=IGNORECASE
    # an error case must not pass only because an SNMPv3 option is not recognized
    Should Not Match Regexp
    ...    ${output}
    ...    (?i)unknown argument
    ...    The command uses an option the plugin does not know:\n${command}\n\nObtained:\n${output}\n
    ...    values=False
    FOR    ${secret}    IN    ${V3_AUTH_KEY}    ${V3_PRIV_KEY}    wrong-auth-key    wrong-priv-key
        Should Not Contain
        ...    ${output}
        ...    ${secret}
        ...    The output of the command discloses a passphrase:\n${command}\n\nObtained:\n${output}\n
        ...    values=False
    END
