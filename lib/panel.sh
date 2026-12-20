# shellcheck shell=bash
# Share one command catalog between the dashboard and search.
UI_SECTIONS=(System Sites PHP MySQL Services Profile Checks)
UI_TASKS=(
 '0|configure|Set up server|wizard|setup system settings install hostname time zone locales swap network'
 '0|ssh-keys|Require SSH keys|SSH|security access public key authentication'
 '0|firewall|Firewall rules|UFW|firewall ports network security'
 '1|site-list|List sites|domains|site list websites'
 '1|site-add|Add site|from preset|site add presets templates nginx apache'
 '1|preset-save|Save site preset|reuse settings|save preset template .conf'
 '1|site-edit|Edit site|settings|site edit php aliases domains'
 '1|pause|Pause site|HTTP 503|maintenance site pause disable'
 '1|enable|Enable site|go live|site enable publish active'
 '1|tls|Request certificate|TLS|ssl https certbot letsencrypt'
 '2|php-list|Site extensions|PHP CLI and FPM|php list modules'
 '2|php-add|Add extension|site requirement|php add module'
 '2|php-remove|Remove requirement|site extension|php remove module'
 '2|php-toggle|Toggle extension|all sites on version|php disable enable cli fpm module'
 '2|branch|Change PHP version|one site|php sury version branch'
 '3|channel|MySQL channel|LTS / Innovation|version database mysql 8.4 9.7 migration'
 '3|grants|Database privileges|GRANTS|db mysql mariadb permissions'
 '3|dump|Create dump|.sql.gz|db backup mysql mariadb export'
 '3|import|Restore dump|new database|db import mysql mariadb'
 '3|add-user|Create database user|privileges|db mysql mariadb account'
 '3|revoke|Revoke privileges|database user|db mysql mariadb permissions'
 '4|services|Configure services|wizard|supervisor fail2ban tools nodejs redis memcached'
 '4|worker|Site workers|Supervisor|worker background process queue'
 '4|mail|Mail and test delivery|SMTP relay|mail postfix email'
 '4|stack|Sources and versions|software|node nodejs php mysql mariadb redis cache sury'
 '5|portable|Export for migration|sites paused|export portable config profile'
 '5|export|Save profile|current settings|export settings config'
 '5|load|Load profile|review plan first|import apply deploy replay'
 '5|resume|Resume setup|resume|interrupted run recovery'
 '6|doctor|System Doctor|read-only|health diagnosis disk memory swap services diagnostics ssl'
 '6|check|Check server|check|status verification http diagnostics'
 '6|plan|Preview changes|plan|diff dry run'
)
declare -A UI_SERVICES=()
UI_VERSION='' UI_TRACK='' UI_DB='' UI_READY=0 UI_FRESH=1 UI_NODE='' UI_DISTRO=''
UI_RELOAD=0 UI_CLOCK='' UI_LAST='Not run yet' UI_LAST_RC=''
ui_refresh() {
    local unit='' prop value ver pkg key
    UI_SERVICES=()
    UI_VERSION='' UI_TRACK='' UI_DB='' UI_NODE='' UI_FRESH=1 UI_READY=0 UI_RELOAD=0
    defaults
    if [[ -L $CURRENT ]]; then load_current; UI_READY=1 UI_FRESH=0; fi
    UI_HOST=$(hostname)
    UI_DISTRO="$OS $REL · $ARCH"
    UI_CLOCK=$(date '+%H:%M %Z')
    if is_installed mysql-community-server; then
        UI_DB=mysql
        if [[ -s $STATE/mysql.track ]]; then UI_TRACK=$(<"$STATE/mysql.track"); fi
        pkg=mysql-community-server
    elif is_installed mariadb-server; then UI_DB=mariadb; pkg=mariadb-server
    else pkg=''; fi
    if [[ -n $pkg ]]; then
        ver=$(dpkg-query -W -f='${Version}' "$pkg" 2>/dev/null || :)
        ver=${ver#*:}; UI_VERSION=${ver%%-*}
    fi
    if is_installed nodejs; then
        UI_NODE=$(dpkg-query -W -f='${Version}' nodejs 2>/dev/null || :)
        UI_NODE=${UI_NODE#*:}; UI_NODE=${UI_NODE%%-*}
    fi
    while IFS='=' read -r prop value; do
        case $prop in
            Id) unit=${value%.service};;
            ActiveState) if [[ -n $unit ]]; then UI_SERVICES[$unit]=$value; fi;;
        esac
    done < <(systemctl show -p Id,ActiveState --no-pager nginx apache2 mysql mariadb fail2ban supervisor redis-server memcached 'php*-fpm.service' 2>/dev/null || :)
    if [[ $UI_DB == mariadb || ( -z $UI_DB && ${H[DB]} == mariadb ) ]]; then key=MariaDB; else key=MySQL; fi
    UI_SECTIONS[3]=$key
}
ui_track_name() {
    case $1 in 8.4|9.7) UI_LABEL="$1 LTS";; innovation) UI_LABEL=Innovation;; *) UI_LABEL='unverified';; esac
}
ui_channels() {
    local choice track desc why='' label
    local -a entries=()
    if [[ $UI_DB == mariadb ]]; then UI_MSG='MariaDB installed. Migrate separately.'; return 0; fi
    if [[ $UI_DB != mysql ]]; then ui_setup 2; return 0; fi
    ui_track_name "$UI_TRACK"
    desc="MySQL ${UI_VERSION:-from profile} · $UI_LABEL"
    for track in 8.4 9.7 innovation; do
        ui_track_name "$track"; label=$UI_LABEL
        if [[ $UI_TRACK == "$track" ]]; then choice='current channel' why=''
        else choice='migration required' why='Switching channels requires a separate migration.'
            if [[ -z $UI_TRACK ]]; then why='Unverified channel. Check the configuration.'; fi
        fi
        entries+=("$track|$label|$choice|$why")
    done
    ui_choose 'MySQL / Update channel' "$UI_TRACK" "$desc" "${entries[@]}"
    if [[ -n $UI_CHOICE ]]; then UI_MSG='Current channel kept. No changes.'; fi
}
ui_summary() {
    local sec=$1 item d ver count=0 key flag='' text='' blurb='' title=${UI_SECTIONS[$1]}
    local -a rows=()
    case $sec in
        0) rows=("Host|$UI_HOST" "Platform|$UI_DISTRO" "Time|${UI_CLOCK:-—}" "Sites|${#domains[@]}" "Node.js|${UI_NODE:-—}")
           if (( UI_FRESH )); then flag='new server' blurb='Enter → Set up server'
           else flag='profile loaded' blurb='Setup · SSH · UFW'; fi;;
        1) for d in "${domains[@]}"; do
                ver=$(site_runtime "$d")
                if [[ ${S[$d,STATUS]} == active ]]; then item='active'; ((++count)); else item='paused'; fi
                rows+=("$d|$ver · $item")
           done
           flag="$count / ${#domains[@]} active" blurb='Add · pause · TLS';;
        2) title=PHP-FPM
           rows=("Source|${H[PHP_SOURCE]}")
           for d in "${domains[@]}"; do
               uses_php "${S[$d,TEMPLATE]}" || continue
               rows+=("$d|$(site_runtime "$d")")
           done
           blurb='Extensions shared per version';;
        3) case $UI_DB in
             mysql|mariadb)
                if [[ $UI_DB == mysql ]]; then
                    title='Oracle MySQL'; ui_track_name "$UI_TRACK"
                    rows=("Package|${UI_VERSION:-—}" "Channel|$UI_LABEL")
                    blurb='Channel changes need migration'
                else title=MariaDB; rows=("Package|${UI_VERSION:-—}"); blurb='Databases · access · dumps'; fi
                flag=${UI_SERVICES[$UI_DB]:-unknown}
                for d in "${domains[@]}"; do
                    if [[ ${S[$d,DATABASE]} != none ]]; then rows+=("$d|${S[$d,DATABASE]}"); fi
                done;;
             *) rows=('Local database|not installed' "Profile|${H[DB]}"); blurb='Choose a database in setup';;
           esac;;
        4) for key in nginx apache2 mysql mariadb fail2ban supervisor redis-server memcached; do
                item=${UI_SERVICES[$key]-}
                if [[ -n $item && $item != inactive ]]; then rows+=("$key|$item"); fi
           done
           for key in "${!UI_SERVICES[@]}"; do
               if [[ $key == php*-fpm ]]; then rows+=("$key|${UI_SERVICES[$key]}"); fi
           done
           blurb='Supervisor · SMTP · software';;
        5) rows=("Sites|${#domains[@]}" "Database|${H[DB]}" "PHP source|${H[PHP_SOURCE]}" "Node.js|${H[NODE_LTS]}")
           blurb='Excludes passwords and keys';;
        6) rows=("Last check|$UI_LAST" "Exit code|${UI_LAST_RC:-—}" "Plan|preview only")
           blurb='System Doctor · services · HTTP';;
    esac
    if (( ! ${#rows[@]} )); then rows=('No data yet|'); fi
    local space=$((UI_WIDTH-left-4)) rcol=$((left+3)) height=$((UI_HEIGHT-10)) style=$ok
    if [[ $flag == failed || $flag == inactive || $flag == 'unknown' ]]; then style=$amber; fi
    if [[ $flag == active ]]; then flag='● running'; fi
    ui_cell 5 "$rcol" "$space" "$strong" "$title"
    if [[ -n $flag && $((${#title}+${#flag})) -lt $space ]]; then
        ui_cell 5 "$((UI_WIDTH-${#flag}-1))" "${#flag}" "$style" "$flag"
    fi
    local i n=${#rows[@]} delta=1
    if (( n*2<height )); then delta=2; fi
    for ((i=0;i<n && i<height-1;i++)); do
        if (( i==height-2 && n>height-1 )); then
            ui_cell "$((7+i))" "$rcol" "$space" "$soft" "$((n-i)) more…"; break
        fi
        IFS='|' read -r key text <<<"${rows[i]}"
        local len=${#text} line=$((7+i*delta))
        if (( len>space*2/3 )); then len=$((space*2/3)); fi
        ui_cell "$line" "$rcol" "$((space-len-1))" "$soft" "$key"
        if [[ $text == active ]]; then style=$ok
        elif [[ $text == failed ]]; then style=$amber; else style=$ink; fi
        ui_cell "$line" "$((rcol+space-len))" "$len" "$style" "$text"
    done
    style=$violet
    if (( sec==3 )) && [[ $UI_DB == mysql ]]; then style=$amber; fi
    ui_cell "$((UI_HEIGHT-4))" "$rcol" "$space" "$style" "$blurb"
}
ui_task_block() {
    local task=$1
    UI_BLOCK=''
    case $task in
        configure|stack|services|load|doctor) ;;
        resume) if [[ ! -s $STATE/unfinished ]]; then UI_BLOCK='No interrupted run'; fi;;
        channel) if [[ $UI_DB == mariadb ]]; then UI_BLOCK='MariaDB is installed'; fi;;
        *) if (( ! UI_READY )); then UI_BLOCK='Set up the server first'
           else
             case $task in
                 site-add|site-list|export|portable|check|plan|mail|firewall|ssh-keys) ;;
                 *) if (( ! ${#domains[@]} )); then UI_BLOCK='Add a site first'; fi;;
             esac
           fi;;
    esac
}
ui_commands() {
    local section=$1 query='' search=0 heading pos=0 top=0 item group action name hint tags hay i j cap n note
    local -a labels=() ids=() hints=() blocked=()
    UI_ACTION=''
    if [[ $section == all ]]; then search=1; fi
    while :; do
        if (( search )); then heading="❯  ${query}▏"; else heading="${UI_SECTIONS[section]} / Actions"; fi
        ui_header "$heading"
        labels=() ids=() hints=() blocked=()
        for item in "${UI_TASKS[@]}"; do
            IFS='|' read -r group action name hint tags <<<"$item"
            if (( search )); then
                hay="${UI_SECTIONS[group]} $action $name $hint $tags"
                if [[ $action == site-add ]]; then hay+=" ${SITE_IDS[*]} ${SITE_LABEL[*]}"; fi
                [[ ${hay,,} == *"${query,,}"* ]] || continue
            elif [[ $group != "$section" ]]; then continue; fi
            ui_task_block "$action"
            ids+=("$action") labels+=("$name") hints+=("$hint") blocked+=("$UI_BLOCK")
        done
        n=${#ids[@]}; cap=$((UI_HEIGHT-8))
        if (( pos>=n )); then pos=0; fi
        ui_offset "$n" "$cap"
        for ((i=top;i<n && i<top+cap;i++)); do
            j=$((5+i-top))
            ui_item "$j" "$((i==pos))" "${labels[i]}" "${hints[i]}" "${#blocked[i]}"
        done
        if (( ! n )); then ui_row 5 "$soft" 'No matching commands'; note='Ctrl+U Clear search'
        else
            note="$((pos+1)) / $n"
            if (( search )) && [[ -z $query ]]; then note+='  ·  Type a command, e.g. mysql or dump'; fi
            if [[ -n ${blocked[pos]} ]]; then UI_MSG=${blocked[pos]}; fi
        fi
        ui_draw '↑↓ Move   Enter Open   Esc Back' "$note"
        ui_key
        case $UI_KEY in
            esc|left) return 0;;
            enter|right)
                if (( n )) && [[ -z ${blocked[pos]} ]]; then UI_ACTION=${ids[pos]}; return 0; fi;;
            erase) query=${query%?}; top=0 pos=0;;
            paste) if (( search )); then query+=$UI_PASTE; query=${query:0:UI_WIDTH-10}; pos=0 top=0; fi;;
            clear) query=''; top=0 pos=0;;
            up|down|tab|backtab|pgup|pgdn|home|end) ui_move "$n" "$cap";;
            ?) if (( search )); then
                    if (( ${#query}<UI_WIDTH-10 )); then query+=$UI_KEY; pos=0 top=0; fi
                elif [[ $UI_KEY == / ]]; then search=1; pos=0 top=0
                elif [[ $UI_KEY == q ]]; then return 0; fi;;
        esac
    done
}
ui_main() {
    [[ -t 0 && -t 1 ]] || die 'An interactive terminal is required. See --help for CLI commands.'
    export LC_ALL=C.UTF-8
    local pos=0 left i row gap style note prefix
    ui_colors
    ui_enter
    ui_header 'Reading server status…'
    ui_draw 'Loading'
    ui_refresh
    while :; do
        ui_header 'Dashboard'
        left=$(( UI_WIDTH<68 ? 16 : UI_WIDTH/4+1 ))
        gap=$(( UI_HEIGHT>=22 ? 2 : 1 ))
        for ((i=0;i<7;i++)); do
            style=$ink prefix=' '
            if (( pos==i )); then style=$selected prefix='›'; fi
            row=$((5+i*gap))
            ui_cell "$row" 3 "$((left-3))" "$style" "$prefix $((i+1)) ${UI_SECTIONS[i]}"
        done
        for ((row=5;row<=UI_HEIGHT-4;row++)); do ui_cell "$row" "$((left+1))" 1 "$soft" '│'; done
        ui_summary "$pos"
        note='1–7 Sections   N Set up server   R Refresh'
        if [[ -s $STATE/unfinished ]]; then note='Unfinished run · Profile → Resume setup'; fi
        ui_draw '↑↓ Move   Enter Open   / Search   Q Quit' "$note"
        ui_key
        UI_ACTION=''
        case $UI_KEY in
            q|Q|esc) break;;
            [1-7]) pos=$((UI_KEY-1));;
            up|down|tab|backtab|pgup|pgdn|home|end) ui_move 7 7;;
            r|R) UI_RELOAD=1;;
            n|N) UI_ACTION=configure;;
            /|CtrlF) ui_commands all;;
            enter|right) ui_commands "$pos";;
        esac
        if [[ -n $UI_ACTION ]]; then ui_dispatch "$UI_ACTION"; fi
        if (( UI_RELOAD )); then
            ui_header 'Refreshing server data…'; ui_draw 'Loading'
            ui_refresh
        fi
    done
    ui_leave
}
