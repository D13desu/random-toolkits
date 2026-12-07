# Bash menu input uses the controlling terminal, never the curl | bash script stream.
declare -A LIN_MENU_MEMORY=()
LIN_MENU_KEYS=() LIN_MENU_LABELS=() LIN_MENU_COLORS=()
LIN_MENU_TITLE='' LIN_MENU_CHOICE='' LIN_MENU_INTERACTIVE=0 LIN_MENU_WIDTH=80

lin_menu_begin() {
    LIN_MENU_TITLE=$1
    LIN_MENU_KEYS=() LIN_MENU_LABELS=() LIN_MENU_COLORS=()
    LIN_MENU_INTERACTIVE=0 LIN_MENU_WIDTH=80
    if [[ -t 1 && -r /dev/tty && ${TERM:-dumb} != dumb ]] && command -v tput >/dev/null 2>&1; then
        local dimensions
        dimensions=$(stty size </dev/tty 2>/dev/null) || return 0
        read -r LIN_MENU_HEIGHT LIN_MENU_WIDTH <<<"$dimensions"
        if [[ $LIN_MENU_HEIGHT =~ ^[1-9][0-9]*$ && $LIN_MENU_WIDTH =~ ^[1-9][0-9]*$ ]] &&
            (( LIN_MENU_WIDTH >= 60 )) &&
            LIN_MENU_SAVE=$(tput sc 2>/dev/null) && LIN_MENU_RESTORE=$(tput rc 2>/dev/null) && LIN_MENU_UP=$(tput cuu1 2>/dev/null) && LIN_MENU_ERASE=$(tput el 2>/dev/null); then
            LIN_MENU_INTERACTIVE=1
        fi
    fi
}

lin_menu_row() {
    local index=$1 selected=$2 newline=${3:-yes} marker=' ' color=${LIN_MENU_COLORS[$1]}
    if [[ $selected == yes ]]; then marker='>'; color=$LIN_CYAN; fi
    local label="[${LIN_MENU_KEYS[$index]}] ${LIN_MENU_LABELS[$index]}"
    # Leave the final column unused to avoid automatic wrapping while repainting.
    label=$(lin_truncate "$label" "$((LIN_MENU_WIDTH-4))")
    printf '%s %s%s%s' "$marker" "$color" "$label" "$LIN_RESET"
    [[ $newline == no ]] || printf '\n'
}

