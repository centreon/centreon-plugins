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

package apps::vmware::vsphere8::custom::api;

use strict;
use warnings;
use centreon::plugins::http;
use centreon::plugins::statefile;
use JSON::XS;
use MIME::Base64 qw(encode_base64);
use Digest::SHA qw(sha256_hex);
use centreon::plugins::misc qw/json_encode json_decode is_empty/;

my %resource_types = (
    'VM'   => 'VirtualMachine',
    'HOST' => 'HostSystem'
);

sub new {
    my ($class, %options) = @_;
    my $self  = {};
    bless $self, $class;

    if (!defined($options{output})) {
        print "Class Custom: Need to specify 'output' argument.\n";
        exit 3;
    }
    if (!defined($options{options})) {
        $options{output}->option_exit(short_msg => "Class Custom: Need to specify 'options' argument.");
    }

    if (!defined($options{noptions})) {
        $options{options}->add_options(
            arguments => {
                'hostname:s'                 => { name => 'hostname' },
                'port:s'                     => { name => 'port',                    default => '443' },
                'proto:s'                    => { name => 'proto',                   default => 'https' },
                'username:s'                 => { name => 'username' },
                'password:s'                 => { name => 'password' },
                'vstats-interval:s'          => { name => 'vstats_interval',          default => 60 },
                'vstats-duration:s'          => { name => 'vstats_duration',          default => 2764800 }, # 2764800 seconds in 32 days
                'acq-specs-cache-duration:s' => { name => 'acq_specs_cache_duration', default => 86400 },
                'timeout:s'                  => { name => 'timeout',                  default => 10 }
            }
        );
    }
    $options{options}->add_help(package => __PACKAGE__, sections => 'REST API OPTIONS', once => 1);

    $self->{output}          = $options{output};
    $self->{http}            = centreon::plugins::http->new(%options, 'default_backend' => 'curl');
    $self->{token_cache}     = centreon::plugins::statefile->new(%options);
    $self->{acq_specs_cache} = centreon::plugins::statefile->new(%options);

    return $self;
}

sub set_options {
    my ($self, %options) = @_;

    $self->{option_results} = $options{option_results};
}

sub set_defaults {}

sub check_options {
    my ($self, %options) = @_;

    $self->{hostname}                 = (defined($self->{option_results}->{hostname})) ? $self->{option_results}->{hostname} : '';
    $self->{port}                     = $self->{option_results}->{port};
    $self->{proto}                    = $self->{option_results}->{proto};
    $self->{timeout}                  = $self->{option_results}->{timeout};
    $self->{username}                 = (defined($self->{option_results}->{username})) ? $self->{option_results}->{username} : '';
    $self->{password}                 = (defined($self->{option_results}->{password})) ? $self->{option_results}->{password} : '';
    $self->{vstats_interval}          = $self->{option_results}->{vstats_interval};
    $self->{vstats_duration}          = $self->{option_results}->{vstats_duration};
    $self->{acq_specs_cache_duration} = $self->{option_results}->{acq_specs_cache_duration};

    if ($self->{hostname} eq '') {
        $self->{output}->option_exit(short_msg => "Need to specify --hostname option.");
    }
    if ($self->{username} eq '') {
        $self->{output}->option_exit(short_msg => "Need to specify --username option.");
    }
    if ($self->{password} eq '') {
        $self->{output}->option_exit(short_msg => "Need to specify --password option.");
    }
    if (!defined($self->{acq_specs_cache_duration}) || $self->{acq_specs_cache_duration} !~ /^\d+$/) {
        $self->{output}->option_exit(short_msg => "--acq-specs-cache-duration must be a positive integer (number of seconds).");
    }

    $self->{token_cache}->check_options(option_results => $self->{option_results});
    $self->{acq_specs_cache}->check_options(option_results => $self->{option_results});

    return 0;
}

sub build_options_for_httplib {
    my ($self, %options) = @_;

    $self->{option_results}->{hostname} = $self->{hostname};
    $self->{option_results}->{timeout} = $self->{timeout};
    $self->{option_results}->{port} = $self->{port};
    $self->{option_results}->{proto} = $self->{proto};
    # add options of this api
    $self->{option_results}->{username} = $self->{username};
    $self->{option_results}->{password} = $self->{password};
    $self->{option_results}->{warning_status} = '';
    $self->{option_results}->{critical_status} = '';
    $self->{option_results}->{unknown_status} = $self->{http_unknown_status};
}

sub settings {
    my ($self, %options) = @_;

    return 1 if (defined($self->{settings_done}));
    $self->build_options_for_httplib();

    $self->{http}->set_options(%{$self->{option_results}});
    $self->{settings_done} = 1;

    return 1;
}

sub get_token {
    my ($self, %options) = @_;

    my $has_cache_file = $self->{token_cache}->read(
            statefile => 'vsphere8_api_token_' . sha256_hex(
                    $self->{hostname}
                    . ':' . $self->{port}
                    . '_' . $self->{username})
    );
    my $token = $self->{token_cache}->get(name => 'token');

    if (
        $has_cache_file == 0
        || !defined($token)
        || $options{force_authentication}
    ) {
        my $auth_string = encode_base64($self->{username} . ':' . $self->{password}, '');

        $self->settings();
        my $content = $self->{http}->request(
            method          => 'POST',
            url_path        => '/api/session',
            query_form_post => '',
            header          => [
                'Authorization: Basic ' . $auth_string,
                'Content-Type: application/x-www-form-urlencoded'
            ]
        );

        $content =~ s/^"(.*)"$/$1/;
        $token = $content;

        $self->{token_cache}->write(data => { updated => time(), token => $token });
    }

    return $token;
}

