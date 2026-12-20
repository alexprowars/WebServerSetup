# shellcheck shell=bash
# Only the UI controls screen positions and formatting. Never interpret data
# as a printf format, terminal escape sequence or shell command.
UI_OWNER=0 UI_ACTIVE=0 UI_DIR='' UI_RESIZE=1 UI_TRUECOLOR=0 UI_TTY=''
UI_KEY='' UI_MSG='' UI_BUF='' UI_WIDTH=80 UI_HEIGHT=24 UI_X=0 UI_Y=0
UI_HOST='' UI_CHOICE='' UI_VALUE='' UI_RULE=''
ui_colors() {
    local esc=$'\033['
    if [[ ( -n ${NO_COLOR-} && $UI_TRUECOLOR == 0 ) || $TERM == dumb || $TERM == unknown ]]; then
        base=0 ink=0 soft=0 violet=1 accent=1 ok=1 amber=1 selected=7 strong=1
    elif (( UI_TRUECOLOR )) || [[ ${COLORTERM-} == truecolor || ${COLORTERM-} == 24bit || $TERM == *-direct ]]; then
        # Command search palette — #161323, #c5a5ff and #352851.
        base='48;2;22;19;35' ink='38;2;228;235;246' soft='38;2;163;168;191'
        violet='38;2;197;165;255' accent="1;$violet" strong="1;$ink"
        selected="1;48;2;53;40;81;$violet" ok='38;2;118;221;169' amber='38;2;239;187;118'
    elif [[ $TERM == *256* ]]; then
        base='48;5;234' ink='38;5;255' soft='38;5;146' violet='38;5;183'
        strong="1;$ink" accent="1;$violet" selected='1;48;5;54;38;5;225'
        ok='38;5;115' amber='38;5;222'
    else
        base=40 ink=37 soft=37 violet=95 accent='1;95' strong='1;37'
        selected='1;45;97' ok=92 amber=93
    fi
    UI_BASE="${esc}0;${base};${ink}m"
}
ui_dimensions() {
    local rows cols
    if ! read -r rows cols < <(stty size 2>/dev/null); then rows=24 cols=80; fi
    if [[ ! $rows =~ ^[1-9][0-9]*$ || ! $cols =~ ^[1-9][0-9]*$ ]]; then rows=24 cols=80; fi
    UI_WIDTH=$(( cols > 100 ? 100 : cols ))
    UI_HEIGHT=$(( rows > 28 ? 28 : rows ))
    UI_X=$(( (cols-UI_WIDTH)/2 )) UI_Y=$(( (rows-UI_HEIGHT)/2 ))
    printf -v UI_RULE '%*s' "$UI_WIDTH" ''
    UI_RULE=${UI_RULE// /─}
    UI_RESIZE=0
}
ui_enter() {
    UI_TTY=$(stty -g)
    UI_OWNER=$BASHPID UI_ACTIVE=1 UI_RESIZE=1
    trap 'UI_RESIZE=1' WINCH
    trap 'exit 130' TSTP
    stty -echo -icanon -ixon min 1 time 0
    printf '\033[?1049h\033[?25l\033[?2004h%s\033[2J\033[H' "$UI_BASE"
}
ui_leave() {
    if (( UI_ACTIVE && UI_OWNER == BASHPID )); then
        trap - WINCH TSTP
        stty "$UI_TTY" 2>/dev/null || :
        printf '\033[0m\033[?2004l\033[?25h\033[?1049l'
        UI_ACTIVE=0
    fi
}
ui_drop_profile() {
    if [[ $UI_DIR == /run/server-setup-ui.???????? && -d $UI_DIR && ! -L $UI_DIR && $UI_OWNER == "$BASHPID" ]]; then
        rm -rf -- "$UI_DIR"
        UI_DIR=''
    fi
}
ui_cleanup() {
    ui_leave
    ui_drop_profile
}

# A single Esc goes back. Suppress input echo while rendering.
ui_key() {
    local c='' n='' seq='' i rc
    while :; do
        if IFS= read -rsn1 -t 0.6 c; then break; else rc=$?; fi
        if (( UI_RESIZE )); then UI_KEY=resize; return 0; fi
        if (( rc<=128 )); then exit 0; fi
    done
    case $c in
        $'\033') UI_KEY=esc
            if IFS= read -rsn1 -t 0.13 n && [[ $n == '[' || $n == O ]]; then
                UI_KEY=other
                for ((i=0;i<10;i++)); do
                    IFS= read -rsn1 -t 0.13 n || break
                    seq+=$n
                    [[ $n =~ [0-9\;] ]] || break
                done
                case $seq in
                    200~)
                        # Pasted text must never confirm a command.
                        UI_PASTE='' UI_KEY=paste
                        while IFS= read -rsn1 -t 1 n; do
                            if [[ $n == $'\033' ]]; then
                                if IFS= read -rsn5 -t 1 n && [[ $n == '[201~' ]]; then break; fi
                            elif [[ -n $n && $n != [[:cntrl:]] ]] && (( ${#UI_PASTE}<512 )); then
                                UI_PASTE+=$n
                            fi
                        done;;
                    A) UI_KEY=up;; B) UI_KEY=down;; C) UI_KEY=right;; D) UI_KEY=left;;
                    H|1~|7~) UI_KEY=home;; F|4~|8~) UI_KEY=end;;
                    5~) UI_KEY=pgup;; 6~) UI_KEY=pgdn;; Z) UI_KEY=backtab;;
                esac
            fi;;
        ''|$'\r') UI_KEY=enter;;
        $'\177'|$'\010') UI_KEY=erase;;
        $'\025') UI_KEY=clear;;
        $'\006') UI_KEY=CtrlF;;
        $'\t') UI_KEY=tab;;
        $'\004') UI_KEY=esc;;
        [[:cntrl:]]) UI_KEY=other;;
        *) UI_KEY=$c;;
    esac
}
ui_fit() {
    while :; do
        if (( UI_RESIZE )); then ui_dimensions; fi
        if (( UI_WIDTH >= 52 && UI_HEIGHT >= 16 )); then return 0; fi
        printf '\033[H\033[2JResize to at least 52×16\n\rQ to quit · ./setup.sh --plain'
        ui_key
        if [[ $UI_KEY == q || $UI_KEY == Q || $UI_KEY == esc ]]; then exit 0; fi
        UI_RESIZE=1
    done
}
ui_cell() {
    local line=$1 col=$2 len=$3 style=$4 txt=$5 block pad
    (( line>0 && line<=UI_HEIGHT && col>=1 && col<=UI_WIDTH && len>0 )) || return 0
    if (( col + len > UI_WIDTH+1 )); then len=$(( UI_WIDTH-col+1 )); fi
    txt=${txt//[[:cntrl:]]/ }
    if (( ${#txt} > len )); then txt="${txt:0:len-1}…"; fi
    printf -v pad '%*s' "$((len-${#txt}))" ''
    printf -v block '\033[%d;%dH\033[0;%s;%sm%s%s' "$((UI_Y+line))" "$((UI_X+col))" "$base" "$style" "$txt" "$pad"
    UI_BUF+=$block
}
ui_row() { ui_cell "$1" 3 "$((UI_WIDTH-4))" "$2" "$3"; }
ui_header() {
    ui_fit
    local right="$UI_HOST · $OS $REL"
    UI_BUF="$UI_BASE"$'\033[H\033[J'
    ui_cell 1 3 2 "$accent" '›_'
    ui_cell 1 6 21 "$strong" 'SERVER SETUP'
    if (( ${#right} > UI_WIDTH-29 )); then right=${right:0:UI_WIDTH-30}…; fi
    ui_cell 1 "$((UI_WIDTH-${#right}-1))" "${#right}" "$soft" "$right"
    ui_row 2 "$soft" "${UI_RULE:0:UI_WIDTH-4}"
    ui_row 3 "$accent" "$1"
}
ui_draw() {
    local help=$1 status=${2-} wide=$((UI_WIDTH-4))
    if [[ -n $UI_MSG ]]; then
        ui_row "$((UI_HEIGHT-3))" "$amber" "$UI_MSG"
        UI_MSG=''
    elif [[ -n $status ]]; then ui_row "$((UI_HEIGHT-3))" "$soft" "$status"; fi
    ui_row "$((UI_HEIGHT-2))" "$soft" "${UI_RULE:0:wide}"
    ui_row "$((UI_HEIGHT-1))" "$violet" "$help"
    printf '%s%s' "$UI_BUF" "$UI_BASE"
}
# All lists share the same scrolling logic, including 80×24 SSH sessions.
ui_move() {
    local max=$1 visible=$2
    if (( ! max )); then pos=0; return 0; fi
    case $UI_KEY in
        up|backtab) pos=$(( (pos+max-1)%max ));;
        down|tab) pos=$(( (pos+1)%max ));;
        home) pos=0;; end) pos=$((max-1));;
        pgup) pos=$((pos>visible ? pos-visible : 0));;
        pgdn) pos=$((pos+visible<max ? pos+visible : max-1));;
    esac
}
ui_offset() {
    local total=$1 cap=$2
    (( cap>0 )) || return 0
    if (( pos<top )); then top=$pos; fi
    if (( pos>=top+cap )); then top=$((pos-cap+1)); fi
    if (( top+cap>total )); then top=$((total>cap ? total-cap : 0)); fi
}
ui_item() {
    local row=$1 active=$2 title=$3 hint=${4-} blocked=${5:-0}
    local bg=$ink tail=$soft prefix='  ' right=${#hint} left
    if (( active )); then bg=$selected tail=$selected prefix='› '; fi
    if (( blocked )); then
        tail=$amber
        if (( active )); then prefix='› × '; else bg=$soft prefix='  × '; fi
    fi
    if (( right>UI_WIDTH/2-2 )); then right=$((UI_WIDTH/2-2)); fi
    left=$((UI_WIDTH-4-right))
    ui_cell "$row" 3 "$left" "$bg" "$prefix$title"
    if (( right )); then ui_cell "$row" "$((3+left))" "$right" "$tail" "$hint"; fi
}
# Edit one field and validate its value before use.
ui_input() {
    local title=$1 val=${2-} desc=${3-} check=${4-} span tmp
    UI_VALUE=''
    while :; do
        ui_header "$title"
        ui_row 5 "$soft" "$desc"
        span=$((UI_WIDTH-9)); tmp=$val
        if (( ${#tmp}>span )); then tmp="…${val: -span}"; fi
        ui_row 7 "$selected" "› ${tmp}▏"
        ui_draw 'Enter Save   Ctrl+U Clear   Esc Back'
        ui_key
        case $UI_KEY in
            esc) return 0;;
            enter)
                if [[ -z $val ]]; then UI_MSG='A value is required'
                elif [[ $check == domain ]] && ! valid_domain "$val"; then UI_MSG='Enter a lowercase domain name'
                elif [[ -n $check && $check != domain ]] && ! validate_pair "$check" "$val"; then UI_MSG="Check the value for $check"
                else UI_VALUE=$val; return 0; fi;;
            erase) val=${val%?};; clear) val='';;
            paste) val+=$UI_PASTE; val=${val:0:512};;
            ?) if (( ${#val}<512 )); then val+=$UI_KEY; fi;;
        esac
    done
}
# Options use value|label|hint|reason unavailable.
ui_choose() {
    local title=$1 init=$2 desc=$3
    shift 3
    local -a entries=("$@")
    local pos=0 top=0 i total=$# cap val label hint blocked reason=''
    UI_CHOICE=''
    if (( ! total )); then UI_MSG='No options available'; return 0; fi
    for i in "${!entries[@]}"; do
        if [[ ${entries[i]%%|*} == "$init" ]]; then pos=$i; break; fi
    done
    while :; do
        ui_header "$title"
        ui_row 5 "$soft" "$desc"
        cap=$((UI_HEIGHT-10))
        ui_offset "$total" "$cap"
        for ((i=top;i<total && i<top+cap;i++)); do
            IFS='|' read -r val label hint blocked <<<"${entries[i]}"
            if (( pos==i )); then reason=$blocked; fi
            if [[ -n $init && $val == "$init" ]]; then label="● $label"; fi
            ui_item "$((7+i-top))" "$((i==pos))" "${label:-$val}" "$hint" "${#blocked}"
        done
        if [[ -n $reason ]]; then UI_MSG=$reason; fi
        ui_draw '↑↓ Move   Enter Select   Esc Back' "$((pos+1)) / $total"
        ui_key
        case $UI_KEY in
            esc|left|q) return 0;;
            enter|right)
                if [[ -z $reason ]]; then UI_CHOICE=${entries[pos]%%|*}; return 0; fi;;
            *) ui_move "$total" "$cap";;
        esac
    done
}
ui_view() {
    local title=$1 body=$2 status=${3-} pos=0 top=0 cap i total width=0 line word style
    local -a lines
    while :; do
        ui_header "$title"
        if (( width != UI_WIDTH-4 )); then
            width=$((UI_WIDTH-4)); lines=()
            while IFS= read -r line; do
                if [[ $line =~ ^[a-z0-9.-]+[[:space:]]+([a-z][a-z0-9_-]*)[[:space:]] ]] && known_template "${BASH_REMATCH[1]}"; then
                    while [[ $line == *'  '* ]]; do line=${line//  / }; done
                fi
                while (( ${#line}>width )); do
                    word=${line:0:width}
                    if [[ $word == *' '* && ${#word} -gt 1 ]]; then
                        word=${word% *}
                        if (( ${#word}<width/2 )); then word=${line:0:width}; fi
                    fi
                    lines+=("$word"); line=${line:${#word}}; line=${line# }
                done
                lines+=("$line")
            done <<<"$body"
            total=${#lines[@]}
            if (( pos>=total )); then pos=$((total-1)); fi
        fi
        cap=$((UI_HEIGHT-8))
        ui_offset "$total" "$cap"
        for ((i=top;i<total && i<top+cap;i++)); do
            case ${lines[i]} in
                *'✓ '*|'Changes: 0'|'OK  '*) style=$ok;;
                'Error'*|'⚠'*|'  + '*|'Changes:'*|'WARN '*|'FAIL '*) style=$amber;;
                '['*) style=$violet;;
                *) style=$ink;;
            esac
            ui_row "$((5+i-top))" "$style" "${lines[i]}"
        done
        ui_draw '↑↓ Scroll   Enter / Esc Back' "$status  $((top+1))–$((top+cap>total?total:top+cap)) / $total"
        ui_key
        case $UI_KEY in
            esc|enter|left|q) return 0;;
            *) ui_move "$total" "$cap";;
        esac
    done
}
