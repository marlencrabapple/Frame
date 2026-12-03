use Object::Pad ':experimental(:all)';

package Frame::Base;
role Frame::Base : does(Adjust::Params);

use utf8;
use v5.44;

use Const::Fast;
use List::Util qw(any all none);
use JSON::MaybeXS;
use Time::HiRes;
use IO::Handle::Common;
use builtin;
use Syntax::Keyword::Dynamically;

use parent 'Exporter';

use vars qw'@EXPORT @EXPORT_OK @EXPORT_SUB @EXPORT_COMMON';
use subs qw'dmsg json __pkgfn__ callstack refstr export_list';

@EXPORT     = qw(dmsg json __pkgfn__ callstack refstr);
@EXPORT_SUB = @EXPORT;

IO->decorate;

const our $modname_sep => qr/\-|::|\//;
const our $modname_ptn => qr/([a-z0-9]+)(?:$modname_sep)?(?:\.pm)?$/i;

const our $DEV_MODE => ( $ENV{PLACK_ENV} && $ENV{PLACK_ENV} eq 'development' )
  ? true
  : false;
const our $DEBUG_MODE => any { $_ } @ENV{qw'FRAME_DEBUG DEBUG'};

const our $isnum        => qr/^[0-9]+$/;
const our %json_default => ( utf8 => 1 );

# method BUILDARGS : common (@arg) {
#     if ( scalar @arg == 1 ) {
#         my $type = builtin::reftype( $arg[0] );
#         if ( $type eq 'HASH' ) {
#             @arg = $arg[0]->%*;
#         }
#     }
#     @arg;
# }

field $loop;
field $app        : weak : param : accessor = undef;
# field $json       : accessor //= JSON::MaybeXS->new( \%json_default );
field $debug_mode : param : accessor = $DEBUG_MODE;
field $dev_mode   : accessor = $DEV_MODE;

ADJUST : params (:$dev_mode //= $ENV{PLACK_ENV}// "", %param) {
    if ( $dev_mode eq 'development' ) {
        $self->dev_mode(1);
        $self->json->pretty(1);
    }
};

field $debug : reader = $ENV{DEBUG} || 1;
field $ddn_uplvl    : param : accessor = 3;
field $trace_indent : param : accessor = $ENV{DEBUG_INDENT}     // 1;
field $skip_frames  : param : accessor = $ENV{DEBUG_SKIPFRAMES} // 1;

ADJUST {
    # $loop = IO::Async::Loop->new;
    $self->import;
};

APPLY($class_mop) {
    my $class = $class_mop->name;
    $class->apply($class_mop)
};

method json (%opt) {
    state $json //= JSON::MaybeXS->new( \%json_default );
    scalar keys %opt
      ? JSON::MaybeXS->new( { %json_default, %opt } )->new
      : $json;
}

method import_list : common ( $mop, $export_var ) {
    my @export;
    my @meth = $mop->all_methods;
    grep {
        my $export = $_;
        none { $export eq $_ } map { $_->name } @meth
    } @$export_var;
}

*export_list = *import_list;

method parse_pkg_iden : common ($in) {
    my @parts = split /$modname_sep/, $in;
    my %name;

    if ( all { $_ =~ $modname_ptn } (@parts) ) {
        $name{dist}    = join '-',  @parts;
        $name{package} = join '::', @parts;

        dynamically $parts[ scalar @parts - 1 ] =
          $parts[ scalar @parts - 1 ] . '.pm';

        $name{path} = join '/', @parts;
    }
}

method apply : common ($class_mop) {
    foreach my $meth (qw'export_sub export_common') {
        try {
            $class->$meth($class_mop)
        }
        catch ($e) {
            error $e;
            # dmsg $class_mop, $meth,
        }
    }
}

method export_sub : common ($class_mop) {
    my $class = $class_mop->name;


    foreach my $sub (
        $class->import_list( $class_mop, eval "[ \@${class}::EXPORT ]" ) )
    {
        $class_mop->add_method( $sub, common => 1, \&$sub );
    }
    $class_mop;
}

method export_common : common ($class_mop) {
    my $class = $class_mop->name;

    foreach my $common (
        $class->import_list( $class_mop, eval "[ \@${class}::EXPORT_COMMON ]" ) )
    {
        $class_mop->add_method(
            $common,
            common => 1,
            sub { unshift @_, \&{"${class}::$common"} }
        );
    }
    $class_mop;
}

method export_instance {
    ...;
}

method get_loop {

    # dmsg $self, $loop, ref $self, refstr($self), $self->isa('Frame');

    return $loop // ( $app ? $app->loop : undef )
      // fatal( "Event loop for " . __CLASS__ . " is not available yet" )
      unless $self->isa('Frame');

    $loop //= IO::Async::Loop->new;
    $loop;
}

sub epoch( $join = '', %opt ) {
    $opt{ms_pad} //= 6;
    my ( $sec, $ms ) = Time::HiRes::gettimeofday;

    $ms = '0' x ( $opt{ms_pad} - length $ms ) . $ms
      if $opt{ms_pad} && $opt{ms_pad} >= 1;

    join $join, $sec, $ms;
}

sub callstack ( $class = undef ) {
    my @callstack;
    my $i = 0;

    while ( my @caller = caller $i ) {
        {
            no strict 'refs';
            push @caller, \%{"$caller[0]\::"};
            push @caller, $caller[0]->META() if ${"$caller[0]\::"}{META}
        }

        push @callstack, \@caller;
    }
    continue { $i++ }

    @callstack;
}

sub refstr ($var) {
    builtin::reftype($var) // '';
}

#const our $defaultconfig_inline => <<'...';
#charset = utf8
#...
