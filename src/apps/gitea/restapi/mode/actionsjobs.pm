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
package apps::gitea::restapi::mode::actionsjobs;

use base qw(centreon::plugins::templates::counter);

use strict;
use warnings;
use centreon::plugins::constants qw(:values :counters);

# counter => value of the status filter of the API (GitHub names: 'running' is refused)
my %statuses = (waiting => 'waiting', running => 'in_progress');
my @statuses = ('waiting', 'running');
# default thresholds: a growing queue means runners are missing
my %defaults = (waiting => { warning => 5, critical => 20 });

sub set_counters {
    my ($self, %options) = @_;

    $self->{maps_counters_type} = [
        { name => 'global', type => COUNTER_TYPE_GLOBAL, prefix_output => 'Actions jobs ' }
    ];

    $self->{maps_counters}->{global} = [];
    foreach my $status (@statuses) {
        push @{$self->{maps_counters}->{global}}, {
            label => 'jobs-' . $status, nlabel => 'actions.jobs.' . $status . '.count',
            warning_default => $defaults{$status}->{warning},
            critical_default => $defaults{$status}->{critical},
            set => {
                key_values => [ { name => $status } ],
                output_template => $status . ': %s',
                perfdatas => [
                    { template => '%s', min => 0 }
                ]
            }
        };
    }
}

sub new {
    my ($class, %options) = @_;
    my $self = $class->SUPER::new(package => __PACKAGE__, %options, force_new_perfdata => 1);
    bless $self, $class;

    $options{options}->add_options(arguments => {});

    return $self;
}

sub manage_selection {
    my ($self, %options) = @_;

    # One request per status, only total_count is read:
    # {"jobs": [{"id": 42, "name": "build", "status": "queued", ...}], "total_count": 3}
    $self->{global} = {};
    foreach my $status (@statuses) {
        my $result = $options{custom}->request_api(
            endpoint => '/admin/actions/jobs',
            get_param => [ 'status=' . $statuses{$status}, 'limit=1' ]
        );
        $self->{global}->{$status} = $result->{total_count} // scalar(@{$result->{jobs} // []});
    }
}

1;

__END__

=head1 MODE

Check Gitea Actions jobs of the whole instance: number of jobs waiting for a runner
and number of running jobs. Needs an administrator token.

=over 8

=item B<--filter-counters>

Only display some counters (regexp can be used).
Example: --filter-counters='^jobs-waiting$'

=item B<--warning-jobs-waiting>

Threshold (default: 5, WARNING above 5 waiting jobs).

=item B<--critical-jobs-waiting>

Threshold (default: 20, CRITICAL above 20 waiting jobs).

=item B<--warning-jobs-running>

Threshold.

=item B<--critical-jobs-running>

Threshold.

=back

=cut
