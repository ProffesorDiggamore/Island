#!/usr/bin/perl
# Loads the adapter dylib into this (Apple-signed) perl process and hands control to it.
use strict;
use warnings;
use DynaLoader;
my $lib = shift @ARGV or die "usage: island-adapter.pl <dylib>\n";
my $h = DynaLoader::dl_load_file($lib, 0) or die DynaLoader::dl_error();
my $sym = DynaLoader::dl_find_symbol($h, "island_adapter_run") or die DynaLoader::dl_error();
DynaLoader::dl_install_xsub("main::island_run", $sym);
&main::island_run();
