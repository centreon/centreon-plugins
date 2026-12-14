# centreon-plugins Automated tests

## Robot tests

In this project robot Framework is used to order the integration tests.

### Docker

You can use the docker image in ./github/docker/testing/ to run the tests in a container depending on you OS of choice.
To build an image : 

```bash
docker  build -t plugin-bookworm -f Dockerfile.testing-plugins-bookworm .
```

To run it and run all tests in the tests/ folder, mounting the current folder to /centreon-plugins in the container : 

```bash
docker run -it --rm -v '$PWD:/centreon-plugins' plugin-bookworm
cd /centreon-plugins
```

### Snmpsim

This tool allows to simulate an snmp agent with predefined data.
It must be run manually before launching the tests.

to launch snmpsim use this from the root of the project (one level above this file) :
```bash
sudo snmpsim-command-responder --logging-method=null --agent-udpv4-endpoint=127.0.0.1:2024 --process-user=snmp --process-group=snmp --data-dir='./tests' &
# to test it :  snmpwalk -v2c -c hardware/server/lenovo/xcc/snmp/system-health-ok 127.0.0.1:2024
```

The SNMPv3 tests (`tests/rust-plugins/snmp/snmpv3.robot`) also need a fixed engine ID and the USM users
declared in `tests/resources/snmp/snmpsim-v3-users.args`. `--v3-engine-id` must be the first engine option:

```bash
sudo snmpsim-command-responder --v3-engine-id=80001f88804345454e5452454f4e --logging-method=null --agent-udpv4-endpoint=127.0.0.1:2024 --process-user=snmp --process-group=snmp --data-dir='./tests' --args-from-file=tests/resources/snmp/snmpsim-v3-users.args &
# to test it :  snmpget -v3 -l authPriv -u authpriv-sha-aes -a SHA -A centreon-auth-key -x AES -X centreon-priv-key -n os/linux/snmp/linux 127.0.0.1:2024 .1.3.6.1.2.1.25.1.1.0
```

SNMPv3 privacy needs the `cryptography` Python package next to snmpsim (`pip install cryptography`):
without it, every authPriv request fails with a decryption error. The args file is split on whitespace
and cannot hold comments. With SNMPv3, snmpsim selects the data file from the context name
(`--contextname` option of the Perl plugins, `--snmpv3-context-name` of the Rust one) instead of the
community.

test should be run with the "robot" binary, indicating the path to the test file to run. 
robot consider every file with .robot extension and try to execute every test case in it. 

```bash
robot tests/ # add -v CENTREON_PLUGINS:/path/To/Plugin before the folder to use a specific plugin (for exemple a fatpacked one) instead of the one in the repo.
```
Available options to put before the path to tests/ :
- `-v CENTREON_PLUGINS`:/path/To/Plugin : to use a specific plugin (for exemple a fatpacked one) instead of the code from this repo.
- `-e notauto` : to exclude tests based on tag (for exemple if they need a specific hardware)
- `-i auto` : to include some test based on tag (please not that -i will exclude all tests without the specified tag)
- `--loglevel TRACE` : to get more info in the log.html file

### Centreon Connector

the centreon connector is used to launch the plugins and get the output without loading the plugin each time.
It's not enabled by default in production.
For robot tests, if the `CENTREON_PLUGINS` is left to default, the connector will not be used.
if `CENTREON_PLUGINS` is set, each tests suite will start the connector and use it to run plugins.

TODO : document a way to fatpack all plugins with nfpm and use them with .github/scripts/test-all-plugins.py as it is done in CI.

you can filter the tests run by specifying -e to exclude and -i to include a specific tag before the file path.

## Get new data

### Http

Any `curl -v` command should give enough info to create new tests/plugins on new http services.

If the plugin already exists, you can use the plugin to gater the data with the `--debug --verbose` options.

### Snmp

To get snmp data, you can use the snmpwalk command on the host you want to monitor. 
```bash
snmpwalk -ObentU -v2c -c 'public' localhost .1
```

## Anonymize tests

As most snmpwalk are provided by users, a script allow to anonymize the data and remove oid not used.
the option  `--no-anonymization` allow to not anonymize the data and only remove oid not used.

```bash
perl ./tests/scripts/slim_walk.pl --snmpwalk-path=tests/hardware/client.snmpwalk > smaller-file.snmpwalk
```

## unit tests

In this project perl test::v0 is used to run unit tests.

## test coverage
To check your test coverage you can use Deve::Cover
when launching any type of test, prepend this to your command : 

```bash
PERL5OPT=-MDevel::Cover
```

for exemple for robot : 

```bash
PERL5OPT=-MDevel::Cover robot tests/
```

It will create a cover_db/ folder to store all data, you can use the `cover` to generate a html report. 
```bash
cover
```

Then open the coverage.html file in the cover_db/ folder to navigate your code with coverage.

## Create robot tests

You may use [this bash script](../resources/tools/generate_robot_files.sh) to create robot test files that will need 
very few further customization.

### SNMP

```bash
./resources/tools/generate_robot_files.sh os::freebsd::snmp::plugin cpu
```

It will print this:

```
INFO: Generating tests for mode cpu
INFO: Writing test file ./resources/tools/../../tests/os/freebsd/snmp/cpu.robot
INFO: Tests have been generated in ./resources/tools/../../tests/os/freebsd/snmp
```

Then open ./resources/tools/../../tests/os/freebsd/snmp/cpu.robot and customize the community (`snmpwalk_file_base_name`
by default, replace it with the name of your snmpwalk file, without the extension) and every occurrence of 
`put the real expected output here`.

Then start snmpsim and run your test file

```
robot ./resources/tools/../../tests/os/freebsd/snmp/cpu.robot
```

Please make all tests pass before sending your robot file.

### Other protocols (using --custommode)

```bash
./resources/tools/generate_robot_files.sh apps::automation::ansible::tower::plugin jobs
```

It will print this:

```
INFO: Generating tests for mode jobs
WARN: ./tests/apps/automation/ansible/tower/jobs.robot already exists! Backing it up to /home/omercier/projets/centreon-plugins-bis/resources/tools/../../tests/apps/automation/ansible/tower/jobs.robot_2026-06-02_18-13-09.26559
INFO: Writing test file ./tests/apps/automation/ansible/tower/jobs.robot
INFO: Tests have been generated in ./tests/apps/automation/ansible/tower
```

> You may get this error: `FATAL: Not parsing --warning-*/--critical-* thresholds`. It means you have to split the
> options' documentation into one section per option (--warning-counter1, --warning-counter2, etc.).

Then open ./resources/tools/../../tests/os/freebsd/snmp/cpu.robot and customize the community (`snmpwalk_file_base_name`
by default, replace it with the name of your snmpwalk file, without the extension) and every occurrence of 
`put the real expected output here`.

Then start snmpsim and run your test file

```
robot ./resources/tools/../../tests/os/freebsd/snmp/cpu.robot
```

Please make all tests pass before sending your robot file.

