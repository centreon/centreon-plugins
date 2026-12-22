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

package apps::monitoring::scom::restapi::mode::alerts;

use base qw(centreon::plugins::templates::counter);

use strict;
use warnings;
use centreon::plugins::statefile;
use centreon::plugins::templates::catalog_functions qw(catalog_status_threshold_ng);
use centreon::plugins::constants qw/:counters :values/;
use centreon::plugins::constants qw(:counters :values);
use centreon::plugins::misc qw(is_empty is_not_empty is_excluded);

sub custom_status_output {
    my ($self, %options) = @_;
    
    return sprintf(
        'alert [severity: %s] [host: %s] [name: %s] %s',
        $self->{result_values}->{severity},
        $self->{result_values}->{host},
        $self->{result_values}->{name},
        $self->{result_values}->{timeraised}
    );
}

sub prefix_global_output {
    my ($self, %options) = @_;
    
    return 'Resolution state ';
}

sub set_counters {
    my ($self, %options) = @_;

    $self->{maps_counters_type} = [
        { name => 'global', type => COUNTER_TYPE_GLOBAL, cb_prefix_output => 'prefix_global_output' },
        { name => 'alarms', type => COUNTER_TYPE_GROUP, message_multiple => '0 problem(s) detected', display_counter_problem => { nlabel => 'alerts.problems.current.count', min => 0 },
          group => [ { name => 'alarm' } ] 
        }
    ];

    $self->{maps_counters}->{global} = [];
    foreach ('new', 'closed', 'resolved', 'scheduled', 'awaiting_evidence', 'assigned_to_engineering', 'acknowledge') {
        my $label = $_;
        $label =~ s/_/-/g;
        push @{$self->{maps_counters}->{global}}, {
            label => $label, nlabel => 'alerts.resolution.' . $_ . '.count', display_ok => 0, set => {
                key_values => [ { name => $_ } ],
                output_template => $_ . ': %s',
                perfdatas => [
                    { value => $_ , template => '%s', min => 0 }
                ]
            }
        };
    }

    $self->{maps_counters}->{alarm} = [
        {
            label => 'status',
            type => COUNTER_KIND_TEXT,
            warning_default => '%{severity} =~ /warning/i',
            critical_default => '%{severity} =~ /critical/i',
            set => {
                key_values => [
                    { name => 'host' }, { name => 'name' },
                    { name => 'severity' }, { name => 'timeraised' }
                ],
                closure_custom_output => $self->can('custom_status_output'),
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
        'include-host:s'             => { name => 'include_host', default => '' },
        'exclude-host:s'             => { name => 'exclude_host', default => '' },
        'include-severity:s'         => { name => 'include_severity', default => '' },
        'exclude-severity:s'         => { name => 'exclude_severity', default => '' },
        'include-resolution-state:s' => { name => 'include_resolution_state', default => '' },
        'exclude-resolution-state:s' => { name => 'exclude_resolution_state', default => '' },
        'filter-host:s'              => { name => 'filter_host' }, # legacy
        'memory'                     => { name => 'memory' }
    });

    $self->{statefile_cache} = centreon::plugins::statefile->new(%options);
    return $self;
}

sub check_options {
    my ($self, %options) = @_;
    $self->SUPER::check_options(%options);

    if (defined($self->{option_results}->{memory})) {
        $self->{statefile_cache}->check_options(%options);
    }

    # Compatibility: --filter-host
    $self->{option_results}->{include_host} = $self->{option_results}->{filter_host}
        if (is_empty($self->{option_results}->{include_host}) && is_not_empty($self->{option_results}->{filter_host}));
}

sub manage_selection {
    my ($self, %options) = @_;

    $self->{global} = {
        'new' => 0, 'closed' => 0, 'resolved' => 0, 'scheduled' => 0, 'awaiting_evidence' => 0, 'assigned_to_engineering' => 0, 'acknowledge' => 0
    };
    $self->{alarms}->{global} = { alarm => {} };
    my $results = $options{custom}->get_alerts();

    my $alerts_mem;
    if (defined($self->{option_results}->{memory})) {
        $self->{statefile_cache}->read(statefile => 'cache_scom_' . $options{custom}->get_hostname()  . '_' . $options{custom}->get_port(). '_' . $self->{mode});
        $alerts_mem = $self->{statefile_cache}->get(name => 'alerts');
    }

    foreach my $alert_id (keys %$results) {
        if (defined($self->{option_results}->{memory})) {
            if (defined($alerts_mem) && defined($alerts_mem->{$alert_id})) {
                $alerts_mem->{$alert_id} = 1;
                next;
            }
            $alerts_mem->{$alert_id} = 1;
        }

        next if (is_excluded($results->{$alert_id}->{host}, $self->{option_results}->{include_host}, $self->{option_results}->{exclude_host}, output => $self->{output}));
        next if (is_excluded($results->{$alert_id}->{resolutionstate}, $self->{option_results}->{include_resolution_state}, $self->{option_results}->{exclude_resolution_state}, output => $self->{output}));
        next if (is_excluded($results->{$alert_id}->{severity}, $self->{option_results}->{include_severity}, $self->{option_results}->{exclude_severity}, output => $self->{output}));

        $self->{global}->{ $results->{$alert_id}->{resolutionstate} }++;
        $self->{alarms}->{global}->{alarm}->{$alert_id} = { %{$results->{$alert_id}} };
    }

    if (defined($alerts_mem)) {
        foreach (keys %$alerts_mem) {
            if (!defined($results->{$_})) {
                delete $alerts_mem->{$_};
            }
        }
    }
    
    if (defined($self->{option_results}->{memory})) {
        $self->{statefile_cache}->write(data => { alerts => $alerts_mem });
    }
}
        
1;

__END__

=head1 MODE

Check alerts.

=over 8

=item B<--include-host>

Filter alerts to include according to their hosts (can be a regexp).

=item B<--exclude-host>

Filter alerts to exclude according to their hosts (can be a regexp).

=item B<--filter-host>

DEPRECATED: use C<--include-host> instead.

=item B<--include-severity>

Filter alerts to include according to their severity (can be a regexp).

=item B<--exclude-severity>

Filter alerts to exclude according to their severity (can be a regexp).

=item B<--include-resolution-state>

Filter alerts to include according to their resolution state (can be a regexp).

=item B<--exclude-resolution-state>

Filter alerts to exclude according to their resolution state (can be a regexp).

=item B<--warning-status>

Define the conditions to match for the status to be WARNING (default: '%{severity} =~ /warning/i')
You can use the following variables: %{severity}, %{host}, %{name}, %{timeraised}

=item B<--critical-status>

Define the conditions to match for the status to be CRITICAL (default: '%{severity} =~ /critical/i').
You can use the following variables: %{severity}, %{host}, %{name}, %{timeraised}

=item B<--warning-*> B<--critical-*>

Thresholds.
Can be: 'new', 'closed', 'resolved', 'scheduled', 'awaiting-evidence', 'assigned-to-engineering', 'acknowledge'.

=item B<--memory>

Only check new alarms.

=back

=cut
