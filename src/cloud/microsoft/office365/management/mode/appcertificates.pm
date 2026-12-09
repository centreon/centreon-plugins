#
# Copyright 2024 Centreon (http://www.centreon.com/)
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

package cloud::microsoft::office365::management::mode::appcertificates;

use base qw(centreon::plugins::templates::counter);

use strict;
use warnings;
use centreon::plugins::constants qw(:counters :values);
use centreon::plugins::misc qw/is_excluded/;
use centreon::plugins::templates::catalog_functions qw(catalog_status_threshold_ng);
use POSIX;
use DateTime;
use MIME::Base64;
use Net::SSLeay;

my $unitdiv = { s => 1, w => 604800, d => 86400, h => 3600, m => 60 };
my $unitdiv_long = { s => 'seconds', w => 'weeks', d => 'days', h => 'hours', m => 'minutes' };

sub custom_expires_perfdata {
    my ($self, %options) = @_;

    $self->{output}->perfdata_add(
        nlabel => $self->{nlabel} . '.' . $unitdiv_long->{ $self->{instance_mode}->{option_results}->{unit} },
        unit => $self->{instance_mode}->{option_results}->{unit},
        instances => [$self->{result_values}->{appName}, $self->{result_values}->{certName}],
        value => floor($self->{result_values}->{expires_seconds} / $unitdiv->{ $self->{instance_mode}->{option_results}->{unit} }),
        warning => $self->{perfdata}->get_perfdata_for_output(label => 'warning-' . $self->{thlabel}),
        critical => $self->{perfdata}->get_perfdata_for_output(label => 'critical-' . $self->{thlabel}),
        min => 0
    );
}

sub custom_expires_threshold {
    my ($self, %options) = @_;

    return $self->{perfdata}->threshold_check(
        value => floor($self->{result_values}->{expires_seconds} / $unitdiv->{ $self->{instance_mode}->{option_results}->{unit} }),
        threshold => [
            { label => 'critical-' . $self->{thlabel}, exit_litteral => 'critical' },
            { label => 'warning-'. $self->{thlabel}, exit_litteral => 'warning' },
            { label => 'unknown-'. $self->{thlabel}, exit_litteral => 'unknown' }
        ]
    );
}

sub custom_status_output {
    my ($self, %options) = @_;

    return 'status: ' . $self->{result_values}->{status};
}

sub application_long_output {
    my ($self, %options) = @_;

    return "checking application '" . $options{instance_value}->{name} . "'";
}

sub prefix_application_output {
    my ($self, %options) = @_;

    return "application '" . $options{instance_value}->{name} . "' ";
}

sub prefix_certificate_output {
    my ($self, %options) = @_;

    return sprintf(
        "certificate '%s' [keyId: %s] ",
        $options{instance_value}->{certName},
        $options{instance_value}->{keyId}
    );
}

sub set_counters {
    my ($self, %options) = @_;

    $self->{maps_counters_type} = [
        { name => 'applications', type => 3, cb_prefix_output => 'prefix_application_output', cb_long_output => 'application_long_output', indent_long_output => '    ', message_multiple => 'All application certificates are ok',
            group => [
                { name => 'certificate', display_long => 1, cb_prefix_output => 'prefix_certificate_output',  message_multiple => 'All certificates are ok', type => 1, skipped_code => { -10 => 1 } }
            ]
        }
    ];

    $self->{maps_counters}->{certificate} = [
        { label => 'certificate-status', type => 2, critical_default => '%{status} =~ /expired/i', set => {
                key_values => [ { name => 'status' }, { name => 'appName' }, { name => 'appId' } ],
                closure_custom_output => $self->can('custom_status_output'),
                closure_custom_perfdata => sub { return 0; },
                closure_custom_threshold_check => \&catalog_status_threshold_ng
            }
        },
        { label => 'certificate-expires', nlabel => 'application.certificate.expires', set => {
                key_values => [
                    { name => 'expires_seconds' }, { name => 'expires_human' },
                    { name => 'appName' }, { name => 'appId' },
                    { name => 'certName' }, { name => 'keyId' }
                ],
                output_template => 'expires in %s',
                output_use => 'expires_human',
                closure_custom_perfdata => $self->can('custom_expires_perfdata'),
                closure_custom_threshold_check => $self->can('custom_expires_threshold')
            }
        }
    ];
}

