# shellcheck shell=bash
sql() {
    "$DBCLI" --no-defaults --protocol=socket -uroot --batch --skip-column-names "$@"
}
db_tools() {
    case ${H[DB]} in
        mariadb) DBCLI=mariadb; DBDUMP=mariadb-dump; DBUNIT=mariadb;;
        mysql) DBCLI=mysql; DBDUMP=mysqldump; DBUNIT=mysql;;
        *) die 'Local database management is disabled';;
    esac
}
db_preflight() {
    case ${H[DB]} in
        mysql)
            if is_installed mariadb-server || { [[ -d /var/lib/mysql/mysql ]] && ! is_installed mysql-community-server; }; then die 'Refusing to replace the existing database server'; fi
            if is_installed mysql-community-server; then
                [[ -s $STATE/mysql.track ]] || die 'MySQL is installed but its channel was not recorded. Check APT sources and the MySQL installation.'
                local recorded
                recorded=$(<"$STATE/mysql.track")
                validate_pair MYSQL_TRACK "$recorded" || die 'Cannot read the saved MySQL channel'
                [[ $recorded == "${H[MYSQL_TRACK]}" ]] || die "MySQL uses $recorded. You selected ${H[MYSQL_TRACK]}. Keep MYSQL_TRACK=$recorded or migrate separately."
            fi;;
        mariadb)
            if is_installed mysql-server || is_installed mysql-community-server || { [[ -d /var/lib/mysql/mysql ]] && ! is_installed mariadb-server; }; then die 'Cannot switch database engines while existing data is present'; fi;;
    esac
}
db_select() {
    db_tools
    check_domain "$1"
    db=${S[$1,DATABASE]}
    [[ $db != none ]] && valid_db "$db" || die 'No managed database selected'
    account=ss$db
    secret=$STATE/private/$db.cnf
}
new_client_file() {
    local file=$1 login=$2 password
    password=$(openssl rand -hex 24)
    printf '[client]\nuser=%s\npassword=%s\nhost=localhost\nprotocol=socket\n' "$login" "$password" >"$file.tmp"
    chmod 600 "$file.tmp"
    mv -T -- "$file.tmp" "$file"
}
password_of() {
    local pw
    pw=$(sed -n 's/^password=//p' "$1")
    [[ $pw =~ ^[0-9a-f]{48}$ ]] || die 'Invalid credentials file'
    printf '%s' "$pw"
}
check_db_connection() {
    "$DBCLI" --defaults-file="$secret" -N -B "$db" -e 'SELECT 1' | grep -Fxq 1 || die "Could not connect to $db as $account"
}
db_collation() {
    if [[ ${H[DB]} == mysql && ${S[$1,DB_COLLATION]} == auto ]]; then
        printf 'utf8mb4_0900_ai_ci'
    else
        printf 'utf8mb4_unicode_ci'
    fi
}
db_step() {
    local d db account secret exists user_exists pw collation version current_collation
    [[ ${H[DB]} =~ ^(mysql|mariadb)$ ]] || return 0
    db_tools
    ensure_service "$DBUNIT"
    if [[ $MODE != plan ]]; then
        version=$(sql -e 'SELECT VERSION(), @@version_comment') || die "Administrator access through the local $DBUNIT socket is required"
        say "  ✓ Database $version"
        if [[ $DBUNIT == mysql ]]; then
            [[ $version == *MySQL* ]] || die 'Expected Oracle MySQL'
            [[ ${H[MYSQL_TRACK]} == innovation || $version == "${H[MYSQL_TRACK]}."* ]] || die 'The installed version does not match the selected LTS series'
        else
            [[ $version == *MariaDB* ]] || die 'Expected MariaDB'
        fi
        if ss -H -ltn | awk '$4 ~ /:(3306|33060)$/ && $4 !~ /^(127\.|\[::1\])/ {bad=1} END{exit !bad}'; then die 'The database is listening on an external address. Check the bind settings.'; fi
    fi
    for d in "${domains[@]}"; do
        [[ ${S[$d,DATABASE]} != none ]] || continue
        db_select "$d"
        collation=$(db_collation "$d")
        exists=0 user_exists=0
        if systemctl is-active --quiet "$DBUNIT"; then
            exists=$(sql -e "SELECT COUNT(*) FROM information_schema.schemata WHERE schema_name='$db'")
            user_exists=$(sql -e "SELECT COUNT(*) FROM mysql.user WHERE user='$account' AND host='localhost'")
            if [[ $exists == 1 && ${S[$d,DB_COLLATION]} != auto ]]; then
                current_collation=$(sql -e "SELECT default_collation_name FROM information_schema.schemata WHERE schema_name='$db'")
                [[ $current_collation == "$collation" ]] || die "Database $db already uses $current_collation. Review the migration separately."
            fi
        fi
        if [[ ! -f $secret && ( $exists != 0 || $user_exists != 0 ) ]]; then die "An unmanaged database or account already exists for $db"; fi
        if [[ -f $secret && ( ! -s $STATE/sites/$d.db || $(<"$STATE/sites/$d.db") != "$db" ) ]]; then die "Cannot verify ownership of database $db"; fi
        if [[ -s $STATE/sites/$d.db && $(<"$STATE/sites/$d.db") != "$db" ]]; then die 'Migrate the data first'; fi
        if [[ ! -e $secret || $exists == 0 || $user_exists == 0 || ! -e $STATE/sites/$d.granted ]]; then
            change "Set up $db and $account@localhost for $d (new database collation $collation)"
            applying || continue
            echo "$db" >"$STATE/sites/$d.db"
            [[ -f $secret ]] || new_client_file "$secret" "$account"
            if [[ $exists == 0 ]]; then
                sql -e "CREATE DATABASE $db CHARACTER SET utf8mb4 COLLATE $collation"
            fi
            if [[ $user_exists == 0 ]]; then
                pw=$(password_of "$secret")
                sql <<<"CREATE USER '$account'@'localhost' IDENTIFIED BY '$pw'"
                unset pw
            fi
            sql -e "GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, DROP, INDEX, REFERENCES, CREATE TEMPORARY TABLES, LOCK TABLES, SHOW VIEW, CREATE VIEW, TRIGGER ON $db.* TO '$account'@'localhost'"
            check_db_connection
            touch "$STATE/sites/$d.granted"
        elif [[ $MODE != plan ]]; then check_db_connection; fi
    done
}

