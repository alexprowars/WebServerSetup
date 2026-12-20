# shellcheck shell=bash
prompt_value() {
    local key=$1 msg=$2 def=${3-}
    while :; do
        ask "$msg" "$def"
        if validate_pair "$key" "$REPLY"; then return 0; fi
        warn "Check the value for $key"
    done
}
edit_host() {
    say '1/4 · System settings. Use keep to retain a value or 0 to leave swap unchanged.'
    prompt_value HOST 'Hostname' "${H[HOST]}"; H[HOST]=$REPLY
    prompt_value TIMEZONE 'Time zone (Etc/UTC, Europe/Berlin)' "${H[TIMEZONE]}"; H[TIMEZONE]=$REPLY
    prompt_value LOCALES 'Locales (first is the default, e.g. en_US.UTF-8,de_DE.UTF-8)' "${H[LOCALES]}"; H[LOCALES]=$REPLY
    prompt_value SWAP_MB 'Additional swap in MiB' "${H[SWAP_MB]}"; H[SWAP_MB]=$REPLY
    say '2/4 · Server packages'
    prompt_value PHP_SOURCE 'PHP source (os, sury for packages.sury.org)' "${H[PHP_SOURCE]}"; H[PHP_SOURCE]=$REPLY
    prompt_value DB 'Database (none, mariadb, mysql, external)' "${H[DB]}"; H[DB]=$REPLY
    if [[ ${H[DB]} == mysql ]]; then
        if is_installed mysql-community-server; then
            [[ -s $STATE/mysql.track ]] || die 'Cannot identify the installed MySQL channel. Check APT settings.'
            H[MYSQL_TRACK]=$(<"$STATE/mysql.track")
            validate_pair MYSQL_TRACK "${H[MYSQL_TRACK]}" || die 'Invalid MySQL channel'
            say "MySQL · keeping ${H[MYSQL_TRACK]}. Switching channels requires a separate migration."
        else
            prompt_value MYSQL_TRACK 'Oracle MySQL (8.4 or 9.7 LTS, innovation)' "${H[MYSQL_TRACK]}"; H[MYSQL_TRACK]=$REPLY
        fi
    fi
    prompt_value NODE_LTS "NodeSource LTS ($(node_versions)or none)" "${H[NODE_LTS]}"; H[NODE_LTS]=$REPLY
    prompt_value CACHE 'Cache (none, redis, memcached, both)' "${H[CACHE]}"; H[CACHE]=$REPLY
    say '3/4 · Services'
    prompt_value FAIL2BAN 'Protect SSH with Fail2ban (yes/no)' "${H[FAIL2BAN]}"; H[FAIL2BAN]=$REPLY
    prompt_value SUPERVISOR 'Install Supervisor (yes/no)' "${H[SUPERVISOR]}"; H[SUPERVISOR]=$REPLY
    prompt_value TOOLS 'Comma-separated packages (composer,git,htop,unzip,certbot,monit,jpegoptim,optipng,ffmpeg)' "${H[TOOLS]}"; H[TOOLS]=$REPLY
    say '4/4 · Sites'
    while :; do ask 'Add a site? (y/n)' n; [[ ${REPLY,,} == y || ${REPLY,,} == yes ]] || break; wizard_site; done
}
wizard_site() {
    local d=${1-} key old=${1-} preset=${2-}
    site_defaults
    if [[ -z $d ]]; then
        ask 'Lowercase domain name'
        d=$REPLY
        valid_domain "$d" || die 'Invalid domain name'
        [[ -z ${S[$d,USER]-} ]] || die 'Site already exists'
        if [[ -z $preset ]]; then
            preset_list
            ask 'Preset ID or .conf file' php-app
            preset=$REPLY
        fi
        preset_load "$preset"
        preset_seed_user "$d"
        say "Using $PRESET_LABEL · ${V[TEMPLATE]}"
        prompt_value USER 'New system user' "${V[USER]}"; V[USER]=$REPLY
    else
        check_domain "$d"
        for key in "${skeys[@]}"; do V[$key]=${S[$d,$key]}; done
    fi
    prompt_value ALIASES 'Comma-separated aliases or none' "${V[ALIASES]}"; V[ALIASES]=$REPLY
    if uses_upstream "${V[TEMPLATE]}"; then
        prompt_value UPSTREAM_PORT 'Local HTTP port (1024–65535, except 8080)' "${V[UPSTREAM_PORT]}"; V[UPSTREAM_PORT]=$REPLY
    fi
    if uses_php "${V[TEMPLATE]}" && [[ ${H[PHP_SOURCE]} == sury ]]; then
        say 'Candidates in the current APT index'
        apt-cache pkgnames php | sed -nE 's/^php(8\.[2-9])-fpm$/\1/p' | sort -uV
        prompt_value PHP 'PHP version X.Y or os (availability is checked after repository setup)' "${V[PHP]}"; V[PHP]=$REPLY
    fi
    if uses_php "${V[TEMPLATE]}"; then
        prompt_value EXTENSIONS 'Comma-separated PHP extensions' "${V[EXTENSIONS]}"; V[EXTENSIONS]=$REPLY
        prompt_value PHP_LIMITS 'Upload and memory limits (standard 32M/256M, large 100M/512M)' "${V[PHP_LIMITS]}"; V[PHP_LIMITS]=$REPLY
    fi
    if uses_php "${V[TEMPLATE]}" && [[ ${H[DB]} =~ ^(mysql|mariadb)$ && -z $old ]]; then
        prompt_value DATABASE 'New database name or none' none; V[DATABASE]=$REPLY
        if [[ ${V[DATABASE]} != none && ${H[DB]} == mysql ]]; then
            prompt_value DB_COLLATION 'New database collation (auto or utf8mb4_unicode_ci)' auto; V[DB_COLLATION]=$REPLY
        fi
    fi
    prompt_value STATUS 'Status (maintenance before deployment, active when ready)' "${V[STATUS]}"; V[STATUS]=$REPLY
    if [[ -n $old ]]; then
        for key in "${skeys[@]}"; do S[$d,$key]=${V[$key]}; done
    else add_site "$d"; fi
}
list_sites() {
    local d
    for d in "${domains[@]}"; do
        printf '%-28s %-15s %s   %-12s  DB %s\n' "$d" "${S[$d,TEMPLATE]}" "$(site_runtime "$d")" "${S[$d,STATUS]}" "${S[$d,DATABASE]}"
    done
}
wizard() {
    [[ -t 0 ]] || die 'Use --help for non-interactive commands'
    say "Server Setup · $OS $REL / $ARCH"
    say ' 1  Set up the server or edit settings'
    say ' 2  Add a site'
    say ' 3  Manage sites and PHP extensions'
    say ' 4  Check configuration'
    say ' 5  Resume an interrupted run'
    say ' 6  List sites'
    say ' 7  Export configuration'
    say ' 8  Load a profile'
    say ' 9  Manage databases'
    say '10  Enable or disable an extension for a PHP version'
    say '11  Request a TLS certificate'
    say '12  Configure SMTP relay and send a test email'
    say '13  Configure a Supervisor worker'
    say '14  Configure UFW'
    say '15  Require SSH public key authentication'
    say '16  Export for another server with all sites paused'
    say '17  System Doctor'
    say '18  Save a site as a reusable preset'
    say ' 0  Exit'
    ask 'Choose an option' 0
    case $REPLY in
        0) exit 0;;
        1) if [[ -L $CURRENT ]]; then load_current; else defaults; fi; edit_host;;
        2) load_current; wizard_site;;
        3) load_current; list_sites; ask 'Domain'; wizard_site "$REPLY";;
        4) COMMAND=check; load_current; return;;
        5) COMMAND=resume; load_unfinished; return;;
        6) load_current; list_sites; exit 0;;
        7) load_current; ask 'New directory path'; profile_write "$REPLY"; exit 0;;
        8) ask 'Profile directory'; profile_read "$REPLY";;
        9) load_current; list_sites; ask 'Domain'; local picked=$REPLY
           ask 'Action (grants, dump, import, add-user, revoke)' grants; local op=$REPLY arg='' opt=''
           case $op in
             dump|import) ask 'Absolute path to a .sql.gz file'; arg=$REPLY
                  if [[ $op == import ]]; then ask 'New database'; opt=$REPLY; fi;;
             add-user|revoke) ask 'Username without the op prefix'; arg=$REPLY
                  if [[ $op == add-user ]]; then ask 'Privileges (read, write, migrate)' read; opt=$REPLY; fi;;
           esac
           lock_state; db_manage "$op" "$picked" "$arg" "$opt"; exit 0;;
        10) load_current; list_sites
            ask 'PHP version X.Y'; local ver=$REPLY
            ask 'Extension'; local module=$REPLY
            ask 'Scope (cli, fpm or both)' both; local sapis_selected=$REPLY
            ask 'Action (enable or disable)' enable
            [[ $REPLY == enable || $REPLY == disable ]] || die 'Unknown action'
            lock_state; php_toggle "$REPLY" "$ver" "$module" "$sapis_selected"; exit 0;;
        11|12|13|14|15)
            local choice=$REPLY action domain='' email=''
            load_current
            case $choice in
                11|13)
                    list_sites; ask 'Domain'; domain=$REPLY; check_domain "$domain"
                    if [[ $choice == 11 ]]; then action=tls; ask 'Email address for Certbot'; email=$REPLY
                    else action=worker; fi;;
                12) action=mail;;
                14) action=firewall;;
                15) action=ssh-keys;;
            esac
            lock_state; operations "$action" "$domain" "$email"; exit 0;;
        16) load_current; ask 'New directory path'; portable_profile; profile_write "$REPLY"; exit 0;;
        17) doctor; exit 0;;
        18) load_current; list_sites; ask 'Domain'; local domain_name=$REPLY
            ask 'New .conf file'; preset_save "$domain_name" "$REPLY"; exit 0;;
        *) die 'Invalid menu option';;
    esac
    validate_profile
    COMMAND=apply
}