lin_menu_register() {
    local index=${#LIN_MENU_KEYS[@]} selected=no
    LIN_MENU_KEYS+=("$1") LIN_MENU_LABELS+=("$2") LIN_MENU_COLORS+=("${3:-$LIN_GREEN}")
    if (( LIN_MENU_INTERACTIVE )); then
        if [[ ${LIN_MENU_MEMORY[$LIN_MENU_TITLE]:-${LIN_MENU_KEYS[0]}} == "$1" ]]; then selected=yes; fi
        lin_menu_row "$index" "$selected"
    else
        printf '  %s[%s]%s %s\n' "${3:-$LIN_GREEN}" "$1" "$LIN_RESET" "$2"
    fi
}

lin_menu_repaint() {
    local index=$1 selected=$2 distance
    # Bash expands every assignment in one local command before assigning index.
    distance=$(( ${#LIN_MENU_KEYS[@]}-index+1 ))
    printf '%s\r' "$LIN_MENU_SAVE"
    while (( distance > 0 )); do printf '%s' "$LIN_MENU_UP"; distance=$((distance-1)); done
    printf '%s' "$LIN_MENU_ERASE"
    lin_menu_row "$index" "$selected" no
    printf '%s' "$LIN_MENU_RESTORE"
}

lin_menu_read() {
    local count=${#LIN_MENU_KEYS[@]} selected=0 old=0 i key sequence digits='' fd dimensions
    LIN_MENU_CHOICE=''
    for ((i=0;i<count;i++)); do
        [[ ${LIN_MENU_KEYS[$i]} != "${LIN_MENU_MEMORY[$LIN_MENU_TITLE]:-}" ]] || selected=$i
    done
    if (( ! LIN_MENU_INTERACTIVE || count == 0 || count+8 > LIN_MENU_HEIGHT || LIN_MENU_WIDTH < 60 )); then
        LIN_MENU_CHOICE=$(lin_read 'Select: ') || return 1
    else
        exec {fd}</dev/tty || return 1
        printf 'Arrows + Enter | number + Enter | letter | Esc/Backspace/Q: back | Ctrl+C: quit\nSelect: '
        while true; do
            key=''
            IFS= read -r -s -n 1 -u "$fd" key || { exec {fd}<&-; printf '\n'; return 1; }
            dimensions=$(stty size <&"$fd" 2>/dev/null) || dimensions=''
            if [[ $dimensions != "$LIN_MENU_HEIGHT $LIN_MENU_WIDTH" ]]; then
                # Coordinates are stale. Show a fresh list and use typed input for this selection.
                # Drain the rest of an escape sequence before switching to line input.
                while IFS= read -r -s -n 1 -t 0.05 -u "$fd" key; do :; done
                if [[ $dimensions =~ ^([0-9]+)[[:space:]]+([0-9]+)$ ]]; then
                    LIN_MENU_WIDTH=${BASH_REMATCH[2]}
                    (( LIN_MENU_WIDTH >= 8 )) || LIN_MENU_WIDTH=8
                fi
                printf '\nTerminal resized; enter a number/letter.\n'
                for ((i=0;i<count;i++)); do lin_menu_row "$i" no; done
                LIN_MENU_CHOICE=$(lin_read 'Select: ') || return 1
                break
            fi
            old=$selected
            case $key in
                $'\033')
                    sequence=''
                    if IFS= read -r -s -n 1 -t 0.1 -u "$fd" sequence && [[ $sequence == '[' || $sequence == O ]]; then
                        key=''; IFS= read -r -s -n 1 -t 0.1 -u "$fd" key || key=''
                        case $key in
                            A) (( selected == 0 )) || selected=$((selected-1)) ;;
                            B) (( selected >= count-1 )) || selected=$((selected+1)) ;;
                            H) selected=0 ;; F) selected=$((count-1)) ;;
                            1|4|7|8) sequence=''; IFS= read -r -s -n 1 -t 0.1 -u "$fd" sequence || sequence=''
                                if [[ $sequence == '~' ]]; then
                                    case $key in 1|7) selected=0 ;; 4|8) selected=$((count-1)) ;; esac
                                fi ;;
                        esac
                    else LIN_MENU_CHOICE=0; break; fi ;;
                '') LIN_MENU_CHOICE=${digits:-${LIN_MENU_KEYS[$selected]}}; break ;;
                $'\177'|$'\b')
                    LIN_MENU_CHOICE=0; break ;;
                [0-9]) if (( ${#digits} < 9 )); then digits+=$key; fi ;;
                [qQ]) LIN_MENU_CHOICE=0; break ;;
                [a-zA-Z])
                    for ((i=0;i<count;i++)); do
                        if [[ ${key^^} == "${LIN_MENU_KEYS[$i]^^}" ]]; then LIN_MENU_CHOICE=${LIN_MENU_KEYS[$i]}; break; fi
                    done
                    [[ -z $LIN_MENU_CHOICE ]] || break
                    if [[ ${key^^} == B ]]; then LIN_MENU_CHOICE=0; break; fi ;;
            esac
            if (( selected != old )); then
                lin_menu_repaint "$old" no; lin_menu_repaint "$selected" yes
            fi
            printf '\r%sSelect: %s' "$LIN_MENU_ERASE" "$digits"
        done
        exec {fd}<&-
        printf '\n'
    fi
    case $LIN_MENU_CHOICE in q|Q|$'\033'|$'\177'|$'\b') LIN_MENU_CHOICE=0 ;; esac
    for ((i=0;i<count;i++)); do
        if [[ ${LIN_MENU_CHOICE^^} == "${LIN_MENU_KEYS[$i]^^}" ]]; then
            LIN_MENU_MEMORY[$LIN_MENU_TITLE]=${LIN_MENU_KEYS[$i]}; break
        fi
    done
}