db_dump() {
    local outfile=$1 tmp parent
    [[ $outfile == /*.sql.gz && $outfile != /var/www/* && ! -e $outfile && ! -L $outfile && ! -e $outfile.sha256 && ! -L $outfile.sha256 ]] || die 'Choose a new absolute path outside the web root ending in .sql.gz'
    reject_symlinks "${outfile%/*}"
    parent=$(realpath -e -- "${outfile%/*}/")
    [[ $parent == "${outfile%/*}" && $(stat -c '%u' "$parent") == 0 && -z $(find "$parent" -maxdepth 0 -perm /022 -print) ]] || die 'Use a direct path in a root-owned directory with no group or public write access'
    tmp=$(mktemp "$outfile.XXXXXX")
    local -a opts=(--no-defaults --protocol=socket -uroot --single-transaction --quick --hex-blob --routines --events --triggers)
    if [[ $DBUNIT == mysql ]]; then opts+=(--set-gtid-purged=OFF --no-tablespaces); fi
    if "$DBDUMP" "${opts[@]}" "$db" | gzip -c >"$tmp" && gzip -t "$tmp"; then
        ln -- "$tmp" "$outfile"
        rm -f -- "$tmp"
        (set -C; sha256sum -- "$outfile" >"$outfile.sha256")
        say "Saved $outfile"
    else
        rm -f -- "$tmp"
        die 'Database dump failed'
    fi
}
db_import() {
    local src=$1 target=$2 count pw temp login
    [[ -f $src && ! -L $src && $src == /*.sql.gz && -f $src.sha256 ]] || die 'A local .sql.gz file and its .sha256 sidecar are required'
    valid_db "$target" && [[ $target != none ]] || die 'Check the new database name'
    [[ $(digest <"$src") == "$(cut -c1-64 <"$src.sha256")" ]] || die 'Checksum mismatch'
    gzip -t "$src"
    login=im$target
    count=$(sql -e "SELECT (SELECT COUNT(*) FROM information_schema.schemata WHERE schema_name='$target')+(SELECT COUNT(*) FROM mysql.user WHERE user='$login')")
    [[ $count == 0 ]] || die 'Import requires a new database'
    ask "If you trust $src, type $target to import it" ''
    [[ $REPLY == "$target" ]] || die 'Cancelled'
    temp=$STATE/private/import-$target.cnf
    [[ ! -e $temp ]] || die 'A previous import has not finished'
    new_client_file "$temp" "$login"
    pw=$(password_of "$temp")
    sql -e "CREATE DATABASE $target CHARACTER SET utf8mb4"
    sql <<<"CREATE USER '$login'@'localhost' IDENTIFIED BY '$pw'"
    unset pw
    sql -e "GRANT ALL ON $target.* TO '$login'@'localhost'"
    local ok=0
    if gzip -dc "$src" | "$DBCLI" --defaults-file="$temp" --binary-mode --local-infile=0 "$target"; then ok=1; fi
    sql -e "DROP USER '$login'@'localhost'"
    rm -f -- "$temp"
    (( ok )) || die "Partial import into $target. The source database was left intact."
    sql -e "SELECT COUNT(*) AS tables_in_copy FROM information_schema.tables WHERE table_schema='$target'"
    say "Restored into $target. The application still uses $db."
}
show_grants() {
    # MariaDB may append the password hash to GRANT USAGE.
    sql -e "SHOW GRANTS FOR '$1'@'localhost'" | sed -E 's/ IDENTIFIED .*$//'
}
db_manage() {
    local verb=${1-} domain=${2-} db account secret file login rights pw
    db_select "$domain"
    case $verb in
        grants) show_grants "$account";;
        dump) db_dump "${3-}";;
        import) db_import "${3-}" "${4-}";;
        add-user|revoke)
            valid_db "${3-}" || die 'Use a username with lowercase letters and digits'
            login=op$3 file=$STATE/private/$db-$login.cnf
            if [[ $verb == add-user ]]; then
                case ${4-} in
                  read) rights='SELECT, SHOW VIEW';;
                  write) rights='SELECT, INSERT, UPDATE, DELETE, SHOW VIEW';;
                  migrate) rights='SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, DROP, INDEX, REFERENCES';;
                  *) die 'Choose read, write or migrate';;
                esac
                [[ ! -e $file && $(sql -e "SELECT COUNT(*) FROM mysql.user WHERE user='$login'") == 0 ]] || die 'Username already taken'
                confirm "Create $login@localhost on $db with privileges $rights?"
                new_client_file "$file" "$login"
                pw=$(password_of "$file")
                sql <<<"CREATE USER '$login'@'localhost' IDENTIFIED BY '$pw'"
                unset pw
                sql -e "GRANT $rights ON $db.* TO '$login'@'localhost'"
                say "Connection settings saved to $file"
            else
                [[ -f $file ]] || die 'This account is not managed by Server Setup'
                confirm "Revoke privileges for $login on $db?"
                sql -e "REVOKE ALL PRIVILEGES ON $db.* FROM '$login'@'localhost'"
            fi
            show_grants "$login";;
        *) die 'Available database commands are grants, dump, import, add-user and revoke';;
    esac
}
