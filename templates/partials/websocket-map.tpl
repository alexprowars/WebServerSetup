map $http_upgrade $ss_connection_upgrade {
    default close;
    ~*^websocket$ upgrade;
}
