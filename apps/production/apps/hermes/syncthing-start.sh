#!/bin/sh
set -eu
umask 077

state=/var/syncthing
config="$state/config.xml"
if [ ! -s "$config" ]; then
    syncthing generate --home="$state" --no-port-probing
fi

# Enforce private operation before opening any sockets, including after restarts.
# Keep generated keys and operator-managed device and folder configuration intact.
awk '
    /<options>/ { options = 1; print; print "        <listenAddress>tcp://0.0.0.0:22000</listenAddress>"; next }
    /<\/options>/ { options = 0 }
    options && /<listenAddress>/ { next }
    options && /<(globalAnnounceEnabled|localAnnounceEnabled|relaysEnabled|natEnabled|crashReportingEnabled)>/ {
        sub(/>[^<]*</, ">false<")
    }
    options && /<urAccepted>/ { sub(/>[^<]*</, ">-1<") }
    { print }
' "$config" > "$config.new"
require_config() {
    if ! grep -Fq "$1" "$config.new"; then
        echo "Syncthing privacy setting missing: $1" >&2
        exit 1
    fi
}
for key in globalAnnounceEnabled localAnnounceEnabled relaysEnabled natEnabled crashReportingEnabled; do
    require_config "<$key>false</$key>"
done
require_config '<listenAddress>tcp://0.0.0.0:22000</listenAddress>'
require_config '<urAccepted>-1</urAccepted>'
if ! cmp -s "$config" "$config.new"; then
    mv "$config.new" "$config"
else
    rm "$config.new"
fi

# The sidecar sees only wiki/, not the vault's sibling raw/ or agent state.
# Also reject laptop-local settings and any raw folder created inside the share.
printf '%s\n' '/.obsidian' '/raw' '/.git' > /vault/.stignore
exec syncthing serve --home="$state" --gui-address=127.0.0.1:8384 \
    --no-browser --no-port-probing --no-restart --no-upgrade
