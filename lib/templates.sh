# shellcheck shell=bash
# Only local, administrator-controlled templates supply web server directives.
# The profile selects a catalog ID. It cannot supply a path or inline code.
declare -A SITE_ENGINE=() SITE_LABEL=() SITE_BODY=() SITE_PORT=() SITE_ORDER=()
declare -A SITE_EXT=() SITE_REQUIRED=() SITE_APACHE=() SITE_ERRORS=()
declare -a SITE_IDS=()
TEMPLATE_ERRORS=0
template_id() {
    [[ $1 =~ ^[a-z][a-z0-9_-]{0,47}$ && $1 != custom ]]
}
template_read() {
    local file=$1
    [[ -f $file && -r $file && ! -L $file && ! -L ${file%/*} && ! -L $DIR/templates ]] || return 1
    # Reading up to NUL also rejects binary or oversized input without executing it.
    if IFS= read -r -d '' -n 65537 TEMPLATE_TEXT <"$file"; then return 1; fi
    TEMPLATE_TEXT=${TEMPLATE_TEXT//$'\r\n'/$'\n'}
    TEMPLATE_TEXT=${TEMPLATE_TEXT%$'\n'}
    [[ -n $TEMPLATE_TEXT && $TEMPLATE_TEXT != *$'\r'* ]]
}
shared_template() {
    local TEMPLATE_TEXT
    template_read "$DIR/templates/$1.tpl" || die "Missing or invalid templates/$1.tpl"
    if [[ $TEMPLATE_TEXT =~ @[A-Z][A-Z_0-9]*@ ]]; then die "Unresolved placeholder in templates/$1.tpl"; fi
    printf '%s\n' "$TEMPLATE_TEXT"
}
template_tokens() {
    local rest=$1 engine=$2 token
    while [[ $rest =~ @[A-Z][A-Z_0-9]*@ ]]; do
        token=${BASH_REMATCH[0]}
        problem="Unsupported placeholder $token for $engine"
        case $token in
            @DOMAIN@|@BASE@|@USER@|@NAMES@) ;;
            @ROOT@) [[ $engine != proxy ]] || return 1;;
            @SOCKET@) [[ $engine != proxy && $engine != static ]] || return 1;;
            @FRONT@|@INDEX@|@ASSETS@) [[ $engine == php || $engine == php-app ]] || return 1;;
            @BITRIX_FPM@) [[ $engine == php ]] || return 1;;
            @BITRIX@) [[ $engine == php || $engine == apache ]] || return 1;;
            @PORT@|@PROXY@|@WEBSOCKET@) [[ $engine =~ ^(proxy|php|php-app)$ ]] || return 1;;
            @PROXY_HEADERS@) [[ $engine =~ ^(proxy|php|php-app|apache)$ ]] || return 1;;
            @SERVER_ALIAS@) [[ $engine == companion ]] || return 1;;
            *) return 1;;
        esac
        rest=${rest#*"$token"}
    done
}
template_register() {
    local file=$1 id=$2 key value line body='' header=1 engine ext required port name order item
    local -A meta=()
    local -a required_list=()
    problem='Expected a readable, non-empty regular text file up to 64 KiB with no symlinks'
    template_read "$file" || return 1
    while IFS= read -r line; do
        if (( header )) && [[ $line =~ ^#[[:space:]]*([A-Z][A-Z0-9_]*)=(.*)$ ]]; then
            key=${BASH_REMATCH[1]} value=${BASH_REMATCH[2]}
            problem="Invalid or duplicate template field $key"
            [[ -n $value && ! -v 'meta[$key]' ]] || return 1
            case $key in
                NAME) [[ $value != *'|'* && ! $value =~ [[:cntrl:]] && ${#value} -le 64 ]] || return 1;;
                ENGINE) [[ $value =~ ^(php|php-app|apache|static|proxy)$ ]] || return 1;;
                EXTENSIONS|REQUIRED) validate_pair EXTENSIONS "$value" || return 1;;
                PORT) number_between "$value" 1024 65535 && [[ $value != 8080 ]] || return 1;;
                ORDER) number_between "$value" 0 999 || return 1;;
                *) return 1;;
            esac
            meta[$key]=$value
            continue
        fi
        if (( header )) && [[ -z $line || $line == '#'* ]]; then continue; fi
        header=0
        body+="${body:+$'\n'}$line"
    done <<<"$TEMPLATE_TEXT"
    problem='The site template has no Nginx directives'
    [[ $body =~ [^[:space:]] ]] || return 1
    engine=${meta[ENGINE]:-php} name=${meta[NAME]:-$id} order=${meta[ORDER]:-500}
    required=${meta[REQUIRED]:-none} port=${meta[PORT]:-none}
    if [[ $engine == static || $engine == proxy ]]; then
        ext=${meta[EXTENSIONS]:-none}
        problem='Static and proxy templates cannot require PHP extensions'
        [[ $ext == none && $required == none ]] || return 1
    else
        ext=${meta[EXTENSIONS]:-curl,gd,mbstring,mysql,xml,zip}
        if [[ $required != none ]]; then
            IFS=, read -ra required_list <<<"$required"
            for item in "${required_list[@]}"; do
                problem="Required extension $item is missing from EXTENSIONS"
                [[ ,$ext, == *",$item,"* ]] || return 1
            done
        fi
    fi
    if [[ $body == *@PROXY@* || $body == *@PORT@* || $body == *@WEBSOCKET@* ]]; then
        problem='An HTTP upstream requires PORT'
        [[ $port != none ]] || return 1
    else
        problem='Expected @PROXY@, @WEBSOCKET@ or @PORT@ for an HTTP upstream'
        [[ $port == none && $engine != proxy ]] || return 1
    fi
    template_tokens "$body" "$engine" || return 1
    if [[ $engine == apache ]]; then
        problem="Missing or invalid Apache companion templates/apache/$id.tpl"
        template_read "$DIR/templates/apache/$id.tpl" || return 1
        template_tokens "$TEMPLATE_TEXT" companion || return 1
        SITE_APACHE[$id]=$TEMPLATE_TEXT
    fi
    SITE_ENGINE[$id]=$engine SITE_LABEL[$id]=$name SITE_BODY[$id]=$body
    SITE_EXT[$id]=$ext SITE_PORT[$id]=$port SITE_ORDER[$id]=$order SITE_REQUIRED[$id]=$required
}
template_index() {
    local file id problem entry i
    for file in "$DIR"/templates/sites/*.tpl; do
        [[ -e $file || -L $file ]] || continue
        id=${file##*/}; id=${id%.tpl}
        if ! template_id "$id"; then
            warn "Invalid site template filename $(printf '%q' "${file##*/}")"
            ((++TEMPLATE_ERRORS))
            continue
        fi
        if ! template_register "$file" "$id"; then
            SITE_ERRORS[$id]=$problem
            warn "Skipping templates/sites/$id.tpl · $problem"
            ((++TEMPLATE_ERRORS))
            continue
        fi
        # Keep equal priorities in filename order, including copied templates.
        i=${#SITE_IDS[@]}
        while (( i > 0 )); do
            entry=${SITE_IDS[i-1]}
            (( SITE_ORDER[$entry] > SITE_ORDER[$id] )) || break
            SITE_IDS[i]=$entry
            i=$((i-1))
        done
        SITE_IDS[i]=$id
    done
    if (( ! ${#SITE_IDS[@]} )); then warn 'No usable templates in templates/sites/'; ((++TEMPLATE_ERRORS)); fi
}
known_template() {
    template_id "$1" && [[ -n ${SITE_ENGINE[$1]-} ]]
}
require_template() {
    template_id "$1" || die 'Invalid template ID. Use a lowercase filename without the .tpl extension.'
    known_template "$1" || die "Cannot use templates/sites/$1.tpl · ${SITE_ERRORS[$1]-file missing}"
}
uses_php() {
    [[ ${SITE_ENGINE[$1]} != static && ${SITE_ENGINE[$1]} != proxy ]]
}
uses_upstream() {
    [[ ${SITE_PORT[$1]} != none ]]
}
needs_ws_map() {
    local name
    for name in "${domains[@]}"; do
        if [[ ${S[$name,STATUS]} == active && ${SITE_BODY[${S[$name,TEMPLATE]}]} == *@WEBSOCKET@* ]]; then return 0; fi
    done
    return 1
}
