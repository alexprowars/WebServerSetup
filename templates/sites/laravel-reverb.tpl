# NAME=Laravel + Reverb
# ENGINE=php-app
# ORDER=140
# EXTENSIONS=bcmath,curl,mbstring,mysql,opcache,xml,zip
# PORT=6001

@FRONT@
@ASSETS@
location ~ ^/apps?(?:/|$) {
    @WEBSOCKET@
}
