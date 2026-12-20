# NAME=Static HTML
# ENGINE=static
# ORDER=80

location / { try_files $uri $uri/ =404; }
