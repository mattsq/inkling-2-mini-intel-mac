# usage: perl run.pl LIBDIR|- SECONDS cmd...   (sets DYLD_LIBRARY_PATH inside perl, so SIP does not strip it)
my $lib = shift; my $secs = shift;
$ENV{DYLD_LIBRARY_PATH} = $lib if $lib ne "-";
alarm($secs); exec(@ARGV) or die "exec failed: $!";
