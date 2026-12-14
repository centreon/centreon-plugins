#
# Copyright 2026-Present Centreon (http://www.centreon.com/)
#
# Centreon is a full-fledged industry-strength solution that meets
# the needs in IT infrastructure and application monitoring for
# service performance.
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
#

my $replica_84 = sub {
    my (%options) = @_;

    return {
        version => '8.4.13',
        queries => {
            'SHOW REPLICA STATUS' => [
                {
                    Replica_IO_Running    => $options{io_running} // 'Yes',
                    Replica_SQL_Running   => 'Yes',
                    Seconds_Behind_Source => $options{lag},
                    Source_Log_File       => 'bin.000003',
                    Read_Source_Log_Pos   => $options{position} // 804,
                    Last_IO_Error         => $options{io_error} // '',
                    Last_Error            => ''
                }
            ],
            'SHOW FULL PROCESSLIST' => [
                { Id => 10, User => 'system user', Command => 'Connect', State => $options{io_state} // 'Waiting for source to send event' },
                { Id => 11, User => 'system user', Command => 'Query', State => $options{sql_state} // 'Replica has read all relay log; waiting for more updates' },
                { Id => 12, User => 'system user', Command => 'Query', State => 'Waiting for an event from Coordinator' },
                { Id => 20, User => 'centreon', Command => 'Query', State => 'init' }
            ]
        }
    };
};

my $replica_8021 = sub {
    my (%options) = @_;

    return {
        version => '8.0.21',
        queries => {
            'SHOW SLAVE STATUS' => [
                {
                    Slave_IO_Running      => $options{io_running} // 'Yes',
                    Slave_SQL_Running     => 'Yes',
                    Seconds_Behind_Master => $options{lag},
                    Master_Log_File       => 'bin.000003',
                    Read_Master_Log_Pos   => 803,
                    Last_IO_Error         => $options{io_error} // '',
                    Last_Error            => ''
                }
            ],
            'SHOW FULL PROCESSLIST' => [
                { Id => 10, User => 'system user', Command => 'Connect', State => $options{io_state} // 'Waiting for master to send event' },
                { Id => 11, User => 'system user', Command => 'Query', State => 'Slave has read all relay log; waiting for more updates' },
                { Id => 20, User => 'centreon', Command => 'Query', State => 'init' }
            ]
        }
    };
};

my $io_error = 'Error connecting to source \'repl@mysql84-src:3306\'. This was attempt 1/10, with a delay of 60 seconds between attempts. Message: Access denied for user \'repl\'@\'10.0.0.3\' (using password: YES)';

{
    'mysql84-src' => {
        version => '8.4.13',
        queries => {
            'SHOW REPLICA STATUS'    => [],
            'SHOW BINARY LOG STATUS' => [ { File => 'bin.000003', Position => 804 } ]
        }
    },
    'mysql84-rep'            => $replica_84->(lag => 0),
    'mysql84-rep-lag'        => $replica_84->(lag => 120),
    'mysql84-rep-inprogress' => $replica_84->(lag => 0, position => 512),
    'mysql84-rep-broken'     => $replica_84->(
        io_running => 'Connecting',
        io_state   => 'Connecting to source',
        io_error   => $io_error
    ),

    'mysql80-src' => {
        version => '8.0.46',
        queries => {
            'SHOW REPLICA STATUS' => [],
            'SHOW MASTER STATUS'  => [ { File => 'bin.000003', Position => 803 } ]
        }
    },
    'mysql80-rep' => {
        version => '8.0.46',
        queries => {
            'SHOW REPLICA STATUS' => [
                {
                    Replica_IO_Running    => 'Yes',
                    Replica_SQL_Running   => 'Yes',
                    Seconds_Behind_Source => 0,
                    Source_Log_File       => 'bin.000003',
                    Read_Source_Log_Pos   => 803,
                    Last_IO_Error         => '',
                    Last_Error            => ''
                }
            ],
            'SHOW FULL PROCESSLIST' => [
                { Id => 10, User => 'system user', Command => 'Connect', State => 'Waiting for source to send event' },
                { Id => 11, User => 'system user', Command => 'Query', State => 'Replica has read all relay log; waiting for more updates' }
            ]
        }
    },

    'mysql8021-src' => {
        version => '8.0.21',
        queries => {
            'SHOW SLAVE STATUS'  => [],
            'SHOW MASTER STATUS' => [ { File => 'bin.000003', Position => 803 } ]
        }
    },
    'mysql8021-rep'        => $replica_8021->(lag => 0),
    'mysql8021-rep-broken' => $replica_8021->(
        io_running => 'Connecting',
        io_state   => 'Connecting to master',
        io_error   => 'error connecting to master \'repl@mysql8021-src:3306\' - retry-time: 60 retries: 1'
    ),

    'mariadb-src' => {
        version => '10.11.17-MariaDB-ubu2204-log',
        queries => {
            'SHOW ALL SLAVES STATUS' => [],
            'SHOW MASTER STATUS'     => [ { File => 'bin.000002', Position => 766 } ]
        }
    },
    'mariadb-rep' => {
        version => '10.11.17-MariaDB-ubu2204-log',
        queries => {
            'SHOW ALL SLAVES STATUS' => [
                {
                    Slave_IO_Running      => 'Yes',
                    Slave_SQL_Running     => 'Yes',
                    Seconds_Behind_Master => 0,
                    Master_Log_File       => 'bin.000002',
                    Read_Master_Log_Pos   => 766,
                    Last_IO_Error         => '',
                    Last_Error            => ''
                }
            ],
            'SHOW FULL PROCESSLIST' => [
                { Id => 10, User => 'system user', Command => 'Slave_IO', State => 'Waiting for master to send event' },
                { Id => 11, User => 'system user', Command => 'Slave_SQL', State => 'Slave has read all relay log; waiting for more updates' }
            ]
        }
    }
};
