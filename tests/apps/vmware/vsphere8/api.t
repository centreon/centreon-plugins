use strict;
use warnings;
use Test2::V0;
use FindBin;
use MIME::Base64 qw(decode_base64);
use lib "$FindBin::RealBin/../../../../src";
use apps::vmware::vsphere8::custom::api;


# Mock options class
{
    package MockOptions;
    sub new { bless {}, shift }
    sub add_options { }
    sub add_help { }
}

{
    package MockOutput;
    sub new { bless {}, shift }
    sub add_option_msg { }
    sub option_exit { }

}

{
    package MockHttp;
    sub new { bless { requests => [] }, shift }
    sub request {
        my ($self, %options) = @_;
        push @{$self->{requests}}, \%options;
        return '"abcdef00-0000-0000-0000-000000000001"';
    }
}

{
    package MockTokenCache;
    sub new { bless {}, shift }
    sub read { 0 }
    sub get { undef }
    sub write { }
}

# Output that stops the execution like the real one does, so the exit message can be checked
{
    package DyingOutput;
    sub new { bless { long_msg => [] }, shift }
    sub add_option_msg {
        my ($self, %options) = @_;
        push @{$self->{long_msg}}, $options{long_msg} if (defined($options{long_msg}));
        $self->{short_msg} = $options{short_msg} if (defined($options{short_msg}));
    }
    sub option_exit {
        my ($self, %options) = @_;
        die 'OPTION_EXIT: ' . ($options{short_msg} // $self->{short_msg} // '') . "\n";
    }
}

# HTTP backend returning a queue of predefined responses
{
    package QueueHttp;
    sub new {
        my ($class, @responses) = @_;
        bless { requests => [], responses => [ @responses ], code => 200, message => 'OK' }, $class;
    }
    sub request {
        my ($self, %options) = @_;
        push @{$self->{requests}}, \%options;
        my $response = shift @{$self->{responses}} // { code => 404, content => '' };
        $self->{code}    = $response->{code};
        $self->{message} = $response->{message} // ($response->{code} =~ /^2/ ? 'OK' : 'Error');
        return $response->{content};
    }
    sub get_code { $_[0]->{code} }
    sub get_message { $_[0]->{message} }
    sub calls {
        my ($self) = @_;
        return [ map { $_->{method} . ' ' . $_->{url_path} } @{$self->{requests}} ];
    }
}

# In-memory statefile
{
    package MemoryStatefile;
    sub new {
        my ($class, %files) = @_;
        bless { files => { %files } }, $class;
    }
    sub read {
        my ($self, %options) = @_;
        $self->{current} = $options{statefile};
        return defined($self->{files}->{ $self->{current} }) ? 1 : 0;
    }
    sub get {
        my ($self, %options) = @_;
        return $self->{files}->{ $self->{current} }->{ $options{name} };
    }
    sub write {
        my ($self, %options) = @_;
        $self->{files}->{ $self->{current} } = $options{data};
    }
    sub content {
        my ($self) = @_;
        return $self->{files}->{ $self->{current} };
    }
}

{
    package ValidTokenCache;
    sub new { bless {}, shift }
    sub read { 1 }
    sub get { 'abcdef00-0000-0000-0000-000000000001' }
    sub write { }
}

sub build_api {
    my (%options) = @_;

    my $api = apps::vmware::vsphere8::custom::api->new(
        options => MockOptions->new(),
        output  => DyingOutput->new()
    );
    $api->{hostname}                 = 'localhost';
    $api->{port}                     = 3000;
    $api->{username}                 = 'login';
    $api->{password}                 = 'password';
    $api->{vstats_interval}          = 300;
    $api->{vstats_duration}          = 2764800;
    $api->{acq_specs_cache_duration} = 86400;
    $api->{settings_done}            = 1;
    $api->{http}                     = QueueHttp->new(@{$options{responses} // []});
    $api->{token_cache}              = ValidTokenCache->new();
    $api->{acq_specs_cache}          = MemoryStatefile->new();
    if (defined($options{cached_specs})) {
        $api->{acq_specs_cache}->{files}->{ $api->get_acq_specs_statefile_name(rsrc_id => 'host-22') } = $options{cached_specs};
    }

    return $api;
}

sub build_spec {
    my (%options) = @_;

    return {
        id         => $options{id},
        status     => $options{status} // 'ENABLED',
        expiration => $options{expiration},
        interval   => 300,
        counters   => { cid_mid => { cid => $options{cid} // 'cpu.capacity.usage.HOST', mid => '' }, set_id => '' },
        resources  => [ { predicate => 'EQUAL', scheme => 'moid', type => 'HOST', id_value => 'host-22' } ],
        # recently checked against the API unless told otherwise
        exists($options{checked}) ? (defined($options{checked}) ? (checked => $options{checked}) : ()) : (checked => time() - 60)
    };
}

sub acq_specs_page {
    my (%options) = @_;

    return {
        code    => 200,
        content => apps::vmware::vsphere8::custom::api::json_encode({
            acq_specs => $options{specs},
            defined($options{next}) ? (next => $options{next}) : ()
        })
    };
}

sub test_invalid_responses {
    my $api = build_api(responses => [
        { code => 503, message => 'Service Unavailable', content => "The vCenter service is currently unavailable.\nPlease retry later." }
    ]);
    like(
        dies { $api->get_hosts() },
        qr/OPTION_EXIT: API returned an error of type INVALID_RESPONSE when requesting endpoint'\/vcenter\/host'.*code: '503'.*The vCenter service is currently unavailable/,
        'HTTP 503 with a text body leads to a clean error instead of a Perl error'
    );

    $api = build_api(responses => [ { code => 200, content => '' } ]);
    like(dies { $api->get_hosts() }, qr/INVALID_RESPONSE.*code: '200'/, 'empty response leads to a clean error');

    $api = build_api(responses => [ { code => 200, content => '"green"' } ]);
    is($api->request_api(endpoint => '/appliance/health/system'), '"green"', 'a single JSON value is still returned as is');

    $api = build_api(responses => [ { code => 503, content => 'The vCenter service is currently unavailable.' } ]);
    my $response = $api->request_api(endpoint => '/vcenter/vm/vm-1', no_fail => 1);
    is($response->{error_type}, 'INVALID_RESPONSE', 'with no_fail, the error is returned to the caller');
}

sub test_acq_specs_cache {
    # recent cache using the existing statefile format: no API call
    my $api = build_api(cached_specs => {
        updated   => time() - 60,
        acq_specs => [ build_spec(id => '42', expiration => time() + 86400) ]
    });
    is($api->check_acq_spec(rsrc_id => 'host-22', cid => 'cpu.capacity.usage.HOST'), 1, 'valid cached acq_spec is accepted');
    is($api->{http}->calls(), [], 'no API call when the cache is recent and the acq_spec is valid');

    # acq_spec not checked for a long time (or cached by a previous version of the plugin): it is checked by its ID only,
    # all the acq_specs are not listed again
    for my $checked (time() - 86400 * 2, undef) {
        my $label = defined($checked) ? 'outdated check' : 'never checked';
        $api = build_api(
            cached_specs => { updated => time() - 86400 * 40, acq_specs => [ build_spec(id => '42', expiration => time() + 86400, checked => $checked) ] },
            responses    => [ { code => 200, content => '{"status": "EXPIRED", "expiration": ' . (time() - 600) . '}' }, { code => 204, content => '' }, { code => 201, content => '"43"' } ]
        );
        is($api->check_acq_spec(rsrc_id => 'host-22', cid => 'cpu.capacity.usage.HOST'), 1, "$label: acq_spec is checked");
        is(
            $api->{http}->calls(),
            [ 'GET /api/stats/acq-specs/42', 'DELETE /api/stats/acq-specs/42', 'POST /api/stats/acq-specs/' ],
            "$label: acq_spec checked by its ID and replaced since it has expired on the vCenter side"
        );
        is([ map { $_->{id} } @{$api->{acq_specs_cache}->content()->{acq_specs}} ], [ '43' ], "$label: cache contains the new acq_spec");
    }

    # acq_spec deleted on the vCenter side: it is created again
    $api = build_api(
        cached_specs => { updated => time() - 60, acq_specs => [ build_spec(id => '42', expiration => time() + 86400, checked => 0) ] },
        responses    => [ { code => 404, content => '{"error_type": "NOT_FOUND", "messages": []}' }, { code => 201, content => '"44"' } ]
    );
    is($api->check_acq_spec(rsrc_id => 'host-22', cid => 'cpu.capacity.usage.HOST'), 1, 'deleted acq_spec is handled');
    is($api->{http}->calls(), [ 'GET /api/stats/acq-specs/42', 'POST /api/stats/acq-specs/' ], 'deleted acq_spec is created again');

    # acq_spec that cannot be checked (vCenter unavailable): the cached state is used and it will be checked on next run
    $api = build_api(
        cached_specs => { updated => time() - 60, acq_specs => [ build_spec(id => '42', expiration => time() + 86400, checked => 0) ] },
        responses    => [ { code => 503, content => 'The vCenter service is currently unavailable.' } ]
    );
    is($api->check_acq_spec(rsrc_id => 'host-22', cid => 'cpu.capacity.usage.HOST'), 1, 'acq_spec that cannot be checked is used');
    is($api->{http}->calls(), [ 'GET /api/stats/acq-specs/42' ], 'no other API call');
    is($api->{acq_specs_cache}->content()->{acq_specs}->[0]->{checked}, 0, 'acq_spec will be checked again on next run');

    # no cache yet: all the pages are read
    my $other = build_spec(id => '50', expiration => time() + 86400);
    $other->{resources}->[0]->{id_value} = 'host-99';
    $api = build_api(responses => [
        acq_specs_page(specs => [ $other ], next => '1059'),
        acq_specs_page(specs => [ build_spec(id => '42', expiration => time() + 86400, checked => undef) ])
    ]);
    is($api->check_acq_spec(rsrc_id => 'host-22', cid => 'cpu.capacity.usage.HOST'), 1, 'acq_spec found among all the acq_specs');
    is($api->{http}->calls(), [ 'GET /api/stats/acq-specs', 'GET /api/stats/acq-specs' ], 'all the pages are read');
    is($api->{http}->{requests}->[1]->{get_param}, [ 'page=1059' ], 'second page requested');
    is([ map { $_->{id} } @{$api->{acq_specs_cache}->content()->{acq_specs}} ], [ '42' ], 'only the acq_specs of the resource are cached');

    # no cache yet and a page times out: the acq_specs found so far are kept instead of failing
    $api = build_api(responses => [
        acq_specs_page(specs => [ build_spec(id => '42', expiration => time() + 86400, checked => undef) ], next => '4414'),
        { code => 503, message => 'Service Unavailable', content => 'The vCenter service is currently unavailable.' }
    ]);
    is($api->check_acq_spec(rsrc_id => 'host-22', cid => 'cpu.capacity.usage.HOST'), 1, 'page timeout does not make the check fail');
    is($api->{http}->calls(), [ 'GET /api/stats/acq-specs', 'GET /api/stats/acq-specs' ], 'no other API call');
    is([ map { $_->{id} } @{$api->{acq_specs_cache}->content()->{acq_specs}} ], [ '42' ], 'acq_specs found so far are cached');
    ok((grep { /Could not get all the acq_specs \(stopped after 1 page\(s\)\)/ } @{$api->{output}->{long_msg}}), 'incomplete listing reported in long output');

    # no cache yet and the first page fails: nothing can be decided
    $api = build_api(responses => [ { code => 503, content => 'The vCenter service is currently unavailable.' } ]);
    like(
        dies { $api->check_acq_spec(rsrc_id => 'host-22', cid => 'cpu.capacity.usage.HOST') },
        qr/INVALID_RESPONSE when requesting endpoint'\/stats\/acq-specs'.*code: '503'/,
        'first page failure is reported'
    );

    # the cache is updated when an acq_spec is created, so it is not created again on next run
    $api = build_api(
        cached_specs => { updated => time() - 60, acq_specs => [] },
        responses    => [ { code => 201, content => '"101"' } ]
    );
    is($api->check_acq_spec(rsrc_id => 'host-22', cid => 'cpu.capacity.usage.HOST'), 1, 'missing acq_spec is created');
    is($api->{http}->calls(), [ 'POST /api/stats/acq-specs/' ], 'acq_spec created');
    my $saved = $api->{acq_specs_cache}->content()->{acq_specs};
    is(scalar(@$saved), 1, 'created acq_spec is stored in the cache');
    is($saved->[0]->{id}, '101', 'created acq_spec is stored with its ID');
    is($saved->[0]->{status}, 'ENABLED', 'created acq_spec is stored as ENABLED');
}

sub test_expired_acq_spec {
    my $api = build_api(
        cached_specs => {
            updated   => time() - 60,
            acq_specs => [ build_spec(id => '273', status => 'EXPIRED', expiration => time() - 3600) ]
        },
        responses => [ { code => 204, content => '' }, { code => 201, content => '"301"' } ]
    );
    is($api->check_acq_spec(rsrc_id => 'host-22', cid => 'cpu.capacity.usage.HOST'), 1, 'expired acq_spec is handled');
    is(
        $api->{http}->calls(),
        [ 'DELETE /api/stats/acq-specs/273', 'POST /api/stats/acq-specs/' ],
        'expired acq_spec is replaced instead of being extended'
    );
    my $saved = $api->{acq_specs_cache}->content()->{acq_specs};
    is([ map { $_->{id} } @$saved ], [ '301' ], 'cache only contains the new acq_spec');

    # a failed deletion must not prevent the creation of the new acq_spec
    $api = build_api(
        cached_specs => {
            updated   => time() - 60,
            acq_specs => [ build_spec(id => '273', status => 'ENABLED', expiration => time() - 60) ]
        },
        responses => [ { code => 403, content => '{"error_type": "UNAUTHORIZED", "messages": []}' }, { code => 201, content => '"302"' } ]
    );
    is($api->check_acq_spec(rsrc_id => 'host-22', cid => 'cpu.capacity.usage.HOST'), 1, 'acq_spec past its expiration date is handled');
    is($api->{http}->calls(), [ 'DELETE /api/stats/acq-specs/273', 'POST /api/stats/acq-specs/' ], 'acq_spec replaced even if the deletion fails');

    # an active acq_spec is preferred to an expired one
    $api = build_api(cached_specs => {
        updated   => time() - 60,
        acq_specs => [
            build_spec(id => '273', status => 'EXPIRED', expiration => time() - 3600),
            build_spec(id => '301', expiration => time() + 86400)
        ]
    });
    is($api->get_acq_spec(rsrc_id => 'host-22', cid => 'cpu.capacity.usage.HOST')->{id}, '301', 'active acq_spec is preferred');
}

sub test_extend_acq_spec {
    my $api = build_api(
        cached_specs => { updated => time() - 60, acq_specs => [ build_spec(id => '42', expiration => time() + 600) ] },
        responses    => [ { code => 204, content => '' } ]
    );
    is($api->check_acq_spec(rsrc_id => 'host-22', cid => 'cpu.capacity.usage.HOST'), 1, 'acq_spec about to expire is extended');
    is($api->{http}->calls(), [ 'PATCH /api/stats/acq-specs/42' ], 'acq_spec extended');
    ok($api->{acq_specs_cache}->content()->{acq_specs}->[0]->{expiration} > time() + 86400, 'new expiration date stored in the cache');

    $api = build_api(
        cached_specs => { updated => time() - 60, acq_specs => [ build_spec(id => '42', expiration => time() + 600) ] },
        responses    => [ { code => 503, content => 'The vCenter service is currently unavailable.' } ]
    );
    is($api->check_acq_spec(rsrc_id => 'host-22', cid => 'cpu.capacity.usage.HOST'), undef, 'failed extension is reported');
    like($api->{output}->{short_msg}, qr/Failed to extend acq_spec 42 \[code: '503'\]/, 'failed extension message');
    is($api->{acq_specs_cache}->content()->{acq_specs}->[0]->{checked}, 0, 'acq_spec will be checked against the API after a failed extension');
    is($api->{acq_specs_cache}->content()->{acq_specs}->[0]->{id}, '42', 'cache is not wiped after a failed extension');
}

sub test_stats_without_counters {
    my $api = build_api(
        cached_specs => { updated => time() - 60, acq_specs => [ build_spec(id => '42', expiration => time() + 86400) ] },
        responses    => [ {
            code    => 400,
            content => '{"messages": [{"args": [], "id": "com.vmware.vstats.data_points_invalid_counter_filter", '
                . '"default_message": "Invalid data points filter: found empty set of Counters for provided set of (cid,metric,types,resources)"}]}'
        } ]
    );
    like(
        dies { $api->get_stats(rsrc_id => 'host-22', cid => 'cpu.capacity.usage.HOST') },
        qr/No stats found\. Error: Invalid data points filter: found empty set of Counters/,
        'stats error is reported'
    );
    is($api->{acq_specs_cache}->content()->{acq_specs}->[0]->{checked}, 0, 'acq_spec will be checked against the API on next run');
    my $calls = $api->{http}->calls();
    is(scalar(@$calls), 1, 'acq_specs are not listed again');
    like($calls->[0], qr{^GET /api/stats/data/dp\?}, 'only the stats were requested');
}

sub test_authorization_header {
    my ($username, $password, $description) = @_;

    my $api = apps::vmware::vsphere8::custom::api->new(
        options => MockOptions->new(),
        output  => MockOutput->new()
    );
    $api->{hostname}      = 'localhost';
    $api->{port}          = 3000;
    $api->{username}      = $username;
    $api->{password}      = $password;
    $api->{http}          = MockHttp->new();
    $api->{token_cache}   = MockTokenCache->new();
    $api->{settings_done} = 1;

    is($api->get_token(), 'abcdef00-0000-0000-0000-000000000001', "$description: token returned");

    my ($auth_header) = grep { /^Authorization:/ } @{$api->{http}->{requests}->[0]->{header}};
    unlike($auth_header, qr/\n/, "$description: Authorization header is a single line");
    my ($auth_string) = $auth_header =~ m{^Authorization: Basic ([A-Za-z0-9+/]+=*)$};
    ok(defined($auth_string), "$description: Authorization header is a Basic one");
    # decode_base64 ignores newlines, hence the single line check above
    is(decode_base64($auth_string // ''), "$username:$password", "$description: credentials decoded from the header");
}

sub process_test {
    my ($hostname, $port, $proto, $url_path, $timeout, $username, $password) = @_;

    # Create mock object
    my $options = MockOptions->new();
    my $output  = MockOutput->new();

    # Add options to the $options hashref
    $options->{hostname}    = $hostname;
    $options->{port}        = $port;
    $options->{proto}       = $proto;
    $options->{timeout}     = $timeout;
    $options->{username}    = $username;
    $options->{password}    = $password;

    # Test object creation
    my $api;
    eval {
        $api = apps::vmware::vsphere8::custom::api->new(
            options => $options,
            output => $output
        );
    };
    ok(!$@, 'Object creation without errors');

    # Test if the object is blessed correctly
    is(ref($api), 'apps::vmware::vsphere8::custom::api', 'Object is of correct class');

    # Test if the object has the expected attributes
    can_ok($api, qw(new set_options check_options));

    $api->set_options(option_results => $options);
    # Verify that option_results is set correctly
    is($api->{option_results}, $options, 'option_results set correctly');

    # Test check_options method
    eval { $api->check_options(option_results => $options) };
    ok(!$@, 'check_options method executed without errors');

    is($api->{hostname},    $hostname,  'hostname set correctly');
    is($api->{port},        defined($port)      ? $port     : 443,      'port set correctly');
    is($api->{proto},       defined($proto)     ? $proto    : 'https',  'proto set correctly');
    is($api->{timeout},     defined($timeout)   ? $timeout  : 10,       'timeout set correctly');
    is($api->{username},    defined($username)  ? $username : '',       'username set correctly');
    is($api->{password},    defined($password)  ? $password : '',       'password set correctly');

}

sub main {
    #process_test('localhost', 443, 'https', '/v2', 10, 'user', 'pass');
    process_test('localhost', 3000, 'http', undef, 10, 'login', 'password');

    test_authorization_header('login', 'password', 'short credentials');
    # 83 characters: encode_base64 wraps its output beyond 57 input characters
    test_authorization_header('user@vsphere.local', 'abcdefgh' x 8, 'long credentials');

    test_invalid_responses();
    test_acq_specs_cache();
    test_expired_acq_spec();
    test_extend_acq_spec();
    test_stats_without_counters();
}

main();

done_testing();


__END__



# Test check_options method with missing username
$option_results = {
    hostname => 'localhost',
    port => 443,
    proto => 'https',
    url_path => '/v2',
    timeout => 10,
    password => 'pass'
};
$api->set_options(option_results => $option_results);
eval { $api->check_options() };
like($@, qr/Need to specify --username option/, 'Missing username handled correctly');

# Test check_options method with missing password
$option_results = {
    hostname => 'localhost',
    port => 443,
    proto => 'https',
    url_path => '/v2',
    timeout => 10,
    username => 'user'
};
$api->set_options(option_results => $option_results);
eval { $api->check_options() };
like($@, qr/Need to specify --password option/, 'Missing password handled correctly');


done_testing();
