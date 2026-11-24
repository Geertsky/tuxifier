#!/usr/bin/env bash
# SPDX-License-Identifier: EUPL-1.2
# Run several qemu tox envs in parallel, one log per env, and print a summary.
#
#   run-parallel.sh [-h] [-j JOBS] [-l LOGDIR] [-t MINUTES] [-m MIRROR] ENV...
#
# ENV is a tox env, like qemu-rocky9-uefi-poweroff-lvm. Use run-tier.sh to get the envs of a tier.
#
# Options:
#   -h           print this help and exit; the help is also printed when there are no arguments
#   -j JOBS      number of envs that run in parallel; every VM takes 2 GiB of memory (QEMU_MEMORY) and 2 CPUs (default: 4, about 8 GiB)
#   -l LOGDIR    directory for the log (<env>.log) and result (<env>.result) of every env (default: $TMPDIR/tuxifier-tests-logs)
#   -t MINUTES   timeout per tox env: after this time the env gets an INT, 2 minutes later a kill. It stops a stalled download of
#                a mirror from hanging the run for ever (default: 40)
#   -m MIRROR    install from the local mirror at this base url, like http://192.168.122.1 (see mirror-url.sh), unless
#                QEMU_REPO_URL is set; without -m and QEMU_REPO_URL the online mirrors of the role are used (default: online mirrors)
#
# The environment (QEMU_REPO_URL and so on) is passed on to tox. The summary lists the result of every env (OK, FAIL or MISSING); the
# exit status is 0 when every env is OK.
#
# Example: run-parallel.sh -m http://192.168.122.1 -j 2 qemu-rocky9-bios-poweroff-lvm qemu-rocky9-uefi-poweroff-lvm
set -uo pipefail

# The help is the header of this script, rendered: headings bold, options cyan, defaults dim; plain when the output is no terminal.
usage() {
    local b= c= d= r=
    if [[ -t 1 ]]; then b=$'\e[1m' c=$'\e[36m' d=$'\e[2m' r=$'\e[0m'; fi
    sed -n '/^#   run-parallel\.sh/,/^# Example/p' "${BASH_SOURCE[0]}" | sed -e 's/^# \{0,1\}//' |
        sed -E -e "s/^(Options:|Example:)/${b}\1${r}/" \
            -e "s/^( +)(-[a-z](, -[a-z])?)( |$)/\1${c}\2${r}\4/" \
            -e "s/\((default: [^)]*)\)/${d}(\1)${r}/" \
            -e "s/^(run-parallel\.sh .*)$/${b}\1${r}/"
}
# No arguments, or -h among them (also --help): print the help.
if [[ $# -eq 0 ]]; then usage >&2; exit 2; fi
for a in "$@"; do [[ "$a" == -h || "$a" == --help ]] && { usage; exit 0; }; done
JOBS=4
MIRROR=
TIMEOUT=40 # minutes per env; a stalled download of a mirror would otherwise hang the run for ever
LOGDIR="${TMPDIR:-/tmp}/tuxifier-tests-logs"
while getopts "j:l:t:m:" opt; do
    case "$opt" in
        j) JOBS="$OPTARG" ;;
        l) LOGDIR="$OPTARG" ;;
        t) TIMEOUT="$OPTARG" ;;
        m) MIRROR="$OPTARG" ;;
        *) usage >&2; exit 2 ;;
    esac
done
shift $((OPTIND - 1))
[[ $# -gt 0 ]] || { usage >&2; exit 2; }
mkdir -p "$LOGDIR"
rm -f "$LOGDIR"/*.result

run_env() {
    local env="$1" log distro
    log="$LOGDIR/$env.log"
    [[ -z "$MIRROR" ]] || export QEMU_MIRROR="$MIRROR"
    if [[ -n "$MIRROR" && -z "${QEMU_REPO_URL:-}" ]]; then
        distro="${env#qemu-}"
        QEMU_REPO_URL="$("$SCRIPT_DIR/mirror-url.sh" "$MIRROR" "${distro%%-*}")" || return 1
        export QEMU_REPO_URL
    fi
    if timeout --signal=INT --kill-after=2m "${TIMEOUT}m" tox -e "$env" > "$log" 2>&1; then
        echo "OK" > "$LOGDIR/$env.result"
    else
        echo "FAIL" > "$LOGDIR/$env.result"
    fi
}
export -f run_env
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export LOGDIR TIMEOUT MIRROR SCRIPT_DIR

printf '%s\n' "$@" | xargs -P "$JOBS" -I{} bash -c 'run_env {}'

status=0
for env in "$@"; do
    result="$(cat "$LOGDIR/$env.result" 2> /dev/null || echo MISSING)"
    printf '%-45s %s\n' "$env" "$result"
    [[ "$result" == OK ]] || status=1
done
exit "$status"
