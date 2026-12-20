<VirtualHost 127.0.0.1:8080>
    ServerName @DOMAIN@
    @SERVER_ALIAS@
    DocumentRoot "@ROOT@"
    RemoteIPHeader X-Forwarded-For
    RemoteIPTrustedProxy 127.0.0.1
    SetEnvIf X-Forwarded-Proto https HTTPS=on
    DirectoryIndex index.php index.html
    ErrorLog /var/log/apache2/ss-@DOMAIN@.error.log
    CustomLog /var/log/apache2/ss-@DOMAIN@.access.log combined
    <Directory "@ROOT@">
        Options -Indexes +SymLinksIfOwnerMatch
        AllowOverride None
        AllowOverrideList RewriteEngine RewriteCond RewriteRule RewriteBase ErrorDocument DirectoryIndex
        Require all granted
    </Directory>
    <FilesMatch "\.php$">
        SetHandler "proxy:unix:@SOCKET@|fcgi://localhost"
    </FilesMatch>
    <LocationMatch "(?i)(/\.|^/(bitrix/(blocks|tmp|modules|php_interface|backup|updates|cache|local_cache|stack_cache|managed_cache)|local/(modules|php_interface|cron|logs|lang|pages)|upload/(1c_[^/]*|support/not_image)|vendor|node_modules)(/|$)|^/(upload|uploads|storage)/.*\.(php[0-9]*|pht(ml)?|phar|f?cgi|pl|py|sh|rb|shtml|aspx?)([./]|$)|\.(bak|ini|sql|log|old|dist|swp|sh|inc|phar|phtml|php[0-9]+)(/|$))">
        Require all denied
    </LocationMatch>
    <LocationMatch "(?i)^/(bitrix/(footer|header|license_key|after_connect|dbconn)|(bitrix|local)/components/.+/(class|component))\.php([./]|$)">
        Require all denied
    </LocationMatch>
</VirtualHost>
