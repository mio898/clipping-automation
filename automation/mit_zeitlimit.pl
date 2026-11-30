#!/usr/bin/perl
# Aufruf: perl mit_zeitlimit.pl <sekunden> <befehl...>
# Startet den Befehl in eigener Prozessgruppe und beendet die GANZE Gruppe (inkl. yt-dlp/ffmpeg), wenn die Zeit um ist.
# (2026-11-30: die alte alarm/system-Variante griff nicht, weil Perl das Signal erst nach Ende von system() ausführt)
use strict; use POSIX ":sys_wait_h";
my $limit = shift; my $pid = fork();
die "fork: $!" unless defined $pid;
if ($pid == 0) { setpgrp(0, 0); exec @ARGV or exit 127; }
my $ende = time + $limit;
while (1) {
  my $r = waitpid($pid, WNOHANG);
  exit($? >> 8) if $r == $pid;
  if (time >= $ende) { kill 'TERM', -$pid; sleep 5; kill 'KILL', -$pid; waitpid($pid, 0); print STDERR "Zeitlimit $limit s überschritten – abgebrochen\n"; exit 124; }
  sleep 2;
}
