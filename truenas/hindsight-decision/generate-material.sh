#!/bin/sh
# Generate fresh local bootstrap material; never run in a git worktree.
set -eu
umask 077
[ "$#" -eq 1 ] || { printf 'Usage: %s NEW_PRIVATE_DIRECTORY\n' "$0" >&2; exit 2; }
mkdir -m 700 "$1"
cd "$1"
openssl rand -hex 32 > bearer
openssl req -x509 -newkey rsa:3072 -nodes -sha256 -days 730 \
  -subj '/CN=Mole Hindsight Decision CA' -addext 'basicConstraints=critical,CA:TRUE,pathlen:0' \
  -addext 'keyUsage=critical,keyCertSign,cRLSign' -keyout ca.key -out ca.pem
openssl req -new -newkey rsa:2048 -nodes -subj '/CN=10.10.20.20' -keyout server.key -out server.csr
printf '%s\n' 'subjectAltName=IP:10.10.20.20' 'extendedKeyUsage=serverAuth' > server.ext
openssl x509 -req -in server.csr -CA ca.pem -CAkey ca.key -CAcreateserial -days 365 \
  -sha256 -extfile server.ext -out server.pem
[ "$(openssl x509 -in ca.pem -subject_hash -noout)" = fb71a0a3 ]
openssl verify -CAfile ca.pem -verify_ip 10.10.20.20 server.pem
