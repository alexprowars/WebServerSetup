server {
    listen 443 ssl;
    server_name @NAMES@;
    ssl_certificate /etc/letsencrypt/live/@CERT@/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/@CERT@/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;
    access_log /var/log/nginx/ss-@DOMAIN@.access.log;
    error_log /var/log/nginx/ss-@DOMAIN@.error.log;
    @CONTENT@
}
