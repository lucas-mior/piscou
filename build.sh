#!/bin/sh -e

# shellcheck disable=SC2086

dir=$(dirname "$(readlink -f "$0")")
cd "$dir" || exit

# shellcheck source=./cbase/common.sh
. "./cbase/common.sh"

script=$(basename "$0")


common_build_parse_args "$@"

case "$mode" in
benchmark|build|check|cross|debug|debug-fast|fast_feedback|install|perf|test|uninstall|valgrind)
    ;;
*)
    common_build_unknown_mode
    ;;
esac
cross="$target"

common_build_print_invocation "$script"

if [ "$mode" = perf ]; then
    if [ "$(uname -s)" != Linux ]; then
        error "perf mode requires Linux.\n"
        exit 1
    fi
    if ! common_command_exists perf; then
        error "perf is required for perf mode.\n"
        exit 1
    fi
fi
PREFIX="${PREFIX:-/usr/local}"
DESTDIR="${DESTDIR:-/}"

program=$(common_get_program "$0")
exe="bin/$program"
mkdir -p "$(dirname "$exe")"

CC=$(common_get_compiler "$mode")

OS=$(uname -a)
if [ "$mode" = "cross" ]; then
    if [ "$target" != "all" ]; then
        OS="$target"
    fi
fi

PTHREAD_CFLAGS=
case "$OS" in
*MINGW*|*MSYS*|*CYGWIN*|*mingw*|*msys*|*cygwin*|*windows*)
    ;;
*)
    PTHREAD_CFLAGS="-pthread"
    ;;
esac

CPPFLAGS="$CPPFLAGS -I."
CPPFLAGS="$CPPFLAGS -Icbase"

CFLAGS="$CFLAGS -std=c11"
CFLAGS="$CFLAGS -Wfatal-errors"
CFLAGS="$CFLAGS $PTHREAD_CFLAGS"

if [ "$CC" = "clang" ] || [ "$CC" = "zig cc" ]; then
    CFLAGS="$CFLAGS -Wno-c++-compat"
    CFLAGS="$CFLAGS -Wno-declaration-after-statement"
fi

PKG_CONFIG=${PKG_CONFIG:-pkg-config}
LIBMAGIC_CFLAGS=$($PKG_CONFIG --cflags libmagic)
LIBMAGIC_LDFLAGS=$($PKG_CONFIG --libs libmagic)
LIBMAGIC_RPATH=
case "$(uname -s)" in
NetBSD)
    LIBMAGIC_LIBDIR=$($PKG_CONFIG --variable=libdir libmagic)
    if [ -n "$LIBMAGIC_LIBDIR" ]; then
        LIBMAGIC_RPATH="-Wl,-R$LIBMAGIC_LIBDIR"
    fi
    ;;
*)
    ;;
esac

CPPFLAGS="$CPPFLAGS $LIBMAGIC_CFLAGS"
LDFLAGS="$LDFLAGS $LIBMAGIC_LDFLAGS $LIBMAGIC_RPATH -lm"

HOST_CC=${HOST_CC:-cc}

if [ ! -d bin ]; then
    mkdir -p bin
fi

case "$mode" in
check)
    (
        common_build_run_analyzers build
    )
    echo "static analysis finished."
    exit
    ;;
debug)
    CFLAGS="$CFLAGS -g3"
    CPPFLAGS="$CPPFLAGS -DDEBUGGING=1"
    exe="bin/$program"
    ;;
debug-fast)
    CFLAGS="$CFLAGS -g2 -O2 -flto -march=native -ftree-vectorize"
    CFLAGS="$CFLAGS -fsanitize-trap=undefined"
    CPPFLAGS="$CPPFLAGS -DDEBUGGING=1"
    ;;
benchmark)
    CFLAGS="$CFLAGS -O2 -flto -march=native -ftree-vectorize"
    CPPFLAGS="$CPPFLAGS -DPISCOU_BENCHMARK=1"
    exe="bin/$program"
    ;;
perf)
    CFLAGS="$CFLAGS -g -O2 -flto -march=native -ftree-vectorize"
    CFLAGS="$CFLAGS -fno-omit-frame-pointer"
    CPPFLAGS="$CPPFLAGS -DPISCOU_BENCHMARK=1"
    exe="bin/$program"
    ;;
