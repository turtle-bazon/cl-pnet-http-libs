#!/usr/bin/env python3
"""UDP relay with configurable independent drop rates for HTTP/3 loss tests.

Usage:
  lossy-relay.py LISTEN_PORT TARGET_PORT CLIENT_TO_SERVER_DROP \
                 SERVER_TO_CLIENT_DROP [SEED]

The first sender seen is treated as the client endpoint for replies.
"""
import random
import select
import socket
import sys

listen_port = int(sys.argv[1])
target_port = int(sys.argv[2])
drop_c2s = float(sys.argv[3])
drop_s2c = float(sys.argv[4])
if len(sys.argv) > 5:
    random.seed(int(sys.argv[5]))

front = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
front.bind(("127.0.0.1", listen_port))
back = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
back.connect(("127.0.0.1", target_port))
client = None

while True:
    readable, _, _ = select.select([front, back], [], [], 1.0)
    for sock in readable:
        if sock is front:
            data, client = front.recvfrom(65535)
            if random.random() >= drop_c2s:
                back.send(data)
        else:
            data = back.recv(65535)
            if client is not None and random.random() >= drop_s2c:
                front.sendto(data, client)
