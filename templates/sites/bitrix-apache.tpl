# NAME=Bitrix · Apache
# ENGINE=apache
# ORDER=60
# EXTENSIONS=curl,gd,mbstring,mysql,opcache,xml,zip
# REQUIRED=gd,mbstring,xml,zip

@BITRIX@
location / { try_files /__ss_always_proxy__ @apache; }
location @apache {
    @PROXY_HEADERS@
    proxy_pass http://127.0.0.1:8080;
}
location ~* \.(?:jpg|jpeg|gif|png|svg|js|css|mp3|woff2?|ttf|webp|mp4|ico)$ {
    try_files $uri @apache;
}
