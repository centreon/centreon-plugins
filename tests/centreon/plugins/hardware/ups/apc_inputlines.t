use strict;
use warnings;
use Test2::V0;
use Test2::Mock;
use FindBin;
use lib "$FindBin::RealBin/../../../../../src";
use centreon::plugins::options;
use centreon::plugins::output;
use hardware::ups::apc::snmp::mode::inputlines;

{
    package TestAPCSNMP;
    sub get_leef { return {}; }
    sub get_table { return {}; }
    sub map_instance {
        my ($self) = @_;
        return {
            upsAdvInputLineVoltage => $self->{voltage},
            upsAdvInputFrequency => 50,
            upsAdvInputLineFailCause => 'rateOfVoltageChange',
            upsAdvConfigHighTransferVolt => 253,
            upsAdvConfigLowTransferVolt => 208
        };
    }
}

sub run_mode {
    my ($voltage, @args) = @_;

    local @ARGV = @args;
    my $options = centreon::plugins::options->new();
    my $output = centreon::plugins::output->new(options => $options);
    $options->set_output(output => $output);
    $output->parameter(attr => 'noexit_die', value => 1);
    my $mock = Test2::Mock->new(
        class => 'centreon::plugins::output',
        override => [ display => sub { } ]
    );
    my $mode = hardware::ups::apc::snmp::mode::inputlines->new(options => $options, output => $output, mode => 'input-lines');
    $options->parse_options();
    $mode->check_options(option_results => $options->get_options());
    eval { $mode->run(snmp => bless({ voltage => $voltage }, 'TestAPCSNMP')) };

    my ($perfdata) = grep { $_->{label} eq 'lines.input.voltage.volt' } @{$output->{perfdatas}};
    return [ $output->get_litteral_status(), $perfdata->{critical} ];
}

is(run_mode(0), [ 'CRITICAL', '208:253' ], 'voltage below the transfer range is critical');
is(run_mode(220), [ 'OK', '208:253' ], 'voltage inside the transfer range is ok');
is(run_mode(0, '--critical-voltage=:10'), [ 'OK', '0:10' ], 'a user threshold replaces the automatic one');

done_testing();
