#!/usr/bin/env bash
set -euo pipefail
repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
source "$repo_root/lin/Linux-Toolkit.sh"
fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$1"; }
fixture_dir=$(mktemp -d)
trap 'rm -rf -- "$fixture_dir"' EXIT
call_log="$fixture_dir/calls"
: > "$call_log"
have_iostat=1 have_pidstat=1 have_pstree=1 root_available=1 smart_status=0 iostat_status=0
lin_has() {
    case $1 in
        iostat) (( have_iostat )) ;; pidstat) (( have_pidstat )) ;; pstree) (( have_pstree )) ;;
        getconf) return 1 ;; *) return 0 ;;
    esac
}
lin_require_root() { (( root_available )) || { lin_error 'Root required (fixture); nothing executed.'; return 1; }; }
iostat() { { printf 'iostat'; printf ' <%s>' "$@"; printf '\n'; } >> "$call_log"; printf '%s\n' 'NATIVE_IOSTAT_RAW'; return "$iostat_status"; }
pidstat() { { printf 'pidstat'; printf ' <%s>' "$@"; printf '\n'; } >> "$call_log"; printf '%s\n' 'NATIVE_PIDSTAT_RAW PID kB_rd/s kB_wr/s iodelay'; }
smartctl() { { printf 'smartctl'; printf ' <%s>' "$@"; printf '\n'; } >> "$call_log"; printf '%s\n' 'NATIVE_SMART_RAW temperature/error counters'; return "$smart_status"; }
output=$(lin_check_storage_performance 2>&1)
[[ $output == *NATIVE_IOSTAT_RAW* && $output == *'%iowait'* && $output == *'r_await/w_await'* && $output == *aqu-sz* && $output == *'does NOT prove saturation'* ]] || fail 'Performance evidence/explanation missing'
grep -Fxq 'iostat <-xz> <1> <3>' "$call_log" || fail 'iostat arguments changed'
pass 'iostat native output, exact sampling and cautious interpretation'
iostat_status=9
if output=$(lin_check_storage_performance 2>&1); then fail 'Failed iostat became success'; fi
[[ $output == *NATIVE_IOSTAT_RAW* && $output == *'exit 9'* ]] || fail 'Failed performance evidence lost'
iostat_status=0 have_iostat=0
if output=$(lin_check_storage_performance 2>&1); then fail 'Missing iostat became success'; fi
[[ $output == *sysstat* ]] || fail 'Missing dependency package omitted'
have_iostat=1
: > "$call_log"
root_available=0
if output=$(lin_check_process_io 2>&1); then fail 'Unprivileged pidstat executed'; fi
[[ ! -s $call_log ]] || fail 'pidstat ran without the privilege gate'
root_available=1
output=$(lin_check_process_io 2>&1)
grep -Fxq 'pidstat <-d> <1> <5>' "$call_log" || fail 'pidstat arguments changed'
[[ $output == *NATIVE_PIDSTAT_RAW* && $output == *'clock ticks'* && $output == *'not proof of no I/O waiting'* ]] || fail 'I/O evidence/delay caveat omitted'
have_pidstat=0
if output=$(lin_check_process_io 2>&1); then fail 'Missing pidstat became success'; fi
[[ $output == *sysstat* ]] || fail 'pidstat dependency guidance missing'
have_pidstat=1
pass 'pidstat root/missing dependency handling and native delay evidence'

# Validate genuine /proc start identity; do not send signals to any process.
lin_validate_investigation_pid "$$" || fail 'Current PID rejected'
[[ $LIN_INVESTIGATION_PID == "$$" ]] || fail 'PID normalization failed'
lin_validate_investigation_pid "00$$" || fail 'Leading-zero PID rejected'
[[ $LIN_INVESTIGATION_PID == "$$" ]] || fail 'PID treated as octal'
for value in 0 -1 '1;id' '$(id)' '--help' '1 2' abc 99999999999; do
    if lin_validate_investigation_pid "$value" 2>/dev/null; then fail "Unsafe PID accepted: $value"; fi
done
real_start=$(lin_process_start_token "$$") || fail 'Could not read real process start identity'
[[ $real_start =~ ^[0-9]+$ ]] || fail 'Start identity not numeric'
lin_process_identity_matches "$$" "$real_start" || fail 'Real process identity changed unexpectedly'

