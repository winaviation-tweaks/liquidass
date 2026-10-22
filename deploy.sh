#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

HOST="root@192.168.1.25"
REMOTE="/tmp/_liquidass.deb"
export SSHPASS=" "   # root password is a single space
OPTS=(-o StrictHostKeyChecking=accept-new -o PubkeyAuthentication=no)

# Latest modified .deb in packages/
DEB=$(ls -t packages | grep '\.deb$' | head -n1 || true)
[ -n "$DEB" ] || { echo "No .deb found in packages/" >&2; exit 1; }

echo "Sending packages/$DEB -> $HOST:$REMOTE"
sshpass -e scp "${OPTS[@]}" "packages/$DEB" "$HOST:$REMOTE"

echo "Installing and respringing..."
sshpass -e ssh "${OPTS[@]}" "$HOST" "dpkg -i $REMOTE && killall backboardd chronod"
