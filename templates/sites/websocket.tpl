# NAME=WebSocket proxy
# ENGINE=proxy
# ORDER=120
# PORT=3000

location / {
    @WEBSOCKET@
}
