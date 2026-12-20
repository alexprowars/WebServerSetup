# NAME=Laravel + frontend
# ENGINE=php-app
# ORDER=150
# EXTENSIONS=bcmath,curl,mbstring,mysql,opcache,xml,zip
# PORT=3000

@INDEX@
@ASSETS@
location ~ ^/(?:api|graphql|broadcasting|oauth|livewire|up)(?:/|$) {
    rewrite ^ /index.php last;
}
@PROXY@
