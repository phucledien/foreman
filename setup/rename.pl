#!/usr/bin/perl -pi
# rename.pl - give a copy of the ticket loop its own names. docs/SETUP.md, step 4.
#
#   PREFIX=AB OWNER=my-login KIND=users NUMBER=3 SLUG=my-app \
#     perl -pi setup/rename.pl <files>
#
# PREFIX  ticket prefix, 2 to 5 capital letters: tickets become AB-01, markers AB-IMPL
# OWNER   the GitHub login that owns the project board
# KIND    users or orgs: which kind of account OWNER is
# NUMBER  the board's project number
# SLUG    the repo name, lowercase: names the state folders under TMPDIR
BEGIN {
    for my $k (qw(PREFIX OWNER KIND NUMBER SLUG)) {
        die "rename: set $k\n" unless length($ENV{$k} // "");
    }
    die "rename: PREFIX is 2 to 5 capital letters\n" unless $ENV{PREFIX} =~ /^[A-Z]{2,5}$/;
    die "rename: KIND is users or orgs\n" unless $ENV{KIND} =~ /^(users|orgs)$/;
    die "rename: NUMBER is a number\n" unless $ENV{NUMBER} =~ /^[0-9]+$/;
    die "rename: SLUG is lowercase letters, digits and hyphens\n" unless $ENV{SLUG} =~ /^[a-z0-9][a-z0-9-]*$/;
    die "rename: OWNER is a GitHub login\n" unless $ENV{OWNER} =~ /^[A-Za-z0-9][A-Za-z0-9-]*$/;
    ($p, $o, $k, $n, $s) = @ENV{qw(PREFIX OWNER KIND NUMBER SLUG)};
    ($okey = $o) =~ s/[^A-Za-z0-9]/_/g;
    $lp = lc $p;
}
s{users_your_login_projectsV2_1_items}{$k\E_$okey\E_projectsV2_$n\E_items}g;
s{users/your-login/projectsV2/1/items}{$k/$o/projectsV2/$n/items}g;
s{github\.com/users/your-login/projects/1}{github.com/$k/$o/projects/$n}g;
s{your-login-1\b}{$o-$n}g;
s{your-login project 1\b}{$o project $n}g;
s{BOARD_NUMBER:-1\}}{BOARD_NUMBER:-$n\}}g;
s{\("BOARD_NUMBER"\) or "1"}{("BOARD_NUMBER") or "$n"}g;
s{\("BOARD_OWNER_KIND"\) or "users"}{("BOARD_OWNER_KIND") or "$k"}g;
s{your-login/your-repo}{$o/$s}g;
s{your-login}{$o}g;
s{ticket-loop-board}{$s-board}g;
s{ticket-loop}{$s-loop}g;
s{\bTK-}{$p-}g;
s{\bTK_}{$p\E_}g;
s{tk-test-}{$lp-test-}g;