valgrind)
    CFLAGS="$CFLAGS -g -O2 -flto -ftree-vectorize"
    CPPFLAGS="$CPPFLAGS -DDEBUGGING=1"
    ;;
build)
    CFLAGS="$CFLAGS -O2 -flto -march=native -ftree-vectorize"
    ;;
cross)
    common_build_cross_all
    CFLAGS="$CFLAGS -O2"
    ;;
fast_feedback)
    CFLAGS="$CFLAGS -O2"
    ;;
benchmark|build|check|cross|debug|debug-fast|fast_feedback|install|perf|test|uninstall|valgrind)
    ;;
*)
    common_build_unknown_mode
    ;;
esac

if [ "$mode" = "cross" ]; then
    CC="zig cc"
    CFLAGS="$CFLAGS -target $cross"

    case $cross in
    x86_64-macos|aarch64-macos)
        CFLAGS="$CFLAGS -fno-lto"
        ;;
    *windows*)
        exe="bin/$program.exe"
        ;;
    *)
        ;;
    esac
fi

case "$mode" in
benchmark|build|cross|debug|debug-fast|fast_feedback|perf|test|valgrind)
    case "${PISCOU_REGEX_BACKEND:-auto}" in
    auto)
        if [ -d meta_regex ]; then
            regex_backend=meta
        else
            regex_backend=libc
        fi
        ;;
    meta|libc)
        regex_backend=$PISCOU_REGEX_BACKEND
        ;;
    *)
        printf 'Invalid PISCOU_REGEX_BACKEND: %s (expected auto, meta, or libc).\n' \
            "$PISCOU_REGEX_BACKEND" >&2
        exit 1
        ;;
    esac

    if [ "$regex_backend" = meta ]; then
        for regex_file in \
            meta_regex/src/meta_regex.h \
            meta_regex/src/meta_match.c \
            meta_regex/src/meta_preproc.h \
            meta_regex/src/meta_preproc_0_main.c \
            meta_regex/src/meta_preproc_1_parse_regex.c \
            meta_regex/src/meta_preproc_1_parse_tnfa.c \
            meta_regex/src/meta_preproc_1_parse_tdfa.c \
            meta_regex/src/meta_preproc_1_parse_source.c \
            meta_regex/src/meta_preproc_2_gen.c; do
            if [ ! -f "$regex_file" ]; then
                printf 'Incomplete meta_regex dependency: missing %s.\n' \
                    "$regex_file" >&2
                exit 1
            fi
        done
        CPPFLAGS="$CPPFLAGS -DPISCOU_REGEX_BACKEND_LIBC=0"
    else
        CPPFLAGS="$CPPFLAGS -DPISCOU_REGEX_BACKEND_LIBC=1"
    fi
    printf 'Regex backend: %s\n' "$regex_backend"
    ;;
esac

case "$mode" in
test)
    TEST_EXCLUDE_PATTERN='(^|/)cbase/' common_test "$target"
    exit
    ;;
uninstall)
    trace_on
    rm -f ${DESTDIR}${PREFIX}/bin/${program}
    rm -f ${DESTDIR}${PREFIX}/man/man1/${program}.1
    exit
    ;;
install)
    trace_on
    install -Dm755 bin/${program}   ${DESTDIR}${PREFIX}/bin/${program}
    install -Dm644 ${program}.1 ${DESTDIR}${PREFIX}/man/man1/${program}.1
    exit
    ;;
