root @ROOT@;
index index.php index.html;
autoindex off;
server_tokens off;
disable_symlinks if_not_owner from=$document_root;
client_max_body_size @BODY_LIMIT@;
add_header X-Content-Type-Options nosniff always;
add_header X-Frame-Options SAMEORIGIN always;
location ~* /\. { return 403; }
location ~* ^/(?:vendor|node_modules)(?:/|$) { return 403; }
location ~* ^/(?:composer\.(?:lock|json)|package(?:-lock)?\.json|phpunit\.xml|readme\.md|(?:webpack|postcss|vite)\.config\.[cm]?[jt]s)$ { return 403; }
location ~* ^/(?:upload|uploads|storage)/.*\.(?:php[0-9]*|pht(?:ml)?|phar|f?cgi|pl|py|sh|rb|shtml|aspx?)(?:[./]|$) { return 403; }
location ~* \.(?:bak|ini|sql|log|old|dist|swp|sh|inc|phar|phtml|php[0-9]+)(?:$|/) { return 403; }
