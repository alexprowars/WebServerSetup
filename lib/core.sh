# shellcheck shell=bash
STATE=/var/lib/server-setup
CURRENT=$STATE/current
MODE=plan
RUN=
CHANGES=0
YES=0
REPO_OK=0
apache_mask=0
declare -a dirty_files=() affected=()
declare -A old_sum=()
say() { printf '%s\n' "$*"; }
warn() { printf '⚠ %s\n' "$*" >&2; }
die() { printf 'Error — %s\n' "$*" >&2; exit 1; }
logmsg() {
    say "$*"
    if [[ -n $RUN ]]; then printf '%s %s\n' "$(date -u +%FT%TZ)" "$*" >>"$RUN/actions.log"; fi
}
change() { ((++CHANGES)); logmsg "  + $*"; }
applying() { [[ $MODE == apply ]]; }
ask() {
    local msg=$1 def=${2-}
    [[ -t 0 ]] || die 'An interactive terminal is required'
    read -r -p "$msg [$def] > " REPLY || die 'Input interrupted'
    REPLY=${REPLY:-$def}
}
confirm() {
    (( YES )) && return 0
    ask "$1 (y/n)" n
    [[ ${REPLY,,} == y || ${REPLY,,} == yes ]] || die 'Cancelled'
}
require_root() { (( EUID == 0 )) || die 'Run this command with sudo'; }
platform() {
    [[ $OSTYPE == linux* && -r /etc/os-release ]] || die 'A Debian or Ubuntu system with systemd is required. Use validate or preview offline.'
    # shellcheck source=/dev/null
    . /etc/os-release
    OS=$ID REL=$VERSION_ID SUITE=$VERSION_CODENAME
    case "$OS$REL" in debian13|ubuntu24.04|ubuntu26.04) ;; *) die "Unsupported system $OS $REL";; esac
    ARCH=$(dpkg --print-architecture)
    [[ -d /run/systemd/system ]] || die 'systemd is not running'
    if [[ -d $STATE ]]; then require_root; fi
}
lock_state() {
    require_root
    exec 9>/run/lock/server-setup.lock
    flock -n 9 || die 'Another setup process is running'
    [[ ! -L $STATE ]] || die 'The state directory is a symbolic link'
    install -d -o root -g root -m 0700 "$STATE" "$STATE"/{runs,owner,private,sites}
}
start_run() {
    RUN=$(mktemp -d "$STATE/runs/$(date -u +%Y%m%d-%H%M%S)-XXXX")
    mkdir "$RUN/backup"
    if [[ -s $STATE/unfinished ]]; then
        local previous
        read -r previous <"$STATE/unfinished"
        [[ $previous == "$STATE/runs/"* && -d $previous/profile ]] || die 'Check the log for the unfinished run'
        [[ $COMMAND == resume ]] || die "Run $previous is unfinished. Use resume or archive-run."
    fi
    profile_write "$RUN/profile"
    printf '%s\n' "$RUN" >"$STATE/unfinished"
    logmsg "Run log in $RUN"
}
atomic_link() {
    local target=$1 link=$2 tmp
    tmp=$(mktemp -d "${link%/*}/.setup.XXXXXX")
    ln -s "$target" "$tmp/link"
    mv -Tf "$tmp/link" "$link"
    rmdir "$tmp"
}
finish_run() {
    atomic_link "$RUN/profile" "$CURRENT"
    rm -f -- "$STATE/unfinished"
    logmsg "Done. Changes: $CHANGES"
    RUN=
}
digest() { sha256sum | cut -d' ' -f1; }
record_for() { printf '%s/owner/%s' "$STATE" "$(printf '%s' "$1" | digest)"; }
# Protect unmanaged files and detect manual edits since the last run.
guard_file() {
    local f=$1 rec sum
    rec=$(record_for "$f")
    [[ ! -L $f && ( ! -e $f || -f $f ) ]] || die "Unexpected file type at $f"
    if [[ -f $f ]]; then
        [[ -s $rec ]] || die "Unmanaged configuration at $f"
        sum=$(digest <"$f")
        [[ $sum == "$(<"$rec")" ]] || die "Detected manual changes in $f. Compare it with the backup."
    fi
}
# Stage all files for a service before reloading it once.
stage() {
    local f=$1 body=$2 mode=${3:-644} rec tmp
    guard_file "$f"
    if [[ -f $f ]] && cmp -s -- "$f" <(printf '%s\n' "$body") && [[ $(stat -c '%u:%g:%a' "$f") == "0:0:$mode" ]]; then return 0; fi
    change "Update $f"
    applying || return 0
    mkdir -p "$RUN/backup${f%/*}"
    if [[ -e $f ]]; then cp -a -- "$f" "$RUN/backup$f"; fi
    rec=$(record_for "$f")
    old_sum[$f]=''
    if [[ -s $rec ]]; then old_sum[$f]=$(<"$rec"); fi
    dirty_files+=("$f")
    tmp=$(mktemp "${f%/*}/.setup.XXXXXX")
    printf '%s\n' "$body" >"$tmp"
    chmod "$mode" "$tmp"
    mv -T -- "$tmp" "$f"
}
commit_files() {
    local f rec
    for f in "${dirty_files[@]}"; do
        rec=$(record_for "$f")
        digest <"$f" >"$rec.tmp"
        mv -Tf -- "$rec.tmp" "$rec"
    done
    dirty_files=()
    affected=()
}
abort_run() {
    local rc=$? f rec service
    trap - EXIT INT TERM
    if declare -F ui_cleanup >/dev/null; then ui_cleanup; fi
    if (( rc != 0 )) && [[ -n $RUN ]]; then
        set +e
        if (( apache_mask )); then systemctl unmask --runtime apache2.service; fi
        warn "Run stopped. See the log in $RUN"
        if [[ -s $RUN/revert-php ]]; then /bin/bash "$RUN/revert-php" || warn 'Check the PHP module settings'; fi
        for f in "${dirty_files[@]}"; do
            if [[ -e $RUN/backup$f ]]; then
                cp -a -- "$RUN/backup$f" "$f"
            else
                rm -f -- "$f"
            fi
            rec=$(record_for "$f")
            if [[ -n ${old_sum[$f]-} ]]; then echo "${old_sum[$f]}" >"$rec"; else rm -f -- "$rec"; fi
            warn "Restored $f"
        done
        for service in "${affected[@]}"; do systemctl reload "$service" || warn "Check $service"; done
        printf 'exit=%s\n' "$rc" >>"$RUN/actions.log"
    fi
    exit "$rc"
}
is_installed() { [[ $(dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null || :) == installed ]]; }
ensure_service() {
    local unit=$1 op=${2:-reload}
    if ! systemctl is-enabled --quiet "$unit" 2>/dev/null; then
        change "Enable $unit at boot"
        if applying; then systemctl enable "$unit"; fi
    fi
    if ! systemctl is-active --quiet "$unit" 2>/dev/null; then
        change "Start $unit"
        if applying; then systemctl start "$unit"; fi
    elif applying && (( ${#dirty_files[@]} )); then
        affected+=("$unit")
        systemctl "$op" "$unit"
    fi
    if applying; then
        systemctl is-active --quiet "$unit"
        if [[ ${3-} != defer ]]; then commit_files; fi
    fi
}
reject_symlinks() {
    local p=$1
    while [[ $p == /* && $p != / ]]; do
        [[ ! -L $p ]] || die "Symbolic link in path $p"
        p=${p%/*}
    done
}
php_for() {
    local v=${S[$1,PHP]}
    if [[ $v == os ]]; then v=${default_php[$OS$REL]}; fi
    printf '%s' "$v"
}
load_current() {
    [[ -L $CURRENT ]] || die 'No profile has been applied yet'
    profile_read "$(readlink -f "$CURRENT")"
}
check_domain() {
    valid_domain "$1" && [[ -n ${S[$1,TEMPLATE]-} ]] || die "Site is not registered"
}
