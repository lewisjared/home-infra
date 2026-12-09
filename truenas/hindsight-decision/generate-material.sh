#!/bin/sh
# Generate fresh local bootstrap material; never run in a git worktree.
set -eu
umask 077
[ "$#" -eq 2 ] || { printf 'Usage: %s NEW_PRIVATE_DIRECTORY BIND_IP\n' "$0" >&2; exit 2; }
case "$2" in ''|*[!0-9.]*) printf 'Expected private IPv4 address\n' >&2; exit 2;; esac
mkdir -m 700 "$1"
cd "$1"
openssl rand -hex 32 | tr -d '\n' > bearer
printf 'MOLE_DECISION_BIND_IP=%s\n' "$2" > compose.env
printf 'https://%s:18089' "$2" > endpoint
openssl req -x509 -newkey rsa:3072 -nodes -sha256 -days 730 \
  -subj '/CN=Mole Hindsight Decision CA' -addext 'basicConstraints=critical,CA:TRUE,pathlen:0' \
  -addext 'keyUsage=critical,keyCertSign,cRLSign' -keyout ca.key -out ca.pem
openssl req -new -newkey rsa:2048 -nodes -subj "/CN=$2" -keyout server.key -out server.csr
printf '%s\n' "subjectAltName=IP:$2" 'extendedKeyUsage=serverAuth' > server.ext
openssl x509 -req -in server.csr -CA ca.pem -CAkey ca.key -CAcreateserial -days 365 \
  -sha256 -extfile server.ext -out server.pem
[ "$(openssl x509 -in ca.pem -subject_hash -noout)" = fb71a0a3 ]
openssl verify -CAfile ca.pem -verify_ip "$2" server.pem
[ "$(wc -c < bearer)" -eq 64 ]
