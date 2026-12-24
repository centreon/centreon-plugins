use strict;
use warnings;
use Test2::V0;
use FindBin;
use lib "$FindBin::RealBin/../../../../../../src";
use os::linux::local::mode::traffic;

# 'ip -s address' counts bytes: 125 MB in 10 seconds are 100 Mb/s
my $counter = { instance => 'eth0', result_values => {} };
os::linux::local::mode::traffic::custom_traffic_calc(
    $counter,
    old_datas => { eth0_in => 0 },
    new_datas => { eth0_in => 125_000_000, eth0_speed_in => 1_000_000_000, eth0_display => 'eth0' },
    delta_time => 10,
    extra_options => { label_ref => 'in' }
);
is($counter->{result_values}->{traffic_per_seconds}, 100_000_000, 'traffic is in bits per second');
is($counter->{result_values}->{traffic_prct}, 10, 'percentage is relative to the speed in bits');

done_testing();
