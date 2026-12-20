# shellcheck shell=bash
site_context() {
    d=$1
    u=${S[$d,USER]} v=$(php_for "$d") type=${S[$d,TEMPLATE]}
    base=/var/www/$u/$d
    socket=/run/php/ss-$u-$v.sock
    names=$d alias_line=''
    if [[ ${S[$d,ALIASES]} != none ]]; then
        names+=" ${S[$d,ALIASES]//,/ }"; alias_line="ServerAlias ${S[$d,ALIASES]//,/ }"
    fi
    if [[ ${SITE_ENGINE[$type]} == php-app ]]; then root=$base/app/public; else root=$base/public_html; fi
    children=3
}
render() {
    local t TEMPLATE_TEXT upload=32M post=36M memory=256M limit=40m
    if [[ ${S[$d,PHP_LIMITS]} == large ]]; then upload=100M post=108M memory=512M limit=112m; fi
    case $1 in
        site) t=${SITE_BODY[$type]};;
        apache) t=${SITE_APACHE[$type]};;
        *)
            template_read "$DIR/templates/$1.tpl" || die "Missing or invalid templates/$1.tpl"
            t=$TEMPLATE_TEXT;;
    esac
    t=${t//@DOMAIN@/"$d"}
    t=${t//@BASE@/"$base"}
    t=${t//@ROOT@/"$root"}
    t=${t//@USER@/"$u"}
    t=${t//@SOCKET@/"$socket"}
    t=${t//@CHILDREN@/"$children"}
    t=${t//@UPLOAD_LIMIT@/"$upload"}
    t=${t//@POST_LIMIT@/"$post"}
    t=${t//@MEMORY_LIMIT@/"$memory"}
    t=${t//@BODY_LIMIT@/"$limit"}
    t=${t//@SERVER_ALIAS@/"$alias_line"}
    t=${t//@NAMES@/"$names"}
    t=${t//@PORT@/"${S[$d,UPSTREAM_PORT]}"}
    if [[ $1 =~ ^(fpm|apache)$ && $t =~ @[A-Z][A-Z_0-9]*@ ]]; then die "Unresolved placeholder ${BASH_REMATCH[0]} for $d"; fi
    printf '%s\n' "$t"
}
site_content() {
    local body part token prefix indented
    body=$(render site) || return 1
    # Fixed snippets, never an include path supplied by a profile or template.
    for token in FRONT BITRIX_FPM BITRIX ASSETS PROXY WEBSOCKET INDEX PROXY_HEADERS; do
        if [[ $body == *"@$token@"* ]]; then
            part=$(render "partials/${token,,}") || return 1
            indented=${part//$'\n'/$'\n    '}
            body=${body//"    @$token@"/"    $indented"}
            body=${body//"@$token@"/"$part"}
        fi
    done
    case ${SITE_ENGINE[$type]} in
        static) prefix=$(render partials/static) || return 1;;
        proxy) prefix=$(render partials/proxy-guards) || return 1;;
        *) prefix=$(render web) || return 1;;
    esac
    body=$prefix$'\n'$body
    printf '%s\n' "${body//$'\n'/$'\n    '}"
}
nginx_config() {
    local content='location / { return 503; }' https='' http template cert=ss-$d
    if [[ ${S[$d,STATUS]} == active ]]; then content=$(site_content) || return 1; fi
    http=$content
    if [[ -f $STATE/sites/$d.tls || ${ISSUING-} == "$d" ]]; then
        if [[ ${OFFLINE-0} != 1 ]]; then
            [[ -f /etc/letsencrypt/live/$cert/privkey.pem ]] || die "Missing TLS private key for $d"
            local name
            for name in $names; do
                openssl x509 -in "/etc/letsencrypt/live/$cert/fullchain.pem" -noout -checkhost "$name" | grep -q 'does match' || die "The certificate does not cover $name"
            done
        fi
        https=$(render https) || return 1
        https=${https//@CERT@/"$cert"}
        https=${https//@CONTENT@/"$content"}
        http='location / { return 301 https://$host$request_uri; }'
    fi
    template=$(render nginx) || return 1
    template=${template//@HTTP@/"$http"}
    template=${template//@HTTPS@/"$https"}
    if [[ $template =~ @[A-Z][A-Z_0-9]*@ ]]; then die "Unresolved placeholder ${BASH_REMATCH[0]} for $d"; fi
    printf '%s\n' "$template"
}

check_proxy() {
    local name=$1 port=${S[$1,UPSTREAM_PORT]} code
    code=$(curl -q --noproxy '*' -s --max-time 5 -H "Host: $name" -o /dev/null -w '%{http_code}' "http://127.0.0.1:$port/" || :)
    # A path-specific upstream (e.g. Reverb) can legitimately have no root route.
    if uses_php "${S[$name,TEMPLATE]}" && [[ $code =~ ^4[0-9][0-9]$ ]]; then return 0; fi
    [[ $code =~ ^[23][0-9][0-9]$ ]] || die "Start the HTTP backend for $name on 127.0.0.1:$port before enabling this site"
}
preflight_sites() {
    local d u v type base root socket names alias_line children name existing='' prev
    if needs_ws_map; then guard_file /etc/nginx/conf.d/00-ss-websocket-map.conf; fi
    if (( ${#domains[@]} )) && command -v nginx >/dev/null; then
        nginx -t || die 'Fix the current Nginx configuration first'
        existing=$(nginx -T 2>/dev/null | awk '
          /^# configuration file / {skip=($4 ~ /^\/etc\/nginx\/conf.d\/ss-[^/]+\.conf:$/)}
          !skip && $1=="server_name" {for(i=2;i<=NF;i++){gsub(/;/,"",$i); print tolower($i)}}')
    fi
    for d in "${domains[@]}"; do
        site_context "$d"
        for name in $names; do
            if grep -Fxiq -- "$name" <<<"$existing"; then die "Another virtual host already serves $name"; fi
        done
        reject_symlinks "$root"
        if [[ -e $STATE/sites/$d.user ]]; then
            [[ $(<"$STATE/sites/$d.user") == "$u" ]] || die "Changing the owner of $d requires migration"
            if id "$u" &>/dev/null; then
                [[ $(getent passwd "$u" | cut -d: -f6) == /var/www/"$u" && $(id -u "$u") -ge 1000 ]] || die "The system account for $u has changed"
            fi
        elif id "$u" &>/dev/null || getent group "$u" >/dev/null || [[ -e /var/www/$u ]]; then
            die "An unmanaged account or directory exists for $u"
        fi
        if [[ ${S[$d,STATUS]} == active ]] && uses_upstream "$type"; then check_proxy "$d"; fi
        if [[ ${S[$d,STATUS]} == active && ${SITE_ENGINE[$type]} != proxy ]]; then
            local entry=$root/index.php
            if [[ ${SITE_ENGINE[$type]} == static ]]; then entry=$root/index.html; fi
            [[ -f $entry && ! -L $entry ]] || die "Deploy the site and verify $entry first"
            runuser -u www-data -- test -r "$entry" || die "www-data cannot read $entry. Check ownership, group and directory permissions"
            runuser -u "$u" -- test -r "$entry" || die "$u cannot read $entry"
            if [[ ${SITE_ENGINE[$type]} == apache && -f $root/.htaccess ]]; then
                runuser -u www-data -- test -r "$root/.htaccess" || die "Apache cannot read $root/.htaccess"
            fi
        fi
        guard_file "/etc/nginx/conf.d/ss-$d.conf"
        if uses_php "$type"; then guard_file "/etc/php/$v/fpm/pool.d/ss-$u.conf"; fi
        if [[ ${SITE_ENGINE[$type]} == apache ]]; then guard_file "/etc/apache2/sites-enabled/ss-$d.conf"; fi
        if [[ -f $CURRENT/sites/$d.conf ]]; then
            if [[ -s $STATE/sites/$d.db && $(<"$STATE/sites/$d.db") != "${S[$d,DATABASE]}" ]]; then die "Changing the database for $d requires a separate migration"; fi
            prev=$(sed -n 's/^TEMPLATE=//p' "$CURRENT/sites/$d.conf")
            [[ $prev == "$type" ]] || die "Changing the site template for $d requires a separate migration"
        fi
    done
    if [[ -L $CURRENT ]]; then
        for prev in "$CURRENT"/sites/*.conf; do
            [[ -f $prev ]] || continue
            name=${prev##*/}; name=${name%.conf}
            [[ -n ${S[$name,USER]-} ]] || die "Profile omits $name. Use a full export or site add."
        done
    fi
}
ensure_dir() {
    local p=$1 owner=$2 group=$3 permissions=$4
    reject_symlinks "$p"
    if [[ ! -d $p ]]; then
        change "Create directory $p ($owner:$group)"
        if applying; then install -d -o "$owner" -g "$group" -m "$permissions" "$p"; fi
    else
        [[ $(stat -c '%U:%G' "$p") == "$owner:$group" ]] || die "Ownership of $p has changed"
        [[ $(stat -c '%a' "$p") == "${permissions#0}" ]] || die "Check permissions on $p. Expected mode $permissions"
    fi
}
site_tree() {
    if ! id "$u" &>/dev/null; then
        change "Create $u without an interactive shell or sudo access"
        if applying; then
            echo "$u" >"$STATE/sites/$d.user"
            useradd --no-create-home --user-group --home-dir "/var/www/$u" --shell /usr/sbin/nologin "$u"
        fi
    fi
    # Root owns parent directories so site users cannot redirect privileged writes.
    ensure_dir "/var/www/$u" root root 0711
    ensure_dir "$base" root root 0711
    if [[ ${SITE_ENGINE[$type]} == proxy ]]; then return 0; fi
    if [[ ${SITE_ENGINE[$type]} == php-app ]]; then ensure_dir "$base/app" root root 0755; fi
    ensure_dir "$root" "$u" www-data 2750
    if [[ ${SITE_ENGINE[$type]} == static ]]; then return 0; fi
    ensure_dir "$base/tmp" "$u" "$u" 0700
    ensure_dir "$base/sessions" "$u" "$u" 0700
    ensure_dir "$base/logs" "$u" "$u" 0700
    if [[ ! -f $base/probe.php ]]; then
        change "Create the FPM probe for $d outside the web root"
        if applying; then
            printf '%s\n' '<?php header("Content-Type: text/plain"); echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION." ".implode(",",get_loaded_extensions());' >"$base/probe.php"
            chmod 0644 "$base/probe.php"
        fi
    fi
}
check_pool() {
    local out='' _attempt ext
    local -a req
    for _attempt in 1 2 3 4 5; do
        if out=$(SCRIPT_FILENAME="$base/probe.php" SCRIPT_NAME=/probe.php REQUEST_METHOD=GET \
            timeout 8 cgi-fcgi -bind -connect "$socket" 2>/dev/null | tail -n 1) && [[ $out == "$v "* ]]; then break; fi
        sleep 1
    done
    [[ $out == "$v "* ]] || die "The pool at $socket did not respond with PHP $v"
    local cli
    cli=$("/usr/bin/php$v" -r 'echo implode(",",get_loaded_extensions());')
    if [[ ${S[$d,EXTENSIONS]} != none ]]; then
        IFS=, read -ra req <<<"${S[$d,EXTENSIONS]}"
        for ext in "${req[@]}"; do
            case $ext in mysql) ext=mysqli;; opcache) ext='Zend OPcache';; pgsql) ext=pdo_pgsql;; esac
            [[ ,${out#* }, == *",$ext,"* ]] || die "FPM for $d did not load $ext"
            [[ ,$cli, == *",$ext,"* ]] || die "PHP CLI for $d did not load $ext"
        done
    fi
    say "  ✓ $d · PHP $v CLI + FPM"
}

apache_step() {
    local d u v type base root socket names alias_line children apache_config
    [[ " ${packages[*]} " == *' apache2 '* ]] || return 0
    if [[ ! -f $STATE/apache.local ]]; then
        if is_installed apache2 && [[ ! -f $STATE/apache.new ]]; then die 'An existing Apache installation requires manual migration or a separate host.'; fi
        change 'Start Apache on 127.0.0.1:8080 only'
        if applying; then
            cp -a /etc/apache2/ports.conf "$RUN/ports.conf.original"
            printf 'Listen 127.0.0.1:8080\n' > /etc/apache2/ports.conf
            a2dissite 000-default
            a2enmod remoteip proxy proxy_fcgi setenvif rewrite
            touch "$STATE/apache.local"
        fi
    fi
    if [[ -f $STATE/apache.local ]]; then
        [[ $(</etc/apache2/ports.conf) == 'Listen 127.0.0.1:8080' ]] || die 'Apache listen settings changed'
    fi
    for d in "${domains[@]}"; do
        [[ ${SITE_ENGINE[${S[$d,TEMPLATE]}]} == apache ]] || continue
        site_context "$d"
        apache_config=$(render apache)
        stage "/etc/apache2/sites-enabled/ss-$d.conf" "$apache_config"
    done
    if applying; then apache2ctl configtest; fi
    ensure_service apache2
    if applying; then
        ss -ltnH 'sport = :8080' | awk '$4=="127.0.0.1:8080"{ok=1; next} {bad=1} END{exit (!ok || bad)}' || die 'Check the Apache listen address'
    fi
}

site_steps() {
    local d u v type base root socket names alias_line children ver rendered
    local -A versions=()
    (( ${#domains[@]} )) || return 0
    ensure_dir /var/www/server-setup-acme root root 0755
    for d in "${domains[@]}"; do
        site_context "$d"
        site_tree
        if uses_php "$type"; then versions[$v]=1; fi
    done
    for ver in "${!versions[@]}"; do
        for d in "${domains[@]}"; do
            site_context "$d"
            uses_php "$type" && [[ $ver == "$v" ]] || continue
            rendered=$(render fpm)
            stage "/etc/php/$v/fpm/pool.d/ss-$u.conf" "$rendered"
        done
        if applying; then "/usr/sbin/php-fpm$ver" -t; fi
        ensure_service "php$ver-fpm"
    done
    if [[ $MODE != plan ]]; then
        for d in "${domains[@]}"; do
            uses_php "${S[$d,TEMPLATE]}" || continue
            site_context "$d"; check_pool
        done
    fi
    apache_step
    if needs_ws_map; then
        rendered=$(shared_template partials/websocket-map)
        stage /etc/nginx/conf.d/00-ss-websocket-map.conf "$rendered"
    fi
    for d in "${domains[@]}"; do
        site_context "$d"
        rendered=$(nginx_config)
        stage "/etc/nginx/conf.d/ss-$d.conf" "$rendered"
    done
    if applying; then nginx -t; fi
    ensure_service nginx reload defer
    if [[ $MODE != plan ]]; then test_http; fi
    if applying; then commit_files; fi
}
test_http() {
    local d status scheme port _tries
    for d in "${domains[@]}"; do
        scheme=http port=80
        if [[ -s $STATE/sites/$d.tls || ${ISSUING-} == "$d" ]]; then scheme=https port=443; fi
        for _tries in 1 2 3 4 5; do
            status=$(curl --noproxy '*' -sS --max-time 8 --resolve "$d:$port:127.0.0.1" -o /dev/null -w '%{http_code}' "$scheme://$d/" || :)
            if [[ ${S[$d,STATUS]} == maintenance && $status == 503 ]] || [[ ${S[$d,STATUS]} == active && $status =~ ^[23] ]]; then break; fi
            sleep 1
        done
        if [[ ${S[$d,STATUS]} == maintenance ]]; then
            [[ $status == 503 ]] || die "Expected HTTP 503 for $d, received $status"
        else
            [[ $status =~ ^[23] ]] || die "Check $d. The server returned HTTP $status"
        fi
        say "  ✓ $scheme://$d/ → $status"
    done
}
