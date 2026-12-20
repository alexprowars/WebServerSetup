# NAME=WordPress
# ENGINE=php
# ORDER=40
# EXTENSIONS=curl,gd,intl,mbstring,mysql,opcache,xml,zip
# REQUIRED=mysql

location / { try_files $uri $uri/ /index.php?$query_string; }
location ~* ^/(?:wp-config\.php|wp-content/(?:uploads|cache)/.*\.(?:php[0-9]*|phtml|phar))(?:[./]|$) { return 403; }
location ~* ^/(?:wp-content|wp-includes)/.*\.php(?:/|$) { return 403; }
location ~ ^/(?:index|wp-(?:login|cron|comments-post|activate|signup|trackback|links-opml|mail)|xmlrpc|wp-admin/(?:[A-Za-z0-9_-]+/)*[A-Za-z0-9_-]+)\.php$ {
    try_files $uri =404;
    include fastcgi_params;
    fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
    fastcgi_pass unix:@SOCKET@;
}
location ~* \.php(?:[./]|$) { return 403; }
