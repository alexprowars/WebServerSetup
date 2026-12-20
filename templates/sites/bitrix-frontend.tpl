# NAME=Bitrix + frontend
# ENGINE=php
# ORDER=160
# EXTENSIONS=curl,gd,mbstring,mysql,opcache,xml,zip
# REQUIRED=gd,mbstring,xml,zip
# PORT=3000

location ~* ^/(?!bitrix/|local/|api/|oauth/).*\.php(?:[./]|$) { return 403; }
@BITRIX_FPM@
location ~ ^/(?:api|oauth|local|upload)(?:/|$) { try_files $uri $uri/ @bx; }
@PROXY@
