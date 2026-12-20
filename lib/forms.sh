# shellcheck shell=bash
# Keep edits in memory. Cancelling restores the last applied profile.
declare -A UI_LABELS=(
 [HOST]='Hostname' [TIMEZONE]='Time zone' [LOCALES]='Locales'
 [SWAP_MB]='Extra swap, MiB' [PHP_SOURCE]='PHP source' [DB]='Database server'
 [MYSQL_TRACK]='MySQL channel' [NODE_LTS]='Node.js LTS' [CACHE]='Cache'
 [FAIL2BAN]='Fail2ban' [SUPERVISOR]='Supervisor' [TOOLS]='Packages'
 [USER]='System user' [ALIASES]='Aliases'
 [EXTENSIONS]='PHP extensions' [PHP]='PHP version' [DATABASE]='Database' [STATUS]='Site status'
 [UPSTREAM_PORT]='Local HTTP port'
 [PHP_LIMITS]='PHP limits' [DB_COLLATION]='Database collation'
)
declare -A UI_HELP=(
 [HOST]='Use keep to retain the current hostname' [TIMEZONE]='For example, Etc/UTC or Europe/Berlin'
 [LOCALES]='First is default · en_US.UTF-8,de_DE.UTF-8'
 [SWAP_MB]='0 keeps existing swap · add 128–65536 MiB'
 [PHP_SOURCE]='PHP source for all sites on this server'
 [DB]='Switching database engines requires migration'
 [MYSQL_TRACK]='Select an LTS series or the Innovation channel'
 [NODE_LTS]='One system-wide version from NodeSource'
 [CACHE]='Local cache services'
 [FAIL2BAN]='Protect SSH using the systemd journal'
 [SUPERVISOR]='Configure workers separately'
 [TOOLS]='Press Space to select one or more packages'
 [USER]='New Linux user for this site'
 [ALIASES]='Comma-separated aliases or none'
 [EXTENSIONS]='Space selects one or more required extensions'
 [PHP]='PHP version for the site CLI and FPM pool'
 [DATABASE]='Lowercase letters and digits, or none'
 [PHP_LIMITS]='Per-pool memory and file upload limits'
 [DB_COLLATION]='Only used when creating a managed database'
 [STATUS]='Deploy the site before going live'
 [UPSTREAM_PORT]='127.0.0.1 · port 1024–65535 except 8080'
)
ui_label() {
    UI_LABEL=$2
    # Format choices only in their own fields. Names such as "active" are literal.
    case "$1=$2" in
        HOST=keep|TIMEZONE=keep|LOCALES=keep) UI_LABEL='Keep current';;
        FAIL2BAN=no|SUPERVISOR=no) UI_LABEL='No';;
        FAIL2BAN=yes|SUPERVISOR=yes) UI_LABEL='Yes';;
        DB=none|DATABASE=none|ALIASES=none|EXTENSIONS=none|NODE_LTS=none|TOOLS=none|CACHE=none) UI_LABEL='None';;
        PHP_SOURCE=os) UI_LABEL='OS packages';;
        PHP_LIMITS=standard) UI_LABEL='Standard · 32M upload';;
        PHP_LIMITS=large) UI_LABEL='Large · 100M upload';;
        DB_COLLATION=auto) UI_LABEL='Engine default';;
        PHP=os) UI_LABEL="System · ${default_php[$OS$REL]}";;
        PHP_SOURCE=sury) UI_LABEL=Surý;;
        STATUS=maintenance) UI_LABEL='Paused · 503';;
        STATUS=active) UI_LABEL='Active';;
        DB=mysql) UI_LABEL='Oracle MySQL';;
        DB=mariadb) UI_LABEL=MariaDB;;
        DB=external) UI_LABEL='External database';;
        CACHE=redis) UI_LABEL='Redis';;
        CACHE=memcached) UI_LABEL='Memcached';;
        CACHE=both) UI_LABEL='Redis + Memcached';;
        MYSQL_TRACK=*) ui_track_name "$2";;
    esac
}
ui_checklist() {
    local title=$1 val=$2 pos=0 top=0 cap i name mark count result=''
    shift 2
    local -a options=("$@")
    local -A selected_items=()
    for name in "${options[@]}"; do
        if [[ ,$val, == *",$name,"* ]]; then selected_items[$name]=1; fi
    done
    while :; do
        count=${#selected_items[@]}
        ui_header "$title · selected $count"
        cap=$((UI_HEIGHT-8))
        ui_offset "$#" "$cap"
        for ((i=top;i<$# && i<top+cap;i++)); do
            name=${options[i]} mark='[ ]'
            if [[ -v 'selected_items[$name]' ]]; then mark='[✓]'; fi
            ui_item "$((i-top+5))" "$((i==pos))" "$mark $name"
        done
        ui_draw '↑↓ Move  Space Toggle  Enter Save  Esc Back' "$((pos+1)) / $#  ·  Unchecking keeps the package installed"
        ui_key
        case $UI_KEY in
            esc|q|left) UI_CHOICE=''; return 0;;
            ' ') name=${options[pos]}
                if [[ -v 'selected_items[$name]' ]]; then unset 'selected_items[$name]'
                else selected_items[$name]=1; fi;;
            enter)
                for name in "${options[@]}"; do
                    if [[ -v 'selected_items[$name]' ]]; then result+="${result:+,}$name"; fi
                done
                UI_CHOICE=${result:-none}; return 0;;
            *) ui_move "$#" "$cap";;
        esac
    done
}
ui_edit() {
    local group=$1 field=$2 title=${UI_LABELS[$2]} desc=${UI_HELP[$2]} val n flag
    local -n target_map=$group
    local -a opts=()
    val=${target_map[$field]}
    case $field in
        PHP_SOURCE)
            if (( UI_READY && ${#domains[@]} )); then UI_MSG='Switching PHP sources requires migration'; return 0; fi
            opts=('os|OS packages|system version' 'sury|Surý|packages.sury.org');;
        DB)
            if [[ -n $UI_DB ]]; then
                if [[ $UI_DB == mysql ]]; then ui_channels; else UI_MSG='MariaDB installed. Migrate separately.'; fi
                return 0
            fi
            opts=('none|Skip' 'mysql|Oracle MySQL|LTS / Innovation' 'mariadb|MariaDB|OS packages' 'external|External database');;
        MYSQL_TRACK)
            if [[ $UI_DB == mysql ]]; then ui_channels; return 0; fi
            opts=('8.4|8.4 LTS|default' '9.7|9.7 LTS' 'innovation|Innovation|latest releases');;
        NODE_LTS)
            if [[ -n $UI_NODE && $val != none ]]; then UI_MSG='Change the system version separately'; return 0; fi
            opts=('none|Skip installation')
            for n in $(node_versions); do opts+=("$n|Node.js $n.x|LTS"); done;;
        CACHE) opts=('none|Skip installation' 'redis|Redis' 'memcached|Memcached' 'both|Redis and Memcached');;
        FAIL2BAN|SUPERVISOR) opts=('no|Skip|keep installed' 'yes|Install and start');;
        TOOLS|EXTENSIONS)
            local list_pattern=$ext_rx
            if [[ $field == TOOLS ]]; then list_pattern=$tools_rx; fi
            IFS='|' read -ra opts <<<"${list_pattern:2:-2}"
            ui_checklist "$title" "$val" "${opts[@]}"
            if [[ -n $UI_CHOICE ]]; then target_map[$field]=$UI_CHOICE; fi
            return 0;;
        STATUS) opts=('maintenance|Pause|HTTP 503' 'active|Go live|check HTTP');;
        PHP_LIMITS) opts=('standard|Standard|32M file · 256M RAM' 'large|Large|100M file · 512M RAM');;
        DB_COLLATION) opts=('auto|Engine default|utf8mb4' 'utf8mb4_unicode_ci|utf8mb4_unicode_ci|Unicode');;
        PHP)
            opts=("os|System version|${default_php[$OS$REL]}")
            if [[ ${H[PHP_SOURCE]} == sury ]]; then
                for n in 8.2 8.3 8.4 8.5; do
                    flag='check APT'
                    if [[ -x /usr/bin/php$n && -x /usr/sbin/php-fpm$n ]]; then flag='installed'; fi
                    opts+=("$n|PHP $n|$flag")
                done
                opts+=('custom|Other version|X.Y')
            fi;;
        *)
            ui_input "$title" "$val" "$desc" "$field"
            if [[ -n $UI_VALUE ]]; then target_map[$field]=$UI_VALUE; fi
            return 0;;
    esac
    ui_choose "$title" "$val" "$desc" "${opts[@]}"
    if [[ $UI_CHOICE == custom ]]; then
        ui_input "$title" "$val" "$desc" PHP
        UI_CHOICE=$UI_VALUE
    fi
    if [[ -n $UI_CHOICE ]]; then target_map[$field]=$UI_CHOICE; fi
}
# Allow moving between steps without editing every field.
ui_fields() {
    local group=$1 title=$2 tip=$3
    shift 3
    local -n values=$group
    local -a keys=()
    local key pos=0 top=0 i total cap gap row
    UI_PAGE=''
    while :; do
        keys=()
        for key in "$@"; do
            if [[ $key == MYSQL_TRACK && ${H[DB]} != mysql ]]; then continue; fi
            if [[ $key == DB_COLLATION && ${values[DATABASE]} == none ]]; then values[DB_COLLATION]=auto; continue; fi
            keys+=("$key")
        done
        total=${#keys[@]}
        ui_header "$title"
        cap=$((UI_HEIGHT-9))
        gap=$(( cap>=2*(total+1) ? 2 : 1 ))
        if (( pos>total )); then pos=$total; fi
        ui_offset "$((total+1))" "$cap"
        for ((i=top;i<=total && i<top+cap;i++)); do
            row=$((5+(i-top)*gap))
            if (( i==total )); then ui_item "$row" "$((i==pos))" 'Next →' 'Tab'
            else
                key=${keys[i]}
                ui_label "$key" "${values[$key]}"
                ui_item "$row" "$((i==pos))" "${UI_LABELS[$key]}" "$UI_LABEL"
            fi
        done
        if (( pos<total )); then ui_row "$((UI_HEIGHT-4))" "$soft" "${UI_HELP[${keys[pos]}]}"; fi
        ui_draw '↑↓ Field  Enter Edit  Tab Next  Esc Back' "$tip"
        ui_key
        case $UI_KEY in
            esc|left|backtab) UI_PAGE=prev; return 0;;
            q|Q) UI_PAGE=cancel; return 0;;
            tab|right) UI_PAGE=next; return 0;;
            enter)
                if (( pos==total )); then UI_PAGE=next; return 0; fi
                ui_edit "$group" "${keys[pos]}";;
            *) ui_move "$((total+1))" "$cap";;
        esac
    done
}
ui_preset() {
    local id label hint path err
    local -a options=()
    while IFS='|' read -r id label hint; do
        options+=("$id|$label|$id · $hint")
    done < <(preset_entries)
    options+=('custom|Load custom preset|.conf file')
    ui_choose 'Add site / Preset' '' 'Site settings only · deploy code separately' "${options[@]}"
    [[ -n $UI_CHOICE ]] || return 0
    if [[ $UI_CHOICE == custom ]]; then
        ui_input 'Custom preset' '/root/site.conf' 'Absolute path to a saved .conf file'
        path=$UI_VALUE
        UI_CHOICE=''
        [[ -n $path ]] || return 0
        if [[ $path != /*.conf ]]; then UI_MSG='Choose an absolute .conf path'; return 0; fi
        if ! err=$(preset_load "$path" 2>&1); then ui_view 'Invalid preset' "$err"; return 0; fi
        UI_CHOICE=$path
    fi
    preset_load "$UI_CHOICE"
}
ui_site_form() {
    local d=${1-} old=${1-} key err label
    local -a keys=()
    site_defaults
    if [[ -z $d ]]; then
        ui_input 'Add site / Domain' '' 'For example, shop.example.org' domain
        d=$UI_VALUE
        [[ -n $d ]] || return 0
        if [[ -n ${S[$d,TEMPLATE]-} ]]; then UI_MSG='This site already exists'; return 0; fi
        ui_preset
        [[ -n $UI_CHOICE ]] || return 0
        label=$PRESET_LABEL
        preset_seed_user "$d"
        keys=(USER)
    else
        for key in "${skeys[@]}"; do V[$key]=${S[$d,$key]}; done
        label=${V[TEMPLATE]}
    fi
    keys+=(ALIASES)
    if uses_php "${V[TEMPLATE]}"; then
        keys+=(PHP EXTENSIONS PHP_LIMITS)
        if [[ -z $old && ${H[DB]} =~ ^(mysql|mariadb)$ ]]; then
            keys+=(DATABASE)
            if [[ ${H[DB]} == mysql ]]; then keys+=(DB_COLLATION); fi
        fi
    fi
    if uses_upstream "${V[TEMPLATE]}"; then keys+=(UPSTREAM_PORT); fi
    keys+=(STATUS)
    while :; do
        ui_fields V "Site / $d · $label" 'Tab Save to draft · Esc Cancel' "${keys[@]}"
        if [[ $UI_PAGE != next ]]; then return 0; fi
        if err=$( (
            if [[ -z $old ]]; then add_site "$d"
            else for key in "${skeys[@]}"; do S[$d,$key]=${V[$key]}; done; fi
            validate_profile
        ) 2>&1 ); then break; fi
        ui_view 'Site / Review required' "$err"
    done
    if [[ -z $old ]]; then add_site "$d"
    else for key in "${skeys[@]}"; do S[$d,$key]=${V[$key]}; done; fi
    UI_SITE_SAVED=$d
}
ui_sites_step() {
    local pos=0 top=0 i row cap n action
    while :; do
        ui_header 'Setup 4/5 · Sites'
        cap=$((UI_HEIGHT-9)) n=${#domains[@]}
        ui_offset "$((n+2))" "$cap"
        for ((i=top;i<n+2 && i<top+cap;i++)); do
            row=$((5+i-top))
            if (( i==0 )); then ui_item "$row" "$((i==pos))" '+ Add site'
            elif (( i==n+1 )); then ui_item "$row" "$((i==pos))" 'Next →' 'Tab'
            else
                action=${domains[i-1]}
                ui_item "$row" "$((i==pos))" "$action" "$(site_runtime "$action") · ${S[$action,STATUS]}"
            fi
        done
        ui_draw '↑↓ Move  Enter Edit  Tab Next  Esc Back' 'Changes are still in the draft'
        ui_key
        case $UI_KEY in
            esc|left|backtab) UI_PAGE=prev; return 0;;
            q|Q) UI_PAGE=cancel; return 0;;
            right|tab) UI_PAGE=next; return 0;;
            enter)
                if (( pos==n+1 )); then UI_PAGE=next; return 0
                elif (( pos==0 )); then ui_site_form
                else ui_site_form "${domains[pos-1]}"; fi;;
            *) ui_move "$((n+2))" "$cap";;
        esac
    done
}

ui_draft() {
    local err ver summary key d valid=0
    UI_PAGE=prev
    if ! err=$(validate_profile 2>&1); then ui_view 'Review the profile' "$err"; return 0; fi
    ui_drop_profile
    UI_DIR=$(mktemp -d /run/server-setup-ui.XXXXXXXX)
    profile_write "$UI_DIR/profile"
    ui_track_name "${H[MYSQL_TRACK]}"
    ver=${H[DB]}
    if [[ $ver == mysql ]]; then ver="MySQL $UI_LABEL"; fi
    summary="Database|$ver"
    while :; do
        ui_header 'Setup 5/5 · Review profile'
        local r=5
        for key in HOST DB PHP_SOURCE NODE_LTS FAIL2BAN SUPERVISOR; do
            ui_label "$key" "${H[$key]}"
            if [[ $key == DB && ${H[DB]} == mysql ]]; then UI_LABEL=${summary#*|}; fi
            ui_item "$r" 0 "${UI_LABELS[$key]}" "$UI_LABEL"
            ((++r))
        done
        ui_item "$r" 0 'Sites' "${#domains[@]}"
        ((++r))
        for d in "${domains[@]}"; do
            if (( r>=UI_HEIGHT-5 )); then break; fi
            ui_label STATUS "${S[$d,STATUS]}"
            ui_item "$r" 0 "$d" "$(site_runtime "$d") · $UI_LABEL"
            ((++r))
        done
        if (( valid )); then
            ui_draw 'Enter Review and confirm   Esc Back   Q Cancel' 'Next, review the plan and confirm explicitly'
        else
            ui_draw 'Enter Show plan   Esc Back   Q Cancel' 'Viewing the plan makes no changes'
        fi
        ui_key
        case $UI_KEY in
            esc|left|backtab) UI_PAGE=prev; break;;
            q|Q) UI_PAGE=cancel; break;;
            enter|right)
                if (( valid )); then ui_run apply --profile "$UI_DIR/profile"; UI_PAGE=done; break
                else
                    ui_report 'Planned changes' plan --profile "$UI_DIR/profile"
                    if (( UI_RC==0 )); then valid=1; fi
                fi;;
        esac
    done
    ui_drop_profile
}
ui_setup() {
    local step=${1:-1} hint='Q Cancel setup · review before applying'
    UI_RELOAD=1
    if [[ $UI_DB == mysql ]]; then
        if ! validate_pair MYSQL_TRACK "$UI_TRACK"; then
            UI_MSG='Unknown MySQL channel. Check mysql.track'
            return 0
        fi
        if [[ ${H[DB]} != external && ( $UI_READY == 0 || ${H[DB]} == mysql ) ]]; then
            H[DB]=mysql H[MYSQL_TRACK]=$UI_TRACK
        fi
    elif [[ $UI_DB == mariadb && $UI_READY == 0 ]]; then H[DB]=mariadb; fi
    while (( step>0 )); do
        case $step in
            1) ui_fields H 'Setup 1/5 · System' "$hint" HOST TIMEZONE LOCALES SWAP_MB;;
            2) ui_fields H 'Setup 2/5 · Software' "$hint" PHP_SOURCE DB MYSQL_TRACK NODE_LTS CACHE;;
            3) ui_fields H 'Setup 3/5 · Services' "$hint" FAIL2BAN SUPERVISOR TOOLS;;
            4) ui_sites_step;;
            5) ui_draft;;
        esac
        case $UI_PAGE in
            next) ((++step));;
            prev) step=$((step-1));;
            *) break;;
        esac
    done
}
