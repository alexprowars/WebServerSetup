# shellcheck shell=bash
check_host() {
    local zone=${H[TIMEZONE]} loc
    if [[ $zone != keep ]]; then
        [[ -f /usr/share/zoneinfo/$zone ]] || die "Unknown time zone $zone"
    fi
    if [[ ${H[LOCALES]} != keep && -r /usr/share/i18n/SUPPORTED ]]; then
        local -a choices
        IFS=, read -ra choices <<<"${H[LOCALES]}"
        for loc in "${choices[@]}"; do grep -Fxq "$loc UTF-8" /usr/share/i18n/SUPPORTED || die "Unknown locale $loc"; done
    fi
    if [[ ${H[FAIL2BAN]} == yes ]]; then
        ssh_listener
        if [[ ${H[SSH_PORT]} != auto && $ssh_port != "${H[SSH_PORT]}" ]]; then die 'SSH_PORT does not match the active port'; fi
    fi
    if [[ ${H[SWAP_MB]} != 0 ]]; then
        local path=/swap-server-setup size=${H[SWAP_MB]} fstype
        fstype=$(findmnt -no FSTYPE /)
        [[ $fstype == ext4 || $fstype == xfs ]] || die "Automatic swap setup is unavailable on $fstype. Set SWAP_MB=0"
        [[ ! -L $path && ! -L /etc/fstab ]] || die 'Found a symbolic link at the swap path or /etc/fstab'
        if [[ -e $path ]]; then
            [[ -f $STATE/swap.size && $(<"$STATE/swap.size") == "$size" && $(stat -c '%u:%a:%s' "$path") == "0:600:$((size*1048576))" ]] || die 'Refusing to overwrite an existing swap file'
        else
            (( $(df -Pm / | awk 'END {print $4}') > size + 1536 )) || die 'Insufficient disk space for swap'
        fi
    fi
}
ssh_listener() {
    local -a ports
    mapfile -t ports < <(ss -H -ltnp | awk '/"sshd"|"systemd"/{print $4}' | grep -oE '[0-9]+$' | sort -u)
    if [[ -n ${SSH_CONNECTION-} ]]; then
        ssh_port=${SSH_CONNECTION##* }
    else
        local -a ssh_ports
        mapfile -t ssh_ports < <(ss -H -ltnp | awk '/"sshd"/{print $4}' | grep -oE '[0-9]+$' | sort -u)
        (( ${#ssh_ports[@]} == 1 )) || die 'Cannot identify a unique SSH port. Run from an SSH session with SSH_CONNECTION preserved.'
        ssh_port=${ssh_ports[0]}
    fi
    number_between "$ssh_port" 1 65535 && [[ " ${ports[*]} " == *" $ssh_port "* ]] || die 'Could not verify the listening SSH socket'
}
host_step() {
    local zone=${H[TIMEZONE]} path=/swap-server-setup loc lang found default_file
    local -a choices
    if [[ ${H[HOST]} != keep && $(hostname) != "${H[HOST]}" ]]; then
        change "Hostname → ${H[HOST]}"
        if applying; then hostnamectl set-hostname "${H[HOST]}"; fi
    fi
    if [[ $zone != keep && $(timedatectl show -p Timezone --value) != "$zone" ]]; then
        change "Time zone → $zone"
        if applying; then timedatectl set-timezone "$zone"; fi
    fi
    if [[ ${H[LOCALES]} != keep ]]; then
        IFS=, read -ra choices <<<"${H[LOCALES]}"
        found=0
        for loc in "${choices[@]}"; do
            if ! locale -a | grep -Fxi "${loc%.UTF-8}.utf8" >/dev/null; then
                change "Generate locale $loc"
                if applying; then
                    grep -Fxq "$loc UTF-8" /usr/share/i18n/SUPPORTED || die "Locale $loc is unavailable"
                    grep -Fxq "$loc UTF-8" /etc/locale.gen || printf '%s UTF-8\n' "$loc" >>/etc/locale.gen
                    found=1
                fi
            fi
        done
        if (( found )); then locale-gen; fi
        lang=${choices[0]}
        default_file=/etc/default/locale
        if [[ -e /etc/locale.conf ]]; then default_file=/etc/locale.conf; fi
        if ! grep -Fxq "LANG=$lang" "$default_file" 2>/dev/null; then
            change "LANG → $lang"
            if applying; then update-locale "LANG=$lang"; fi
        fi
    fi
    if [[ ${H[SWAP_MB]} != 0 ]]; then
        if [[ ! -e $path ]]; then
            change "Create a ${H[SWAP_MB]} MiB swap file"
            if applying; then
                echo "${H[SWAP_MB]}" >"$STATE/swap.size"
                dd if=/dev/zero of="$path" bs=1M count="${H[SWAP_MB]}" conv=excl status=none
                chmod 0600 "$path"
                mkswap "$path"
            fi
        fi
        if ! swapon --noheadings --show=NAME | grep -Fxq "$path"; then
            change "Enable $path"
            if applying; then swapon "$path"; fi
        fi
        if ! grep -Fq "$path " /etc/fstab; then
            change "Add $path to fstab"
            if applying; then
                cp -a /etc/fstab "$RUN/fstab.before"
                printf '\n%s none swap sw,nofail 0 0\n' "$path" >>/etc/fstab
                systemctl daemon-reload
            fi
        fi
    fi
    if [[ ${H[FAIL2BAN]} == yes ]]; then
        stage /etc/fail2ban/jail.d/90-server-setup.local "[sshd]
enabled = true
port = $ssh_port
backend = systemd
banaction = nftables-multiport
maxretry = 6
findtime = 10m
bantime = 15m
ignoreip = 127.0.0.1/8 ::1"
        if applying; then fail2ban-client -t; fi
        ensure_service fail2ban restart defer
        if [[ $MODE != plan ]]; then
            local attempt ready=0
            for attempt in {1..12}; do
                if timeout 4 fail2ban-client status sshd >/dev/null 2>&1; then ready=1; break; fi
                sleep 1
            done
            (( ready )) || die "The Fail2ban sshd jail was still unavailable after $attempt attempts"
            if applying; then commit_files; fi
        fi
    fi
    if [[ ${H[SUPERVISOR]} == yes ]]; then ensure_service supervisor; fi
    case ${H[CACHE]} in redis|both) ensure_service redis-server;; esac
    case ${H[CACHE]} in memcached|both) ensure_service memcached;; esac
    if [[ ${H[NODE_LTS]} != none && $MODE != plan ]]; then
        [[ $(node --version) == "v${H[NODE_LTS]}."* ]] || die 'The system Node.js version does not match the profile'
        node --version
        npm --version
    fi
}
