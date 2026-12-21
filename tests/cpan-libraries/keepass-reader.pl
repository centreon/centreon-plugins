#!/usr/bin/perl

use strict;
use warnings;
use File::Temp qw(tempfile);
use KeePass::Reader;

# Loading KeePass::Reader pulls in all its runtime dependencies
# (CryptX, Crypt::Argon2, XML::LibXML::Simple...).
my $keepass = KeePass::Reader->new();

# A file that is not a KeePass database must be rejected with an error message
my ($fh, $filename) = tempfile(UNLINK => 1);
print $fh "not a keepass database\n";
close($fh);

my $content = $keepass->load_db(file => $filename, password => 'secret');
if (defined($content)) {
    print "Unexpected content returned for an invalid database.\n";
    exit(1);
}

my $error = $keepass->error();
if (!defined($error) || $error !~ /Not a KeePass database/) {
    print "Unexpected error message: " . (defined($error) ? $error : 'undef') . "\n";
    exit(1);
}

print "KeePass::Reader correctly rejected an invalid database: $error\n";
