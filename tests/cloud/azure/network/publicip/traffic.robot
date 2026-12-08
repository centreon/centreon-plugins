*** Settings ***
Documentation       Azure Network Public IP plugin

Resource            ${CURDIR}${/}..${/}..${/}..${/}..${/}resources/import.resource

Suite Setup         Start Mockoon    ${MOCKOON_JSON}
Suite Teardown      Stop Mockoon
Test Timeout        120s


*** Variables ***
${MOCKOON_JSON}         ${CURDIR}${/}publicip.json

${BASE_URL}             http://${HOSTNAME}:${APIPORT}
${LOGIN_ENDPOINT}       ${BASE_URL}/login
${CMD}                  ${CENTREON_PLUGINS} --plugin=cloud::azure::network::publicip::plugin --custommode=api --subscription=subscription --tenant=tenant --client-id=client_id --client-secret=secret --resource-group=resource-group --resource=publicip1 --login-endpoint=${LOGIN_ENDPOINT}


*** Test Cases ***
Traffic ${tc}
    [Tags]    cloud    azure    api    mockoon
    ${command}    Catenate
    ...    ${CMD}
    ...    --mode=traffic
    ...    --management-endpoint=${BASE_URL}
    ...    ${extra_options}

    Ctn Run Command And Check Result As Strings    ${command}    ${expected_result}

    Examples:         tc  extra_options                                                           expected_result    --
            ...       1   ${EMPTY}                                                                OK: Instance 'publicip1' Statistic 'total' Metrics Bytes: 3.50MB, Packets: 7500.00, SYN packets: 300.00 | 'publicip1~total#publicip.traffic.bytes'=3670016.00B;;;0; 'publicip1~total#publicip.traffic.packets.count'=7500.00;;;0; 'publicip1~total#publicip.traffic.syn.packets.count'=300.00;;;0;
            ...       2   --filter-dimension="Port eq '443'"                                      OK: Instance 'publicip1' Statistic 'total' Metrics Bytes: 896.00KB, Packets: 900.00, SYN packets: 60.00 | 'publicip1~total#publicip.traffic.bytes'=917504.00B;;;0; 'publicip1~total#publicip.traffic.packets.count'=900.00;;;0; 'publicip1~total#publicip.traffic.syn.packets.count'=60.00;;;0;
            ...       3   --include-metric=syncount --warning-syn-count=200                       WARNING: Instance 'publicip1' Statistic 'total' Metrics SYN packets: 300.00 | 'publicip1~total#publicip.traffic.syn.packets.count'=300.00;0:200;;0;
            ...       4   --include-metric=syncount --critical-syn-count=200                      CRITICAL: Instance 'publicip1' Statistic 'total' Metrics SYN packets: 300.00 | 'publicip1~total#publicip.traffic.syn.packets.count'=300.00;;0:200;0;
            ...       5   --exclude-metric=bytecount --warning-packet-count=5000                  WARNING: Instance 'publicip1' Statistic 'total' Metrics Packets: 7500.00 | 'publicip1~total#publicip.traffic.packets.count'=7500.00;0:5000;;0; 'publicip1~total#publicip.traffic.syn.packets.count'=300.00;;;0;
            ...       6   --exclude-metric=bytecount --critical-packet-count=5000                 CRITICAL: Instance 'publicip1' Statistic 'total' Metrics Packets: 7500.00 | 'publicip1~total#publicip.traffic.packets.count'=7500.00;;0:5000;0; 'publicip1~total#publicip.traffic.syn.packets.count'=300.00;;;0;
            ...       7   --include-metric=bytecount --warning-byte-count=1000000                 WARNING: Instance 'publicip1' Statistic 'total' Metrics Bytes: 3.50MB | 'publicip1~total#publicip.traffic.bytes'=3670016.00B;0:1000000;;0;
            ...       8   --include-metric=bytecount --critical-byte-count=1000000                CRITICAL: Instance 'publicip1' Statistic 'total' Metrics Bytes: 3.50MB | 'publicip1~total#publicip.traffic.bytes'=3670016.00B;;0:1000000;0;
            ...       9   --include-metric=bytecount --aggregation=maximum --aggregation=total    OK: Instance 'publicip1' All metrics are ok | 'publicip1~maximum#publicip.traffic.bytes'=2097152.00B;;;0; 'publicip1~total#publicip.traffic.bytes'=3670016.00B;;;0;
            ...       10  --include-metric=packetcount --per-sec                                  OK: Instance 'publicip1' Statistic 'total' Metrics Packets: 8.33/s | 'publicip1~total#publicip.traffic.packets.count.persecond'=8.33/s;;;0;
