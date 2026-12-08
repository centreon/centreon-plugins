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

package cloud::azure::network::publicip::mode::traffic;

use base qw(cloud::azure::custom::mode);

use strict;
use warnings;
use centreon::plugins::misc qw/is_excluded/;

sub get_metrics_mapping {
    my ($self, %options) = @_;

    my $metrics_mapping = {
        'bytecount' => {
            'output' => 'Bytes',
            'label'  => 'byte-count',
            'nlabel' => 'publicip.traffic.bytes',
            'unit'   => 'B',
            'min'    => '0'
        },
        'packetcount' => {
            'output' => 'Packets',
            'label'  => 'packet-count',
            'nlabel' => 'publicip.traffic.packets.count',
            'unit'   => '',
            'min'    => '0'
        },
        'syncount' => {
            'output' => 'SYN packets',
            'label'  => 'syn-count',
            'nlabel' => 'publicip.traffic.syn.packets.count',
            'unit'   => '',
            'min'    => '0'
        }
    };

    return $metrics_mapping;
}

sub new {
    my ($class, %options) = @_;
    my $self = $class->SUPER::new(package => __PACKAGE__, %options, force_new_perfdata => 1);
    bless $self, $class;

    $options{options}->add_options(arguments => {
        'include-metric:s' => { name => 'include_metric', default => '' },
        'exclude-metric:s' => { name => 'exclude_metric', default => '' },
        'resource:s'       => { name => 'resource', default => '' },
        'resource-group:s' => { name => 'resource_group', default => '' }
    });

    return $self;
}

sub check_options {
    my ($self, %options) = @_;
    $self->SUPER::check_options(%options);

    $self->{output}->option_exit(short_msg => 'Need to specify either --resource <name> with --resource-group option or --resource <id>.')
        if $self->{option_results}->{resource} eq '';

    my $resource = $self->{option_results}->{resource};
    my $resource_group = $self->{option_results}->{resource_group};
    if ($resource =~ /^\/subscriptions\/.*\/resourceGroups\/(.*)\/providers\/Microsoft\.Network\/publicIPAddresses\/(.*)$/) {
        $resource_group = $1;
        $resource = $2;
    }

    $self->{az_resource} = $resource;
    $self->{az_resource_group} = $resource_group;
    $self->{az_resource_type} = 'publicIPAddresses';
    $self->{az_resource_namespace} = 'Microsoft.Network';
    $self->{az_timeframe} = $self->{option_results}->{timeframe} // 900;
    $self->{az_interval} = $self->{option_results}->{interval} // 'PT5M';
    $self->{az_aggregations} = ['Total'];
    if (defined($self->{option_results}->{aggregation})) {
        $self->{az_aggregations} = [ map { ucfirst(lc($_)) } grep { $_ ne '' } @{$self->{option_results}->{aggregation}} ];
    }

    foreach my $metric (sort keys %{$self->{metrics_mapping}}) {
        next if is_excluded(
            $metric,
            $self->{option_results}->{include_metric},
            $self->{option_results}->{exclude_metric},
            output => $self->{output}
        );

        push @{$self->{az_metrics}}, $metric;
    }

    $self->{output}->option_exit(short_msg => 'No metric left after applying --include-metric and --exclude-metric.')
        unless $self->{az_metrics};
}

1;

__END__

=head1 MODE

Check Azure Public IP traffic metrics (bytes, packets and SYN packets).
These metrics are available for every public IP address, with or without the Azure C<DDoS Network Protection> plan.

Example:

Using resource name:

perl centreon_plugins.pl --plugin=cloud::azure::network::publicip::plugin --mode=traffic --custommode=api
--resource=<publicip_id> --resource-group=<resourcegroup_id>
--warning-syn-count='10000' --critical-syn-count='50000'

Using resource ID:

perl centreon_plugins.pl --plugin=cloud::azure::network::publicip::plugin --mode=traffic --custommode=api
--resource='/subscriptions/<subscription_id>/resourceGroups/<resourcegroup_id>/providers/Microsoft.Network/publicIPAddresses/<publicip_id>'
--warning-syn-count='10000' --critical-syn-count='50000'

Only the traffic of one port:

perl centreon_plugins.pl --plugin=cloud::azure::network::publicip::plugin --mode=traffic --custommode=api
--resource=<publicip_id> --resource-group=<resourcegroup_id> --filter-dimension="Port eq '443'"

Default aggregation: C<total> (sum of the values over the time frame). C<average>, C<minimum>, C<maximum> and C<total> are valid.

The metrics support the dimensions C<Port> and C<Direction>. Use the C<--filter-dimension> option to select them,
for example C<--filter-dimension="Port eq '443'">. Without the option, the metrics cover all ports and directions.

=over 8

=item B<--resource>

Set the resource name or ID (required).

=item B<--resource-group>

Set the resource group (required if the resource name is used).

=item B<--include-metric>

Filter metrics by name with a regular expression (can be: C<bytecount>, C<packetcount>, C<syncount>).

=item B<--exclude-metric>

Exclude metrics by name with a regular expression (can be: C<bytecount>, C<packetcount>, C<syncount>).

=item B<--warning-byte-count>

Threshold on the number of bytes transmitted.

=item B<--critical-byte-count>

Threshold on the number of bytes transmitted.

=item B<--warning-packet-count>

Threshold on the number of packets transmitted.

=item B<--critical-packet-count>

Threshold on the number of packets transmitted.

=item B<--warning-syn-count>

Threshold on the number of SYN packets transmitted.

=item B<--critical-syn-count>

Threshold on the number of SYN packets transmitted.

=back

=cut
