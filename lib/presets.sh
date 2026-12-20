# shellcheck shell=bash
# The catalog is shared by the wizard, CLI and saved presets.
preset_entries() {
    local id hint
    for id in "${SITE_IDS[@]}"; do
        case ${SITE_ENGINE[$id]} in
            php-app) hint=app/public;;
            apache) hint='local Apache + FPM';;
            static) hint=index.html;;
            proxy) hint="HTTP on port ${SITE_PORT[$id]}";;
            *) hint=public_html;;
        esac
        if uses_php "$id" && uses_upstream "$id"; then hint+=" + HTTP ${SITE_PORT[$id]}"; fi
        printf '%s|%s|%s\n' "$id" "${SITE_LABEL[$id]}" "$hint"
    done
}
preset_list() {
    local id label hint
    while IFS='|' read -r id label hint; do
        printf '  %-16s %-19s %s\n' "$id" "$label" "$hint"
    done < <(preset_entries)
    if [[ ${1-} != templates ]]; then say '  Custom           Use a path to a saved .conf file'; fi
}
preset_load() {
    local input=$1
    site_defaults
    if [[ $input == *.conf ]]; then
        read_pairs "$input" V preset
        PRESET_LABEL='Custom preset'
        return
    fi
    require_template "$input"
    PRESET_LABEL=${SITE_LABEL[$input]}
    V[TEMPLATE]=$input V[EXTENSIONS]=${SITE_EXT[$input]} V[UPSTREAM_PORT]=${SITE_PORT[$input]}
}
preset_seed_user() {
    local seed=${1%%.*} name n=1 d taken
    seed=${seed//-/}
    name=web${seed:0:15}
    while :; do
        taken=0
        for d in "${domains[@]}"; do
            if [[ ${S[$d,USER]} == "$name" ]]; then taken=1; break; fi
        done
        (( taken )) || break
        ((++n)); name=web${seed:0:15}$n
    done
    V[USER]=$name
}
site_runtime() {
    local name=$1
    case ${SITE_ENGINE[${S[$name,TEMPLATE]}]} in
        static) printf 'Static HTML';;
        proxy) printf 'HTTP 127.0.0.1:%s' "${S[$name,UPSTREAM_PORT]}";;
        *) printf 'PHP %s' "$(php_for "$name")"
           if uses_upstream "${S[$name,TEMPLATE]}"; then printf ' + HTTP :%s' "${S[$name,UPSTREAM_PORT]}"; fi;;
    esac
}
preset_save() {
    local name=$1 path=$2 k
    check_domain "$name"
    [[ $path == *.conf && ! -e $path && ! -L $path ]] || die 'Choose a new .conf file for the preset'
    (
        set -C
        {
            printf 'TEMPLATE=%s\n' "${S[$name,TEMPLATE]}"
            if uses_php "${S[$name,TEMPLATE]}"; then
                for k in PHP EXTENSIONS PHP_LIMITS; do printf '%s=%s\n' "$k" "${S[$name,$k]}"; done
            fi
            if uses_upstream "${S[$name,TEMPLATE]}"; then
                printf 'UPSTREAM_PORT=%s\n' "${S[$name,UPSTREAM_PORT]}"
            fi
        } >"$path"
    )
    say "Preset saved to $path"
}
preset_command() {
    case ${1-} in
        list) preset_list;;
        create)
            [[ $# == 3 && -n $output ]] || die 'Use preset create NAME DOMAIN --output NEW [--profile BASE]'
            valid_domain "$3" || die 'Enter a lowercase domain name'
            if [[ -n $profile ]]; then profile_read "$profile"; else defaults; fi
            preset_load "$2"
            preset_seed_user "$3"
            add_site "$3"
            validate_profile
            profile_write "$output"
            say "$PRESET_LABEL · $3 · maintenance · profile saved to $output";;
        save)
            [[ $# == 2 && -n $output ]] || die 'Use preset save DOMAIN --output NEW.conf [--profile DIR]'
            if [[ -n $profile ]]; then profile_read "$profile"; fi
            preset_save "$2" "$output";;
        *) die 'Use preset list, create or save';;
    esac
}
