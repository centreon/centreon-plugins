#
# Copyright 2026-Present Centreon (http://www.centreon.com/)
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
package apps::gitea::restapi::mode::cron;

use base qw(centreon::plugins::templates::counter);

use strict;
use warnings;
use centreon::plugins::constants qw(:values :counters);
use Time::Local qw(timegm);

sub set_counters {
    my ($self, %options) = @_;

    $self->{maps_counters_type} = [
        { name => 'tasks', type => COUNTER_TYPE_INSTANCE, prefix_output => "Cron task '%{name}' ",
          message_multiple => 'All cron tasks are ok', skipped_code => { NO_VALUE() => 1 } }
    ];

    $self->{maps_counters}->{tasks} = [
        { label => 'last-execution', nlabel => 'cron.lastexecution.seconds', set => {
                key_values => [ { name => 'last_execution' }, { name => 'name' } ],
                output_template => 'last execution: %{last_execution|change_seconds} ago',
                perfdatas => [
                    { template => '%d', unit => 's', min => 0, label_extra_instance => 1, instance_use => 'name' }
                ]
            }
        },
        { label => 'executions', nlabel => 'cron.executions.count', set => {
                key_values => [ { name => 'executions' }, { name => 'name' } ],
                output_template => 'executions: %s',
                perfdatas => [
                    { template => '%s', min => 0, label_extra_instance => 1, instance_use => 'name' }
                ]
            }
        }
    ];
}

sub new {
    my ($class, %options) = @_;
    my $self = $class->SUPER::new(package => __PACKAGE__, %options, force_new_perfdata => 1);
    bless $self, $class;

    $options{options}->add_options(arguments => {
        'filter-name:s' => { name => 'filter_name' }
    });

    return $self;
}

# RFC 3339 date to epoch. Gitea gives '0001-01-01T00:00:00Z' for a task never run: returns undef.
sub to_epoch {
    my ($date) = @_;

    return undef if (!defined($date) || $date !~ /^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)(?:\.\d+)?(Z|([+-])(\d\d):?(\d\d))$/);
    return undef if ($1 < 1970);
    my $epoch = timegm($6, $5, $4, $3, $2 - 1, $1);
    $epoch -= ($8 eq '-' ? -1 : 1) * ($9 * 3600 + $10 * 60) if ($7 ne 'Z');
    return $epoch;
}

sub manage_selection {
    my ($self, %options) = @_;

    # [{"name": "update_mirrors", "schedule": "@every 10m", "next": "2026-12-04T15:30:00Z",
    #   "prev": "2026-12-04T15:20:00Z", "exec_times": 120}]
    my $tasks = $options{custom}->request_api_paginate(endpoint => '/admin/cron');

    my $now = time();
    $self->{tasks} = {};
    foreach my $task (@$tasks) {
        if (defined($self->{option_results}->{filter_name}) && $self->{option_results}->{filter_name} ne '' &&
            $task->{name} !~ /$self->{option_results}->{filter_name}/) {
            $self->{output}->output_add(long_msg => "skipping cron task '" . $task->{name} . "': no matching filter.", debug => 1);
            next;
        }

        my $prev = to_epoch($task->{prev});
        $self->{tasks}->{ $task->{name} } = {
            name => $task->{name},
            last_execution => defined($prev) ? $now - $prev : undef,
            executions => $task->{exec_times}
        };
    }

    if (scalar(keys %{$self->{tasks}}) == 0) {
        $self->{output}->option_exit(short_msg => 'No cron task found (add --debug option to display returned content)');
    }
}

1;

__END__

=head1 MODE

Check Gitea cron tasks: time since the last execution and number of executions since
Gitea started. A task never run has no last execution value. Needs an administrator token.

=over 8

=item B<--filter-counters>

Only display some counters (regexp can be used).
Example: --filter-counters='^last-execution$'

=item B<--filter-name>

Filter cron tasks by name (regexp can be used).
Example: --filter-name='update_mirrors'

=item B<--warning-last-execution>

Threshold in seconds.

=item B<--critical-last-execution>

Threshold in seconds.

=item B<--warning-executions>

Threshold.

=item B<--critical-executions>

Threshold.

=back

=cut
