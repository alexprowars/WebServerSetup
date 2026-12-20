# server-setup @DOMAIN@
server {
    listen 80;
    server_name @NAMES@;
    access_log /var/log/nginx/ss-@DOMAIN@.access.log;
    error_log /var/log/nginx/ss-@DOMAIN@.error.log;
    location ^~ /.well-known/acme-challenge/ {
        root /var/www/server-setup-acme;
        default_type text/plain;
        try_files $uri =404;
    }
    @HTTP@
}
@HTTPS@
