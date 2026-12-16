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
package apps::gitea::restapi::mode::health;

use base qw(centreon::plugins::templates::counter);

use strict;
use warnings;
use centreon::plugins::templates::catalog_functions qw(catalog_status_threshold_ng);
use centreon::plugins::constants qw(:values :counters);

sub set_counters {
    my ($self, %options) = @_;

    $self->{maps_counters_type} = [
        { name => 'global', type => COUNTER_TYPE_GLOBAL },
        { name => 'checks', type => COUNTER_TYPE_INSTANCE, prefix_output => "Check '%{name}' ",
          message_multiple => 'All checks are ok', skipped_code => { NO_VALUE() => 1 } }
    ];

    $self->{maps_counters}->{global} = [
        {
            label => 'status',
            type => COUNTER_KIND_TEXT,
            warning_default => '%{status} =~ /warn/i',
            critical_default => '%{status} =~ /fail/i',
            set => {
                key_values => [ { name => 'status' }, { name => 'description' } ],
                output_template => 'Health status: %s',
                closure_custom_perfdata => sub { return 0; },
                closure_custom_threshold_check => \&catalog_status_threshold_ng
            }
        }
    ];

    $self->{maps_counters}->{checks} = [
        {
            label => 'check-status',
            type => COUNTER_KIND_TEXT,
            warning_default => '%{status} =~ /warn/i',
            critical_default => '%{status} =~ /fail/i',
            set => {
                key_values => [ { name => 'status' }, { name => 'name' }, { name => 'output' } ],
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
        'filter-name:s' => { name => 'filter_name' }
    });

    return $self;
}

sub manage_selection {
    my ($self, %options) = @_;

    # Gitea answers HTTP 503 when the status is 'fail', with the same body:
    # {"status": "pass", "description": "Gitea: Git with a cup of tea",
    #  "checks": {"cache:ping": [{"status": "pass", "time": "..."}],
    #             "database:ping": [{"status": "fail", "time": "...", "output": "..."}]}}
    my $result = $options{custom}->request_api(
        url_path => $options{custom}->get_healthz_path(),
        accept_codes => [200, 503]
    );

    $self->{global} = {
        status => $result->{status} // 'unknown',
        description => $result->{description} // ''
    };

    $self->{checks} = {};
    foreach my $name (sort keys %{$result->{checks} // {}}) {
        if (defined($self->{option_results}->{filter_name}) && $self->{option_results}->{filter_name} ne '' &&
            $name !~ /$self->{option_results}->{filter_name}/) {
            $self->{output}->output_add(long_msg => "skipping '" . $name . "': no matching filter.", debug => 1);
            next;
        }

        foreach my $entry (@{$result->{checks}->{$name}}) {
            my $instance = $name . (defined($entry->{componentID}) ? ':' . $entry->{componentID} : '');
            $self->{checks}->{$instance} = {
                name => $instance,
                status => $entry->{status} // 'unknown',
                output => $entry->{output} // ''
            };
        }
    }
}

1;

__END__

=head1 MODE

Check the Gitea health endpoint (/api/healthz): global status and status of each check
(database, cache...). No authentication is needed.

=over 8

=item B<--filter-counters>

Only display some counters (regexp can be used).
Example: --filter-counters='^status$'

=item B<--filter-name>

Filter checks by name (regexp can be used).
Example: --filter-name='database'

=item B<--unknown-status>

Define the conditions to match for the global status to be UNKNOWN.
You can use the following variables: %{status}, %{description}

=item B<--warning-status>

Define the conditions to match for the global status to be WARNING (default: '%{status} =~ /warn/i').
You can use the following variables: %{status}, %{description}

=item B<--critical-status>

Define the conditions to match for the global status to be CRITICAL (default: '%{status} =~ /fail/i').
You can use the following variables: %{status}, %{description}

=item B<--unknown-check-status>

Define the conditions to match for a check status to be UNKNOWN.
You can use the following variables: %{status}, %{name}, %{output}

=item B<--warning-check-status>

Define the conditions to match for a check status to be WARNING (default: '%{status} =~ /warn/i').
You can use the following variables: %{status}, %{name}, %{output}

=item B<--critical-check-status>

Define the conditions to match for a check status to be CRITICAL (default: '%{status} =~ /fail/i').
You can use the following variables: %{status}, %{name}, %{output}

=back

=cut
