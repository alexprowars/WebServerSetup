# shellcheck shell=bash
# Treat profiles as data. Validate keys before looking up values.
declare -A H S V default_php=([debian13]=8.4 [ubuntu24.04]=8.3 [ubuntu26.04]=8.5)
declare -a domains=()
hkeys=(HOST TIMEZONE LOCALES SWAP_MB FAIL2BAN SSH_PORT SUPERVISOR PHP_SOURCE DB MYSQL_TRACK NODE_LTS CACHE TOOLS)
skeys=(TEMPLATE USER PHP EXTENSIONS ALIASES DATABASE STATUS UPSTREAM_PORT PHP_LIMITS DB_COLLATION)
defaults() {
    H=([HOST]=keep [TIMEZONE]=keep [LOCALES]=keep [SWAP_MB]=0
       [FAIL2BAN]=no [SSH_PORT]=auto [SUPERVISOR]=no [PHP_SOURCE]=os
       [DB]=none [MYSQL_TRACK]=8.4 [NODE_LTS]=none [CACHE]=none [TOOLS]=none)
    S=()
    domains=()
}

valid_domain() {
    local d=$1 part
    local -a labels
    [[ ${#d} -le 180 && $d == *.* && $d != .* && $d != *. && $d != *..* && $d =~ ^[a-z0-9.-]+$ ]] || return 1
    IFS=. read -ra labels <<<"$d"
    for part in "${labels[@]}"; do
        [[ $part =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || return 1
    done
    [[ ! ${labels[-1]} =~ ^[0-9]+$ ]]
}

valid_db() { [[ $1 =~ ^[a-z][a-z0-9]{0,29}$ && ! $1 =~ ^(mysql|sys|root|test|admin|mariadb|debian|postgres)$ ]]; }
valid_user() { [[ $1 =~ ^[a-z][a-z0-9_-]{1,23}$ && ! $1 =~ ^(root|daemon|www-data|nobody|admin|mysql|postgres|nginx|redis|operator|systemd.*)$ ]]; }
number_between() { [[ $1 =~ ^(0|[1-9][0-9]{0,6})$ ]] && (( $1 >= $2 && $1 <= $3 )); }
allowed_list() {
    local item
    local -A seen=()
    local -a items
    [[ $1 == none ]] && return 0
    [[ $1 =~ ^[a-zA-Z0-9_.-]+(,[a-zA-Z0-9_.-]+)*$ ]] || return 1
    IFS=, read -ra items <<<"$1"
    for item in "${items[@]}"; do
        [[ $item =~ $2 && ! -v 'seen[$item]' ]] || return 1
        seen[$item]=1
    done
}
ext_rx='^(bcmath|bz2|curl|gd|gmp|igbinary|imagick|imap|intl|ldap|mbstring|memcache|memcached|mysql|opcache|pgsql|readline|redis|soap|sqlite3|xml|zip)$'
tools_rx='^(composer|jpegoptim|optipng|ffmpeg|git|htop|unzip|certbot|monit)$'
validate_pair() {
    local key=$1 value=$2
    case "$key" in
      HOST) [[ $value == keep || $value =~ ^[a-z0-9]([a-z0-9.-]{0,61}[a-z0-9])?$ && $value != *..* ]];;
      TIMEZONE) [[ $value == keep || $value =~ ^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$ ]];;
      LOCALES) [[ $value == keep ]] || allowed_list "$value" '^[a-z]{2,3}_[A-Z]{2}\.UTF-8$';;
      SWAP_MB) [[ $value == 0 ]] || number_between "$value" 128 65536;;
      FAIL2BAN|SUPERVISOR) [[ $value == yes || $value == no ]];;
      SSH_PORT) [[ $value == auto ]] || number_between "$value" 1 65535;;
      PHP_SOURCE) [[ $value == os || $value == sury ]];;
      DB) [[ $value =~ ^(none|mariadb|mysql|external)$ ]];;
      MYSQL_TRACK) [[ $value =~ ^(8\.4|9\.7|innovation)$ ]];;
      NODE_LTS) [[ $value == none || $value =~ ^[2-9][0-9]$ ]];;
      CACHE) [[ $value =~ ^(none|redis|memcached|both)$ ]];;
      TOOLS) allowed_list "$value" "$tools_rx";;
      TEMPLATE) known_template "$value";;
      UPSTREAM_PORT) [[ $value == none ]] || number_between "$value" 1024 65535;;
      USER) valid_user "$value";;
      PHP) [[ $value == os || $value =~ ^8\.[2-9]$ ]];;
      PHP_LIMITS) [[ $value == standard || $value == large ]];;
      DB_COLLATION) [[ $value == auto || $value == utf8mb4_unicode_ci ]];;
      EXTENSIONS) allowed_list "$value" "$ext_rx";;
      ALIASES) allowed_list "$value" '^[a-z0-9.-]+$';;
      DATABASE) [[ $value == none ]] || valid_db "$value";;
      STATUS) [[ $value =~ ^(active|maintenance)$ ]];;
      *) return 1;;
    esac
}

