# shellcheck shell=bash
# One-time operations never run when a profile is reapplied.
tls_issue() {
    local d=${1-} email=${2-} a rendered
    check_domain "$d"
    [[ $email =~ ^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$ ]] || die 'Enter an email address'
    [[ -d /var/www/server-setup-acme ]] && command -v certbot >/dev/null || die 'Add certbot to TOOLS and apply the profile'
    local -a opts=()
    site_context "$d"
    for a in $names; do
        getent ahosts "$a" >/dev/null || die "No DNS record for $a"
        opts+=(-d "$a")
    done
    say "Check that TCP port 80 is reachable for all names in $names"
    say 'Subscriber agreement at https://letsencrypt.org/repository/'
    ask 'To accept the terms and request a certificate, type the primary domain' ''
    [[ $REPLY == "$d" ]] || die 'Cancelled'
    certbot certonly --non-interactive --agree-tos --email "$email" --webroot -w /var/www/server-setup-acme \
        --cert-name "ss-$d" --keep-until-expiring "${opts[@]}" --deploy-hook 'nginx -t && systemctl reload nginx'
    ISSUING=$d
    rendered=$(nginx_config)
    stage "/etc/nginx/conf.d/ss-$d.conf" "$rendered"
    nginx -t
    if (( ${#dirty_files[@]} )); then affected+=(nginx); systemctl reload nginx; fi
    for a in $names; do
        curl --noproxy '*' -sS -o /dev/null --max-time 10 --resolve "$a:443:127.0.0.1" "https://$a/"
    done
    commit_files
    echo "$d" >"$STATE/sites/$d.tls"
    systemctl enable --now certbot.timer
    say "Test renewal with certbot renew --cert-name ss-$d --dry-run"
}
# Access changes require a second login. The rollback timer runs independently of this terminal.
network_guard() {
    local kind=$1 unit=server-setup-guard-$$ entry=$RUN/undo file=/etc/ssh/sshd_config.d/00-server-setup.conf
    [[ -t 0 ]] || die 'Open an interactive SSH session'
    [[ -n ${SSH_CONNECTION-} ]] || die 'Preserve SSH_CONNECTION using sudo --preserve-env=SSH_CONNECTION'
    ssh_listener
    /usr/sbin/sshd -t
    [[ -n ${SUDO_USER-} && $SUDO_USER != root ]] || die 'Log in as a non-root administrator with sudo access'
    local remote src _dst _port
    read -r remote src _dst _port <<<"$SSH_CONNECTION"
    [[ $remote =~ ^[0-9a-fA-F.:]+$ && $src =~ ^[0-9]+$ && $SUDO_USER =~ ^[a-z_][a-z0-9_-]*$ ]] || die 'Cannot verify the SSH client address'
    say "SSH is using port $ssh_port. Open the provider console and a second terminal first."
    ask "Type $kind to apply the change with a 180-second rollback timer" ''
    [[ $REPLY == "$kind" ]] || die 'Cancelled'
    case $kind in
      firewall)
        if ! command -v ufw >/dev/null; then install_group ufw; fi
        ufw status | grep -Fxq 'Status: inactive' || die 'An active UFW configuration will be left unchanged'
        ufw show added
        cp -a /etc/ufw "$RUN/ufw"
        printf '%s\n' '#!/bin/sh' 'ufw --force disable' "cp -a $RUN/ufw/. /etc/ufw/" >"$entry";;
      ssh-keys)
        [[ ! -e $file && ! -L $file ]] || die 'This configuration already exists'
        journalctl -u ssh --since '1 day ago' --no-pager -o cat | grep -F "Accepted publickey for $SUDO_USER from $remote port $src " >/dev/null || die 'Log in with a key and verify sudo access first'
        if grep -Eis '^[[:space:]]*(Match|AuthenticationMethods)[[:space:]]' /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf; then die 'Custom SSH or MFA rules detected. Review them manually.'; fi
        printf '%s\n' '#!/bin/sh' "rm -f -- $file" '/usr/sbin/sshd -t && systemctl reload ssh' >"$entry";;
    esac
    chmod 0700 "$entry"
    local start
    start=$(date +%s)
    systemd-run --unit="$unit" --on-active=180s --timer-property=AccuracySec=1s "$entry"
    if [[ $kind == firewall ]]; then
        ufw allow "$ssh_port/tcp"
        if (( ${#domains[@]} )); then ufw allow 80/tcp; ufw allow 443/tcp; fi
        ufw --force enable
    else
        printf '%s\n' 'PubkeyAuthentication yes' 'PasswordAuthentication no' 'KbdInteractiveAuthentication no' 'AuthenticationMethods publickey' >"$file"
        /usr/sbin/sshd -t
        /usr/sbin/sshd -T | grep -Fx 'authenticationmethods publickey' >/dev/null || die 'Check the order of SSH configuration files. The rollback timer is still active.'
        systemctl reload ssh
    fi
    say "Open a new SSH session without connection sharing and run sudo -v."
    read -rt 155 -p 'After verifying access, type OK in this window > ' response || die 'The timer will roll back the change'
    [[ $response == OK ]] || die 'The timer will roll back the change'
    journalctl -u ssh --since "@$start" --no-pager -o cat | grep -F "Accepted publickey for $SUDO_USER from $remote port " | grep -Fv " port $src " >/dev/null || die 'No second public key login detected. The timer will roll back the change.'
    systemctl is-active --quiet "$unit.timer" || die 'Time expired'
    systemctl stop "$unit.timer"
    say 'New login confirmed.'
}
worker_setup() {
    local dom=${1-} group f count
    check_domain "$dom"
    uses_php "${S[$dom,TEMPLATE]}" || die 'Workers require a managed PHP site'
    [[ ${H[SUPERVISOR]} == yes ]] || die 'Set SUPERVISOR=yes and apply the profile first'
    site_context "$dom"
    group=ss-$u
    case ${2:-configure} in
        status|stop|start|restart) supervisorctl "$2" "$group:*"; return;;
        configure) ;;
        *) die 'Choose configure, status, stop, start or restart';;
    esac
    ask "Path to the PHP script relative to $root" local/worker.php
    f=$REPLY
    [[ $f =~ ^[a-zA-Z0-9_-]+(/[a-zA-Z0-9_-]+)*\.php$ && -f $root/$f ]] || die 'Specify an existing PHP script'
    reject_symlinks "$root/$f"
    ask 'Number of processes' 1
    count=$REPLY
    number_between "$count" 1 12 || die 'Enter a number from 1 to 12'
    ask "Run $f as $u with PHP $v? Type yes to confirm" no
    [[ $REPLY == yes ]] || die 'Cancelled'
    stage "/etc/supervisor/conf.d/$group.conf" "[program:$group]
process_name=%(program_name)s_%(process_num)02d
directory=$root
command=/usr/bin/php$v $root/$f
user=$u
environment=HOME=\"/var/www/$u\",USER=\"$u\"
numprocs=$count
autostart=true
autorestart=unexpected
startretries=3
startsecs=4
stopasgroup=true
killasgroup=true
stopwaitsecs=30
redirect_stderr=true
stdout_logfile=/var/log/supervisor/$group-%(process_num)02d.log
stdout_logfile_maxbytes=10MB
stdout_logfile_backups=3"
    supervisorctl reread
    supervisorctl update "$group"
    sleep 5
    supervisorctl status "$group:*"
    commit_files
}
operations() {
    local op=$1
    shift
    MODE=apply
    RUN=$(mktemp -d "$STATE/runs/${op}-XXXXXX")
    mkdir "$RUN/backup"
    case $op in
        tls) tls_issue "$@";;
        ssh-keys|firewall) network_guard "$op";;
        worker) worker_setup "$@";;
        mail) configure_mail;;
    esac
    RUN=
}

