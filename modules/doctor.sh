# shellcheck shell=bash
# Diagnostics are independent of apply, the run lock and the fail-fast check.
# A probe reports its own outcome and never prints credentials or raw tool output.
doctor_result() {
    local level=$1 message=$2 hint=${3-}
    case $level in
        OK) ((++passed));;
        WARN) ((++warnings));;
        FAIL) ((++failures));;
        *) return 2;;
    esac
    printf '%-4s  %s\n' "$level" "$message"
    if [[ -n $hint ]]; then printf '      → %s\n' "$hint"; fi
}
doctor_pressure() {
    local what=$1 percent=$2 hint=$3
    if [[ ! $percent =~ ^[0-9]{1,3}$ ]]; then
        doctor_result WARN "$what · no reading" "$hint"
    elif (( 10#$percent >= 95 )); then doctor_result FAIL "$what · $percent% used" "$hint"
    elif (( 10#$percent >= 85 )); then doctor_result WARN "$what · $percent% used" "$hint"
    else doctor_result OK "$what · $percent% used"; fi
}
doctor_host() {
    local used free_mem swap load cores failed audit
    say '[Host]'
    used=$(df -Pk / 2>/dev/null | awk 'NR==2 {sub(/%$/,"",$5); print $5}') || used=''
    doctor_pressure 'Root filesystem' "$used" 'Inspect disk use with df -h / and du -xhd1 /var.'
    used=$(df -Pi / 2>/dev/null | awk 'NR==2 {sub(/%$/,"",$5); print $5}') || used=''
    doctor_pressure 'Root inodes' "$used" 'Review directories with many small files using du --inodes -x -d1 /var.'
    free_mem=$(awk '/^MemTotal:/ {t=$2} /^MemAvailable:/ {a=$2; seen=1}
        END {if(t && seen) print int(100*a/t)}' /proc/meminfo 2>/dev/null) || free_mem=''
    if [[ $free_mem =~ ^[0-9]+$ ]]; then
        doctor_pressure 'RAM based on MemAvailable' "$((100-free_mem))" 'Inspect the largest processes with top before tuning memory limits.'
    else doctor_result WARN 'Memory information unavailable' 'Review /proc/meminfo.'; fi
    swap=$(awk '/^SwapTotal:/ {print int($2/1024)}' /proc/meminfo 2>/dev/null) || swap=''
    say "      Swap capacity · ${swap:-unknown} MiB"
    load=$(awk '{print $2}' /proc/loadavg 2>/dev/null) || load=''
    cores=$(getconf _NPROCESSORS_ONLN 2>/dev/null) || cores=''
    if [[ $cores =~ ^[1-9][0-9]*$ && $load =~ ^[0-9]+[.][0-9]+$ ]]; then
        if (( ${load%.*} >= 2*cores )); then
            doctor_result WARN "5 min load $load · $cores CPU(s)" 'Review CPU and I/O activity with top and vmstat.'
        else doctor_result OK "5 min load $load · $cores CPU(s)"; fi
    fi
    if [[ -e /run/reboot-required ]]; then
        doctor_result WARN 'Reboot requested by installed packages' 'Review /run/reboot-required.pkgs and plan a maintenance window.'
    fi
    if ! audit=$(timeout 10 dpkg --audit 2>/dev/null) || [[ -n $audit ]]; then
        doctor_result WARN 'Package audit needs attention' 'Run dpkg --audit and review pending package operations.'
    else doctor_result OK 'Package audit clean'; fi
    if ! failed=$(timeout 8 systemctl list-units --failed --no-legend --plain --no-pager 2>/dev/null); then
        doctor_result WARN 'Cannot inspect systemd units' 'Check systemctl status.'
    elif [[ -n $failed ]]; then
        doctor_result WARN 'Failed systemd units found' 'Run systemctl --failed and inspect the affected unit logs.'
    else doctor_result OK 'No failed systemd units'; fi
    if [[ -e $STATE/unfinished ]]; then
        doctor_result WARN 'Interrupted setup' 'Review the last action log before running ./setup.sh resume.'
    fi
}
doctor_service() {
    local unit=$1
    if timeout 6 systemctl is-active --quiet "$unit" 2>/dev/null; then
        doctor_result OK "$unit running"
    else
        doctor_result FAIL "$unit unavailable" "Inspect systemctl status $unit and journalctl -u $unit."
    fi
}
doctor_mysql_settings() {
    local settings flush binlog sync strict
    if ! settings=$(timeout 6 mysql --no-defaults --protocol=socket -uroot -N -B -e \
        "SELECT @@GLOBAL.innodb_flush_log_at_trx_commit, @@GLOBAL.log_bin, @@GLOBAL.sync_binlog, @@GLOBAL.sql_mode REGEXP '(^|,)STRICT_(ALL|TRANS)_TABLES(,|$)'" 2>/dev/null) ||
        [[ ! $settings =~ ^[0-9]+[[:space:]][01][[:space:]][0-9]+[[:space:]][01]$ ]]; then
        doctor_result WARN 'Cannot read MySQL durability settings' 'Check local root access and the global variables.'
        return 0
    fi
    read -r flush binlog sync strict <<<"$settings"
    if [[ $flush == 1 ]]; then doctor_result OK 'InnoDB flush on commit'
    else doctor_result WARN "innodb_flush_log_at_trx_commit=$flush" 'Review crash recovery requirements. A crash can lose committed writes.'; fi
    if [[ $binlog == 0 ]]; then
        doctor_result WARN 'MySQL binary log disabled' 'Review point-in-time recovery requirements and backup coverage.'
    elif [[ $sync != 1 ]]; then
        doctor_result WARN "sync_binlog=$sync" 'Review binary log synchronization and recovery requirements.'
    else doctor_result OK 'Binary log sync on commit'; fi
    if [[ $strict == 1 ]]; then doctor_result OK 'MySQL strict SQL mode'
    else doctor_result WARN 'MySQL strict SQL mode disabled' 'Review input validation and application compatibility.'; fi
}
doctor_services() {
    local name ver client installed
    local -A checked=()
    say '[Managed services]'
    if (( ${#domains[@]} )); then doctor_service nginx; fi
    for name in "${domains[@]}"; do
        if [[ ${SITE_ENGINE[${S[$name,TEMPLATE]}]} == apache && -z ${checked[apache]-} ]]; then
            doctor_service apache2; checked[apache]=yes
        fi
        uses_php "${S[$name,TEMPLATE]}" || continue
        ver=$(php_for "$name")
        if [[ -z ${checked[$ver]-} ]]; then doctor_service "php$ver-fpm"; checked[$ver]=yes; fi
    done
    if [[ ${H[DB]} == mysql || ${H[DB]} == mariadb ]]; then
        client=${H[DB]}
        doctor_service "$client"
        if timeout 6 "$client" --no-defaults --protocol=socket -uroot -e 'SELECT 1' >/dev/null 2>&1; then
            doctor_result OK "$client local socket query"
            if [[ $client == mysql ]]; then doctor_mysql_settings; fi
        else doctor_result FAIL "$client local query failed" 'Check the database service and root socket authentication.'; fi
        if [[ $client == mysql ]]; then
            if [[ -f $STATE/mysql.track && $(<"$STATE/mysql.track") == "${H[MYSQL_TRACK]}" ]]; then
                doctor_result OK "Recorded MySQL channel · ${H[MYSQL_TRACK]}"
            else doctor_result WARN 'MySQL channel record differs from profile' 'Check mysql.track and the MySQL APT source before upgrading.'; fi
        fi
    fi
    if [[ ${H[NODE_LTS]} != none ]]; then
        installed=$(timeout 5 node --version 2>/dev/null) || installed=''
        if [[ $installed == "v${H[NODE_LTS]}."* ]]; then doctor_result OK "Node.js $installed"
        else doctor_result FAIL "Expected Node.js ${H[NODE_LTS]}.x" 'Check node --version and apt-cache policy nodejs.'; fi
    fi
    if [[ ${H[FAIL2BAN]} == yes ]]; then
        doctor_service fail2ban
        if timeout 6 fail2ban-client status sshd >/dev/null 2>&1; then doctor_result OK 'Fail2ban sshd jail'
        else doctor_result FAIL 'SSH jail unavailable' 'Inspect fail2ban-client status sshd and the Fail2ban journal.'; fi
    fi
    if [[ ${H[SUPERVISOR]} == yes ]]; then doctor_service supervisor; fi
    case ${H[CACHE]} in redis|both) doctor_service redis-server;; esac
    case ${H[CACHE]} in memcached|both) doctor_service memcached;; esac
    if [[ ${H[SWAP_MB]} != 0 ]]; then
        if grep -q '^/swap-server-setup[[:space:]]' /proc/swaps; then doctor_result OK 'Managed swap active'
        else doctor_result WARN 'Managed swap is inactive' 'Review swapon --show, fstab and the configured swap size.'; fi
    fi
}

doctor_certificate() {
    local name=$1 cert=$2
    if [[ ! -r $cert ]] || ! timeout 5 openssl x509 -in "$cert" -noout -checkend 0 >/dev/null 2>&1; then
        doctor_result FAIL "$name · certificate missing, unreadable or expired" 'Review certbot certificates and the renewal logs.'
    elif ! timeout 5 openssl x509 -in "$cert" -noout -checkend 1814400 >/dev/null 2>&1; then
        doctor_result WARN "$name · certificate expires within 21 days" 'Review systemctl status certbot.timer and the last renewal.'
    else doctor_result OK "$name · certificate valid for more than 21 days"; fi
}
doctor_http() {
    local name=$1 scheme=$2 port=$3 state=$4 code
    # Use the local listener, with normal HTTPS verification and no redirects.
    code=$(curl -q --noproxy '*' -sI --max-time 6 --resolve "$name:$port:127.0.0.1" \
        -o /dev/null -w '%{http_code}' "$scheme://$name/" 2>/dev/null) || code=000
    if [[ $state == maintenance && $code == 503 ]]; then
        doctor_result OK "$name · maintenance · HTTP 503"
    elif [[ $state == active && $code =~ ^[23][0-9][0-9]$ ]]; then
        doctor_result OK "$name · $scheme · HTTP $code"
    elif [[ $state == active && $code == 405 ]]; then
        doctor_result WARN "$name · HTTP HEAD unsupported" 'Verify the application with ./setup.sh check.'
    elif [[ $code == 000 ]]; then
        doctor_result FAIL "$name · local $scheme request failed" 'Check the local Nginx listener and certificate chain.'
    else
        doctor_result FAIL "$name · $state · HTTP $code" 'Inspect the Nginx error log and the site backend.'
    fi
}
doctor_sites() {
    local name ver scheme port alias socket
    local -a aliases
    (( ${#domains[@]} )) || return 0
    say '[Sites]'
    for name in "${domains[@]}"; do
        if uses_php "${S[$name,TEMPLATE]}"; then
            ver=$(php_for "$name")
            socket=/run/php/ss-${S[$name,USER]}-$ver.sock
            if [[ -S $socket ]]; then doctor_result OK "$name · PHP $ver socket present"
            else doctor_result FAIL "$name · missing PHP $ver socket" "Inspect $socket and php$ver-fpm."; fi
        fi
        scheme=http port=80
        if [[ -s $STATE/sites/$name.tls ]]; then
            scheme=https port=443
            doctor_certificate "$name" "/etc/letsencrypt/live/ss-$name/fullchain.pem"
        fi
        doctor_http "$name" "$scheme" "$port" "${S[$name,STATUS]}"
        if [[ ${S[$name,ALIASES]} != none ]]; then
            IFS=, read -ra aliases <<<"${S[$name,ALIASES]}"
            for alias in "${aliases[@]}"; do doctor_http "$alias" "$scheme" "$port" "${S[$name,STATUS]}"; done
        fi
    done
}
doctor_summary() {
    local warning_label=warnings failure_label=failures
    if (( warnings == 1 )); then warning_label=warning; fi
    if (( failures == 1 )); then failure_label=failure; fi
    say "Summary · $passed OK · $warnings $warning_label · $failures $failure_label"
    if (( failures )); then return 1; fi
    if (( warnings )); then return 3; fi
    return 0
}
doctor() {
    local passed=0 warnings=0 failures=0
    say "System Doctor · $OS $REL / $ARCH · read-only"
    doctor_host
    if [[ -L $CURRENT ]]; then
        if (load_current) >/dev/null 2>&1; then
            load_current
            doctor_services
            doctor_sites
        else
            doctor_result FAIL 'Cannot load the applied profile' 'Verify the current symlink and validate the saved profile.'
        fi
    elif [[ -e $CURRENT ]]; then
        doctor_result FAIL 'Unexpected profile state' 'Inspect /var/lib/server-setup/current before applying a profile.'
    else
        say '      No applied profile · managed service and site checks skipped.'
    fi
    doctor_summary
}
