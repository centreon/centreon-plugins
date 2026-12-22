*** Settings ***
Documentation       Meraki Devices with the cache and the extra cache

Resource            ${CURDIR}${/}..${/}..${/}..${/}..${/}..${/}resources/import.resource

Suite Setup         Start Mockoon    ${MOCKOON_JSON}
Suite Teardown      Stop Mockoon
Test Timeout        120s


*** Variables ***
${MOCKOON_JSON}     ${CURDIR}${/}devices.mockoon.json

${CMD}              ${CENTREON_PLUGINS} --plugin=network::cisco::meraki::cloudcontroller::restapi::plugin
...                 --hostname=${HOSTNAME}
...                 --port=${APIPORT}
...                 --proto=http
...                 --api-token=EEECGFCGFCGF

${EXPECTED}         OK: All devices are ok | 'devices.total.online.count'=2;;;0;2 'devices.total.online.percentage'=100.00%;;;0;100 'devices.total.offline.count'=0;;;0;2 'devices.total.offline.percentage'=0.00%;;;0;100 'devices.total.alerting.count'=0;;;0;2 'MGID#device.connections.success.count'=43;;;0; 'MGID#device.connections.auth.count'=1;;;0; 'MGID#device.connections.assoc.count'=0;;;0; 'MGID#device.connections.dhcp.count'=0;;;0; 'MGID#device.connections.dns.count'=0;;;0; 'MRID#device.connections.success.count'=40;;;0; 'MRID#device.connections.auth.count'=1;;;0; 'MRID#device.connections.assoc.count'=0;;;0; 'MRID#device.connections.dhcp.count'=0;;;0; 'MRID#device.connections.dns.count'=0;;;0;


*** Test Cases ***
Create cache from API
    [Tags]    meraki    api    devices    network    cache
    Ctn Run Command And Check Result As Strings
    ...    ${CMD} --mode=cache
    ...    OK: Cache files created successfully

devices extra cache filled from API
    [Tags]    meraki    api    devices    network    cache
    Ctn Run Command And Check Result As Strings
    ...    ${CMD} --mode=devices --cache-use --use-extra-cache --skip-clients
    ...    ${EXPECTED}

devices extra cache used without API
    [Tags]    meraki    api    devices    network    cache
    # the API is not reachable any longer: the connection stats must come from the extra cache
    Stop Mockoon
    Ctn Run Command And Check Result As Strings
    ...    ${CMD} --mode=devices --cache-use --use-extra-cache --skip-clients
    ...    ${EXPECTED}
