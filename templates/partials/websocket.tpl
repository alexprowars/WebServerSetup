proxy_http_version 1.1;
@PROXY_HEADERS@
proxy_set_header Upgrade $http_upgrade;
proxy_set_header Connection $ss_connection_upgrade;
proxy_read_timeout 180s;
proxy_pass http://127.0.0.1:@PORT@;
