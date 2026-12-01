#!/usr/bin/perl
# Machine-wide lock for builds and timing runs, with a fair queue (hunt6, 28 Nov).
# - Mutual exclusion: a kernel file lock (flock) on hunt6/shared/bench.lockfile, held on a descriptor that the command and all its
#   children inherit, so it lasts exactly as long as any of them runs and frees itself if they die.
# - Fairness: every waiter keeps a ticket in hunt6/shared/queue/ (touched every second while waiting). When the lock is free, the
#   next run goes to the oldest ticket of an agent other than the one that ran last, if there is one, else to the oldest ticket.
#   So two agents that both want the machine alternate run by run.
# - Fail fast: if the lock file or the queue can't be written from here (for example a sandbox without access), it exits 125 at
#   once with a message instead of waiting.
# - Agents' runs are capped at 1800 s (30 min; 1200 s before round 12); the orchestrator's names (review, deploy, orchestrator, quick, coord) are not.
# - On time-out the whole process group is stopped. The log is hunt6/shared/bench-log.txt, with each run's wait.
use strict; use warnings; use Fcntl qw(:flock); use POSIX qw(strftime); use Time::HiRes qw(time sleep);
my ($secs, @cmd) = @ARGV;
die "usage: run-locked.sh SECONDS command [args...]\n" unless defined $secs && $secs =~ /^\d+$/ && @cmd;
my $dir = "$ENV{HOME}/inkling-2-mini/hunt6/shared"; my $q = "$dir/queue"; my $agent = $ENV{AGENT} // '?';
$agent =~ s/[^A-Za-z0-9_.-]/_/g;
my %free = map { $_ => 1 } qw(review deploy orchestrator quick coord);
sub logline { open(my $l, '>>', "$dir/bench-log.txt") or return; print $l strftime('%H:%M:%S', localtime), " $_[0]\n"; close $l; }
if (!$free{$agent} && $secs > 1800) { logline("note  $agent asked for $secs s, capped at 1800 s"); $secs = 1800; }
$^F = 1023;                                        # descriptors stay open across exec, so children hold the lock too
my $lk;
unless (open($lk, '>>', "$dir/bench.lockfile")) {
    print STDERR "run-locked: cannot open $dir/bench.lockfile ($!). This folder must be writable from where you run; use the absolute path $dir/run-locked.sh. Not waiting.\n";
    exit 125;
}
my $t0 = time; my $ticket = sprintf("%s/%017.6f-%s-%d", $q, $t0, $agent, $$);
unless (open(my $tf, '>', $ticket)) {
    print STDERR "run-locked: cannot write a queue ticket in $q ($!). Not waiting.\n"; exit 125;
} else { print $tf "$agent $$ @cmd\n"; close $tf; }
$SIG{INT} = $SIG{TERM} = sub { unlink $ticket; exit 130; };
sub last_agent { open(my $f, '<', "$dir/last-agent") or return ''; my $a = <$f> // ''; chomp $a; return $a; }
my $got = 0;
while (!$got) {
    utime(undef, undef, $ticket);
    my $now = time; my @t;
    opendir(my $dh, $q) or do { print STDERR "run-locked: cannot read $q ($!)\n"; unlink $ticket; exit 125; };
    for my $n (sort grep { /^\d/ } readdir $dh) {
        my $p = "$q/$n"; my @st = stat $p or next;
        if ($now - $st[9] > 30) { unlink $p; next; }             # a waiter that stopped touching its ticket has gone
        my ($ts, $a, $pid) = $n =~ /^([\d.]+)-(.+)-(\d+)$/ or next;
        push @t, [$n, $a];
    }
    closedir $dh;
    my $last = last_agent();
    my @others = grep { $_->[1] ne $last } @t;
    my $next = @others ? $others[0] : $t[0];
    if ($next && "$q/$next->[0]" eq $ticket && flock($lk, LOCK_EX | LOCK_NB)) { $got = 1; last; }
    sleep 0.5;
}
unlink $ticket;
if (open(my $f, '>', "$dir/last-agent")) { print $f "$agent\n"; close $f; }
my $waited = int(time - $t0 + 0.5);
logline("start $agent ($secs s, waited $waited s): @cmd");
my $pid = fork(); die "fork: $!\n" unless defined $pid;
if ($pid == 0) { setpgrp(0, 0); exec { $cmd[0] } @cmd or die "exec failed: $!\n"; }
my $timed_out = 0;
$SIG{ALRM} = sub { $timed_out = 1; kill 'TERM', -$pid; sleep 5; kill 'KILL', -$pid; };
$SIG{INT} = $SIG{TERM} = sub { kill 'TERM', -$pid; };
alarm $secs; waitpid($pid, 0); my $st = $?; alarm 0;
my $rc = $timed_out ? 124 : ($st & 127 ? 128 + ($st & 127) : $st >> 8);
logline("end   $agent exit $rc" . ($timed_out ? " (timed out after $secs s, process group stopped)" : ""));
exit $rc;
