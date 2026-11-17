#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'

# TODO: Autodiscover
IP='10.42.1.171'
HOSTPATH=/str

sudo mount -t nfs -o vers=4.2,nconnect=4,rw "$IP":"$HOSTPATH" /nas
