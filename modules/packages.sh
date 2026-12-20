# shellcheck shell=bash
# Only enable the requested repositories. Assign a separate Signed-By key to each one.
declare -a packages missing
declare -A origins
declare -a approved_upgrades=()
REFRESHED=0
REPO_CHANGE=0
node_versions() {
    # Snapshot of nodejs/Release/schedule.json covering Active LTS and Maintenance LTS.
    local v from until now
    now=$(date -u +%F)
    while read -r v from until; do
        if [[ ! $now < $from && $now < $until ]]; then printf '%s ' "$v"; fi
    done <<'NODES'
26 2026-10-28 2029-04-30
24 2025-10-28 2028-04-30
22 2024-10-29 2027-04-30
NODES
}
collect_packages() {
    local d v x provider=''
    local -a words
    packages=(ca-certificates curl openssl)
    origins=()
    if [[ ${H[LOCALES]} != keep ]]; then packages+=(locales); fi
    if [[ ${H[FAIL2BAN]} == yes ]]; then packages+=(fail2ban python3-systemd nftables); fi
    if [[ ${H[SUPERVISOR]} == yes ]]; then packages+=(supervisor); fi
    case ${H[CACHE]} in
        redis) packages+=(redis-server);;
        memcached) packages+=(memcached);;
        both) packages+=(redis-server memcached);;
    esac
    if [[ ${H[TOOLS]} != none ]]; then
        IFS=, read -ra words <<<"${H[TOOLS]}"; packages+=("${words[@]}")
    fi
    if [[ ${H[NODE_LTS]} != none ]]; then
        [[ " $(node_versions)" == *" ${H[NODE_LTS]} "* ]] || die 'The requested Node.js release is outside its supported LTS window'
        [[ $ARCH == amd64 || $ARCH == arm64 ]] || die 'Unsupported architecture for NodeSource'
        packages+=(nodejs)
        origins[nodejs]=deb.nodesource.com
    fi
    case ${H[DB]} in
        mysql)
            packages+=(mysql-server mysql-community-server)
            local component=mysql-${H[MYSQL_TRACK]}
            if [[ ${H[MYSQL_TRACK]} != innovation ]]; then component+=-lts; fi
            origins[mysql-server]="repo.mysql.com/apt/$OS ${SUITE:-offline}/$component"
            origins[mysql-community-server]=${origins[mysql-server]};;
        mariadb) packages+=(mariadb-server mariadb-client);;
    esac
    if [[ ${H[PHP_SOURCE]} == sury ]]; then provider="packages.sury.org/php ${SUITE:-offline}/main"; fi
    if (( ${#domains[@]} )); then packages+=(nginx logrotate acl); fi
    for d in "${domains[@]}"; do
        uses_php "${S[$d,TEMPLATE]}" || continue
        packages+=(libfcgi-bin)
        v=$(php_for "$d")
        if [[ $v != "${default_php[$OS$REL]}" && -z $provider ]]; then die "PHP $v is outside the OS release. Select PHP_SOURCE=sury"; fi
        if [[ ${SITE_ENGINE[${S[$d,TEMPLATE]}]} == apache ]]; then packages+=(apache2); fi
        words=()
        if [[ ${S[$d,EXTENSIONS]} != none ]]; then IFS=, read -ra words <<<"${S[$d,EXTENSIONS]}"; fi
        for x in fpm cli "${words[@]}"; do
            if [[ $x == opcache ]] && [[ $v == 8.[5-9] ]]; then continue; fi
            packages+=("php$v-$x")
            if [[ -n $provider ]]; then origins[php$v-$x]=$provider; fi
        done
    done
    mapfile -t packages < <(printf '%s\n' "${packages[@]}" | sort -u)
}
refresh() {
    apt-get -o Acquire::Retries=2 -o APT::Update::Error-Mode=any update
    REFRESHED=1
}
install_group() {
    (( $# )) || return 0
    local simulation
    (( REFRESHED )) || refresh
    simulation=$(apt-get --no-install-recommends --no-remove -s install "$@") || die 'APT could not resolve dependencies'
    verify_upgrades "$simulation"
    DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l apt-get -o DPkg::Lock::Timeout=60 -y --no-install-recommends --no-remove install "$@"
}
verify_upgrades() {
    local line p old ver id approved flags
    local -a pending=() upgrade_packages=()
    while IFS= read -r line; do
        [[ $line != 'Remv '* ]] || die 'Package removal is blocked'
        [[ $line =~ ^Inst[[:space:]]([^[:space:]]+)[[:space:]]\[([^]]+)\][[:space:]]\(([^[:space:]]+) ]] || continue
        p=${BASH_REMATCH[1]} old=${BASH_REMATCH[2]} ver=${BASH_REMATCH[3]}
        id="$p=$ver" approved=0
        dpkg --compare-versions "$old" lt "$ver" || die "Downgrading $p is blocked"
        logmsg "APT wants to upgrade $p from $old to $ver"
        if [[ " ${approved_upgrades[*]} " == *" $id "* ]]; then approved=1; fi
        if (( ! approved )); then
            if (( YES )); then
                pending+=("$id")
                upgrade_packages+=("$p")
            else
                apt-cache policy "$p" >&2
                ask "Type $id to approve this upgrade" ''
                [[ $REPLY == "$id" ]] || die 'Upgrade not approved'
            fi
        fi
    done <<<"$1"
    if (( ${#pending[@]} )); then
        apt-cache policy "${upgrade_packages[@]}" >&2
        printf -v flags ' --allow-upgrade %s' "${pending[@]}"
        die "Review all package sources and versions. To approve these upgrades, run sudo ./setup.sh resume$flags"
    fi
}
active_php_ppa() {
    # Look at enabled deb lines and deb822 stanzas only. Ignore unrelated PPAs.
    awk -v list="$([[ $1 == *.list ]] && echo 1 || echo 0)" '
        BEGIN { RS = list ? "\n" : ""; FS = "\n" }
        {
            disabled=0; match_uri=0; uri=0
            for (i=1; i<=NF; i++) {
                line=tolower($i)
                sub(/#.*/, "", line)
                if (line ~ /^enabled:[[:space:]]*no[[:space:]]*$/) disabled=1
                if (list) uri=(line ~ /^[[:space:]]*deb[[:space:]]/)
                else if (line ~ /^[^[:space:]]/) uri=(line ~ /^uris:/)
                if (uri && line ~ /https?:\/\/ppa\.launchpad(content)?\.net\/ondrej\/php\/ubuntu(\/|[[:space:]]|$)/) match_uri=1
            }
            if (match_uri && !disabled) found=1
        }
        END { exit !found }
    ' "$1"
}
register_repo() {
    local name=$1 uri=$2 suite=$3 component=$4 keyurl=$5 expected=$6 ext=$7
    local key=/etc/apt/keyrings/server-setup-$name.$ext src=/etc/apt/sources.list.d/server-setup-$name.sources
    local definition other sum=''
    definition=$(printf 'Types: deb\nURIs: %s\nSuites: %s\nComponents: %s\nArchitectures: %s\nSigned-By: %s' "$uri" "$suite" "$component" "$ARCH" "$key")
    for other in /etc/apt/sources.list /etc/apt/sources.list.d/*.{list,sources}; do
        [[ -f $other && $other != "$src" ]] || continue
        if [[ $name == sury && $OS == ubuntu ]] && active_php_ppa "$other"; then
            die "The frozen ondrej/php PPA is active in $other. Review the migration at https://launchpad.net/~ondrej/+archive/ubuntu/php before using packages.sury.org."
        fi
        if grep -Fq "${uri#https://}" "$other"; then die "Duplicate repository in $other"; fi
    done
    if [[ -f $key ]]; then
        [[ ! -L $key ]] || die "Unexpected symbolic link at $key"
        sum=$(digest <"$key")
        [[ $sum == "$expected" ]] || die "The $name key differs from the pinned key"
    else
        REPO_CHANGE=1
        change "Add the $name key from $keyurl"
        if applying; then
            (( REPO_OK )) || die 'Adding a repository requires --allow-repos'
            install -d -m755 /etc/apt/keyrings
            curl -fsSL --proto '=https' --proto-redir '=https' --max-time 60 "$keyurl" -o "$RUN/$name.key"
            [[ $(digest <"$RUN/$name.key") == "$expected" ]] || die "SHA-256 mismatch for the $name key. Check for key rotation with the publisher."
            install -m644 "$RUN/$name.key" "$key"
        fi
    fi
    if [[ -f $src && $(<"$src") != "$definition" ]]; then die "Changing $src requires a separate migration"; fi
    if [[ ! -e $src ]]; then
        REPO_CHANGE=1
        if applying && (( ! REPO_OK )); then die 'Review the repositories before passing --allow-repos'; fi
    fi
    stage "$src" "$definition"
}
setup_repositories() {
    local tr=${H[MYSQL_TRACK]} node=${H[NODE_LTS]}
    if [[ ${H[PHP_SOURCE]} == sury ]]; then
        register_repo sury https://packages.sury.org/php/ "$SUITE" main https://packages.sury.org/php/apt.gpg \
            b486fd5488185c4c46467960fa69c53d5085fec492cf76b9eaf3db33561c9d7c gpg
    fi
    if [[ ${H[DB]} == mysql ]]; then
        [[ $tr == innovation ]] || tr=$tr-lts
        register_repo mysql "https://repo.mysql.com/apt/$OS/" "$SUITE" "mysql-$tr" \
            https://repo.mysql.com/RPM-GPG-KEY-mysql-2025 a4bcd9f16a53cc763f87b9955dbcdced33c7aa90296b157eb6ceef0f156f4327 asc
    fi
    if [[ $node != none ]]; then
        register_repo node "https://deb.nodesource.com/node_$node.x" nodistro main \
            https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key \
            b42e0321dabdc24e892115da705cf061167eac12a317f23d329862d0aa0a271d asc
    fi
}
verify_candidate() {
    local p=$1 candidate=$2 expected=${origins[$1]-} info
    [[ -n $candidate && $candidate != '(none)' ]] || die "Package $p is unavailable for $OS/$SUITE $ARCH"
    if [[ -n $expected ]]; then
        info=$(apt-cache madison "$p")
        awk -F'|' -v v="$candidate" -v src="$expected" '{gsub(/ /,"",$2); gsub(/\/ /," ",$3); if($2==v && index($3,"https://"src)) ok=1} END{exit !ok}' <<<"$info" || die "Cannot verify $expected as the source for $p"
        case $p in
            nodejs) [[ ${candidate#*:} == "${H[NODE_LTS]}."* ]] || die 'Unexpected Node.js release';;
            mysql*) [[ ${H[MYSQL_TRACK]} == innovation || ${candidate#*:} == "${H[MYSQL_TRACK]}."* ]] || die 'Unexpected MySQL series';;
        esac
        logmsg "  $p $candidate ($expected)"
    fi
}
check_provider() {
    local p=$1 ver=$2 src=${origins[$1]-} record=$STATE/owner/package-$1
    [[ -n $src ]] || return 0
    if [[ -f $record && $(<"$record") == "$src $ver" ]]; then return 0; fi
    verify_candidate "$p" "$ver"
    if applying; then printf '%s %s\n' "$src" "$ver" >"$record"; fi
}
packages_step() {
    local p version prev mysql_settings
    if [[ -f $CURRENT/server.conf ]]; then
        prev=$(sed -n 's/^PHP_SOURCE=//p' "$CURRENT/server.conf")
        if [[ $prev != "${H[PHP_SOURCE]}" ]] && compgen -G "$CURRENT/sites/*.conf" >/dev/null; then
            die 'Switching the source of installed PHP versions requires a separate migration'
        fi
    fi
    missing=()
    for p in "${packages[@]}"; do
        if ! is_installed "$p"; then missing+=("$p"); fi
    done
    if (( ${#missing[@]} )); then change "Install packages · ${missing[*]}"; fi
    if applying && ! command -v curl >/dev/null; then install_group ca-certificates curl; fi
    setup_repositories
    if [[ ${H[DB]} == mysql ]]; then
        if applying && [[ ! -d /etc/mysql/mysql.conf.d ]]; then
            install -d -m755 /etc/mysql /etc/mysql/mysql.conf.d
        fi
        mysql_settings=$(shared_template mysql/loopback)
        stage /etc/mysql/mysql.conf.d/zz-server-setup.cnf "$mysql_settings"
    fi
    if applying; then
        if (( REPO_CHANGE || (${#missing[@]} && ! REFRESHED) )); then refresh; fi
        for p in "${missing[@]}"; do
            version=$(apt-cache policy "$p" | awk '/Candidate:/ {print $2}')
            verify_candidate "$p" "$version"
        done
        for p in "${!origins[@]}"; do
            if is_installed "$p"; then check_provider "$p" "$(dpkg-query -W -f='${Version}' "$p")"; fi
        done
        if (( REPO_CHANGE )); then confirm 'Approve these repositories and package versions?'; fi
        if [[ " ${missing[*]} " == *' apache2 '* ]]; then
            [[ ! -e /run/systemd/system/apache2.service && ! -L /run/systemd/system/apache2.service && ! -e /etc/systemd/system/apache2.service && ! -L /etc/systemd/system/apache2.service ]] || die 'Apache already has a custom configuration'
            systemctl mask --runtime apache2.service
            apache_mask=1
        fi
        if (( ${#missing[@]} )); then install_group "${missing[@]}"; fi
        if (( apache_mask )); then
            systemctl unmask --runtime apache2.service
            apache_mask=0
        fi
        commit_files
        for p in "${packages[@]}"; do is_installed "$p" || die "Package $p is not installed"; done
    fi
    if [[ $MODE != plan ]]; then
        for p in "${!origins[@]}"; do
            if is_installed "$p"; then check_provider "$p" "$(dpkg-query -W -f='${Version}' "$p")"; fi
        done
    fi
}
