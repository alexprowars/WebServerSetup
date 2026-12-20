@BITRIX@
location /bitrix/ { try_files $uri $uri/ @bxadmin; }
location ~ ^/bitrix/admin/.*\.php$ {
    try_files $uri @bxadmin;
    include fastcgi_params;
    fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
    fastcgi_pass unix:@SOCKET@;
}
location ~ \.php$ {
    try_files $uri @bx;
    include fastcgi_params;
    fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
    fastcgi_pass unix:@SOCKET@;
}
location ~* \.php(?:[./]|$) { return 403; }
location @bx {
    include fastcgi_params;
    fastcgi_param SCRIPT_FILENAME $document_root/bitrix/urlrewrite.php;
    fastcgi_pass unix:@SOCKET@;
}
location @bxadmin {
    include fastcgi_params;
    fastcgi_param SCRIPT_FILENAME $document_root/bitrix/admin/404.php;
    fastcgi_pass unix:@SOCKET@;
}
