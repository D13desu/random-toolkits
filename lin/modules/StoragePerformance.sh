# Read-only storage/process diagnostics. Reuse shared capability and privilege helpers.
lin_storage_require_command() {
    local command_name=$1 package_name=$2
    lin_has "$command_name" && return 0
    lin_warn "Missing command: $command_name (package: $package_name). Nothing was installed."
    return 1
}

lin_check_storage_performance() {
    lin_header 'Storage performance analysis'
    lin_storage_require_command iostat sysstat || return 1
    lin_section 'iostat -xz 1 3 (native output)'
    local command_status=0
    iostat -xz 1 3 || command_status=$?
    (( command_status == 0 )) || lin_warn "iostat failed (exit $command_status); retained output may be incomplete."
    lin_section 'How to read these samples'
    printf '%s\n' \
        'First report: averages since boot. Following reports: one-second intervals; this is a short sample.' \
        '%iowait: CPU idle time while I/O is outstanding; not device latency or proof of a bottleneck.' \
        'rkB/s, wkB/s (or version-specific MB/s): read/write throughput. r/s and w/s are operation rates.' \
        'r_await/w_await: average read/write latency in ms, including queue and service time; older versions may show await.' \
        'aqu-sz (older avgqu-sz): average number of outstanding I/O requests, including queued/in-service work.' \
        '%util: time with device I/O active. High utilisation alone does NOT prove saturation, especially on SSD/NVMe/RAID.' \
        'Correlate latency, queue depth, throughput, workload and underlying virtual/physical devices before concluding.'
    return "$command_status"
}

lin_check_process_io() {
    lin_header 'Per-process storage activity'
    lin_storage_require_command pidstat sysstat || return 1
    lin_require_root || return 1
    lin_section 'pidstat -d 1 5 (native output)'
    local command_status=0
    pidstat -d 1 5 || command_status=$?
    (( command_status == 0 )) || lin_warn "pidstat failed (exit $command_status); retained output may be incomplete."
    lin_section 'Interpreting process I/O'
    printf '%s\n' \
        'PID/Command identify sampled processes; kB_rd/s and kB_wr/s report read/write rates, not every cached application read/write.' \
        'kB_ccwr/s, where present, is cancelled writeback. iodelay is accumulated block-I/O/swap-in delay in clock ticks.' \
        'Delay accounting must be supported/enabled and accessible; zero or absent delay is not proof of no I/O waiting.' \
        'The sample covers five one-second intervals. Idle, short-lived, hidden or inaccessible tasks may be missed.' \
        'PIDs can be reused after sampling; verify owner, command and start time during investigation.'
    if [[ -r /proc/sys/kernel/task_delayacct ]]; then
        lin_field 'kernel.task_delayacct (unchanged)' "$(cat /proc/sys/kernel/task_delayacct 2>/dev/null)"
    fi
    if lin_has getconf; then lin_field 'Clock ticks per second' "$(getconf CLK_TCK 2>/dev/null || printf 'Unavailable')"; fi
    return "$command_status"
}

