> [!WARNING]
> This legacy developer documentation is being replaced by [`doc/perl/`](../../perl/) and the `ARCHITECTURE.md` files listed in the [repository map](../../../ARCHITECTURE.md). On conflict, the new documentation wins. Start with [`doc/documentation.md`](../../documentation.md).

# Plugins / Connectors advenced documentation

## IV. List of shared libraries in centreon directory

This chapter describes Centreon libraries which you can use in your development.

<div id='table_of_contents'/>

*******
Table of contents
1. [Output](#lib_output)
2. [Perfdata](#lib_perfdata)
3. [SNMP](#lib_snmp)
4. [Misc](#lib_misc)
5. [Statefile](#lib_statefile)
6. [HTTP](#lib_http)
7. [DBI](#lib_dbi)
8. [Model Classes Usage](#model_class_usage)
9. [Sequence diagram](#sequence_diagram)
*******

<div id='lib_output'/>

### 1. Output

This library allows you to build output of your plugin.

#### 1.1 output_add

**Description**

This function adds a string to the output (it is printed when the `display()` method is called). If the status is different from 'ok', the output associated with 'ok' status is not printed.

**Parameters**

| Parameter | Type   | Default | Description                                 |
|-----------|--------|---------|---------------------------------------------|
| severity  | String | OK      | Status of the output. Accepted values: OK, WARNING, CRITICAL, UNKNOWN.                      |
| separator | String | \-      | Separator between status and output string. |
| short_msg | String |         | Short output (first line).                  |
| long_msg  | String |         | Long output (used with --verbose option).   |
| debug     | Int    |         | If set to 1, the message is displayed only when --debug option is passed  |

**Example**

This is an example of how to manage output:

```perl
$self->{output}->output_add(severity  => 'OK',
                            short_msg => 'All is ok');
$self->{output}->output_add(severity  => 'Critical',
                            short_msg => 'There is a critical problem');
$self->{output}->output_add(long_msg  => 'Port 1 is disconnected');

$self->{output}->display();
```

The displayed output is:

```
CRITICAL - There is a critical problem
Port 1 is disconnected
```

#### 1.2 perfdata_add

**Description**

Add performance data to output (print it with **display** method).
Performance data are displayed after '|'.

**Parameters**

| Parameter | Type   | Default | Description                            |
|-----------|--------|---------|----------------------------------------|
| label     | String |         | [legacy] Label of the performance data.         |
| nlabel     | String |         | Label of the performance data in a more standard and explicit fashion.         |
| value     | Int    |         | Value of the performance data.         |
| unit      | String |         | Unit of the performance data.          |
| warning   | String |         | Warning threshold.                     |
| critical  | String |         | Critical threshold.                    |
| min       | Int    |         | Minimum value of the performance data. |
| max       | Int    |         | Maximum value of the performance data. |

**Example**

This is an example of how to add performance data:

```perl

$self->{output}->output_add(severity  => 'OK',
                            short_msg => 'Memory is ok');
$self->{output}->perfdata_add(label    => 'memory_used',
                              value    => 30000000,
                              unit     => 'B',
                              warning  => '80000000',
                              critical => '90000000',
                              min      => 0,
                              max      => 100000000);

$self->{output}->display();
```
Output displays :

```
OK - Memory is ok | 'memory_used'=30000000B;80000000;90000000;0;100000000
```

<div id='lib_perfdata'/>

### 2. Perfdata

This library allows you to manage performance data.

#### 2.1 get_perfdata_for_output

**Description**
Manage thresholds of performance data for output.

**Parameters**

| Parameter | Type         | Default | Description                                               |
|-----------|--------------|---------|-----------------------------------------------------------|
| **label** | String       |         | Threshold label.                                          |
| total     | Int          |         | Percent threshold to transform in global.                 |
| cast_int  | Int (0 or 1) |         | Cast absolute to int.                                     |
| op        | String       |         | Operator to apply to start/end value (uses with 'value'). |
| value     | Int          |         | Value to apply with 'op' option.                          |

**Example**

This is an example of how to manage performance data for output:

```perl
my $format_warning_perfdata  = $self->{perfdata}->get_perfdata_for_output(label => 'warning', total => 1000000000, cast_int => 1);
my $format_critical_perfdata = $self->{perfdata}->get_perfdata_for_output(label => 'critical', total => 1000000000, cast_int => 1);

$self->{output}->perfdata_add(label    => 'memory_used',
                              value    => 30000000,
                              unit     => 'B',
                              warning  => $format_warning_perfdata,
                              critical => $format_critical_perfdata,
                              min      => 0,
                              max      => 1000000000);

```

**tip**
In this example, instead of print warning and critical thresholds in 'percent', the function calculates and prints these in 'bytes'.

#### 2.2 threshold_validate

**Description**

Validate and affect threshold to a label.

**Parameters**

| Parameter | Type   | Default | Description      |
|-----------|--------|---------|------------------|
| label     | String |         | Threshold label. |
| value     | String |         | Threshold value. |

**Example**

This example checks if warning threshold is correct:

```perl

if (($self->{perfdata}->threshold_validate(label => 'warning', value => $self->{option_results}->{warning})) == 0) {
  $self->{output}->option_exit(short_msg => "Wrong warning threshold '" . $self->{option_results}->{warning} . "'.");
}
```

**tip**
You can see the correct threshold format here: https://nagios-plugins.org/doc/guidelines.html#THRESHOLDFORMAT

#### 2.3 threshold_check

**Description**

Compare performance data value with threshold to determine status.

**Parameters**

| Parameter | Type         | Default | Description                                            |
|-----------|--------------|---------|--------------------------------------------------------|
| value     | Int          |         | Performance data value to compare.                     |
| threshold | String array |         | Threshold label to compare and exit status if reached. |

**Example**

This example checks if performance data reached thresholds:

```perl
$self->{perfdata}->threshold_validate(label => 'warning', value => 80);
$self->{perfdata}->threshold_validate(label => 'critical', value => 90);
my $prct_used = 85;

my $exit = $self->{perfdata}->threshold_check(value => $prct_used, threshold => [ { label => 'critical', 'exit_litteral' => 'critical' }, { label => 'warning', exit_litteral => 'warning' } ]);

$self->{output}->output_add(severity  => $exit,
                            short_msg => sprint("Used memory is %i%%", $prct_used));
$self->{output}->display();
```
Output displays :

```
  WARNING - Used memory is 85% |
```

#### 2.4 change_bytes

> This function is deprecated. Please use `format_bytes` from `centreon/plugins/misc.pm` which provides the same functionality.

<div id='lib_snmp'/>

### 3. SNMP

This library allows you to use SNMP protocol in your plugin.
To use it, add the following line at the beginning of your **plugin.pm**:

```perl
use base qw(centreon::plugins::script_snmp);
```

#### 3.1 get_leef

**Description**

Return hash table of SNMP values for multiple OIDs (do not work with SNMP table).

**Parameters**

**Example**

This is an example of how to get 2 SNMP values:

```perl

my $oid_hrSystemUptime = '.1.3.6.1.2.1.25.1.1.0';
my $oid_sysUpTime = '.1.3.6.1.2.1.1.3.0';

my $result = $self->{snmp}->get_leef(oids => [ $oid_hrSystemUptime, $oid_sysUpTime ], nothing_quit => 1);

print $result->{$oid_hrSystemUptime}."\n";
print $result->{$oid_sysUpTime}."\n";
```

#### 3.2 load

**Description**

Load a range of OIDs to use with **get_leef** method.

**Parameters**

| Parameter       | Type         | Default | Description                                                    |
|-----------------|--------------|---------|----------------------------------------------------------------|
| **oids**        | String array |         | Array of OIDs to check.                                        |
| instances       | Int array    |         | Array of OID instances to check.                               |
| instance_regexp | String       |         | Regular expression to get instances from **instances** option. |
| begin           | Int          |         | Instance to begin                                              |
| end             | Int          |         | Instance to end                                                |

**Example**

This is an example of how to get 4 instances of a SNMP table by using **load** method:

```perl
my $oid_dskPath = '.1.3.6.1.4.1.2021.9.1.2';

$self->{snmp}->load(oids => [$oid_dskPercentNode], instances => [1,2,3,4]);

my $result = $self->{snmp}->get_leef(nothing_quit => 1);

use Data::Dumper;
print Dumper($result);
```
This is an example of how to get multiple instances dynamically (memory modules of Dell hardware) by using **load** method:

```perl
my $oid_memoryDeviceStatus = '.1.3.6.1.4.1.674.10892.1.1100.50.1.5';
my $oid_memoryDeviceLocationName = '.1.3.6.1.4.1.674.10892.1.1100.50.1.8';
my $oid_memoryDeviceSize = '.1.3.6.1.4.1.674.10892.1.1100.50.1.14';
my $oid_memoryDeviceFailureModes = '.1.3.6.1.4.1.674.10892.1.1100.50.1.20';

my $result = $self->{snmp}->get_table(oid => $oid_memoryDeviceStatus);
$self->{snmp}->load(oids => [$oid_memoryDeviceLocationName, $oid_memoryDeviceSize, $oid_memoryDeviceFailureModes],
                    instances => [keys %$result],
                    instance_regexp => '(\d+\.\d+)$');

my $result2 = $self->{snmp}->get_leef();

use Data::Dumper;
print Dumper($result2);
```

#### 3.3 get_table

**Description**

Return hash table of SNMP values for SNMP table.

**Parameters**

| Parameter    | Type         | Default | Description                                             |
|--------------|--------------|---------|---------------------------------------------------------|
| **oid**      | String       |         | OID of the snmp table to check.                         |
| start        | Int          |         | First OID to check.                                     |
| end          | Int          |         | Last OID to check.                                      |
| dont_quit    | Int (0 or 1) | 0       | Don't quit even if an SNMP error occured.               |
| nothing_quit | Int (0 or 1) | 0       | Quit if no value is returned.                           |
| return_type  | Int (0 or 1) | 0       | Return a hash table with one level instead of multiple. |

**Example**

This is an example of how to get a SNMP table:

```perl
my $oid_rcDeviceError            = '.1.3.6.1.4.1.15004.4.2.1';
my $oid_rcDeviceErrWatchdogReset = '.1.3.6.1.4.1.15004.4.2.1.2.0';

my $results = $self->{snmp}->get_table(oid => $oid_rcDeviceError, start => $oid_rcDeviceErrWatchdogReset);

use Data::Dumper;
print Dumper($results);
```

#### 3.4 get_multiple_table

**Description**

Return hash table of SNMP values for multiple SNMP tables.

**Parameters**

| Parameter    | Type         | Default | Description                                                |
|--------------|--------------|---------|------------------------------------------------------------|
| oids         | Hash table   | -       | Hash table of OIDs to check (Can be set by 'load' method). |
| -            | -            | -       | Keys can be: "oid", "start", "end".                        |
| dont_quit    | Int (0 or 1) | 0       | Don't quit even if an SNMP error occured.                  |
| nothing_quit | Int (0 or 1) | 0       | Quit if no value is returned.                              |
| return_type  | Int (0 or 1) | 0       | Return a hash table with one level instead of multiple.    |      

**Example**

This is an example of how to get 2 SNMP tables:

```perl
my $oid_sysDescr        = ".1.3.6.1.2.1.1.1";
my $aix_swap_pool       = ".1.3.6.1.4.1.2.6.191.2.4.2.1";

my $results = $self->{snmp}->get_multiple_table(oids => [
                                                      { oid => $aix_swap_pool},
                                                      { oid => $oid_sysDescr },
                                                ]);

use Data::Dumper;
print Dumper($results);
```

#### 3.5 get_hostname

**Description**

Get hostname parameter (useful to get hostname in mode).

**Parameters**

None.

**Example**

This is an example of how to get hostname parameter:

```perl
my $hostname = $self->{snmp}->get_hostname();
```

#### 3.6 get_port

**Description**


Get port parameter (useful to get port in mode).

**Parameters**

None.

**Example**

This is an example of how to get port parameter:

```perl
my $port = $self->{snmp}->get_port();
```

#### 3.7 oid_lex_sort

**Description**

Return sorted OIDs.

**Parameters**

| Parameter | Type         | Default | Description            |
|-----------|--------------|---------|------------------------|
| **-**     | String array |         | Array of OIDs to sort. |

**Example**

This example prints sorted OIDs:

```perl
foreach my $oid ($self->{snmp}->oid_lex_sort(keys %{$self->{results}->{$my_oid}})) {
  print $oid;
}
```

<div id='lib_misc'/>

### 4. Misc

This library provides a set of miscellaneous methods.
To use it, you can directly use the path of the method:

```perl
centreon::plugins::misc::<my_method>;
```

Or more commonly import the required functions with `qw`:

```perl
use centreon::plugins::misc qw(<my_method> <another_method>);
```

--------------
#### 4.1 trim

**Description**

Strip whitespace from the beginning and end of a string.

**Parameters**

| Parameter | Type   | Default | Description      |
|-----------|--------|---------|------------------|
| **-**     | String |         | String to strip. |

**Example**

This is an example of how to use **trim** method:

```perl
my $word = '  Hello world !  ';
my $trim_word =  centreon::plugins::misc::trim($word);

print $word."\n";
print $trim_word."\n";
```
Output displays :

```
Hello world !
```

#### 4.2 change_seconds

**Description**

Convert seconds to human readable text.

**Parameters**

| Parameter | Type | Default | Description                   |
|-----------|------|---------|-------------------------------|
| **-**     | Int  |         | Number of seconds to convert. |

**Example**

This is an example of how to use **change_seconds** method:

```perl
my $seconds = 3750;
my $human_readable_time =  centreon::plugins::misc::change_seconds($seconds);

print 'Human readable time : '.$human_readable_time."\n";
```
Output displays :

```
Human readable time : 1h 2m 30s
```

#### 4.3 backtick

**Description**

Execute system command.

**Parameters**

| Parameter       | Type         | Default | Description                             |
|-----------------|--------------|---------|-----------------------------------------|
| **command**     | String       |         | Command to execute.                     |
| arguments       | String array |         | Command arguments.                      |
| timeout         | Int          | 30      | Command timeout.                        |
| wait_exit       | Int (0 or 1) | 0       | Command process ignore SIGCHLD signals. |
| redirect_stderr | Int (0 or 1) | 0       | Print errors in output.                 |

**Example**

This is an example of how to use **backtick** method:

```perl
my ($error, $stdout, $exit_code) = centreon::plugins::misc::backtick(
                                    command => 'ls /home',
                                    timeout => 5,
                                    wait_exit => 1
                                    );

print $stdout."\n";
```
Output displays files in '/home' directory.


#### 4.4 execute

**Description**

Execute command remotely.

**Parameters**

| Parameter       | Type   | Default | Description                                                     |
|-----------------|--------|---------|-----------------------------------------------------------------|
| **output**      | Object |         | Plugin output ($self->{output}).                                |
| **options**     | Object |         | Plugin options ($self->{option_results}) to get remote options. |
| sudo            | String |         | Use sudo command.                                               |
| **command**     | String |         | Command to execute.                                             |
| command_path    | String |         | Command path.                                                   |
| command_options | String |         | Command arguments.                                              |

**Example**

This is an example of how to use **execute** method.
We suppose ``--remote`` option is enabled:

```perl
my $stdout = centreon::plugins::misc::execute(output => $self->{output},
                                              options => $self->{option_results},
                                              sudo => 1,
                                              command => 'ls /home',
                                              command_path => '/bin/',
                                              command_options => '-l');
```
Output displays files in /home using ssh on a remote host.

#### 4.5 windows_execute

**Description**

Execute command on Windows.

**Parameters**

| Parameter       | Type   | Default | Description                          |
|-----------------|--------|---------|--------------------------------------|
| **output**      | Object |         | Plugin output ($self->{output}).     |
| **command**     | String |         | Command to execute.                  |
| command_path    | String |         | Command path.                        |
| command_options | String |         | Command arguments.                   |
| timeout         | Int    |         | Command timeout.                     |
| no_quit         | Int    |         | Don't quit even if an error occured. |

**Example**

This is an example of how to use **windows_execute** method.

```perl
my $stdout = centreon::plugins::misc::windows_execute(output => $self->{output},
                                                      timeout => 10,
                                                      command => 'ipconfig',
                                                      command_path => '',
                                                      command_options => '/all');
```
Output displays IP configuration on a Windows host.

#### 4.6 format_bytes

**Description**

Convert bytes to human readable unit.
Return value and unit.

**Parameters**

| Parameter | Type | Default | Description                        |
|-----------|------|---------|------------------------------------|
| value     | Int  |         | Performance data value to convert. |
| network   |      | 1024    | Unit to divide (1000 if defined).  |

**Example**

This example change bytes to human readable unit:

```perl

use centreon::plugins::misc qw(format_bytes);

my ($value, $unit) = format_bytes(value => 100000);

print $value.' '.$unit."\n";
```
Output displays :

```
  100 KB
```

#### 4.7 is_empty and is_not_empty

**Description**

Check if a value is empty (undefined or empty string) or not empty.

**Parameters**

| Parameter | Type   | Default | Description     |
|-----------|--------|---------|-----------------|
| **value** | String |         | Value to check. |

**Examples**

```perl
use centreon::plugins::misc qw(is_empty is_not_empty);

my $value = '';
if (is_empty($value)) {
    print "Value is empty\n";
}

my $name = 'John';
if (is_not_empty($name)) {
    print "Name is: $name\n";
}

# Can be used in conditional expressions
my $result = is_not_empty($data) ? 'has data' : 'no data';
```

#### 4.8 json_decode and json_encode

**Description**

Decode JSON string to Perl data structure and encode Perl data structure to JSON string.

**Parameters for json_decode**

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| **content** | String | | JSON string to decode. |
| booleans_as_strings | Int | 0 | Convert booleans to strings "true"/"false" instead of Perl booleans. |
| silence | Int | 0 | Don't print errors to STDERR. |
| no_exit | Int | 0 | Don't exit on error (requires output parameter). |
| output | Object | | Output object for error handling. |
| errstr | String | | Custom error message. |

**Parameters for json_encode**

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| **object** | Ref | | Perl data structure to encode. |
| prettify | Int | 0 | Pretty print the JSON output. |
| silence | Int | 0 | Don't print errors to STDERR. |
| no_exit | Int | 0 | Don't exit on error (requires output parameter). |
| output | Object | | Output object for error handling. |
| errstr | String | | Custom error message. |

**Examples**

```perl
use centreon::plugins::misc qw(json_decode json_encode);

# Decoding JSON
my $json_string = '{"name":"John","age":30,"city":"New York"}';
my $data = json_decode($json_string);

print $data->{name} . "\n";  # Output: John
print $data->{age} . "\n";   # Output: 30

# With error handling
my $data = json_decode($json_string, 
                      output => $self->{output},
                      errstr => 'Failed to parse API response');

# Encoding to JSON
my $perl_hash = {
    name => 'Alice',
    age => 25,
    skills => ['Perl', 'Python', 'Go']
};

my $json = json_encode($perl_hash);
print $json . "\n";

# Pretty printed JSON
my $pretty_json = json_encode($perl_hash, prettify => 1);
print $pretty_json . "\n";
```

#### 4.9 is_excluded

**Description**

Check if a string should be excluded based on include and exclude regular expression filters. Useful for filtering instance names, hostnames, etc.

**Parameters**

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| **string** | String | | String to check. |
| include_regexp | String/Array | | Include filter (regex or array of regexes). Include all if undefined. |
| exclude_regexp | String/Array | | Exclude filter (regex or array of regexes). |
| output | Object | | Output object for debug logging. |

**Return value**

Returns 1 if the string should be excluded, 0 if it should be included.

**Examples**

```perl
use centreon::plugins::misc qw(is_excluded);

# Simple exclude filter
my $interface = 'eth0';
if (is_excluded($interface, undef, 'lo')) {
    print "Interface $interface is excluded\n";
} else {
    print "Interface $interface is included\n";
}

# Include and exclude filters
my $disk = 'sda';
if (is_excluded($disk, ['sd.*', 'vd.*'], 'dm-.*')) {
    print "Disk is excluded\n";
} else {
    print "Disk is included\n";
}

# With output for debug logging
if (is_excluded($service, 'mysql.*', 'mysql-backup', output => $self->{output})) {
    # Will log debug message if excluded
}

# Using multiple filters
my @services = ('apache2', 'mysql', 'mongodb', 'postfix');
my $include = '.*';
my $exclude = ['mongodb', 'backup'];

foreach my $svc (@services) {
    unless (is_excluded($svc, $include, $exclude)) {
        print "Will monitor: $svc\n";
    }
}
```

#### 4.10 exprintf

**Description**

Replace placeholders in a string with values from a hash. Supports optional filters for formatting (storage size, network bandwidth, time duration, or sprintf format).

**Parameters**

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| **template** | String | | String with placeholders like `%{key}` or `%{key\|filter}`. |
| **datas** | Hash ref | | Hash containing the values for placeholders. |
| default | String | '' | Default value if placeholder key is not found. |

**Placeholder syntax**

- `%{key}` - Simple placeholder replacement
- `%{key|storage}` - Format as human-readable storage size (KB, MB, GB, etc.)
- `%{key|network}` - Format as human-readable network bandwidth
- `%{key|change_seconds}` - Convert seconds to human-readable time format (e.g., "1h 2m 30s")
- `%{key|%format}` - Use sprintf format (must start with %)

**Examples**

```perl
use centreon::plugins::misc qw(exprintf);

# Simple placeholder replacement
my $template = "Host %{hostname} has %{cpu_count} CPUs";
my $datas = { hostname => 'server1', cpu_count => 8 };
my $result = exprintf($template, $datas);
print $result . "\n";
# Output: Host server1 has 8 CPUs

# With default value
my $template = "User: %{user}, Group: %{group}";
my $datas = { user => 'alice' };
my $result = exprintf($template, $datas, 'unknown');
print $result . "\n";
# Output: User: alice, Group: unknown

# Format storage size
my $template = "Disk usage: %{usage_bytes|storage} of %{total_bytes|storage}";
my $datas = { usage_bytes => 10737418240, total_bytes => 107374182400 };
my $result = exprintf($template, $datas);
print $result . "\n";
# Output: Disk usage: 10.00 GB of 100.00 GB

# Format network bandwidth
my $template = "Interface speed: %{bandwidth|network}";
my $datas = { bandwidth => 1000000000 };
my $result = exprintf($template, $datas);
print $result . "\n";
# Output: Interface speed: 1000.00 Mb

# Format time duration
my $template = "Uptime: %{uptime_seconds|change_seconds}";
my $datas = { uptime_seconds => 3750 };
my $result = exprintf($template, $datas);
print $result . "\n";
# Output: Uptime: 1h 2m 30s

# Using sprintf format
my $template = "Temperature: %{temp|%.1f}°C";
my $datas = { temp => 45.67 };
my $result = exprintf($template, $datas);
print $result . "\n";
# Output: Temperature: 45.7°C

# With array values (automatically joined with comma)
my $template = "Services: %{services}";
my $datas = { services => ['apache', 'mysql', 'redis'] };
my $result = exprintf($template, $datas);
print $result . "\n";
# Output: Services: apache, mysql, redis
```

<div id='lib_statefile'/>

### 5.Statefile

This library provides a set of methods to use a cache file.
To use it, add the following line at the beginning of your **mode**:

```perl
use centreon::plugins::statefile;
```

#### 5.1 read

**Description**

Read cache file.

**Parameters**

| Parameter         | Type   | Default | Description                  |
|-------------------|--------|---------|------------------------------|
| **statefile**     | String |         | Name of the cache file.      |
| **statefile_dir** | String |         | Directory of the cache file. |
| memcached         | String |         | Memcached server to use.     |

**Example**

This is an example of how to use **read** method:

```perl
$self->{statefile_value} = centreon::plugins::statefile->new(%options);
$self->{statefile_value}->check_options(%options);
$self->{statefile_value}->read(statefile => 'my_cache_file',
                               statefile_dir => '/var/lib/centreon/centplugins'
                              );

use Data::Dumper;
print Dumper($self->{statefile_value});
```
Output displays cache file and its parameters.

#### 5.2 get

**Description**

Get data from cache file.

**Parameters**

| Parameter | Type            | Default | Description                                        |
|-----------|-----------------|---------|----------------------------------------------------|
| name      | String          |         | Get a value from cache file.                       |
| default   | Arbitrary data  |         | Value to return if the requested key is undefined. |

**Example**

This is an example of how to use **get** method:

```perl
$self->{statefile_value} = centreon::plugins::statefile->new(%options);
$self->{statefile_value}->check_options(%options);
$self->{statefile_value}->read(statefile => 'my_cache_file',
                               statefile_dir => '/var/lib/centreon/centplugins'
                              );

my $value = $self->{statefile_value}->get(name => 'property1');
print $value."\n";
my $value2 = $self->{statefile_value}->get(name => 'property2', 'default data');
print $value2."\n";
```
Output displays value for 'property1' and 'property2' of the cache file.

#### 5.3 write

**Description**

Write data to cache file.

**Parameters**

| Parameter | Type   | Default | Description                  |
|-----------|--------|---------|------------------------------|
| data      | String |         | Data to write in cache file. |

**Example**

This is an example of how to use **write** method:

```perl
$self->{statefile_value} = centreon::plugins::statefile->new(%options);
$self->{statefile_value}->check_options(%options);
$self->{statefile_value}->read(statefile => 'my_cache_file',
                               statefile_dir => '/var/lib/centreon/centplugins'
                              );

my $new_datas = {};
$new_datas->{last_timestamp} = time();
$self->{statefile_value}->write(data => $new_datas);
```
Then, you can read the result in '/var/lib/centreon/centplugins/my_cache_file', timestamp is written in it.

<div id='lib_http'/>

### 6. HTTP

This library provides a set of methodss to use HTTP protocol.
To use it, add the following line at the beginning of your **mode**:

```perl
use centreon::plugins::http;
```

Some options must be set in **plugin.pm**:

| Option       | Type   | Description                                             |
|--------------|--------|---------------------------------------------------------|
| **hostname** | String | IP Addr/FQDN of the webserver host.                     |
| **port**     | String | HTTP port.                                              |
| **proto**    | String | Used protocol ('http' or 'https').                      |
| credentials  |        | Use credentials.                                        |
| ntlm         |        | Use NTLM authentication (if ``--credentials`` is used). |
| username     | String | Username (if ``--credentials`` is used).                |
| password     | String | User password (if ``--credentials`` is used).           |
| proxyurl     | String | Proxy to use.                                           |
| url_path     | String | URL to connect (start to '/').                          |

#### 6.1 connect

**Description**

Test a connection to an HTTP url.
Return content of the webpage.

**Parameters**

This method use plugin options previously defined.

**Example**

This is an example of how to use **connect** method.

We suppose these options are defined :
* --hostname = 'google.com'
* --urlpath  = '/'
* --proto    = 'http'
* --port     = 80

```perl
$self->{http} = centreon::plugins::http->new(output => $self->{output}, options => $self->{options});
$self->{http}->set_options(%{$self->{option_results}});
my $webcontent = $self->{http}->request();
print $webcontent;
```
Output displays content of the webpage '\http://google.com/'.

<div id='lib_dbi'/>

### 7. DBI

This library allows you to connect to databases.
To use it, add the following line at the beginning of your **plugin.pm**:

```perl
use base qw(centreon::plugins::script_sql);
```

#### 7.1 connect

**Description**

Connect to databases.

**Parameters**

| Parameter | Type         | Default | Description                        |
|-----------|--------------|---------|------------------------------------|
| dontquit  | Int (0 or 1) | 0       | Don't quit even if errors occured. |

**Example**

This is an example of how to use **connect** method.

The format of the connection string can have the following forms:

```
    DriverName:database_name
    DriverName:database_name@hostname:port
    DriverName:database=database_name;host=hostname;port=port
```
In plugin.pm:

```perl
$self->{sqldefault}->{dbi} = ();
$self->{sqldefault}->{dbi} = { data_source => 'mysql:host=127.0.0.1;port=3306' };
```
In your mode:

```perl
$self->{sql} = $options{sql};
my ($exit, $msg_error) = $self->{sql}->connect(dontquit => 1);
```
Then, you are connected to the MySQL database.

#### 7.2 query

**Description**

Send query to database.

**Parameters**

| Parameter | Type   | Default | Description        |
|-----------|--------|---------|--------------------|
| query     | String |         | SQL query to send. |

**Example**

This is an example of how to use **query** method:

```perl
$self->{sql}->query(query => q{SHOW /*!50000 global */ STATUS LIKE 'Slow_queries'});
my ($name, $result) = $self->{sql}->fetchrow_array();

print 'Name : '.$name."\n";
print 'Value : '.$value."\n";
```
Output displays count of MySQL slow queries.

#### 7.3 fetchrow_array

**Description**

Return Array from sql query.

**Parameters**

None.

**Example**

This is an example of how to use **fetchrow_array** method:

```perl
$self->{sql}->query(query => q{SHOW /*!50000 global */ STATUS LIKE 'Uptime'});
my ($dummy, $result) = $self->{sql}->fetchrow_array();

print 'Uptime : '.$result."\n";
```
Output displays MySQL uptime.

#### 7.4 fetchall_arrayref

**Description**

Return Array from SQL query.

**Parameters**

None.

**Example**

This is an example of how to use **fetchrow_array** method:

```perl
$self->{sql}->query(query => q{
      SELECT SUM(DECODE(name, 'physical reads', value, 0)),
          SUM(DECODE(name, 'physical reads direct', value, 0)),
          SUM(DECODE(name, 'physical reads direct (lob)', value, 0)),
          SUM(DECODE(name, 'session logical reads', value, 0))
      FROM sys.v_$sysstat
});
my $result = $self->{sql}->fetchall_arrayref();

my $physical_reads = @$result[0]->[0];
my $physical_reads_direct = @$result[0]->[1];
my $physical_reads_direct_lob = @$result[0]->[2];
my $session_logical_reads = @$result[0]->[3];

print $physical_reads."\n";
```
Output displays physical reads on Oracle database.

#### 7.5 fetchrow_hashref

**Description**

Return Hash table from SQL query.

**Parameters**

None.

**Example**

This is an example of how to use **fetchrow_hashref** method:

```perl
$self->{sql}->query(query => q{
  SELECT datname FROM pg_database
});

while ((my $row = $self->{sql}->fetchrow_hashref())) {
  print $row->{datname}."\n";
}
```
Output displays Postgres databases.

<div id='model_class_usage'/>

### 8. Model Classes Usage

Replaced by the [counter template](../../perl/guide/counter-template.md) and [hardware template](../../perl/guide/hardware-template.md) guides.

[Table of content (1)](#table_of_contents)

<div id='sequence_diagram'/>

### 9. Sequence diagram

A sequence diagram has been designed to help understand the timeline of a plugin execution.
All the explanations are [here](sequence_diagram.md) and the full diagram is [here](sequence_diagram.mmd).

[Table of content (1)](#table_of_contents)
