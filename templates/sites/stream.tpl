# NAME=Streaming HTTP / SSE
# ENGINE=proxy
# ORDER=130
# PORT=8000

location / {
    proxy_http_version 1.1;
    @PROXY_HEADERS@
    proxy_set_header Connection "";
    proxy_buffering off;
    proxy_cache off;
    proxy_read_timeout 300s;
    proxy_pass http://127.0.0.1:@PORT@;
}
