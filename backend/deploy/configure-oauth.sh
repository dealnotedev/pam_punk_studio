#!/usr/bin/env bash
# Reads two lines over a pinned SSH connection. Never pass secrets in argv.
set +x
set -eu
umask 077
cd "$HOME/pam-tiktok"
test -s backend.env || { echo "Missing storage key." >&2; exit 1; }
if [ -e oauth.env ]; then
    echo "OAuth configuration already exists. No changes made." >&2
    exit 1
fi
IFS= read -rs -p 'Production client key: ' key
IFS= read -rs -p 'Production client secret: ' secret
key=$(printf '%s' "$key" | tr -d '\r')
secret=$(printf '%s' "$secret" | tr -d '\r')
pattern='^[A-Za-z0-9._~+/-]{6,256}={0,2}$'
if ! [[ "$key" =~ $pattern && "$secret" =~ $pattern && "$key" != "$secret" ]]; then
    echo "Unexpected credentials format. No changes made." >&2
    exit 1
fi
tmp=$(mktemp ./oauth.env.XXXXXX)
trap 'rm -f -- "$tmp"' EXIT
printf 'TIKTOK_CLIENT_KEY=%s\nTIKTOK_CLIENT_SECRET=%s\n' "$key" "$secret" > "$tmp"
unset key secret
ln "$tmp" oauth.env
systemctl --user restart pam-tiktok.service
for i in {1..15}; do
    if curl --silent --fail --max-time 2 --noproxy '*' http://127.0.0.1:18080/readyz >/dev/null; then
        echo "OK. OAuth configuration loaded. Verify sign-in from the desktop app."
        exit 0
    fi
    sleep 1
done
echo "Credentials were saved but the backend did not become ready." >&2
exit 1
