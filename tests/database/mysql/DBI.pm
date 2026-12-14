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

package DBI;

use strict;
use warnings;

our $errstr;

sub connect {
    my ($class, $dsn) = @_;

    my $data = do $ENV{MOCK_DBI_DATA_FILE};
    my ($host) = $dsn =~ /host=([^;]+)/;
    if (!defined($host) || !defined($data->{$host})) {
        $errstr = "Can't connect to MySQL server on '" . ($host // '') . "' (111)";
        return undef;
    }

    return bless { server => $data->{$host} }, 'DBI::db';
}

package DBI::db;

use strict;
use warnings;

sub get_info {
    my ($self) = @_;

    return $self->{server}->{version};
}

sub prepare {
    my ($self, $query) = @_;

    $query =~ s/^\s+|\s+$//g;
    return bless { query => $query, rows => $self->{server}->{queries}->{$query} }, 'DBI::st';
}

sub errstr { return ''; }

sub disconnect { return 1; }

package DBI::st;

use strict;
use warnings;

sub execute {
    my ($self) = @_;

    if (!defined($self->{rows})) {
        my $near = $self->{query};
        $near =~ s/^SHOW\s+//i;
        $self->{errstr} = "You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near '$near' at line 1";
        return 0;
    }
    $self->{rows} = [ @{$self->{rows}} ];

    return 1;
}

sub errstr {
    my ($self) = @_;

    return $self->{errstr};
}

sub fetchrow_hashref {
    my ($self) = @_;

    return shift(@{$self->{rows}});
}

1;
