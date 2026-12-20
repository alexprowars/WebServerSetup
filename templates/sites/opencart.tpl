# NAME=OpenCart
# ENGINE=php
# ORDER=70
# EXTENSIONS=curl,gd,mbstring,mysql,opcache,xml,zip
# REQUIRED=mysql

location / { try_files $uri $uri/ @catalog; }
location ~* ^/(?:system|storage|install|extension/[^/]+/(?:admin|catalog)/model)(?:/|$) { return 403; }
location ~ ^/(?:admin/)?index\.php$ {
    try_files $uri =404;
    include fastcgi_params;
    fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
    fastcgi_pass unix:@SOCKET@;
}
location ~* \.php(?:[./]|$) { return 403; }
location @catalog {
    rewrite ^/(.*)$ /index.php?_route_=$1 last;
}
