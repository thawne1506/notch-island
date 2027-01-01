# Runs a function of NotchIslandQueue.so: prints the Now Playing app's queue
# ("get") or plays an item of it ("play"; the item in NI_QUEUE_ITEM).
#
#   /usr/bin/perl notchisland-queue.pl /path/to/NotchIslandQueue.so get|play
#
# MediaRemote answers only Apple's own processes since macOS 15.4, so the
# bundle runs inside the system perl. Parameters come from the environment;
# see NotchIslandQueue.m (mediaremote-adapter/queue) for what each reads.

use strict;
use warnings;
use DynaLoader;

my ($bundle, $function) = @ARGV;
die "usage: notchisland-queue.pl BUNDLE get|play\n"
  unless defined $bundle && -e $bundle && defined $function
  && ($function eq 'get' || $function eq 'play');

my $handle = DynaLoader::dl_load_file($bundle, 0)
  or die "failed to load $bundle\n";
my $symbol = DynaLoader::dl_find_symbol($handle, "queue_${function}_env")
  or die "missing queue_${function}_env\n";
DynaLoader::dl_install_xsub('main::run', $symbol);
main::run();
