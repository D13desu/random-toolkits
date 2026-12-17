# Python is optional; no package downloads or privilege escalation.
lin_check_deleted_open() {
    lin_header 'Deleted but open files'
    lin_has python3 || { lin_warn 'This inspector requires Python 3 (standard library only).'; return 1; }
    lin_storage_python deleted "${1:-/}"
}

lin_check_storage_discrepancy() {
    lin_header 'Filesystem usage discrepancy diagnostics'
    lin_has python3 || { lin_warn 'This inspector requires Python 3 (standard library only).'; return 1; }
    lin_storage_python discrepancy "${1:-/}"
}

lin_storage_menu() {
    local choice path
    while true; do
        lin_header 'Storage diagnostics'
        lin_menu_item '1' 'Storage summary'
        lin_menu_item '2' 'Deleted but open files (10 second / 50,000 descriptor limit)'
        lin_menu_item '3' 'Filesystem usage discrepancy (optional bounded directory scan)'
        lin_menu_item '4' 'Storage performance (iostat)'
        lin_menu_item '5' 'Per-process storage activity (pidstat; root)'
        lin_menu_item '6' 'Selected storage device health (SMART; root)'
        lin_menu_item '7' 'Investigate a process and parent hierarchy'
        lin_menu_item '8' 'Guided storage troubleshooting'
        lin_menu_item 'B' 'Back' "$LIN_DIM"
        lin_menu_read || return 0
        choice=$LIN_MENU_CHOICE
        case ${choice^^} in
            1) lin_show_check storage ;;
            2|3)
                path=$(lin_read 'Filesystem directory [/]; B: back: ') || continue
                [[ ${path^^} == B || ${path^^} == Q ]] && continue
                path=${path:-/}
                if [[ $choice == 2 ]]; then lin_check_deleted_open "$path"
                elif lin_confirm 'Scan this directory with du (up to 20s), then inspect deleted-open files (up to 10s)?'; then
                    lin_check_storage_discrepancy "$path"
                fi
                lin_pause ;;
            4) lin_check_storage_performance; lin_pause ;;
            5) lin_check_process_io; lin_pause ;;
            6) lin_check_device_health; lin_pause ;;
            7) lin_investigate_process; lin_pause ;;
            8) lin_guided_storage_troubleshooting; lin_pause ;;
            B|Q|0) return 0 ;;
        esac
    done
}
