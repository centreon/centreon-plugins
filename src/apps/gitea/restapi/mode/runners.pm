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
package apps::gitea::restapi::mode::runners;

use base qw(centreon::plugins::templates::counter);

use strict;
use warnings;
use centreon::plugins::templates::catalog_functions qw(catalog_status_threshold_ng);
use centreon::plugins::constants qw(:values :counters);

sub set_counters {
    my ($self, %options) = @_;

    $self->{maps_counters_type} = [
        { name => 'global', type => COUNTER_TYPE_GLOBAL, prefix_output => 'Runners ' },
        { name => 'runners', type => COUNTER_TYPE_INSTANCE, prefix_output => "Runner '%{name}' ",
          message_multiple => 'All runners are ok', skipped_code => { NO_VALUE() => 1 } }
    ];

    # default thresholds: CRITICAL when no runner is online
    my %defaults = (online => { critical => '1:' });
    $self->{maps_counters}->{global} = [];
    foreach my $type (('total', 'online', 'offline', 'busy', 'disabled')) {
        push @{$self->{maps_counters}->{global}}, {
            label => 'runners-' . $type, nlabel => 'runners.' . $type . '.count',
            warning_default => $defaults{$type}->{warning},
            critical_default => $defaults{$type}->{critical},
            set => {
                key_values => [ { name => $type } ],
                output_template => $type . ': %s',
                perfdatas => [
                    { template => '%s', min => 0 }
                ]
            }
        };
    }

    $self->{maps_counters}->{runners} = [
        {
            label => 'status',
            type => COUNTER_KIND_TEXT,
            critical_default => '%{status} =~ /offline/i and %{disabled} eq "no"',
            set => {
                key_values => [
                    { name => 'status' }, { name => 'name' }, { name => 'id' }, { name => 'busy' },
                    { name => 'disabled' }, { name => 'ephemeral' }, { name => 'labels' }
                ],
                output_template => 'status: %s',
                closure_custom_perfdata => sub { return 0; },
                closure_custom_threshold_check => \&catalog_status_threshold_ng
            }
        }
    ];
}

sub new {
    my ($class, %options) = @_;
    my $self = $class->SUPER::new(package => __PACKAGE__, %options, force_new_perfdata => 1);
    bless $self, $class;

    $options{options}->add_options(arguments => {
        'filter-id:s'    => { name => 'filter_id' },
        'filter-name:s'  => { name => 'filter_name' },
        'filter-label:s' => { name => 'filter_label' }
    });

    return $self;
}

sub manage_selection {
    my ($self, %options) = @_;

    # {"runners": [{"id": 1, "name": "runner-01", "status": "online", "busy": false, "disabled": false,
    #   "ephemeral": false, "labels": [{"id": 1, "name": "ubuntu-latest", "type": "custom"}]}], "total_count": 1}
    my $result = $options{custom}->request_api(endpoint => '/admin/actions/runners');

    $self->{global} = { total => 0, online => 0, offline => 0, busy => 0, disabled => 0 };
    $self->{runners} = {};
    foreach my $runner (@{$result->{runners} // []}) {
        my $labels = join(',', map { $_->{name} } @{$runner->{labels} // []});
        my $skip;
        foreach my $filter (['filter_id', $runner->{id}], ['filter_name', $runner->{name}], ['filter_label', $labels]) {
            my $regexp = $self->{option_results}->{ $filter->[0] };
            $skip = 1 if (defined($regexp) && $regexp ne '' && $filter->[1] !~ /$regexp/);
        }
        if ($skip) {
            $self->{output}->output_add(long_msg => "skipping runner '" . $runner->{name} . "': no matching filter.", debug => 1);
            next;
        }

        my $status = $runner->{status} // 'unknown';
        $self->{runners}->{ $runner->{id} } = {
            id => $runner->{id},
            name => $runner->{name},
            status => $status,
            busy => $runner->{busy} ? 'yes' : 'no',
            disabled => $runner->{disabled} ? 'yes' : 'no',
            ephemeral => $runner->{ephemeral} ? 'yes' : 'no',
            labels => $labels
        };

        $self->{global}->{total}++;
        $self->{global}->{ $status =~ /offline/i ? 'offline' : 'online' }++;
        $self->{global}->{busy}++ if ($runner->{busy});
        $self->{global}->{disabled}++ if ($runner->{disabled});
    }

    if ($self->{global}->{total} == 0) {
        $self->{output}->option_exit(short_msg => 'No runner found (add --debug option to display returned content)');
    }
}

1;

__END__

=head1 MODE

Check Gitea Actions runners: number of runners by state and status of each runner.
Needs an administrator token. Use --filter-id or --filter-name to check one runner
(see the list-runners mode for the service discovery).

=over 8

=item B<--filter-counters>

Only display some counters (regexp can be used).
Example: --filter-counters='^status$'

=item B<--filter-id>

Filter runners by id (regexp can be used).
Example: --filter-id='^12$'

=item B<--filter-name>

Filter runners by name (regexp can be used).

=item B<--filter-label>

Filter runners by labels, joined with commas (regexp can be used).
Example: --filter-label='ubuntu-latest'

=item B<--unknown-status>

Define the conditions to match for the status to be UNKNOWN.
You can use the following variables: %{status}, %{name}, %{id}, %{busy}, %{disabled}, %{ephemeral}, %{labels}

=item B<--warning-status>

Define the conditions to match for the status to be WARNING.
You can use the following variables: %{status}, %{name}, %{id}, %{busy}, %{disabled}, %{ephemeral}, %{labels}

=item B<--critical-status>

Define the conditions to match for the status to be CRITICAL (default: '%{status} =~ /offline/i and %{disabled} eq "no"').
You can use the following variables: %{status}, %{name}, %{id}, %{busy}, %{disabled}, %{ephemeral}, %{labels}

=item B<--warning-runners-total>

Threshold.

=item B<--critical-runners-total>

Threshold.

=item B<--warning-runners-online>

Threshold.

=item B<--critical-runners-online>

Threshold (default: '1:', CRITICAL when no runner is online).

=item B<--warning-runners-offline>

Threshold.

=item B<--critical-runners-offline>

Threshold.

=item B<--warning-runners-busy>

Threshold.

=item B<--critical-runners-busy>

Threshold.

=item B<--warning-runners-disabled>

Threshold.

=item B<--critical-runners-disabled>

Threshold.

=back

=cut
