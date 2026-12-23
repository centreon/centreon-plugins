use strict;
use warnings;
use Test2::V0;
use FindBin;
use lib "$FindBin::RealBin/../../../../src";

# URI::Encode is not available in all the unit test environments, and the encoding is not tested here.
BEGIN {
    if (!eval { require URI::Encode; 1 }) {
        $INC{'URI/Encode.pm'} = 1;
        no strict 'refs';
        *{'URI::Encode::new'} = sub { return bless {}, shift };
        *{'URI::Encode::encode'} = sub { return $_[1] };
    }
}

use cloud::azure::custom::api;
use cloud::azure::custom::azcli;

# One series of 1 transaction for each value of the dimension.
use constant SERIES => 25;

# Simulate Azure: when a filter is set, only the first "top" series are returned (10 by default).
sub get_response {
    my ($top) = @_;

    $top = 10 if (!defined($top));
    my $count = $top < SERIES ? $top : SERIES;
    return {
        value => [
            {
                name       => { value => 'Transactions', localizedValue => 'Transactions' },
                timeseries => [ map { { data => [ { total => 1 } ] } } (1..$count) ]
            }
        ]
    };
}

my $request;
{
    no warnings 'redefine';
    *cloud::azure::custom::api::request_api = sub {
        my ($self, %options) = @_;

        $request = $options{full_url};
        return get_response($request =~ /[?&]top=(\d+)/ ? $1 : undef);
    };
    *cloud::azure::custom::azcli::execute = sub {
        my ($self, %options) = @_;

        $request = $options{cmd_options};
        return get_response($request =~ / --top (\d+)/ ? $1 : undef);
    };
}

foreach my $class ('cloud::azure::custom::api', 'cloud::azure::custom::azcli') {
    my $custom = bless {
        management_endpoint => 'https://management.example.com',
        subscription        => 'subscription1',
        api_version         => '2018-01-01'
    }, $class;

    my %query = (
        aggregations       => ['Total'],
        metrics            => ['Transactions'],
        resource           => 'storage1',
        resource_group     => 'rg1',
        resource_namespace => 'Microsoft.Storage',
        resource_type      => 'storageAccounts',
        timeframe          => 900,
        interval           => 'PT5M'
    );

    my ($results) = $custom->azure_get_metrics(%query, dimension => "ApiName eq '*'");
    is($results->{transactions}->{total}, SERIES, "$class: all the series are read with a filter");
    like($request, qr/filter.+ApiName eq '\*'/, "$class: the filter is sent");

    $custom->azure_get_metrics(%query);
    unlike($request, qr/top/, "$class: top is only sent with a filter, as documented");
}

done_testing();