benchmark|build|cross|debug|debug-fast|fast_feedback|perf|valgrind)
    common_build_tags . gen

    mkdir -p gen || true

    if [ "$regex_backend" = meta ]; then
        PREPROC_CPPFLAGS="$CPPFLAGS"
        case " $PREPROC_CPPFLAGS " in
            *" -DDEBUGGING="*) ;;
            *) PREPROC_CPPFLAGS="$PREPROC_CPPFLAGS -DDEBUGGING=0" ;;
        esac
    fi

    if [ "$regex_backend" = meta ]; then
        piscou_host_cc_prof=$(common_cdepends_compiler_profile "$HOST_CC")
        piscou_host_os_prof=$(common_cdepends_os_profile "$(uname -s)")
        set -- -I. -Icbase -Imeta_regex/src \
            --source meta_regex/src/meta_preproc_0_main.c \
            --key "$HOST_CC" --key "$PREPROC_CPPFLAGS" \
            --key "$PTHREAD_CFLAGS"
        if [ -n "$piscou_host_cc_prof" ]; then
            set -- --compiler "$piscou_host_cc_prof" "$@"
        fi
        if [ -n "$piscou_host_os_prof" ]; then
            set -- --os "$piscou_host_os_prof" "$@"
        fi
        common_cdepends_check bin/meta_preproc "" "$@"
        if [ "$COMMON_CDEPENDS_VERDICT" = stale ]; then
            trace_on
            $HOST_CC $PREPROC_CPPFLAGS -std=c11 -O2 $PTHREAD_CFLAGS \
                -o bin/meta_preproc meta_regex/src/meta_preproc_0_main.c -lm
            trace_off
            common_cdepends_record bin/meta_preproc ""
        fi

        common_cdepends_check gen/config2.h "" \
            --dep config.h --dep bin/meta_preproc --key meta_preproc
        if [ "$COMMON_CDEPENDS_VERDICT" = stale ]; then
            trace_on
            ./bin/meta_preproc config.h > gen/config2.h.tmp
            if [ -f gen/config2.h ] \
                    && cmp -s gen/config2.h gen/config2.h.tmp; then
                rm -f gen/config2.h.tmp
            else
                mv -f gen/config2.h.tmp gen/config2.h
            fi
            trace_off
            common_cdepends_record gen/config2.h ""
        fi
    fi

    trace_on
    $CC $CPPFLAGS $CFLAGS -o ${exe} main.c $LDFLAGS
    trace_off
    ;;
esac

if [ "$mode" = perf ]; then
    perf_exe="$exe"
    perf_base=${perf_exe##*/}
    shift
    perf_out=${PERF_OUT:-${perf_base}.perf}
    perf_flags=${PERF_FLAGS:--F 999 -e cycles:u --call-graph fp}
    perf_stat_flags=${PERF_STAT_FLAGS:--r 2 -d -d}
    mkdir -p "$(dirname "$perf_out")"
    rm -f "$perf_out.data" "$perf_out.flat.txt" \
        "$perf_out.inclusive.txt" "$perf_out.callgraph.txt"

    trace_on
    perf record $perf_flags -o "$perf_out.data" \
        -- "$perf_exe" $PERF_ARGS "$@"
    perf report --stdio -i "$perf_out.data" --no-children \
        --sort=dso,symbol --percent-limit=0.1 -g none \
        > "$perf_out.flat.txt"
    perf report --stdio -i "$perf_out.data" --children \
        --sort=dso,symbol --percent-limit=0.5 -g none \
        > "$perf_out.inclusive.txt"
    perf report --stdio -i "$perf_out.data" --children \
        --percent-limit=1 -g graph,0.5,caller \
        > "$perf_out.callgraph.txt"
    trace_off
    printf '%s\n' "$perf_out.data" "$perf_out.flat.txt" \
        "$perf_out.inclusive.txt" "$perf_out.callgraph.txt"
    symbols=$(awk -v dso="$perf_base" '
        $1 ~ /^[0-9]+(\.[0-9]+)?%$/ && $2 == dso && \
                $3 == "[.]" && \
                $4 ~ /^[[:alpha:]_][[:alnum:]_.]*$/ {
            print $4
            if (++count == 10) exit
        }
    ' "$perf_out.flat.txt")
    for symbol in $symbols; do
        annotation="$perf_out.$symbol.annotate.txt"
        perf annotate --stdio --source -i "$perf_out.data" \
            "$symbol" > "$annotation"
        printf '%s\n' "$annotation"
    done

    if [ "${PERF_STAT:-1}" != 0 ]; then
        rm -f "$perf_out.stat.txt"
        trace_on
        perf stat $perf_stat_flags -o "$perf_out.stat.txt" \
            -- "$perf_exe" $PERF_ARGS "$@"
        trace_off
        echo "$perf_out.stat.txt"
    fi
fi