configure_mail() {
    local relay port login pass sender to table map
    if is_installed exim4-base; then die 'Exim4 detected. Automatic mail transport replacement is disabled.'; fi
    if is_installed postfix && [[ ! -f $STATE/postfix.managed ]]; then die 'An existing Postfix installation will be left unchanged'; fi
    ask 'SMTP server hostname' ''
    relay=$REPLY
    valid_domain "$relay" || die 'Check the SMTP hostname'
    ask 'STARTTLS port' 587
    port=$REPLY
    number_between "$port" 1 65535 && [[ $port != 465 ]] || die 'Use a STARTTLS port, typically 587'
    ask 'SMTP username' ''
    login=$REPLY
    [[ $login =~ ^[a-zA-Z0-9._%+@-]+$ ]] || die 'Check the username'
    ask "Configure local Postfix to relay through [$relay]:$port? Type yes to confirm" no
    [[ $REPLY == yes ]] || die 'Cancelled'
    timeout 15 openssl s_client -connect "$relay:$port" -servername "$relay" -starttls smtp -verify_return_error -verify_hostname "$relay" </dev/null >/dev/null || die 'SMTP/TLS verification failed'
    if ! is_installed postfix; then
        printf 'postfix postfix/main_mailer_type select Local only\n' | debconf-set-selections
        touch "$STATE/postfix.managed"
        install_group postfix libsasl2-modules
    fi
    read -rs -p 'SMTP password > ' pass || die 'Input interrupted'
    say ''
    [[ -n $pass && $pass != *[[:space:]]* ]] || die 'Enter a password without spaces'
    cp -a /etc/postfix/main.cf "$RUN/main.cf.before"
    map=/etc/postfix/ss-relay
    table=$(postconf -h default_database_type)
    [[ $table == hash || $table == lmdb ]] || die "Unsupported database type $table"
    [[ ! -L $map ]] || die 'Unexpected symbolic link'
    printf '[%s]:%s %s:%s\n' "$relay" "$port" "$login" "$pass" >"$map"
    unset pass
    chmod 600 "$map"
    postmap "$table:$map"
    postconf -e "relayhost = [$relay]:$port" 'inet_interfaces = loopback-only' \
        'smtp_tls_security_level = secure' 'smtp_tls_CAfile = /etc/ssl/certs/ca-certificates.crt' \
        'smtp_sasl_auth_enable = yes' 'smtp_sasl_security_options = noanonymous' \
        "smtp_sasl_password_maps = $table:$map"
    if ! postfix check || ! systemctl restart postfix; then
        cp -a "$RUN/main.cf.before" /etc/postfix/main.cf
        warn 'Restored main.cf. Check the password map.'
        systemctl restart postfix
        die 'Postfix failed'
    fi
    ask 'Test recipient (leave blank to skip sending)' ''
    to=$REPLY
    [[ -n $to ]] || return 0
    ask 'Authorized sender' "$login"
    sender=$REPLY
    for addr in "$sender" "$to"; do
        [[ $addr =~ ^[A-Za-z0-9][a-zA-Z0-9._%+-]*@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]] || die 'Check the email address'
    done
    ask "Send one test email from $sender to $to? Type yes to confirm" no
    [[ $REPLY == yes ]] || return 0
    printf 'To: %s\nFrom: %s\nSubject: Server Setup SMTP test\n\nSMTP relay check.\n' "$to" "$sender" | /usr/sbin/sendmail -i -f "$sender" -- "$to"
    say 'Message queued locally. Check delivery with postqueue -p and journalctl -u postfix.'
}
