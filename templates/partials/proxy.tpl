location / {
    @PROXY_HEADERS@
    proxy_pass http://127.0.0.1:@PORT@;
}
