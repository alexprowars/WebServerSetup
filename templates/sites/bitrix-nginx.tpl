# NAME=Bitrix · Nginx
# ENGINE=php
# ORDER=50
# EXTENSIONS=curl,gd,mbstring,mysql,opcache,xml,zip
# REQUIRED=gd,mbstring,xml,zip

@BITRIX_FPM@
location / { try_files $uri $uri/ @bx; }