read_pairs() {
    local path=$1 kind=$2 line key value keys n=0
    local -A seen=()
    local -n map=$kind
    if [[ $kind == H ]]; then keys=" ${hkeys[*]} "
    elif [[ ${3-} == preset ]]; then keys=' TEMPLATE PHP EXTENSIONS PHP_LIMITS UPSTREAM_PORT '
    else keys=" ${skeys[*]} "; fi
    [[ -f $path && ! -L $path && -r $path ]] || die "Expected a readable regular file at $path"
    (( $(wc -c <"$path") < 32768 )) || die "File too large at $path"
    if ! cmp -s -- "$path" <(tr -d '\000' <"$path"); then die "Binary content in profile $path"; fi
    while IFS= read -r line || [[ -n $line ]]; do
        ((++n))
        line=${line%$'\r'}
        [[ -z $line || $line == '#'* ]] && continue
        [[ $line =~ ^([A-Z][A-Z_0-9]*)=(.+)$ ]] || die "Invalid syntax in $path on line $n"
        key=${BASH_REMATCH[1]} value=${BASH_REMATCH[2]}
        [[ $keys == *" $key "* && ! -v 'seen[$key]' ]] || die "Unknown or duplicate key $key in $path"
        if [[ $key == TEMPLATE ]]; then require_template "$value"; fi
        validate_pair "$key" "$value" || die "Invalid value for $key in $path"
        seen[$key]=1
        # map is a reference to the validated H or V dictionary.
        # shellcheck disable=SC2034
        map[$key]=$value
    done < "$path"
    if [[ $kind != H ]]; then
        [[ -v 'seen[TEMPLATE]' ]] || die "TEMPLATE is required in $path"
        [[ ${3-} == preset || -v 'seen[USER]' ]] || die "USER is required in $path"
        if [[ ! -v 'seen[EXTENSIONS]' ]]; then map[EXTENSIONS]=${SITE_EXT[${map[TEMPLATE]}]}; fi
        if [[ ! -v 'seen[UPSTREAM_PORT]' ]]; then map[UPSTREAM_PORT]=${SITE_PORT[${map[TEMPLATE]}]}; fi
    fi
}
site_defaults() {
    V=([TEMPLATE]=php-app [PHP]=os [EXTENSIONS]="curl,gd,mbstring,mysql,xml,zip" [ALIASES]=none [DATABASE]=none [STATUS]=maintenance [UPSTREAM_PORT]=none [PHP_LIMITS]=standard [DB_COLLATION]=auto)
}
add_site() {
    local d=$1 k
    valid_domain "$d" || die "Invalid site name"
    [[ -z ${S[$d,TEMPLATE]-} ]] || die "Domain already in use"
    domains+=("$d")
    for k in "${skeys[@]}"; do S[$d,$k]=${V[$k]}; done
}
profile_read() {
    local p=$1 f d
    defaults
    [[ -d $p && ! -L $p && ! -L $p/sites ]] || die "Expected a profile directory"
    read_pairs "$p/server.conf" H
    for f in "$p"/sites/*.conf; do
        [[ -e $f || -L $f ]] || continue
        d=${f##*/}; d=${d%.conf}
        site_defaults
        read_pairs "$f" V
        add_site "$d"
    done
    validate_profile
}
validate_profile() {
    local d a k u db type port
    local -A seen_names=() users=() bases=()
    local -a aliases=() required=()
    for k in "${hkeys[@]}"; do validate_pair "$k" "${H[$k]}" || die "Check $k"; done
    for d in "${domains[@]}"; do
        for k in "${skeys[@]}"; do validate_pair "$k" "${S[$d,$k]}" || die "Check $k for $d"; done
        aliases=()
        if [[ ${S[$d,ALIASES]} != none ]]; then IFS=, read -ra aliases <<<"${S[$d,ALIASES]}"; fi
        for a in "$d" "${aliases[@]}"; do
            valid_domain "$a" || die "Invalid domain name $a"
            [[ ! -v 'seen_names[$a]' ]] || die "Duplicate domain or alias $a"
            seen_names[$a]=1
        done
        u=${S[$d,USER]} db=${S[$d,DATABASE]}
        type=${S[$d,TEMPLATE]} port=${S[$d,UPSTREAM_PORT]}
        if uses_upstream "$type"; then
            number_between "$port" 1024 65535 || die "Set UPSTREAM_PORT to a local HTTP port for $d"
            [[ $port != 8080 ]] || die 'Port 8080 is reserved for the Apache backend'
        elif [[ $port != none ]]; then die "This template has no HTTP upstream ($d)"; fi
        if ! uses_php "$type"; then
            [[ ${S[$d,PHP]} == os && ${S[$d,EXTENSIONS]} == none && $db == none && ${S[$d,PHP_LIMITS]} == standard ]] ||
                die "Remove PHP settings and the managed database from $d"
        fi
        [[ ! -v 'users[$u]' ]] || die "Each site needs its own user. Duplicate username $u"
        users[$u]=1
        if [[ ${S[$d,DB_COLLATION]} != auto && $db == none ]]; then die "Select a managed database for DB_COLLATION ($d)"; fi
        if [[ $db != none ]]; then
            [[ ${H[DB]} =~ ^(mariadb|mysql)$ ]] || die "A local database server is required for $db"
            [[ ! -v 'bases[$db]' ]] || die "Database $db is already assigned"
            bases[$db]=1
            [[ ,${S[$d,EXTENSIONS]}, == *,mysql,* ]] || die "Add the mysql extension for $db"
        fi
        if [[ ${SITE_REQUIRED[$type]} != none ]]; then
            IFS=, read -ra required <<<"${SITE_REQUIRED[$type]}"
            for k in "${required[@]}"; do
                [[ ,${S[$d,EXTENSIONS]}, == *,$k,* ]] || die "$type requires $k"
            done
        fi
    done
}
portable_profile() {
    local name
    H[HOST]=keep H[SSH_PORT]=auto
    for name in "${domains[@]}"; do S[$name,STATUS]=maintenance; done
}
profile_write() {
    local dest=$1 d k
    [[ ! -e $dest && ! -L $dest ]] || die "Directory already exists at $dest"
    mkdir -m 700 -- "$dest"
    mkdir -m 700 -- "$dest/sites"
    for k in "${hkeys[@]}"; do printf '%s=%s\n' "$k" "${H[$k]}"; done >"$dest/server.conf"
    for d in "${domains[@]}"; do
        for k in "${skeys[@]}"; do
            if [[ $k == UPSTREAM_PORT ]] && ! uses_upstream "${S[$d,TEMPLATE]}"; then continue; fi
            if [[ $k == DB_COLLATION && ${S[$d,DATABASE]} == none ]]; then continue; fi
            if [[ $k == PHP || $k == EXTENSIONS || $k == PHP_LIMITS ]] && ! uses_php "${S[$d,TEMPLATE]}"; then continue; fi
            printf '%s=%s\n' "$k" "${S[$d,$k]}"
        done >"$dest/sites/$d.conf"
    done
}
