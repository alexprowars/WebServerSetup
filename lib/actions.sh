# shellcheck shell=bash
# Use the same CLI and confirmation checks for dashboard and manual commands.
# Each child has its own lock and rollback handler. Never pass --yes to a child.
UI_RC=0
ui_report() {
    local title=$1 output msg
    shift
    UI_RC=0
    ui_header "$title"; ui_row 6 "$violet" 'Checking the server…'; ui_draw 'Waiting for results'
    output=$(LC_ALL=C "$BASH" "$DIR/setup.sh" "$@" 2>&1) || UI_RC=$?
    if [[ $1 == doctor ]]; then
        case $UI_RC in 0) msg='✓ Healthy';; 3) msg='Warnings';; *) msg='Review failures';; esac
        local last=${output##*$'\n'}
        if [[ $last == 'Summary · '* ]]; then msg=${last#Summary · }; fi
    elif (( ! UI_RC )); then msg='✓ Done'
    elif (( UI_RC==3 )); then msg='Differences found'
    else msg="Error · exit code $UI_RC"; fi
    if [[ $1 == check || $1 == doctor ]]; then UI_LAST=$msg UI_LAST_RC=$UI_RC; fi
    ui_view "$title" "${output:-No output}" "$msg"
}
ui_run() {
    local task=$1
    ui_leave
    UI_RC=0
    printf '\n%s›_ SERVER SETUP  /  %s\033[0m\n\n' "$UI_BASE" "$task"
    LC_ALL=C "$BASH" "$DIR/setup.sh" "$@" || UI_RC=$?
    if (( UI_RC )); then UI_MSG="Operation stopped · exit code $UI_RC"
    else UI_MSG='Operation complete'; fi
    printf '\n%s\n' "$UI_MSG"
    IFS= read -r -p 'Press Enter to return to the dashboard ' _ || exit 0
    ui_enter
    UI_RELOAD=1
}
ui_select_site() {
    local title=$1 filter=${2-} d
    local -a options=()
    for d in "${domains[@]}"; do
        if [[ $filter == db && ${S[$d,DATABASE]} == none ]]; then continue; fi
        if [[ $filter == pause && ${S[$d,STATUS]} != active ]]; then continue; fi
        if [[ $filter == enable && ${S[$d,STATUS]} != maintenance ]]; then continue; fi
        if [[ $filter == php ]] && ! uses_php "${S[$d,TEMPLATE]}"; then continue; fi
        options+=("$d|$d|$(site_runtime "$d") · ${S[$d,STATUS]}")
    done
    ui_choose "$title" '' 'Select a site' "${options[@]}"
    UI_SITE=$UI_CHOICE
}
ui_access() {
    local action=$1 target path user
    ui_select_site 'Databases / Site' db
    [[ -n $UI_SITE ]] || return 0
    case $action in
        grants) ui_report "Privileges / $UI_SITE" db grants "$UI_SITE";;
        dump|import)
            ui_input 'Database dump' "/root/${S[$UI_SITE,DATABASE]}.sql.gz" 'Absolute path to a .sql.gz file'
            path=$UI_VALUE
            [[ -n $path ]] || return 0
            if [[ $action == import ]]; then
                ui_input 'Import / New database' '' 'Enter a new name. The source database stays intact.' DATABASE
                target=$UI_VALUE
                if [[ -n $target ]]; then ui_run db import "$UI_SITE" "$path" "$target"; fi
            else
                ui_choose 'Create a dump' '' "$path" 'cancel|Cancel' 'go|Save new dump'
                if [[ $UI_CHOICE == go ]]; then ui_run db dump "$UI_SITE" "$path"; fi
            fi;;
        add-user|revoke)
            ui_input "Database user / $UI_SITE" '' 'Enter a username without the op prefix' DATABASE
            user=$UI_VALUE
            [[ -n $user ]] || return 0
            if [[ $action == add-user ]]; then
                ui_choose 'Privileges' read "op$user · ${S[$UI_SITE,DATABASE]}" \
                    'read|Read only' 'write|Read and write' 'migrate|Schema changes'
                if [[ -n $UI_CHOICE ]]; then ui_run db add-user "$UI_SITE" "$user" "$UI_CHOICE"; fi
            else ui_run db revoke "$UI_SITE" "$user"; fi;;
    esac
}
ui_extension() {
    local action=$1 ext sapis ver verb
    ui_select_site 'PHP / Site' php
    [[ -n $UI_SITE ]] || return 0
    if [[ $action == php-list ]]; then ui_report "PHP / $UI_SITE" php list "$UI_SITE"; return 0; fi
    ver=$(php_for "$UI_SITE")
    ui_input "PHP $ver / Extension" '' "Required · ${S[$UI_SITE,EXTENSIONS]}"
    ext=$UI_VALUE
    [[ -n $ext ]] || return 0
    if [[ ! $ext =~ $ext_rx ]]; then UI_MSG='Unknown PHP extension'; return 0; fi
    case $action in
        php-add|php-remove) ui_run php "${action#php-}" "$UI_SITE" "$ext";;
        php-toggle)
            ui_choose "PHP $ver / $ext" '' "Affects every site using PHP $ver" 'both|CLI and FPM' 'cli|CLI only' 'fpm|FPM only'
            sapis=$UI_CHOICE
            [[ -n $sapis ]] || return 0
            ui_choose "PHP $ver / $ext / $sapis" '' 'Action for this PHP version' 'enable|Enable' 'disable|Disable'
            verb=$UI_CHOICE
            if [[ -n $verb ]]; then ui_run php "$verb" "$ver" "$ext" "$sapis"; fi;;
    esac
}
ui_dispatch() {
    local action=$1 dom='' path='' listing
    case $action in
        configure) ui_setup;;
        services) ui_setup 3;;
        stack) ui_setup 2;;
        channel) ui_channels;;
        site-list)
            listing=$(list_sites)
            ui_view 'Sites' "${listing:-No sites yet}";;
        preset-save)
            ui_select_site 'Save preset / Site'
            [[ -n $UI_SITE ]] || return 0
            ui_input 'Save preset' '/root/site.conf' 'New .conf file · excludes site identity'
            path=$UI_VALUE
            [[ -n $path ]] || return 0
            if [[ $path != /*.conf ]]; then UI_MSG='Choose an absolute .conf path'; return 0; fi
            ui_run preset save "$UI_SITE" --output "$path";;
        site-add|site-edit|branch)
            if [[ $action != site-add ]]; then
                if [[ $action == branch ]]; then ui_select_site 'PHP / Version' php
                else ui_select_site 'Sites / Settings'; fi
                dom=$UI_SITE
                [[ -n $dom ]] || return 0
            fi
            UI_RELOAD=1
            while :; do
                UI_SITE_SAVED=''
                ui_site_form "$dom"
                [[ -n $UI_SITE_SAVED ]] || return 0
                dom=$UI_SITE_SAVED
                ui_draft
                [[ $UI_PAGE == prev ]] || break
            done;;
        pause|enable)
            ui_select_site 'Change site status' "$action"
            if [[ -n $UI_SITE ]]; then ui_run site "$action" "$UI_SITE"; fi;;
        php-list|php-add|php-remove|php-toggle) ui_extension "$action";;
        grants|dump|import|add-user|revoke) ui_access "$action";;
        worker|tls)
            if [[ $action == worker ]]; then ui_select_site 'Site / Workers' php
            else ui_select_site 'Site / Services'; fi
            [[ -n $UI_SITE ]] || return 0
            if [[ $action == tls ]]; then
                ui_input "Certificate / $UI_SITE" '' 'Email address for Certbot'
                if [[ -n $UI_VALUE ]]; then ui_run tls "$UI_SITE" "$UI_VALUE"; fi
            else
                ui_choose "Supervisor / $UI_SITE" '' 'Manage workers' 'status|Status' 'configure|Configure' 'start|Start' 'stop|Stop' 'restart|Restart'
                if [[ -n $UI_CHOICE ]]; then
                    local operation=$UI_CHOICE
                    if [[ $operation == start || $operation == stop || $operation == restart ]]; then
                        ui_choose "Supervisor / $operation" '' "$UI_SITE" 'cancel|Cancel' 'go|Confirm'
                        [[ $UI_CHOICE == go ]] || return 0
                    fi
                    ui_run worker "$UI_SITE" "$operation"
                fi
            fi;;
        load|export|portable)
            ui_input 'Profile / Directory' '/root/server-profile' 'Enter the absolute path to the profile directory'
            path=$UI_VALUE
            [[ -n $path ]] || return 0
            if [[ $path != /* ]]; then UI_MSG='An absolute path is required'; return 0; fi
            case $action in
                load) ui_run apply --profile "$path";;
                export) ui_run export --output "$path";;
                portable) ui_run export --portable --output "$path";;
            esac;;
        doctor) ui_report 'System Doctor' doctor;;
        plan|check) ui_report "Server / $action" "$action";;
        mail|ssh-keys|firewall|resume) ui_run "$action";;
    esac
}