sub try_request_api {
    my ($self, %options) = @_;

    my $token = $self->get_token(%options);
    my $method = is_empty($options{method}) ? 'GET' : $options{method};
    my $headers = [ 'vmware-api-session-id: ' . $token ];
    if ($method =~ /^(PATCH|POST)$/) {
        push @$headers, 'content-type: application/json';
    }

    my $unknown_status = (defined($options{unknown_status})) ? $options{unknown_status} : undef;

    my ($content) = $self->{http}->request(
        method          => $method,
        url_path        => '/api' . $options{endpoint},
        get_param       => $options{get_param},
        header          => $headers,
        query_form_post => $options{query_form_post},
        unknown_status   => $unknown_status,
        insecure        => (defined($self->{option_results}->{insecure}) ? 1 : 0)
    );

    if (!defined($content)) {
        $self->{output}->option_exit(short_msg => "API returns empty content [code: '"
                . $self->{http}->get_code() . "'] [message: '"
                . $self->{http}->get_message() . "']");
    }

    my $code = $self->{http}->get_code();
    return {} if ($method =~ /^(PATCH|DELETE)$/ && $code == 204);
    if ($method eq 'POST' && $code == 201) {
        # the ID of the created object is returned as a JSON string (e.g. "101")
        return { id => $1 } if ($content =~ /^\s*"([^"]+)"\s*$/);
        return {};
    }

    if ($content !~ /^\s*[\{\[]/) {         
        # some endpoints return a single value (e.g. "green") on success
        return $content if ($code =~ /^2\d\d$/ && $content =~ /\S/);

        # otherwise it is an error page (e.g. HTTP 503 "The vCenter service is currently unavailable") or an empty response
        my $error = $self->build_invalid_response_error(content => $content);
        $self->{output}->option_exit(short_msg => $self->format_error(api_response => $error, %options))
            unless $options{no_fail};
        return $error;
    }

    my $decoded = json_decode($content, booleans_as_strings => 1);
    if (!defined($decoded) && !$options{no_fail}) {
        $self->{output}->option_exit(short_msg => "API returns empty/invalid content [code: '"
                . $self->{http}->get_code() . "'] [message: '"
                . $self->{http}->get_message() . "'] [content: '"
                . $content . "']");
    }

    if (ref($decoded) eq "HASH" && defined($decoded->{error_type})  && !$options{no_fail}) {
        $self->{output}->option_exit(short_msg => "API returned an error: " . $decoded->{error_type} . " - " . $decoded->{messages}->[0]->{default_message});
    }

    return $decoded;
}

sub format_error {
    my ($self, %options) = @_;

    return '' unless $options{api_response};
    my $full_message = '';
    for my $error_item (@{ $options{api_response}->{messages} }) {
        $full_message .= '[Id: ' . ($error_item->{id} // '') . ' - Msg: ' . ($error_item->{default_message} // '') . ' (' . join(', ', @{$error_item->{args}}) . ')]';
    }

    return "API returned an error of type " . $options{api_response}->{error_type} . " when requesting endpoint'" . $options{endpoint} . "': " . $full_message
}

sub build_invalid_response_error {
    my ($self, %options) = @_;

    my $content = defined($options{content}) ? $options{content} : '';
    $content =~ s/\s+/ /g;
    $content =~ s/^ | $//g;
    $content = substr($content, 0, 200) . '...' if (length($content) > 200);

    my $message = "invalid (non-JSON) or empty response [code: '" . $self->{http}->get_code()
        . "'] [message: '" . $self->{http}->get_message() . "'] [content: '" . $content . "']";

    return {
        error_type => 'INVALID_RESPONSE',
        messages   => [ { id => 'centreon.plugins.invalid_response', default_message => $message, args => [] } ]
    };
}

sub request_api {
    my ($self, %options) = @_;

    $self->settings();

    # first call using the available token with unknown_status = 0 in order to avoid exiting at first attempt in case it has expired
    my $api_response = $self->try_request_api(%options, unknown_status => '0', no_fail => 1);

    # if the token is invalid, we try to authenticate again
    if (ref($api_response) eq 'HASH'
            && defined($api_response->{error_type})
            && $api_response->{error_type} eq 'UNAUTHENTICATED') {
        # if the first attempt failed, try again forcing to authenticate
        $api_response = $self->try_request_api('force_authentication' => 1, %options);
    }

    # if we could not authenticate, we exit (unless no_fail option is true)
    $self->{output}->option_exit(short_msg => $self->format_error(api_response => $api_response, %options))
        if (ref($api_response) eq 'HASH' && defined($api_response->{error_type}) && ! $options{no_fail});

    return $api_response;
}

sub get_vms {
    my ($self, %options) = @_;

    return $self->request_api('endpoint' => '/vcenter/vm', 'method' => 'GET', %options);
}

sub get_vms_by_host {
    my ($self, %options) = @_;

    my %all_vms;
    my $all_hosts = $self->get_hosts();
    my $get_param = $options{get_param} // [];
    for my $host (sort {$a->{host} cmp $b->{host}} @$all_hosts) {
        my $host_vms = $self->get_vms(get_param => [ @$get_param, 'hosts=' . $host->{host}] );
        foreach my $vm (@$host_vms) {
            $all_vms{$vm->{vm}} = { %$vm, host => $host->{host} };
        }
    }
    return \%all_vms;
}

sub get_hosts {
    my ($self, %options) = @_;

    return $self->request_api('endpoint' => '/vcenter/host', 'method' => 'GET');
}

sub get_folder_ids_by_names {
    my ($self, %options) = @_;

    my $api_response = $self->request_api(
        %options,
        'endpoint' => '/vcenter/folder?names=' . $options{names},
        'method' => 'GET');
    my @folders = map { $_->{folder} } @{$api_response};
    return join(',', @folders);
}

sub get_vm_guest_identity {
    my ($self, %options) = @_;

    my $api_response = $self->request_api(
        'endpoint' => '/vcenter/vm/' . $options{vm_id} . '/guest/identity',
        'method'   => 'GET',
        no_fail    => 1);

    return $api_response;
}

sub get_acq_specs_statefile_name {
    my ($self, %options) = @_;

    return 'vsphere8_api_acq_specs_' . $options{rsrc_id} . '_' . sha256_hex($self->{hostname} . ':' . $self->{port} . '_' . $self->{username});
}

sub save_acq_specs {
    my ($self, %options) = @_;

    my $rsrc_id = $options{rsrc_id};
    $self->{acq_specs_cache}->read(statefile => $self->get_acq_specs_statefile_name(rsrc_id => $rsrc_id));
    $self->{acq_specs_cache}->write(data => {
        updated    => $self->{acq_specs_updated}->{$rsrc_id} // time(),
        acq_specs  => $self->{all_acq_specs}->{$rsrc_id} // []
    });
}

sub invalidate_acq_spec {
    my ($self, %options) = @_;

    # the acq_specs of this resource and counter will be checked against the API on next call to check_acq_spec()
    # the cache is not wiped: listing all the acq_specs is very expensive for the vCenter
    for my $spec (@{$self->{all_acq_specs}->{$options{rsrc_id}}}) {
        $spec->{checked} = 0 if (($spec->{counters}->{cid_mid}->{cid} // '') eq $options{cid});
    }
    $self->save_acq_specs(rsrc_id => $options{rsrc_id});
}

sub get_all_acq_specs {
    my ($self, %options) = @_;

    my $rsrc_id = $options{rsrc_id};

    # return it if we already have it in memory
    return $self->{all_acq_specs}->{$rsrc_id} if (ref($self->{all_acq_specs}->{$rsrc_id}) eq 'ARRAY');

    # return it from the cache, whatever its age: each acq_spec is checked individually when it is used (see check_acq_spec())
    if ($self->{acq_specs_cache}->read(statefile => $self->get_acq_specs_statefile_name(rsrc_id => $rsrc_id))) {
        my $updated   = $self->{acq_specs_cache}->get(name => 'updated');
        my $acq_specs = $self->{acq_specs_cache}->get(name => 'acq_specs');
        # test if the cache data is corrupted
        if (ref($acq_specs) eq 'ARRAY') {
            $self->{acq_specs_updated}->{$rsrc_id} = $updated;
            $self->{all_acq_specs}->{$rsrc_id} = $acq_specs;
            return $acq_specs;
        }
    }

    # no cache for this resource yet: look for its acq_specs among all the existing ones
    # this is expensive for the vCenter (the deeper the page, the slower the answer), so it is done only once per resource
    my @acq_specs;
    my $get_param = [];
    my $pages = 0;
    # If the whole acq-specs takes more than one page, the API will return a "next" value
    while (defined($get_param)) {
        my $response = $self->request_api(endpoint => '/stats/acq-specs', get_param => $get_param, unknown_status => '0', no_fail => 1);
        if (ref($response) ne 'HASH' || defined($response->{error_type}) || (defined($response->{acq_specs}) && ref($response->{acq_specs}) ne 'ARRAY')) {
            my $error = (ref($response) eq 'HASH' && defined($response->{error_type})) ? $self->format_error(api_response => $response, endpoint => '/stats/acq-specs') : "Unexpected response when requesting endpoint '/stats/acq-specs'.";
            # nothing could be retrieved: no decision can be made
            $self->{output}->option_exit(short_msg => $error) if ($pages == 0);
            # keep what has been retrieved so far rather than starting again on next run
            $self->{output}->add_option_msg(long_msg => "Could not get all the acq_specs (stopped after $pages page(s)): $error");
            last;
        }
        $pages++;
        # store only acq_specs related to the considered resource
        push @acq_specs, grep {ref($_->{resources}) eq 'ARRAY' && ($_->{resources}->[0]->{id_value} // '') eq $rsrc_id} @{$response->{acq_specs} // []};
        $get_param = $response->{next} ? [ 'page=' . $response->{next} ] : undef;
    }

    $_->{checked} = time() for (@acq_specs);

    # store it in the cache for future runs
    $self->{all_acq_specs}->{$rsrc_id}     = \@acq_specs;
    $self->{acq_specs_updated}->{$rsrc_id} = time();
    $self->save_acq_specs(rsrc_id => $rsrc_id);
    return $self->{all_acq_specs}->{$rsrc_id};
}

sub is_acq_spec_check_needed {
    my ($self, %options) = @_;

    my $checked = $options{acq_spec}->{checked};
    return 1 if (!defined($checked) || $checked !~ /^\d+$/);
    return (time() - $checked >= $self->{acq_specs_cache_duration}) ? 1 : 0;
}

sub refresh_acq_spec {
    my ($self, %options) = @_;

    my $acq_spec = $options{acq_spec};
    my $rsrc_id  = $options{rsrc_id};
    # an acq_spec without ID cannot be checked nor used: forget it
    my $endpoint = '/stats/acq-specs/' . ($acq_spec->{id} // '');
    my $response = is_empty($acq_spec->{id})
        ? { error_type => 'NOT_FOUND' }
        : $self->request_api(endpoint => $endpoint, unknown_status => '0', no_fail => 1);

    if (ref($response) eq 'HASH' && !defined($response->{error_type})) {
        for my $field (qw/status expiration interval counters resources/) {
            $acq_spec->{$field} = $response->{$field} if (defined($response->{$field}));
        }
        $acq_spec->{checked} = time();
        $self->save_acq_specs(rsrc_id => $rsrc_id);
        return 1;
    }

    if (ref($response) eq 'HASH' && $response->{error_type} eq 'NOT_FOUND') {
        # the acq_spec does not exist anymore on the vCenter side
        $self->{output}->add_option_msg(long_msg => "The acq_spec " . ($acq_spec->{id} // '') . " does not exist anymore for $rsrc_id.");
        $self->{all_acq_specs}->{$rsrc_id} = [ grep { $_ != $acq_spec } @{$self->{all_acq_specs}->{$rsrc_id} // []} ];
        $self->save_acq_specs(rsrc_id => $rsrc_id);
        return 0;
    }

    # the acq_spec could not be checked: use what is known, it will be checked again on next run
    $self->{output}->add_option_msg(long_msg => "Could not check acq_spec " . ($acq_spec->{id} // '') . ": "
        . (ref($response) eq 'HASH' ? $self->format_error(api_response => $response, endpoint => $endpoint) : 'unexpected response'));
    return 1;
}

sub compose_type_from_rsrc_id {
    my ($self, $rsrc_id) = @_;

    if ($rsrc_id =~ /^([a-z]+)-(\d+)$/) {
        return uc($1);
    } else {
        $self->{output}->option_exit(short_msg => "compose_type_from_rsrc_id: cannot extract type from '$rsrc_id'");
    }
}

sub compose_acq_specs_json_payload {
    my ($self, %options) = @_;

    my $payload = {
            counters   => {
                    cid_mid => {
                            cid => $options{cid}
                    }
            },
            resources  => [
                    {
                            predicate => 'EQUAL',
                            scheme    => 'moid',
                            type      => $self->compose_type_from_rsrc_id($options{rsrc_id}),
                            id_value  => $options{rsrc_id}
                    }
            ],
            expiration => time() + $self->{vstats_duration},
            interval   => $self->{vstats_interval}
    };

    return(json_encode($payload));
}

sub create_acq_spec {
    my ($self, %options) = @_;

    if (is_empty($options{cid})) {
        $self->{output}->option_exit(short_msg => "ERR: need a cid to create an acq_spec");
    }
    if (is_empty($options{rsrc_id})) {
        $self->{output}->option_exit(short_msg => "ERR: need a rsrc_id to create an acq_spec");
    }

    my $json_payload = $self->compose_acq_specs_json_payload(%options);
    my $response = $self->request_api(
        method          => 'POST',
        endpoint        => '/stats/acq-specs/',
        query_form_post => $json_payload
    ) or return undef;
    $self->{output}->add_option_msg(long_msg => "The counter $options{cid} was not recorded for resource $options{rsrc_id} before. It will now (creating acq_spec).");

    if (ref($response) eq 'HASH' && !is_empty($response->{id})) {
        # keep the cache consistent with what has been created
        my $acq_spec = json_decode($json_payload);
        $acq_spec->{id}      = $response->{id};
        $acq_spec->{status}  = 'ENABLED';
        $acq_spec->{checked} = time();
        push @{$self->{all_acq_specs}->{$options{rsrc_id}}}, $acq_spec;
        $self->save_acq_specs(rsrc_id => $options{rsrc_id});
    } else {
        # without its ID, the new acq_spec cannot be stored in the cache
        $self->{output}->add_option_msg(long_msg => "The ID of the acq_spec created for $options{rsrc_id} / $options{cid} is unknown.");
    }

    return 1;
}

sub delete_acq_spec {
    my ($self, %options) = @_;

    return 1 if (is_empty($options{acq_spec_id}));

    # failing to delete an expired acq_spec must not prevent from creating a new one
    my $response = $self->request_api(
        method         => 'DELETE',
        endpoint       => '/stats/acq-specs/' . $options{acq_spec_id},
        unknown_status => '0',
        no_fail        => 1
    );
    if (ref($response) eq 'HASH' && defined($response->{error_type})) {
        $self->{output}->add_option_msg(long_msg => "Could not delete acq_spec $options{acq_spec_id}: "
            . $self->format_error(api_response => $response, endpoint => '/stats/acq-specs/' . $options{acq_spec_id}));
    }

    $self->{all_acq_specs}->{$options{rsrc_id}} = [
        grep { ($_->{id} // '') ne $options{acq_spec_id} } @{$self->{all_acq_specs}->{$options{rsrc_id}} // []}
    ];
    $self->save_acq_specs(rsrc_id => $options{rsrc_id});

    return 1;
}

sub extend_acq_spec {
    my ($self, %options) = @_;

    if (is_empty($options{cid})) {
        $self->{output}->option_exit(short_msg => "ERR: need a cid to extend an acq_spec");
    }
    if (is_empty($options{rsrc_id})) {
        $self->{output}->option_exit(short_msg => "ERR: need a rsrc_id to extend an acq_spec");
    }

    if (is_empty($options{acq_spec_id})) {
        $self->{output}->option_exit(long_msg => "ERR: need a acq_spec_id to extend an acq_spec_id") ;
    }
    $self->{output}->add_option_msg(long_msg => "The acq_spec entry has to be extended to get more stats for $options{rsrc_id} / $options{cid}");

    my $json_payload = $self->compose_acq_specs_json_payload(%options);
    my $endpoint = '/stats/acq-specs/' . $options{acq_spec_id};
    my $response = $self->request_api(
        method          => 'PATCH',
        endpoint        => $endpoint,
        query_form_post => $json_payload,
        unknown_status  => '0',
        no_fail         => 1
    );

    # The PATCH succeeded only if the API answered with a success code and an empty response
    my $code = $self->{http}->get_code();
    if ($code !~ /^2\d\d$/ || ref($response) ne 'HASH' || scalar(keys %$response) > 0) {
        my $error = (ref($response) eq 'HASH' && defined($response->{error_type})) ? ' ' . $self->format_error(api_response => $response, endpoint => $endpoint) : '';
        $self->{output}->add_option_msg(short_msg => "Failed to extend acq_spec $options{acq_spec_id} [code: '$code']." . $error);
        # the state of the acq_spec on the vCenter side is uncertain, so it must be checked next time
        $self->invalidate_acq_spec(rsrc_id => $options{rsrc_id}, cid => $options{cid});
        return undef;
    }

    # keep the cache consistent with what has been extended
    my $payload = json_decode($json_payload);
    for my $spec (@{$self->{all_acq_specs}->{$options{rsrc_id}} // []}) {
        next if (($spec->{id} // '') ne $options{acq_spec_id});
        $spec->{expiration} = $payload->{expiration};
        $spec->{status}     = 'ENABLED';
        $spec->{checked}    = time();
    }
    $self->save_acq_specs(rsrc_id => $options{rsrc_id});

    return 1;
}

sub get_acq_spec {
    my ($self, %options) = @_;

    # If it is not available in cache call get_all_acq_specs()
    my $acq_specs = $self->get_all_acq_specs(%options);
    my @matching_specs;
    for my $spec (@$acq_specs) {
        # Ignore acq_specs not related to the counter_id
        next if ($options{cid} ne $spec->{counters}->{cid_mid}->{cid});
        # Check if this acq_spec is related to the given resource
        my @matching_rsrcs = grep {
            ($_->{id_value} // '') eq $options{rsrc_id}
            && ($_->{predicate} // '') eq 'EQUAL'
            && ($_->{scheme} // '') eq 'moid'
        } @{$spec->{resources} // []};
        push @matching_specs, $spec if (@matching_rsrcs > 0);
    }

    # prefer the acq_specs for the same resource and counter that is still active
    for my $spec (@matching_specs) {
        return $spec unless $self->is_acq_spec_expired(acq_spec => $spec);
    }

    return $matching_specs[0];
}

sub is_acq_spec_expired {
    my ($self, %options) = @_;

    my $acq_spec = $options{acq_spec};
    return 1 if (defined($acq_spec->{status}) && $acq_spec->{status} eq 'EXPIRED');
    return 1 if (defined($acq_spec->{expiration}) && $acq_spec->{expiration} <= time());
    return 0;
}

sub check_acq_spec {
    my ($self, %options) = @_;

    my $acq_spec = $self->get_acq_spec(%options);

    # make sure the cached acq_spec still reflects the vCenter side (one cheap request per acq_spec instead of listing them all)
    while (defined($acq_spec) && $self->is_acq_spec_check_needed(acq_spec => $acq_spec)) {
        last if ($self->refresh_acq_spec(%options, acq_spec => $acq_spec));
        # the acq_spec does not exist anymore: look for another one
        $acq_spec = $self->get_acq_spec(%options);
    }

    if ( !defined($acq_spec) ) {
        # acq_spec not found => we need to create it
        $self->create_acq_spec(%options) or return(undef);
        # acq_spec is created => check is ok
        return 1;
    } elsif ($self->is_acq_spec_expired(acq_spec => $acq_spec)) {
        # acq_spec exists but has expired => the vCenter does not enable it again when it is extended, we need to replace it
        $self->{output}->add_option_msg(long_msg => "The acq_spec " . ($acq_spec->{id} // '') . " has expired for $options{rsrc_id} / $options{cid}, replacing it.");
        $self->delete_acq_spec(%options, acq_spec_id => $acq_spec->{id});
        $self->create_acq_spec(%options) or return(undef);
        return 1;
    } elsif (!defined($acq_spec->{expiration}) || $acq_spec->{expiration} <= time() + 3600) {
        # acq_spec exists but is about to expire => we need to extend it
        $self->extend_acq_spec(%options, acq_spec_id => $acq_spec->{id}) or return(undef);
        # acq_spec is extended => check is ok
        return 1;
    }
    # acq_spec exists and is not expired => check is ok
    return 1;
}

sub get_stats {
    my ($self, %options) = @_;

    if ( is_empty($options{rsrc_id}) ) {
        $self->{output}->option_exit(short_msg => "get_stats method called without rsrc_id, won't query");
    }

    if ( is_empty($options{cid}) ) {
        $self->{output}->option_exit(short_msg => "get_stats method called without cid, will get all available stats for resource");
    }

    if ( !$self->check_acq_spec(%options) ) {
        $self->{output}->option_exit(short_msg => "get_stats method failed to check_acq_spec()");
    }

    # compose the endpoint
    my $endpoint = '/stats/data/dp?'
        . 'rsrcs=type.' . $self->compose_type_from_rsrc_id($options{rsrc_id}) . '.moid=' . $options{rsrc_id}
        . '&cid=' . $options{cid}
        . '&start=' . (time() - 120); # get the last two minutes to be sure to get at least one value

    my $result = $self->request_api(
            method => 'GET',
            endpoint   => $endpoint
    );

    if (ref($result) ne 'HASH') {
        $self->{output}->option_exit(short_msg => "Unexpected response when requesting stats for resource " . $options{rsrc_id} . " counter " . $options{cid} . ".");
    }

    if (defined($result->{messages})) {
        # this happens when the acq_spec is not active on the vCenter side (e.g. it has expired) although the cache says otherwise
        # => check the acq_spec against the API on next run, so it can be replaced
        $self->invalidate_acq_spec(rsrc_id => $options{rsrc_id}, cid => $options{cid})
            if (ref($result->{messages}) eq 'ARRAY'
                && grep { ($_->{default_message} // '') =~ /empty set of Counters/i } @{$result->{messages}});
        # Example of what can happen when a VM has no stats
        # {
        #   "messages": [
        #     {
        #       "args": [],
        #       "default_message": "Invalid data points filter: found empty set of Resource Addresses for provided set of (types,resources)",
        #       "localized": "Invalid data points filter: found empty set of Resource Addresses for provided set of (types,resources)",
        #       "id": "com.vmware.vstats.data_points_invalid_resource_filter"
        #     }
        #   ]
        # }
        $self->{output}->option_exit(short_msg => "No stats found. Error: " . $result->{messages}->[0]->{default_message});
    }

    # return only the last value (if there are several)
    if ( !defined($result->{data_points}) || scalar(@{ $result->{data_points} }) == 0 ) {
        $self->{output}->add_option_msg(short_msg => "no data for resource " . $options{rsrc_id} . " counter " . $options{cid} . " at the moment.");
        return undef;
    }

    # Return the `val` field of the last object of the array
    return $result->{data_points}->[ @{ $result->{data_points} } - 1 ]->{val};
    # FIXME: handle arrays in get_stats and check_acq_specs
}

sub get_tags_for_resource {
    my ($self, %options) = @_;

    if (is_empty($options{rsrc_id})) {
        $self->{output}->option_exit(short_msg => "get_tags_for_resource method called without rsrc_id, won't query");
    }
    my $type = $resource_types{ $self->compose_type_from_rsrc_id($options{rsrc_id}) } // 'unknownType';

    my $result = $self->request_api(
        method   => 'POST',
        endpoint => '/cis/tagging/tag-association?action=list-attached-tags',
        query_form_post     => '{ "object_id": { "id": "' . $options{rsrc_id} . '", "type": "' . $type . '" } }'
    );

    return [] if ref $result ne "ARRAY";

    my @tags;
    for my $tag_id (@$result) {
        my $tag_data = $self->request_api(
        method   => 'GET',
        endpoint => '/cis/tagging/tag/' . $tag_id
        );
        push @tags, $tag_data->{name} if ref $tag_data eq 'HASH' && $tag_data->{name};
    }
    return \@tags;
}
1;
__END__

=head1 NAME

apps::vmware::vsphere8::custom::api - Custom module for VMware vSphere 8 API.

=head1 SYNOPSIS

    use apps::vmware::vsphere8::custom::api;

    my $api = apps::vmware::vsphere8::custom::api->new(
        output => $output,
        options => $options
    );

    $api->set_options(option_results => $option_results);
    $api->check_options();
    my $response = $api->request_api(endpoint => '/vcenter/host');
    my $host_cpu_capacity = $api->get_stats(
                                cid     => 'cpu.capacity.provisioned.HOST',
                                rsrc_id => 'host-18');

=head1 DESCRIPTION

This module provides methods to interact with the VMware vSphere 8 REST API. It handles authentication, caching, and API requests.

=head1 METHODS

=head2 new

    my $api = apps::vmware::vsphere8::custom::api->new(%options);

Creates a new C<apps::vmware::vsphere8::custom::api> object.

=over 4

=item * C<%options> - A hash of options. The following keys are supported:

=over 8

=item * C<output> - An output object for messages.

=item * C<options> - An options object for adding command-line options.

=back

=back

=head2 set_options

    $api->set_options(option_results => $option_results);

Sets the options for the API module.

=over 4

=item * C<option_results> - A hash of option results.

=back

=head2 set_defaults

    $api->set_defaults();

Sets the default options for the API module.

=head2 check_options

    $api->check_options();

Checks and processes the provided options.

=head2 build_options_for_httplib

    $api->build_options_for_httplib();

Builds the options for the HTTP library.

=head2 settings

    $api->settings();

Configures the HTTP settings for the API requests.

=head2 get_token

    my $token = $api->get_token(%options);

Retrieves the authentication token from the cache or requests a new one if necessary.

=over 4

=item * C<%options> - A hash of options.

=back

=head2 try_request_api

    my $response = $api->try_request_api(%options);

Attempts to make an API request with the provided options.

=over 4

=item * C<%options> - A hash of options. The following keys are supported:

=over 8

=item * C<endpoint> - The API endpoint to request.

=item * C<get_param> - Additional GET parameters for the request.

=item * C<force_authentication> - Force re-authentication if set to true.

=back

=back

=head2 request_api

    my $response = $api->request_api(%options);

Calls try_request_api and recalls it forcing authentication if the first call fails.

=over 4

=item * C<%options> - A hash of options. The following keys are supported:

=over 8

=item * C<method> - The HTTP method to use (examples: GET, POST).

=item * C<endpoint> - The API endpoint to request.

=item * C<get_param> - Additional GET parameters for the request.

=back

=back

=head2 format_error

    my $message = $api->format_error(api_response => $response, endpoint => $endpoint);

Formats an API error response into a human-readable string. Returns an empty string if no C<api_response> is provided.

=over 4

=item * C<%options> - A hash of options. The following keys are supported:

=over 8

=item * C<api_response> - A hash reference representing the API error response. Expected keys:

=over 12

=item * C<error_type> - A string identifying the category of the error (e.g. C<UNAUTHENTICATED>, C<NOT_FOUND>).

=item * C<messages> - An array reference of message objects, each containing C<id>, C<default_message>, and C<args>.

=back

=item * C<endpoint> - The API endpoint that triggered the error, included in the returned message.

=back

=back

Returns a formatted string of the form:
C<API returned an error of type {error_type} when requesting endpoint '{endpoint}': [Id: {id} - Msg: {msg} ({args})]...>

=head2 get_vms

    my $vms = $api->get_vms(%options);
    my $vms = $api->get_vms(get_param => ['power_states=POWERED_ON']);

Retrieves the list of virtual machines from the C</vcenter/vm> endpoint. Accepts any option
supported by C<request_api>, notably C<get_param> to pass query parameters such as C<hosts>,
C<power_states>, or C<folders>.

=over 4

=item * C<%options> - Passed through to C<request_api>. Useful keys:

=over 8

=item * C<get_param> - An array reference of query parameters (e.g. C<['hosts=host-35']>).

=back

=back

Returns an array reference of VM objects, each containing: C<vm>, C<name>, C<power_state>,
C<cpu_count>, C<memory_size_MiB>.

=head2 get_hosts

    my $hosts = $api->get_hosts();

Retrieves the list of ESX hosts from the C</vcenter/host> endpoint.

Returns an array reference of host objects, each containing at minimum: C<host> (the host ID,
e.g. C<host-35>), C<name>, C<connection_state>, C<power_state>.

=head2 get_vms_by_host

    my $vms = $api->get_vms_by_host();
    my $vms = $api->get_vms_by_host(get_param => ['power_states=POWERED_ON']);

Retrieves all virtual machines grouped by ESX host, working around the 4000-element limit of
the C</vcenter/vm> endpoint. Internally calls C<get_hosts> once, then calls C<get_vms> once
per host with C<hosts=E<lt>host_idE<gt>> appended to C<get_param>.

=over 4

=item * C<%options> - A hash of options. The following keys are supported:

=over 8

=item * C<get_param> - An array reference of extra query parameters forwarded to each per-host
C<get_vms> call (e.g. C<['power_states=POWERED_ON']>).

=back

=back

Returns a hash reference keyed by VM ID (C<vm> field). Each value is the VM object returned by
the API, enriched with a C<host> key containing the host ID (e.g. C<host-35>) the VM runs on.
Fields per entry: C<vm>, C<name>, C<power_state>, C<cpu_count>, C<memory_size_MiB>, C<host>.

=head2 get_folder_ids_by_names

    my $folder_ids = $self->get_folder_ids_by_names(names => $folder_names);

Retrieves the IDs of folders based on their names.

=over 4

=item * C<%options> - A hash of options. The following keys are supported:

=over 8

=item * C<names> - A comma-separated string of folder names to search for. This option is required.

=back

=back

Returns a comma-separated string of folder IDs corresponding to the provided folder names.

=cut

=head2 get_vm_guest_identity

    my $identity = $self->get_vm_guest_identity(vm_id => $vm_id);

Retrieves the guest identity information for a specific virtual machine (VM) using its ID.

=over 4

=item * C<%options> - A hash of options. The following keys are supported:

=over 8

=item * C<vm_id> - The ID of the virtual machine for which to retrieve the guest identity. This option is required.

=back

=back

Returns the guest identity information as a hash reference if successful, or undef if the request fails.

=cut

=head2 get_acq_spec

    my $spec = $self->get_acq_spec(%options);

Retrieves the acquisition specification (acq_spec) for the given counter ID (C<cid>) and resource ID (rsrc_id).

=over 4

=item * C<%options> - A hash of options. The following keys are supported:

=over 8

=item * C<cid> - The counter ID for which to retrieve the acq_spec. This option is required.

=item * C<rsrc_id> - The resource ID for which to retrieve the acq_spec. This option is required.

=back

=back

Returns the matching acq_spec if found, otherwise returns undef.

=cut

=head2 create_acq_spec

    $api->create_acq_spec(%options);

Creates a new acquisition specification (acq_spec) for the given options.

=over 4

=item * C<%options> - A hash of options. The following keys are supported:

=over 8

=item * C<cid> - The counter ID for which to create the acq_spec. This option is required.

=item * C<rsrc_id> - The resource ID for which to create the acq_spec. This option is required.

=back

=back

Returns 1 if the acq_spec is successfully created, otherwise returns undef.

=cut

=head2 extend_acq_spec

    $api->extend_acq_spec(%options);

Extends the acquisition specification (acq_spec) for the given options.

=over 4

=item * C<%options> - A hash of options. The following keys are supported:

=over 8

=item * C<cid> - The counter ID for which to extend the acq_spec. This option is required.

=item * C<rsrc_id> - The resource ID for which to extend the acq_spec. This option is required.

=item * C<acq_spec_id> - The acquisition specification ID to extend. This option is required.

=back

=back

Returns 1 if the acq_spec is successfully extended, otherwise returns undef (the cache is then invalidated).

=cut

=head2 delete_acq_spec

    $api->delete_acq_spec(rsrc_id => $rsrc_id, acq_spec_id => $acq_spec_id);

Deletes the acquisition specification C<acq_spec_id> on a best effort basis (a failure is only reported in the long output)
and removes it from the cache of the resource C<rsrc_id>. Always returns 1.

=cut

=head2 is_acq_spec_expired

    my $expired = $api->is_acq_spec_expired(acq_spec => $acq_spec);

Returns 1 if the given acq_spec has the C<EXPIRED> status or if its expiration date has passed, 0 otherwise.

=cut

=head2 get_all_acq_specs

    my $acq_specs = $api->get_all_acq_specs(rsrc_id => $rsrc_id);

Returns the acquisition specifications related to the resource C<rsrc_id>. They are read from the cache whatever its age
(each acquisition specification is checked individually by C<check_acq_spec>). When there is no cache for the resource yet, they
are looked for among all the acquisition specifications returned by the API (all pages) and stored in the cache. If a page cannot
be retrieved, the ones found so far are kept (the plugin exits only if the first page cannot be retrieved).

=cut

=head2 save_acq_specs

    $api->save_acq_specs(rsrc_id => $rsrc_id);

Writes the acquisition specifications of the resource C<rsrc_id> currently known in memory to the cache, keeping the date of the last refresh from the API.

=cut

=head2 invalidate_acq_spec

    $api->invalidate_acq_spec(rsrc_id => $rsrc_id, cid => $cid);

Marks the cached acquisition specifications of the resource C<rsrc_id> and counter C<cid> as unchecked, so they are checked
against the API on the next call to C<check_acq_spec>.

=cut

=head2 is_acq_spec_check_needed

    my $needed = $api->is_acq_spec_check_needed(acq_spec => $acq_spec);

Returns 1 if the cached acquisition specification has never been checked against the API or if its last check is older than
C<--acq-specs-cache-duration>, 0 otherwise.

=cut

=head2 refresh_acq_spec

    my $exists = $api->refresh_acq_spec(rsrc_id => $rsrc_id, acq_spec => $acq_spec);

Updates the cached acquisition specification with its current state on the vCenter side (C<GET /api/stats/acq-specs/{id}>).
Returns 0 if it does not exist anymore (it is then removed from the cache), 1 otherwise. If it could not be checked, the cached
state is kept and it will be checked again on next run.

=cut

=head2 build_invalid_response_error

    my $error = $api->build_invalid_response_error(content => $content);

Builds an API error (same structure as the errors returned by the API, with C<error_type> C<INVALID_RESPONSE>)
describing a non-JSON or empty response, including the HTTP code, message and the beginning of the content.

=cut

=head2 check_acq_spec

    $api->check_acq_spec(%options);

Checks the acquisition specification (acq\_spec) for the given options. If the acq\_spec does not exist, it creates a new one.
If the acq\_spec has expired, it is replaced (deleted, then created again) since the vCenter does not enable an expired acq\_spec again when it is extended.
If the acq\_spec is about to expire, it is extended.

=over 4

=item * C<%options> - A hash of options. The following keys are supported:

=over 8

=item * C<cid> - The counter ID for which to check the acq\_spec. This option is required.

=item * C<rsrc_id> - The resource ID for which to check the acq\_spec. This option is required.

=back

=back

Returns 1 if the acq\_spec is valid or has been successfully created/extended, undef otherwise.

=cut

=head2 get_stats

    my $value = $api->get_stats(%options);

Retrieves the latest statistics for a given resource and counter.

=over 4

=item * C<%options> - A hash of options. The following keys are supported:

=over 8

=item * C<rsrc_id> - The resource ID for which to retrieve statistics. This option is required.

=item * C<cid> - The counter ID for which to retrieve statistics. This option is required.

=back

=back

Returns the latest value for the specified resource and counter.

=cut

=head1 REST API OPTIONS

Command-line options for VMware vSphere 8 API:

=over 8

=item B<--hostname>

Define the hostname of the vSphere server.

=item B<--port>

Define the port of the vSphere server (default: 443).

=item B<--proto>

Define the protocol to use (default: https).

=item B<--username>

Define the username for authentication.

=item B<--password>

Define the password for authentication.

=item B<--vstats-interval>

Define the interval (in seconds) at which the C<vstats> must be recorded (default: 300).
Used to create entries at the C</api/stats/acq-specs> endpoint.

=item B<--vstats-duration>

Define the time (in seconds) after which the C<vstats> will stop being recorded (default: 2764800, meaning 32 days).
Used to create entries at the C</api/stats/acq-specs> endpoint.

=item B<--acq-specs-cache-duration>

Define the time (in seconds) during which an acquisition specification (C</api/stats/acq-specs> entry) kept in the cache
is trusted before being checked again against the API (default: 86400, meaning 1 day).

=item B<--timeout>

Define the timeout for API requests (default: 10 seconds).

=back

=head1 AUTHOR

Centreon

=head1 LICENSE

Licensed under the Apache License, Version 2.0.

=cut
