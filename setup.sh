#!/bin/bash
# server-setup · Debian 13 / Ubuntu LTS
set +x
set -Eeuo pipefail
if (( BASH_VERSINFO[0] < 5 )); then echo 'Bash 5 or later is required' >&2; exit 2; fi
shopt -s inherit_errexit
umask 077
export LC_ALL=C
unset CDPATH
DIR=$(cd -P -- "$(dirname -- "$0")" && pwd)
# shellcheck source=lib/core.sh
source "$DIR/lib/core.sh"
# shellcheck source=lib/profile.sh
source "$DIR/lib/profile.sh"
# shellcheck source=lib/templates.sh
source "$DIR/lib/templates.sh"
# shellcheck source=lib/presets.sh
source "$DIR/lib/presets.sh"
# shellcheck source=lib/wizard.sh
source "$DIR/lib/wizard.sh"
# shellcheck source=modules/packages.sh
source "$DIR/modules/packages.sh"
# shellcheck source=modules/host.sh
source "$DIR/modules/host.sh"
# shellcheck source=modules/database.sh
source "$DIR/modules/database.sh"
# shellcheck source=modules/sites.sh
source "$DIR/modules/sites.sh"
# shellcheck source=modules/php.sh
source "$DIR/modules/php.sh"
# shellcheck source=modules/operations.sh
source "$DIR/modules/operations.sh"
# shellcheck source=modules/doctor.sh
source "$DIR/modules/doctor.sh"
# shellcheck source=lib/terminal.sh
source "$DIR/lib/terminal.sh"
# shellcheck source=lib/panel.sh
source "$DIR/lib/panel.sh"
# shellcheck source=lib/forms.sh
source "$DIR/lib/forms.sh"
# shellcheck source=lib/actions.sh
source "$DIR/lib/actions.sh"
trap abort_run EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

