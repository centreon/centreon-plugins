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
package apps::gitea::restapi::mode::listrunners;

use base qw(centreon::plugins::mode);

use strict;
use warnings;

my @attributes = ('id', 'name', 'status', 'busy', 'disabled', 'ephemeral', 'labels');

sub new {
    my ($class, %options) = @_;
    my $self = $class->SUPER::new(package => __PACKAGE__, %options);
    bless $self, $class;

    $options{options}->add_options(arguments => {
        'filter-name:s' => { name => 'filter_name' }
    });

    return $self;
}

sub check_options {
    my ($self, %options) = @_;
    $self->SUPER::init(%options);
}

sub manage_selection {
    my ($self, %options) = @_;

    my $result = $options{custom}->request_api(endpoint => '/admin/actions/runners');

    my $runners = [];
    foreach my $runner (@{$result->{runners} // []}) {
        if (defined($self->{option_results}->{filter_name}) && $self->{option_results}->{filter_name} ne '' &&
            $runner->{name} !~ /$self->{option_results}->{filter_name}/) {
            $self->{output}->output_add(long_msg => "skipping runner '" . $runner->{name} . "': no matching filter.", debug => 1);
            next;
        }

        push @$runners, {
            id => $runner->{id},
            name => $runner->{name},
            status => $runner->{status} // 'unknown',
            busy => $runner->{busy} ? 'yes' : 'no',
            disabled => $runner->{disabled} ? 'yes' : 'no',
            ephemeral => $runner->{ephemeral} ? 'yes' : 'no',
            labels => join(',', map { $_->{name} } @{$runner->{labels} // []})
        };
    }

    return [ sort { $a->{name} cmp $b->{name} } @$runners ];
}

sub run {
    my ($self, %options) = @_;

    foreach my $runner (@{$self->manage_selection(%options)}) {
        $self->{output}->output_add(long_msg => join(' ', map { "[$_: $runner->{$_}]" } @attributes));
    }

    $self->{output}->output_add(severity => 'OK', short_msg => 'List runners:');
    $self->{output}->display(nolabel => 1, force_ignore_perfdata => 1, force_long_output => 1);
    $self->{output}->exit();
}

sub disco_format {
    my ($self, %options) = @_;

    $self->{output}->add_disco_format(elements => [ @attributes ]);
}

sub disco_show {
    my ($self, %options) = @_;

    foreach my $runner (@{$self->manage_selection(%options)}) {
        $self->{output}->add_disco_entry(%$runner);
    }
}

1;

__END__

=head1 MODE

List Gitea Actions runners, for the Centreon service discovery: one service per runner,
checked with the runners mode and --filter-id. Needs an administrator token.

=over 8

=item B<--filter-name>

Filter runners by name (regexp can be used).

=back

=cut