# Mock only the native process views; identity checks still read our actual process.
ps() { { printf 'ps'; printf ' <%s>' "$@"; printf '\n'; } >> "$call_log"; printf '%s\n' 'NATIVE_PS owner=tester args=/fixture --read-only'; }
pstree() { { printf 'pstree'; printf ' <%s>' "$@"; printf '\n'; } >> "$call_log"; printf '%s\n' 'NATIVE_PSTREE parent(1)---fixture'; }
: > "$call_log"
output=$(lin_investigate_process "$$" 2>&1)
grep -Fxq "ps <-fp> <$$>" "$call_log" || fail 'ps -fp missing'
grep -Fxq "pstree <-asp> <$$>" "$call_log" || fail 'Parent hierarchy command missing'
[[ $output == *NATIVE_PS* && $output == *NATIVE_PSTREE* && $output == *'not atomic'* ]] || fail 'Process evidence/limits missing'
have_pstree=0
if output=$(lin_investigate_process "$$" 2>&1); then fail 'Missing pstree reported complete'; fi
[[ $output == *psmisc* && $output == *NATIVE_PS* ]] || fail 'Missing ancestry dependency hid process output'
have_pstree=1
pass 'PID validation, native process/owner/arguments and psmisc handling'
# Simulate exit/reuse after the first snapshot: ancestry must not be attributed to a replacement PID.
lin_process_identity_matches() { [[ ! -s $call_log ]]; }
: > "$call_log"
if output=$(lin_investigate_process "$$" 2>&1); then fail 'Exited/reused PID reported successful'; fi
! grep -q '^pstree' "$call_log" || fail 'Ancestry executed after PID identity loss'
[[ $output == *'subsequent commands skipped'* ]] || fail 'Process race was not explained'
lin_process_start_token() { return 1; }
: > "$call_log"
if output=$(lin_investigate_process "$$" 2>&1); then fail 'Invisible process reported successful'; fi
[[ ! -s $call_log ]] || fail 'Invisible process was investigated'
lin_read() { printf '%s' B; }
lin_investigate_process || fail 'PID B cancellation failed'
pass 'Exited/invisible/reused process guards and cancellation'

# Reject non-block/argument-like devices using the real validator before fixture replacement.
for value in /dev/null /dev/../etc/passwd /etc/passwd '/dev/sda -t long' /dev/not-a-real-toolkit-device; do
    if lin_storage_valid_device "$value"; then fail "Unsafe/non-block device accepted: $value"; fi
done
lin_storage_valid_device() { [[ $1 == /dev/fixtureDisk0 || $1 == /dev/fixtureDisk1 ]]; }
root_available=0
: > "$call_log"
if output=$(lin_smart_read_device /dev/fixtureDisk0 2>&1); then fail 'SMART bypassed root gate'; fi
[[ ! -s $call_log ]] || fail 'SMART ran without privilege'
root_available=1 smart_status=0
output=$(lin_smart_read_device /dev/fixtureDisk0 2>&1)
grep -Fxq 'smartctl <-a> </dev/fixtureDisk0>' "$call_log" || fail 'SMART query arguments changed'
[[ $output == *NATIVE_SMART_RAW* && $output == *'does NOT conclusively establish device health'* ]] || fail 'SMART evidence/limits omitted'
smart_status=72
output=$(lin_smart_read_device /dev/fixtureDisk1 2>&1)
[[ $output == *'Bit 3:'* && $output == *'Bit 6:'* ]] || fail 'SMART health/history bitmask not decoded'
smart_status=2
if output=$(lin_smart_read_device /dev/fixtureDisk0 2>&1); then fail 'SMART device-open failure became success'; fi
[[ $output == *'Bit 1:'* ]] || fail 'SMART operational failure explanation missing'
smart_status=0
pass 'SMART privilege, native output, exit bitmask and health caveats'

lsblk() { printf '%s\n' '/dev/fixtureDisk0 disk 1T' '/dev/fixturePart part 500G' '/dev/fixtureLoop loop 1G' '/dev/fixtureDisk1 disk 2T'; }
lin_menu_read() { LIN_MENU_CHOICE=2; }
: > "$call_log"
output=$(lin_check_device_health 2>&1)
grep -Fxq 'smartctl <-a> </dev/fixtureDisk1>' "$call_log" || fail 'Selected disk not used'
[[ $output != *fixturePart* && $output != *fixtureLoop* ]] || fail 'Partition/loop devices offered for SMART'
lin_menu_read() { LIN_MENU_CHOICE=B; }
: > "$call_log"
lin_check_device_health >/dev/null
[[ ! -s $call_log ]] || fail 'Device cancellation still queried SMART'
lin_storage_valid_device() { return 1; }
if output=$(lin_check_device_health 2>&1); then fail 'No devices reported success'; fi
[[ $output == *'No accessible'* ]] || fail 'Empty device discovery not explained'
pass 'Discovered-device selection, exclusion, cancellation and disappearance'

# Guided workflow must dispatch the same functions, not duplicate their commands.
lin_check_storage_performance() { printf '%s\n' performance >> "$call_log"; return 1; }
lin_check_process_io() { printf '%s\n' process-io >> "$call_log"; return 1; }
lin_investigate_process() { printf '%s\n' investigate >> "$call_log"; }
lin_check_device_health() { printf '%s\n' smart >> "$call_log"; }
confirmation_index=0
lin_confirm() { confirmation_index=$((confirmation_index+1)); [[ $confirmation_index == 1 || $confirmation_index == 3 ]]; }
: > "$call_log"
lin_guided_storage_troubleshooting >/dev/null
[[ $(cat "$call_log") == $'performance\nprocess-io\ninvestigate\nsmart' ]] || fail 'Guided workflow duplicated/skipped/reordered steps'
pass 'Guided workflow reuses diagnostics and continues past unavailable steps'
cmp -s "$repo_root/lin/Linux-Toolkit.sh" "$repo_root/lin/index.html" || fail 'Linux endpoint differs'
# Tests never invoke real sysstat/SMART or alter process state.
printf '%s\n' 'All Linux storage/process troubleshooting tests passed.'