usage() {
    cat <<'HELP'
Server Setup · Debian 13 and Ubuntu 24.04/26.04 LTS
  sudo ./setup.sh                          Open the dashboard
  sudo ./setup.sh --plain                  Open the numbered menu
  sudo ./setup.sh menu --truecolor         Use RGB colors in a compatible terminal
  ./setup.sh validate --profile DIR        Validate a profile offline
  ./setup.sh preview --profile DIR         Render templates offline
  sudo ./setup.sh plan --profile DIR       Compare the profile with this server
  sudo ./setup.sh apply --profile DIR      Review and apply changes
  sudo ./setup.sh check [--profile DIR]    Check the server. Exit 3 on drift
  sudo ./setup.sh doctor                   Run read-only health checks
  ./setup.sh preset list                   List application presets
  ./setup.sh template list                 List files in templates/sites
  ./setup.sh template check                Verify the local template catalog
  ./setup.sh template preview ID           Render a sample active site offline
  ./setup.sh preset create NAME DOMAIN --output NEW [--profile BASE]
  ./setup.sh preset save DOMAIN --profile DIR --output NEW.conf
  sudo ./setup.sh preset save DOMAIN --output NEW.conf
  sudo ./setup.sh site add [NAME]          Use a preset or a preset file
  sudo ./setup.sh resume                   Recalculate an interrupted run
  sudo ./setup.sh export --output NEW      Save the last applied profile
  sudo ./setup.sh export --portable --output NEW  Export with all sites paused
  sudo ./setup.sh site list|edit|pause|enable [DOMAIN]
  sudo ./setup.sh php list DOMAIN
  sudo ./setup.sh php add|remove DOMAIN EXT  Edit a site extension requirement
  sudo ./setup.sh php enable|disable X.Y EXT [cli|fpm|both]
  sudo ./setup.sh db grants DOMAIN
  sudo ./setup.sh db dump DOMAIN /root/data.sql.gz
  sudo ./setup.sh db import DOMAIN /root/data.sql.gz NEWDB
  sudo ./setup.sh db add-user DOMAIN NAME read|write|migrate
  sudo ./setup.sh db revoke DOMAIN NAME
  sudo ./setup.sh tls DOMAIN EMAIL         Request a certificate interactively
  sudo ./setup.sh firewall                 Enable UFW with timed rollback
  sudo ./setup.sh ssh-keys                 Require SSH public key authentication
  sudo ./setup.sh mail                     Configure a Postfix relay
  sudo ./setup.sh worker DOMAIN            Manage Supervisor workers
  sudo ./setup.sh archive-run              Clear the failure marker and keep logs
  --allow-repos    Allow the selected third-party repositories
  --allow-upgrade NAME=VERSION    Approve a specific APT upgrade
  --yes            Confirm standard apply prompts
  --dry-run        Show the plan without applying it
  --os debian13|ubuntu24.04|ubuntu26.04    For preview only
HELP
}
load_unfinished() {
    [[ -s $STATE/unfinished ]] || die 'There is no run to resume'
    local dir
    read -r dir < "$STATE/unfinished"
    [[ $dir == "$STATE/runs/"* ]] || die 'Check the saved state path'
    profile_read "$dir/profile"
}
preview_profile() {
    case $target in
        debian13) OS=debian REL=13 SUITE=trixie;;
        ubuntu24.04) OS=ubuntu REL=24.04 SUITE=noble;;
        ubuntu26.04) OS=ubuntu REL=26.04 SUITE=resolute;;
        *) die 'Unknown platform';;
    esac
    ARCH=amd64 OFFLINE=1
    STATE=/dev/null
    collect_packages
    say "Preview for $OS $REL · packages pending APT verification · ${packages[*]}"
    if [[ ${H[PHP_SOURCE]} == sury ]]; then say "PHP source · https://packages.sury.org/php/ $SUITE/main"; fi
    if [[ ${H[DB]} == mysql ]]; then say "MySQL source · https://${origins[mysql-community-server]}"; fi
    list_sites
    if [[ ${H[DB]} == mysql ]]; then shared_template mysql/loopback; fi
    if needs_ws_map; then shared_template partials/websocket-map; fi
    local d
    for d in "${domains[@]}"; do
        site_context "$d"
        if [[ ${S[$d,DATABASE]} != none ]]; then say "New database ${S[$d,DATABASE]} · utf8mb4 · $(db_collation "$d")"; fi
        if uses_php "$type"; then render fpm; fi
        nginx_config
        if [[ ${SITE_ENGINE[$type]} == apache ]]; then render apache; fi
    done
}
template_preview() {
    require_template "$1"
    defaults
    preset_load "$1"
    V[STATUS]=active V[USER]=webpreview
    add_site preview.test
    validate_profile
    preview_profile
    # Also exercise the TLS wrapper offline without requesting a certificate.
    local d u v type base root socket names alias_line children ISSUING=preview.test
    site_context preview.test
    nginx_config >/dev/null
}
reconcile() {
    MODE=$1 CHANGES=0 REPO_CHANGE=0
    logmsg "[$MODE] $OS $REL / $ARCH · PHP ${H[PHP_SOURCE]} · DB ${H[DB]} · Node ${H[NODE_LTS]}"
    list_sites
    collect_packages
    check_host
    db_preflight
    preflight_sites
    if applying; then
        if [[ " ${packages[*]} " == *' apache2 '* ]] && ! is_installed apache2; then touch "$STATE/apache.new"; fi
        if [[ ${H[DB]} == mysql && ! -f $STATE/mysql.track ]]; then echo "${H[MYSQL_TRACK]}" >"$STATE/mysql.track"; fi
    fi
    packages_step
    host_step
    db_step
    site_steps
    logmsg "Changes: $CHANGES"
}
COMMAND=${1:-menu}
if (( $# )); then shift; fi
case $COMMAND in
    --plain) COMMAND=plain;;
    --truecolor) COMMAND=menu; UI_TRUECOLOR=1;;
esac
profile='' output='' target=debian13 dry=0 portable=0
args=()
while (( $# )); do
    case $1 in
      --truecolor) UI_TRUECOLOR=1; shift;;
      --allow-upgrade)
        [[ ${2-} =~ ^[a-z0-9][a-z0-9.+:-]*=[a-zA-Z0-9.+:~-]+$ ]] || die 'Specify NAME=VERSION'
        approved_upgrades+=("$2"); shift 2;;
      --profile|--output|--os)
        (( $# > 1 )) || die "Missing value for $1"
        case $1 in --profile) profile=$2;; --output) output=$2;; --os) target=$2;; esac; shift 2;;
      --yes) YES=1; shift;;
      --portable) portable=1; shift;;
      --allow-repos) REPO_OK=1; shift;;
      --dry-run) dry=1; shift;;
      -*) die "Unknown option $1";;
      *) args+=("$1"); shift;;
    esac
