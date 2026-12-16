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

package apps::gitea::restapi::plugin;

use strict;
use warnings;
use base qw(centreon::plugins::script_custom);

sub new {
    my ($class, %options) = @_;
    my $self = $class->SUPER::new(package => __PACKAGE__, %options);
    bless $self, $class;

    $self->{modes} = {
        'actions-jobs' => 'apps::gitea::restapi::mode::actionsjobs',
        'cron'         => 'apps::gitea::restapi::mode::cron',
        'health'       => 'apps::gitea::restapi::mode::health',
        'list-runners' => 'apps::gitea::restapi::mode::listrunners',
        'runners'      => 'apps::gitea::restapi::mode::runners'
    };

    $self->{custom_modes}->{api} = 'apps::gitea::restapi::custom::api';
    return $self;
}

1;

__END__

=head1 PLUGIN DESCRIPTION

Check Gitea through its REST API.

=cut
