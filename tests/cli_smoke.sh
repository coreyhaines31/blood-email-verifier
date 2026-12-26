#!/bin/sh
# Smoke-tests the built binary without touching the internet: nameservers point at a closed
# loopback port, so nothing leaves the machine.
#   sh tests/cli_smoke.sh [path/to/email-verifier]
set -u
bin=${1:-./email-verifier}
fails=0

check() {
    # check NAME WANT_EXIT WANT_TEXT -- ARGS...
    name=$1 want_exit=$2 want_text=$3
    shift 4
    got=$("$bin" "$@" 2>&1)
    code=$?
    if [ "$code" -ne "$want_exit" ]; then
        echo "FAIL $name: exit $code, want $want_exit"
        echo "$got" | sed 's/^/    /'
        fails=$((fails + 1))
    elif ! printf '%s' "$got" | grep -F -q -- "$want_text"; then
        echo "FAIL $name: output lacks: $want_text"
        echo "$got" | sed 's/^/    /'
        fails=$((fails + 1))
    else
        echo "ok   $name"
    fi
}

dead_dns=127.0.0.1:9

check "help" 0 "Usage: email-verifier [options] ADDRESS..." -- --help
check "help names the default EHLO name" 0 "else verifier.local" -- --help
check "version names the bundled list" 0 "disposable domains bundled" -- --version
check "no addresses is a usage error" 64 "give at least one address" -- --json
check "unknown option is a usage error" 64 "unknown option --frobnicate" -- --frobnicate a@example.com
check "header injection in --helo is refused" 64 "--helo needs a host name" -- --helo "a b" a@example.com
check "bad syntax is undeliverable in JSON" 1 '"verdict": "undeliverable"' -- --json --dns-server $dead_dns "no-at-sign.example.com"
check "bad syntax reason in text" 1 "invalid: the address has no @" -- --dns-server $dead_dns "no-at-sign.example.com"
check "an unreachable nameserver is unknown" 2 '"status": "dns_error"' -- --json --timeout 1 --dns-server $dead_dns someone@example.com
check "several addresses print a JSON array" 1 '"address": "b@"' -- --json --dns-server $dead_dns "a@@x" "b@"

if [ "$fails" -ne 0 ]; then
    echo "$fails smoke test(s) failed"
    exit 1
fi
echo "all smoke tests passed"
