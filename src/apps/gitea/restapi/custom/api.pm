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

package apps::gitea::restapi::custom::api;

use strict;
use warnings;
use centreon::plugins::http;
use centreon::plugins::constants qw(:messages);
use JSON::XS;

sub new {
    my ($class, %options) = @_;
    my $self = {};
    bless $self, $class;

    if (!defined($options{output})) {
        print "Class Custom: Need to specify 'output' argument.\n";
        exit 3;
    }
    if (!defined($options{options})) {
        $options{output}->add_option_msg(short_msg => "Class Custom: Need to specify 'options' argument.");
        $options{output}->option_exit();
    }

    if (!defined($options{noptions})) {
        $options{options}->add_options(arguments => {
            'hostname:s'  => { name => 'hostname' },
            'port:s'      => { name => 'port' },
            'proto:s'     => { name => 'proto' },
            'url-path:s'  => { name => 'url_path' },
            'api-token:s' => { name => 'api_token' },
            'timeout:s'   => { name => 'timeout' }
        });
    }
    $options{options}->add_help(package => __PACKAGE__, sections => 'REST API OPTIONS', once => 1);

    $self->{output} = $options{output};
    $self->{http} = centreon::plugins::http->new(%options);

    return $self;
}

sub set_options {
    my ($self, %options) = @_;

    $self->{option_results} = $options{option_results};
}

sub set_defaults {}

sub check_options {
    my ($self, %options) = @_;

    $self->{hostname} = $self->{option_results}->{hostname} // '';
    $self->{port} = $self->{option_results}->{port} || 443;
    $self->{proto} = $self->{option_results}->{proto} || 'https';
    $self->{url_path} = $self->{option_results}->{url_path} // '/api/v1';
    $self->{timeout} = $self->{option_results}->{timeout} || 10;
    $self->{api_token} = $self->{option_results}->{api_token} // '';

    if ($self->{hostname} eq '') {
        $self->{output}->option_exit(short_msg => 'Need to specify --hostname option.');
    }
    return 0;
}

sub settings {
    my ($self, %options) = @_;

    $self->{option_results}->{hostname} = $self->{hostname};
    $self->{option_results}->{port} = $self->{port};
    $self->{option_results}->{proto} = $self->{proto};
    $self->{option_results}->{timeout} = $self->{timeout};
    $self->{http}->add_header(key => 'Accept', value => 'application/json');
    $self->{http}->add_header(key => 'Authorization', value => 'Bearer ' . $self->{api_token})
        if ($self->{api_token} ne '');
    $self->{http}->set_options(%{$self->{option_results}});
}

# Unique id of the monitored endpoint, for statefiles (cache) names.
sub get_connection_info {
    my ($self, %options) = @_;

    return $self->{hostname} . ':' . $self->{port};
}

# Options:
#   endpoint     path under --url-path (e.g. '/admin/cron')
#   url_path     full path, replaces --url-path + endpoint (e.g. '/api/healthz')
#   get_param    query string parameters (e.g. ['status=waiting', 'limit=1'])
#   accept_codes HTTP codes returning a JSON body to decode (default: [200])
sub request_api {
    my ($self, %options) = @_;

    $self->settings();
    my $url_path = $options{url_path} // $self->{url_path} . $options{endpoint};
    $self->{output}->output_add(long_msg => "Query URL: '$self->{proto}://$self->{hostname}:$self->{port}$url_path'", debug => 1);

    my $content = $self->{http}->request(
        url_path => $url_path,
        get_param => $options{get_param} // [],
        unknown_status => '',
        warning_status => '',
        critical_status => ''
    );

    my $code = $self->{http}->get_code();
    if (!grep { $_ == $code } @{$options{accept_codes} // [200]}) {
        $self->{output}->option_exit(short_msg => "API request failed: HTTP $code " . ($self->{http}->get_message() // ''));
    }

    my $decoded;
    eval {
        $decoded = JSON::XS->new->utf8->decode($content);
    };
    if ($@) {
        $self->{output}->output_add(long_msg => "Returned content: $content", debug => 1);
        $self->{output}->option_exit(short_msg => MSG_JSON_DECODE_ERROR);
    }

    return $decoded;
}

# Path of the health check endpoint: --url-path without its version ('/api/v1' gives '/api/healthz').
sub get_healthz_path {
    my ($self, %options) = @_;

    my $path = $self->{url_path};
    $path =~ s{/v\d+/?$}{};
    return $path . '/healthz';
}

# Walks the pages of a list endpoint. The list is the body itself, or the entry 'key' of the body.
sub request_api_paginate {
    my ($self, %options) = @_;

    my ($page, $limit, $results) = (1, 50, []);
    while (1) {
        my $result = $self->request_api(
            endpoint => $options{endpoint},
            get_param => [ @{$options{get_param} // []}, 'page=' . $page, 'limit=' . $limit ]
        );
        my $entries = defined($options{key}) ? $result->{ $options{key} } : $result;
        last if (ref($entries) ne 'ARRAY');

        push @$results, @$entries;
        last if (scalar(@$entries) < $limit);
        $page++;
    }

    return $results;
}

1;

__END__

=head1 NAME

Gitea REST API

=head1 SYNOPSIS

Gitea REST API custom mode

=head1 REST API OPTIONS

=over 8

=item B<--hostname>

Gitea API hostname.

=item B<--port>

API port (default: 443).

=item B<--proto>

API protocol, http or https (default: https).

=item B<--url-path>

API base path (default: '/api/v1'). The health check is read from the same path
without its version ('/api/healthz').

=item B<--api-token>

Gitea access token, sent as a Bearer token. Needed by every mode but health,
with an administrator account for the runners, actions-jobs, cron and list-runners modes
(scope: read:admin).

=item B<--timeout>

HTTP timeout in seconds (default: 10).

=back

=head1 DESCRIPTION

B<custom>.

=cut
