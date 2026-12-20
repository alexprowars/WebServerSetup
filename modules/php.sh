# shellcheck shell=bash
# Map package names to the PHP modules they provide.
php_modules() {
    case $1 in
        mysql) mods=(mysqlnd mysqli pdo_mysql);;
        pgsql) mods=(pgsql pdo_pgsql);;
        sqlite3) mods=(sqlite3 pdo_sqlite);;
        xml) mods=(dom simplexml xml xmlreader xmlwriter xsl);;
        *) mods=("$1");;
    esac
}
php_requirement() {
    local verb=$1 name=${2-} ext=${3-} lst
    check_domain "$name"
    uses_php "${S[$name,TEMPLATE]}" || die "No managed PHP runtime for $name"
    lst=${S[$name,EXTENSIONS]}
    if [[ $verb == list ]]; then
        local d u v type base root socket names alias_line children
        site_context "$name"
        say "$name · PHP $v · required extensions $lst"
        check_pool
        "/usr/bin/php$v" -m
        return 0
    fi
    [[ $ext =~ $ext_rx ]] || die 'Unknown PHP extension package'
    [[ $lst != none ]] || lst=''
    if [[ $verb == add ]]; then
        if [[ ,$lst, != *",$ext,"* ]]; then lst="${lst:+$lst,}$ext"; fi
    else
        lst=,$lst,
        lst=${lst/,$ext,/,}
        lst=${lst#,} lst=${lst%,}
        say 'Removing the site requirement. Shared packages and settings will stay in place.'
    fi
    S[$name,EXTENSIONS]=${lst:-none}
}
php_toggle() {
    local verb=$1 ver=${2-} ext=${3-} scope=${4:-both} name mod sapi active desired=0
    local d u v type base root socket names alias_line children
    local -a mods targets=() sapis=() pending=()
    [[ $ver =~ ^8\.[2-9]$ && $ext =~ $ext_rx ]] || die 'Specify a PHP version X.Y and an extension name'
    [[ $ext != opcache || $ver == 8.[234] ]] || die 'OPcache is built into this PHP version'
    case $scope in
        cli|fpm) sapis=("$scope");;
        both) sapis=(cli fpm);;
        *) die 'Specify cli, fpm or both';;
    esac
    if [[ $verb == enable ]]; then desired=1; fi
    for name in "${domains[@]}"; do
        uses_php "${S[$name,TEMPLATE]}" || continue
        [[ $(php_for "$name") == "$ver" ]] || continue
        targets+=("$name")
        if (( ! desired )) && [[ ,${S[$name,EXTENSIONS]}, == *",$ext,"* ]]; then
            die "$name requires $ext. Review the site requirements first."
        fi
    done
    (( ${#targets[@]} )) || die 'No managed sites use this PHP version'
    php_modules "$ext"
    for sapi in "${sapis[@]}"; do
        for mod in "${mods[@]}"; do
            [[ -f /etc/php/$ver/mods-available/$mod.ini ]] || die "Missing $mod.ini. Run php add DOMAIN $ext"
            active=0
            if phpquery -v "$ver" -s "$sapi" -m "$mod" >/dev/null 2>&1; then active=1; fi
            if (( active != desired )); then pending+=("$sapi/$mod"); fi
        done
    done
    say "PHP $ver · $scope · $ext · affects all pools for this version, including ${targets[*]}"
    (( ${#pending[@]} )) || { say 'Already configured'; return 0; }
    confirm "Apply $verb to ${pending[*]}?"
    RUN=$(mktemp -d "$STATE/runs/php-XXXXXX")
    local pair set_cmd=phpdismod undo_cmd=phpenmod
    if (( desired )); then set_cmd=phpenmod undo_cmd=phpdismod; fi
    for pair in "${pending[@]}"; do
        sapi=${pair%/*} mod=${pair#*/}
        printf '%s -v %s -s %s %s\n' "$undo_cmd" "$ver" "$sapi" "$mod" >>"$RUN/revert-php"
        "$set_cmd" -v "$ver" -s "$sapi" "$mod"
        active=0
        if phpquery -v "$ver" -s "$sapi" -m "$mod" >/dev/null 2>&1; then active=1; fi
        (( active == desired )) || die "Failed to configure $sapi/$mod"
    done
    if [[ $scope != cli ]]; then
        "/usr/sbin/php-fpm$ver" -t
        affected+=("php$ver-fpm")
        systemctl reload "php$ver-fpm"
        sleep 1
    fi
    for name in "${targets[@]}"; do site_context "$name"; check_pool; done
    say 'Check background processes. Long-running jobs have not been restarted.'
    RUN=
}
