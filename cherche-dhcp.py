#!/usr/bin/python3 -I
"""Cherche les serveurs DHCP du reseau : envoie une demande et affiche l'adresse de ceux qui repondent.
Aucune adresse n'est prise. Usage : cherche-dhcp.py CARTE [ADRESSE_A_IGNORER]"""
import os
import socket
import struct
import sys
import time

carte, ignorer = sys.argv[1], sys.argv[2:]
mac = bytes.fromhex(open(f'/sys/class/net/{carte}/address').read().strip().replace(':', ''))
xid = os.urandom(4)
# Diffusion demandee (0x8000) : la reponse arrive sans que l'on ait d'adresse
demande = struct.pack('!BBBB4sHH16s16s192s4s', 1, 1, 6, 0, xid, 0, 0x8000, b'', mac, b'', b'\x63\x82\x53\x63') + b'\x35\x01\x01\x37\x02\x01\x03\xff'
demande = demande.ljust(300, b'\0')
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
s.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, carte.encode())
s.bind(('', 68))
trouves, fin = set(), time.monotonic() + 5
prochain = 0
while (reste := fin - time.monotonic()) > 0:
    if time.monotonic() >= prochain:
        s.sendto(demande, ('255.255.255.255', 67))
        prochain = time.monotonic() + 2
    s.settimeout(min(reste, 1))
    try:
        r, emetteur = s.recvfrom(2000)
    except TimeoutError:
        continue
    if len(r) < 241 or r[0] != 2 or r[4:8] != xid:
        continue
    serveur, i = emetteur[0], 240
    while i + 1 < len(r) and r[i] != 255:
        if r[i] == 0:
            i += 1
            continue
        if r[i] == 54 and r[i + 1] == 4:
            serveur = socket.inet_ntoa(r[i + 2:i + 6].ljust(4, b'\0'))
        i += 2 + r[i + 1]
    trouves.add(serveur)
print('\n'.join(sorted(trouves - set(ignorer))))
