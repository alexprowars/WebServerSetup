location = /index.php {
    try_files $uri =404;
    include fastcgi_params;
    fastcgi_param SCRIPT_FILENAME $document_root/index.php;
    fastcgi_pass unix:@SOCKET@;
}
location ~* \.php(?:[./]|$) { return 403; }
