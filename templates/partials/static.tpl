root @ROOT@;
index index.html;
autoindex off;
server_tokens off;
disable_symlinks on;
add_header X-Content-Type-Options nosniff always;
location ~* /\. { return 403; }
location ~* \.(?:php[0-9]*|phtml|phar|cgi|pl|py|sh|inc|conf|ini|sql|log|bak)(?:[./]|$) { return 403; }