lin_validate_investigation_pid() {
    local input_pid=${1:-} maximum_pid
    [[ $input_pid =~ ^[0-9]{1,10}$ ]] || { lin_warn 'Enter a positive numeric PID only.'; return 1; }
    LIN_INVESTIGATION_PID=$((10#$input_pid))
    (( LIN_INVESTIGATION_PID > 0 )) || { lin_warn 'PID must be greater than zero.'; return 1; }
    if [[ -r /proc/sys/kernel/pid_max ]]; then
        maximum_pid=$(cat /proc/sys/kernel/pid_max 2>/dev/null) || maximum_pid=''
        if [[ $maximum_pid =~ ^[0-9]+$ ]] && (( LIN_INVESTIGATION_PID >= maximum_pid )); then
            lin_warn 'PID is outside this kernel PID range.'; return 1
        fi
    fi
}

lin_process_start_token() {
    local target_pid=$1 stat_text remaining
    local -a stat_fields=()
    stat_text=$(cat "/proc/$target_pid/stat" 2>/dev/null) || return 1
    # comm can contain spaces, newlines and parentheses; strip through its final closing delimiter.
    remaining=${stat_text##*) }
    [[ $remaining != "$stat_text" ]] || return 1
    read -r -a stat_fields <<<"$remaining"
    [[ ${stat_fields[19]:-} =~ ^[0-9]+$ ]] || return 1
    printf '%s' "${stat_fields[19]}"
}

lin_process_identity_matches() {
    local current_token
    current_token=$(lin_process_start_token "$1") || return 1
    [[ $current_token == "$2" ]]
}

lin_investigate_process() {
    local input_pid=${1:-} target_pid start_token command_status=0
    if [[ -z $input_pid ]]; then
        input_pid=$(lin_read 'PID to investigate (B: back): ') || return 0
        case ${input_pid^^} in B|Q|'') return 0 ;; esac
    fi
    lin_validate_investigation_pid "$input_pid" || return 1
    target_pid=$LIN_INVESTIGATION_PID
    lin_header "Process investigation: PID $target_pid"
    lin_storage_require_command ps procps || return 1
    start_token=$(lin_process_start_token "$target_pid") || { lin_warn 'Process terminated, is not visible, or its identity cannot be read; no investigation performed.'; return 1; }
    lin_field 'Start identity (kernel ticks since boot)' "$start_token"
    printf '%s\n' 'Read-only snapshots; command lines may contain sensitive arguments. No process state or priority is changed.'
    lin_process_identity_matches "$target_pid" "$start_token" || { lin_warn 'Process exited or PID was reused before inspection.'; return 1; }
    lin_section "ps -fp $target_pid (native output: owner and command)"
    ps -fp "$target_pid" || command_status=$?
    if (( command_status != 0 )); then lin_warn "ps failed (exit $command_status): process may have exited or become inaccessible."; return 1; fi
    lin_process_identity_matches "$target_pid" "$start_token" || { lin_warn 'Process exited or PID was reused during ps; subsequent commands skipped.'; return 1; }
    lin_section 'Full command-line arguments (untruncated procps output)'
    ps -ww -p "$target_pid" -o args= || { lin_warn 'Full arguments unavailable; process may have exited or ps may not support these options.'; return 1; }
    lin_process_identity_matches "$target_pid" "$start_token" || { lin_warn 'Process exited or PID was reused before ancestry inspection.'; return 1; }
    if lin_storage_require_command pstree psmisc; then
        lin_section "pstree -asp $target_pid (native parent hierarchy and arguments)"
        pstree -asp "$target_pid" || { lin_warn 'Parent hierarchy unavailable; process may have exited, permissions changed or pstree options differ.'; command_status=1; }
    else
        command_status=1
    fi
    if ! lin_process_identity_matches "$target_pid" "$start_token"; then
        lin_warn 'Process exited or PID was reused during ancestry inspection; outputs are not one atomic snapshot.'
        return 1
    fi
    printf '%s\n' 'Start identity matched at each check; snapshots are not atomic and ancestry/arguments can change between commands.'
    return "$command_status"
}

lin_storage_valid_device() {
    [[ ${1:-} =~ ^/dev/[a-zA-Z0-9_/:!+.-]+$ && $1 != *'..'* && -b $1 ]]
}

lin_smart_read_device() {
    local selected_device=$1 command_status=0
    lin_storage_require_command smartctl smartmontools || return 1
    lin_require_root || return 1
    lin_storage_valid_device "$selected_device" || { lin_warn 'Selected device is not an existing block device under /dev; it may have disappeared.'; return 1; }
    lin_header "Storage device health: $selected_device"
    printf '%s\n' 'Read-only SMART information; no self-test is started and no feature is enabled. Querying may wake a sleeping device.'
    lin_section "smartctl -a $selected_device (native output)"
    smartctl -a "$selected_device" || command_status=$?
    lin_field 'smartctl exit bitmask' "$command_status"
    # smartctl uses a bitmask: findings/history are not generic command failures.
    (( command_status & 1 )) && lin_warn 'Bit 0: command-line parsing error.'
    (( command_status & 2 )) && lin_warn 'Bit 1: device open/identification failed or device power-state restriction; inspect native output.'
    (( command_status & 4 )) && lin_warn 'Bit 2: SMART/ATA command or checksum failure; some requested evidence is unavailable.'
    (( command_status & 8 )) && lin_warn 'Bit 3: SMART reports a failing assessment.'
    (( command_status & 16 )) && lin_warn 'Bit 4: a current prefailure attribute is at/below its threshold.'
    (( command_status & 32 )) && lin_warn 'Bit 5: an attribute crossed its threshold in the past.'
    (( command_status & 64 )) && lin_warn 'Bit 6: device error-log entries are present; review age and context.'
    (( command_status & 128 )) && lin_warn 'Bit 7: self-test log errors are present; review age and context.'
    lin_section 'Health assessment limits'
    printf '%s\n' \
        'Review native SMART assessment, attributes/error counters, temperatures and self-test/error history where supported.' \
        'A passing SMART assessment or exit 0 does NOT conclusively establish device health.' \
        'NVMe, ATA and SCSI expose different fields. USB/RAID/virtual devices may hide health data or require controller-specific access.' \
        'Historical errors do not establish a current failure. No tests, repairs, resets or SMART configuration changes are performed.'
    # Operational bits fail the check; health/history findings remain visible as native evidence.
    (( (command_status & 7) == 0 ))
}

lin_check_device_health() {
    lin_storage_require_command smartctl smartmontools || return 1
    lin_storage_require_command lsblk util-linux || return 1
    lin_require_root || return 1
    local inventory device_path device_type device_size choice index selected_device
    local -a device_paths=() device_sizes=()
    inventory=$(lsblk -dnpo NAME,TYPE,SIZE 2>&1) || { printf '%s\n' "$inventory"; lin_warn 'Block device discovery failed.'; return 1; }
    while read -r device_path device_type device_size; do
        [[ $device_type == disk ]] || continue
        lin_storage_valid_device "$device_path" || continue
        device_paths+=("$device_path"); device_sizes+=("$device_size")
    done <<<"$inventory"
    (( ${#device_paths[@]} )) || { lin_warn 'No accessible disk-type block devices were discovered; no SMART query performed.'; return 1; }
    while true; do
        lin_header 'Select a storage device for SMART'
        printf '%s\n' 'Discovered disks only; partitions/loop devices excluded. RAID/USB health passthrough may be unavailable.'
        for ((index=0; index<${#device_paths[@]}; index++)); do
            lin_menu_item "$((index+1))" "${device_paths[$index]} | ${device_sizes[$index]}"
        done
        lin_menu_item B 'Back' "$LIN_DIM"
        lin_menu_read || return 0
        choice=$LIN_MENU_CHOICE
        case ${choice^^} in B|Q|0) return 0 ;; esac
        # Match only displayed keys; never turn untrusted menu input into arithmetic or shell code.
        for ((index=0; index<${#device_paths[@]}; index++)); do
            if [[ $choice == "$((index+1))" ]]; then
                selected_device=${device_paths[$index]}
                lin_smart_read_device "$selected_device"
                return $?
            fi
        done
        lin_warn 'Choose a listed device or B to return.'
    done
}

lin_guided_storage_troubleshooting() {
    lin_header 'Guided storage troubleshooting'
    printf '%s\n' 'Collect performance, process I/O and selected-process evidence; unavailable steps can be skipped. All actions are read-only.'
    lin_section '1. Analyse storage performance'
    lin_check_storage_performance || true
    lin_section '2. Identify processes generating storage activity'
    lin_check_process_io || true
    lin_section '3. Investigate selected processes and ancestry'
    while lin_confirm 'Investigate a PID from the sampled output?'; do
        lin_investigate_process || true
    done
    lin_section '4. Optional storage device health'
    if lin_confirm 'Select a device and read its SMART information?'; then lin_check_device_health || true; fi
    printf '\n%s\n' 'Workflow finished. Samples are not simultaneous; device/process mappings and PIDs may change. No processes or storage configuration were modified.'
}