sub new {
    my ($class, %options) = @_;
    my $self = $class->SUPER::new(package => __PACKAGE__, %options, force_new_perfdata => 1);
    bless $self, $class;

    $options{options}->add_options(arguments => {
        'include-app-name:s' => { name => 'include_app_name', default => '' },
        'exclude-app-name:s' => { name => 'exclude_app_name', default => '' },
        'unit:s'             => { name => 'unit', default => 's' }
    });

    return $self;
}

sub check_options {
    my ($self, %options) = @_;
    $self->SUPER::check_options(%options);

    if ($self->{option_results}->{unit} eq '' || !defined($unitdiv->{$self->{option_results}->{unit}})) {
        $self->{option_results}->{unit} = 's';
    }
}

sub add_credential {
    my ($self, %options) = @_;

    
}

sub manage_selection {
    my ($self, %options) = @_;

    my $results = $options{custom}->get_service_principals();

    $self->{applications} = {};
    foreach my $app (@$results) {
        next if (!defined($app->{appDisplayName}));
        next if is_excluded($app->{appDisplayName}, $self->{option_results}->{include_app_name}, $self->{option_results}->{exclude_app_name});
        next if (scalar(@{$app->{keyCredentials}}) <= 0);

        $self->{applications}->{ $app->{appId} } = {
            name => $app->{appDisplayName},
            certificate => {}
        };

        foreach my $cert (@{$app->{keyCredentials}}) {
            next if ($cert->{usage} !~ /Verify/i);

            my $cert_dec = MIME::Base64::decode_base64($cert->{key});

            my $bio = Net::SSLeay::BIO_new(Net::SSLeay::BIO_s_mem()) or 
                $self->{output}->option_exit(short_msg => "SSL read error: BIO_new");
            
            Net::SSLeay::BIO_write($bio, $cert_dec);
            my $x509 = Net::SSLeay::d2i_X509_bio($bio) 
                or $self->{output}->option_exit(short_msg => "SSL error d2i_X509_bio: " . Net::SSLeay::ERR_error_string(Net::SSLeay::ERR_get_error()));
            #Net::SSLeay::BIO_write($bio, $cert_pem);
            #my $x509 = Net::SSLeay::PEM_read_bio_X509($bio)
            #    or $self->{output}->option_exit(short_msg => "SSL error PEM_read_bio_X509: " . Net::SSLeay::ERR_error_string(Net::SSLeay::ERR_get_error()));
            Net::SSLeay::BIO_free($bio);            

            my $sha1 = Net::SSLeay::X509_get_fingerprint($x509, 'sha1');
            (my $thumbprint = uc $sha1) =~ s/://g;

            next if ($thumbprint ne $app->{preferredTokenSigningKeyThumbprint});

            # 2029-11-29T19:28:18Z
            return if (!defined($cert->{endDateTime}) || $cert->{endDateTime} !~ /^(\d+)-(\d+)-(\d+)T(\d+):(\d+):(\d+)/);

            my $dt = DateTime->new(
                year => $1,
                month => $2,
                day => $3,
                hour => $4,
                minute => $5,
                second => $6
            );
            my $elapsed = $dt->epoch() - time();
            $elapsed = 0 if ($elapsed < 0);

            $self->{applications}->{ $app->{appId} }->{certificate}->{ $cert->{keyId} } = {
                appName  => $app->{appDisplayName},
                appId    => $app->{appId},
                certName => $cert->{displayName},
                keyId    => $cert->{keyId},
                status   => $elapsed == 0 ? 'expired' : 'valid',
                expires_seconds => $elapsed,
                expires_human => centreon::plugins::misc::change_seconds(
                    value => $elapsed
                )
            }
        }
    }
}

1;

__END__

=head1 MODE

Check application certificates.

=over 8

=item B<--include-app-name>

Include application names (regexp).

=item B<--exclude-app-name>

Exclude application names (regexp).

=item B<--warning-certificate-status>

Define the conditions to match for the status to be WARNING.
You can use the following variables: %{status}, %{appId}, %{appName}, %{certName}, %{keyId}.

=item B<--critical-certificate-status>

Define the conditions to match for the status to be CRITICAL (default: '%{status} =~ /expired/i').
You can use the following variables:  %{status}, %{appId}, %{appName}, %{certName}, %{keyId}.

=item B<--unit>

Select the time unit for the expiration thresholds. May be 's' for seconds, 'm' for minutes, 'h' for hours, 'd' for days, 'w' for weeks. Default is secondss.

=item B<--warning-certificate-expires>

Threshold.

=item B<--critical-certificate-expires>

Threshold.

=back

=cut
