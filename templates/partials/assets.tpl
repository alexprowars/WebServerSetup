location ~* ^/build/assets/.+\.(?:css|js|mjs|png|jpe?g|webp|svg|woff2?)$ {
    try_files $uri =404;
    expires 30d;
    access_log off;
}
