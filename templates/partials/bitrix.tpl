location ~* ^/(?:bitrix/(?:blocks|tmp|modules|local_cache|stack_cache|managed_cache|php_interface|updates|backup)|local/(?:modules|php_interface|cron|logs|lang|pages))(?:/|$) { return 403; }
location ~* ^/bitrix/(?:footer|header|license_key|after_connect|dbconn)\.php(?:[./]|$) { return 403; }
location ~* ^/(?:bitrix|local)/components/.+/(?:class|component)\.php(?:[./]|$) { return 403; }
location ~* ^/upload/(?:1c_[^/]*|support/not_image)(?:/|$) { return 403; }
location ~* ^/bitrix/cache/(?:css/.+\.css|js/.+\.js)$ {
    try_files $uri =404;
    expires 30d;
    access_log off;
}
location ~* ^/bitrix/cache(?:/|$) { return 403; }
