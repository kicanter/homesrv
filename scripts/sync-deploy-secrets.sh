#!/bin/bash
# Give every repo in deploy-repos.txt the secrets and variables it needs to
# deploy to homesrv. Run on your laptop; needs `gh` and SSH access to the server.
#
#   scripts/sync-deploy-secrets.sh               all repos in deploy-repos.txt
#   scripts/sync-deploy-secrets.sh owner/repo    just these repos
#
# Sets, per repo:
#   secrets    SERVER_SSH_PRIVATE_KEY, SERVER_KNOWN_HOSTS, SERVER_USER
#   variables  SERVER_HOST, SERVER_SSH_PORT
set -euo pipefail
cd "$(dirname "$0")/.."

if [ ! -f deploy.env ]; then
    echo "deploy.env not found: copy deploy.env.example to deploy.env and fill it in" >&2
    exit 1
fi
# shellcheck source=/dev/null
source deploy.env
: "${SERVER_HOST:?set in deploy.env}" "${SERVER_SSH_PORT:?set in deploy.env}"
: "${SERVER_USER:?set in deploy.env}" "${DEPLOY_KEY_FILE:?set in deploy.env}"
: "${GITHUB_OWNER:?set in deploy.env}"
key="${DEPLOY_KEY_FILE/#\~/$HOME}"

if [ ! -r "$key" ]; then
    echo "deploy key not found: $key" >&2
    exit 1
fi
if ! command -v gh >/dev/null 2>&1; then
    echo "gh not found (brew install gh)" >&2
    exit 1
fi
gh_user="$(gh api user --jq .login 2>/dev/null || true)"
if [ "$gh_user" != "$GITHUB_OWNER" ]; then
    echo "gh is logged in as '${gh_user:-nobody}', not '$GITHUB_OWNER' (gh auth login / gh auth switch)" >&2
    exit 1
fi

repos=()
if [ $# -gt 0 ]; then
    repos=("$@")
else
    while IFS= read -r line; do
        line="${line%%#*}"
        line="$(printf '%s' "$line" | tr -d '[:space:]')"
        [ -n "$line" ] && repos+=("$line")
    done <deploy-repos.txt
fi
if [ ${#repos[@]} -eq 0 ]; then
    echo "no repos listed in deploy-repos.txt" >&2
    exit 1
fi

target="$SERVER_USER@$SERVER_HOST"
if [ "$SERVER_SSH_PORT" = 22 ]; then
    host_label="$SERVER_HOST"
else
    host_label="[$SERVER_HOST]:$SERVER_SSH_PORT"
fi

# Host keys straight from the server, over your own already-trusted SSH
# connection, so there's no fingerprint to check by hand.
echo "Reading host keys from $SERVER_HOST..."
pubkeys="$(ssh -p "$SERVER_SSH_PORT" "$target" cat /etc/ssh/ssh_host_ed25519_key.pub /etc/ssh/ssh_host_ecdsa_key.pub /etc/ssh/ssh_host_rsa_key.pub)"
known_hosts="$(printf '%s\n' "$pubkeys" | awk -v h="$host_label" 'NF >= 2 { print h, $1, $2 }')"
if [ -z "$known_hosts" ]; then
    echo "couldn't read host keys from the server" >&2
    exit 1
fi

# Make sure the deploy key actually logs in before handing it out.
echo "Checking the deploy key logs in..."
if ! ssh -i "$key" -o IdentitiesOnly=yes -o BatchMode=yes -p "$SERVER_SSH_PORT" "$target" true; then
    echo "deploy key $key can't log in as $target; add its .pub to the server's authorized_keys" >&2
    exit 1
fi

for repo in "${repos[@]}"; do
    echo "Updating $repo..."
    gh secret set SERVER_SSH_PRIVATE_KEY -R "$repo" <"$key"
    printf '%s\n' "$known_hosts" | gh secret set SERVER_KNOWN_HOSTS -R "$repo"
    gh secret set SERVER_USER -R "$repo" --body "$SERVER_USER"
    gh variable set SERVER_HOST -R "$repo" --body "$SERVER_HOST"
    gh variable set SERVER_SSH_PORT -R "$repo" --body "$SERVER_SSH_PORT"
done

echo "Done: ${#repos[@]} repo(s) updated."
