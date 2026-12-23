use strict;
use warnings;
use Test2::V0;
use FindBin;
use lib "$FindBin::RealBin/../../../../src";

# URI::Encode is not available in all the unit test environments, and the URL is not tested here.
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

# Azure returns one point per interval, with one value per requested aggregation.
my $response = {
    value => [
        {
            name => { value => 'AverageBandwidth', localizedValue => 'Average Bandwidth' },
            timeseries => [
                {
                    data => [
                        { average => 50, minimum => 10, maximum => 80, total => 100 },
                        { average => 70, minimum => 20, maximum => 90, total => 140 }
                    ]
                }
            ]
        },
        {
            name => { value => 'P2SConnectionCount', localizedValue => 'P2S Connection Count' },
            timeseries => [ { data => [ { total => 3 }, { total => 4 } ] } ]
        }
    ]
};

{
    no warnings 'redefine';
    *cloud::azure::custom::api::request_api = sub { return $response };
    *cloud::azure::custom::azcli::execute = sub { return $response };
}

foreach my $class ('cloud::azure::custom::api', 'cloud::azure::custom::azcli') {
    my $custom = bless {
        management_endpoint => 'https://management.example.com',
        subscription        => 'subscription1',
        api_version         => '2018-01-01'
    }, $class;

    my ($results) = $custom->azure_get_metrics(
        aggregations       => ['Average', 'Minimum', 'Maximum', 'Total'],
        metrics            => ['AverageBandwidth', 'P2SConnectionCount'],
        resource           => 'gateway1',
        resource_group     => 'rg1',
        resource_namespace => 'Microsoft.Network',
        resource_type      => 'virtualNetworkGateways',
        timeframe          => 900,
        interval           => 'PT5M'
    );

    my $bandwidth = $results->{averagebandwidth};
    is($bandwidth->{average}, 60, "$class: average is not affected by the total aggregation");
    is($bandwidth->{total}, 240, "$class: total is the sum of the points");
    is($bandwidth->{minimum}, 10, "$class: minimum");
    is($bandwidth->{maximum}, 90, "$class: maximum");

    my $connections = $results->{p2sconnectioncount};
    is($connections->{total}, 7, "$class: total without average");
    is($connections->{average}, undef, "$class: no average when it is not returned");
}

done_testing();
