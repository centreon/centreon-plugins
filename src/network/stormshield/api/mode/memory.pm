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

package network::stormshield::api::mode::memory;

use base qw(centreon::plugins::templates::counter);

use strict;
use warnings;
use centreon::plugins::constants qw(:counters :values);

sub set_counters {
    my ($self, %options) = @_;
    
    $self->{maps_counters_type} = [
        { name => 'global', type => COUNTER_TYPE_GLOBAL, prefix_output => 'Memory usage ', skipped_code => { NO_VALUE() => 1 } }
    ];
    
    $self->{maps_counters}->{global} = [
        { label => 'host', nlabel => 'memory.protected_host.percentage', set => {
                key_values => [ { name => 'host' } ],
                output_template => 'protected host: %.2f %%',
                perfdatas => [
                    { template => '%.2f', min => 0, max => 100, unit => '%' }
                ]
            }
        },
        { label => 'frag', nlabel => 'memory.fragmented.percentage', set => {
                key_values => [ { name => 'frag' } ],
                output_template => 'fragmented: %.2f %%',
                perfdatas => [
                    { template => '%.2f', min => 0, max => 100, unit => '%' }
                ]
            }
        },
        { label => 'conn', nlabel => 'memory.connections.percentage', set => {
                key_values => [ { name => 'conn' } ],
                output_template => 'connections: %.2f %%',
                perfdatas => [
                    { template => '%.2f', min => 0, max => 100, unit => '%' }
                ]
            }
        },
        { label => 'icmp', nlabel => 'memory.icmp.percentage', set => {
                key_values => [ { name => 'icmp' } ],
                output_template => 'icmp: %.2f %%',
                perfdatas => [
                    { template => '%.2f', min => 0, max => 100, unit => '%' }
                ]
            }
        },
        { label => 'dtrack', nlabel => 'memory.data_tracking.percentage', set => {
                key_values => [ { name => 'dtrack' } ],
                output_template => 'data tracking: %.2f %%',
                perfdatas => [
                    { template => '%.2f', min => 0, max => 100, unit => '%' }
                ]
            }
        },
        { label => 'dyn', nlabel => 'memory.dynamic.percentage', set => {
                key_values => [ { name => 'dyn' } ],
                output_template => 'dynamic: %.2f %%',
                perfdatas => [
                    { template => '%.2f', min => 0, max => 100, unit => '%' }
                ]
            }
        },
        { label => 'etherstate', nlabel => 'memory.ether_state.percentage', set => {
                key_values => [ { name => 'ether_state' } ],
                output_template => 'ether state: %.2f %%',
                perfdatas => [
                    { template => '%.2f', min => 0, max => 100, unit => '%' }
                ]
            }
        },
        { label => 'socket', nlabel => 'memory.socket.percentage', set => {
                key_values => [ { name => 'socket' } ],
                output_template => 'socket: %.2f %%',
                perfdatas => [
                    { template => '%.2f', min => 0, max => 100, unit => '%' }
                ]
            }
        }
    ];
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

    my $system = $options{custom}->request(command => 'monitor system');

    my $fields = {
        6 => [ 'host', 'frag', 'icmp', 'conn', 'dtrack', 'dyn' ],
        7 => [ 'host', 'frag', 'icmp', 'conn', 'ether_state', 'dtrack', 'dyn' ],
        8 => [ 'host', 'frag', 'icmp', 'conn', 'ether_state', 'dtrack', 'dyn', 'socket' ]
    };

    my @values = split(/,/, $system->{STAT_Result}->{mem} // '');
    $self->{output}->option_exit(short_msg => 'Unexpected memory format: ' . scalar(@values) . ' values')
        if (!defined($fields->{scalar(@values)}));

    $self->{global} = {};
    for (my $i = 0; $i < scalar(@values); $i++) {
        $self->{global}->{ $fields->{scalar(@values)}->[$i] } = $values[$i];
    }
}

1;

__END__

=head1 MODE

Check memory.

=over 8

=item B<--warning-host>

Threshold.

=item B<--warning-frag>

Threshold.

=item B<--warning-conn>

Threshold.

=item B<--warning-icmp>

Threshold.

=item B<--warning-dtrack>

Threshold.

=item B<--warning-dyn>

Threshold.

=item B<--warning-etherstate>

Threshold.

=item B<--warning-socket>

Threshold.

=item B<--critical-host>

Threshold.

=item B<--critical-frag>

Threshold.

=item B<--critical-conn>

Threshold.

=item B<--critical-icmp>

Threshold.

=item B<--critical-dtrack>

Threshold.

=item B<--critical-dyn>

Threshold.

=item B<--critical-etherstate>

Threshold.

=item B<--critical-socket>

Threshold.

=back

=cut