done
set -- "${args[@]}"
if (( portable )) && [[ $COMMAND != export ]]; then die '--portable is only valid with export'; fi
if (( dry )) && [[ $COMMAND != apply && $COMMAND != plan ]]; then die 'Use --dry-run with apply or plan'; fi
case $COMMAND in
    --help|-h|help) usage; exit 0;;
    --version) say 'server-setup 0.5.2'; exit 0;;
esac
template_index
case $COMMAND in
    template)
        case ${1-} in
            list) preset_list templates;;
            preview)
                [[ $# == 2 ]] || die 'Use template preview ID'
                template_preview "$2";;
            check)
                shared_template mysql/loopback >/dev/null
                for id in "${SITE_IDS[@]}"; do
                    template_preview "$id" >/dev/null
                    say "  ✓ $id · ${SITE_ENGINE[$id]}"
                done
                (( TEMPLATE_ERRORS == 0 )) || die "$TEMPLATE_ERRORS template catalog error(s)"
                say "Verified ${#SITE_IDS[@]} templates offline. Run nginx -t on the target before reload.";;
            *) die 'Use template list, check or preview ID';;
        esac
        exit 0;;
    preset)
        if [[ ${1-} != save || -n $profile ]]; then preset_command "$@"; exit 0; fi;;
    validate|preview)
        profile_read "$profile"
        if [[ $COMMAND == preview ]]; then preview_profile; fi
        say "Valid profile. Sites: ${#domains[@]}"; exit 0;;
esac
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
platform
if (( dry )); then COMMAND=plan; fi
case $COMMAND in
    doctor)
        [[ $# == 0 && -z $profile && -z $output ]] || die 'Use doctor without arguments to inspect this host'
        require_root; doctor; exit 0;;
    preset) require_root; load_current; preset_command "$@"; exit 0;;
    menu|plain)
        require_root
        if [[ $COMMAND == menu && -t 0 && -t 1 && -n ${TERM-} && $TERM != dumb && $TERM != unknown ]]; then
            ui_main; exit 0
        fi
        wizard;;
    export) require_root; load_current; [[ -n $output ]] || die 'Specify --output'
        if (( portable )); then portable_profile; fi
        profile_write "$output"; exit 0;;
    plan|check|apply)
        if [[ -n $profile ]]; then profile_read "$profile"; else load_current; fi;;
    resume) require_root; load_unfinished;;
    archive-run)
        lock_state
        [[ -f $STATE/unfinished ]] || die 'No interrupted run'
        ask 'Review the log first. Clear the marker and keep changes on disk? Type yes to confirm' no
        [[ $REPLY == yes ]] || die 'Cancelled'
        mv "$STATE/unfinished" "$STATE/archived-$(date +%s)"; exit 0;;
    site)
        load_current
        case ${1-} in
            list) list_sites; exit 0;;
            add) wizard_site '' "${2-}";;
            edit) check_domain "${2-}"; wizard_site "$2";;
            pause|enable) check_domain "${2-}"; S[$2,STATUS]=maintenance; if [[ $1 == enable ]]; then S[$2,STATUS]=active; fi;;
            *) die 'Use site list, add, edit, pause or enable';;
        esac
        COMMAND=apply;;
    php)
        require_root; load_current
        case ${1-} in
            list) php_requirement "$@"; exit 0;;
            add|remove) php_requirement "$@"; COMMAND=apply;;
            enable|disable) lock_state; php_toggle "$@"; exit 0;;
            *) die 'Available PHP commands are list, add, remove, enable and disable';;
        esac;;
    db) lock_state; load_current; db_manage "$@"; exit 0;;
    tls|firewall|ssh-keys|worker|mail) lock_state; load_current; operations "$COMMAND" "$@"; exit 0;;
    *) usage; exit 2;;
esac
validate_profile
case $COMMAND in
    plan) reconcile plan;;
    check) reconcile check; (( ! CHANGES )) || exit 3;;
    apply|resume)
        require_root
        lock_state
        reconcile plan
        if (( REPO_CHANGE && ! REPO_OK )); then
            (( ! YES )) || die 'Use --allow-repos to add third-party repositories'
            confirm 'Enable the external repositories listed in the profile?'; REPO_OK=1
        fi
        confirm 'Apply this profile?'
        start_run
        reconcile apply
        finish_run;;
esac
