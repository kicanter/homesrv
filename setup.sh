#!/bin/bash
# Host setup for homesrv: packages, SSH hardening, fail2ban, firewall, Docker,
# and the shared Caddy/ddclient platform. Sites and apps live in their own
# repos and hook in via the `edge` network and `caddy-site`.
set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[0;33m'
NC='\033[0m'

# Need root
if [ "$EUID" -ne 0 ]; then
    echo -e "${RED}Please run with sudo${NC}"
    exit 1
fi

# Make sure to rename .env.example to .env and set secrets before running this!
if [ ! -f ".env" ]; then
    echo -e "${RED}Error: .env file not found!${NC}"
    echo -e "Remember to rename .env.example and add your secrets"
    exit 1
fi

source .env
: "${DDNS_HOSTS:?set DDNS_HOSTS in .env}"

PLATFORM_DIR="/opt/homesrv"
STACKS_DIR="/opt/stacks" # one directory per app stack (e.g. forgejo, nuptials)
WWW_DIR="/srv/www"       # one directory per static site (e.g. kicanter.dev)
REAL_USER=${SUDO_USER:-$USER}

echo -e "${BLUE}Starting infrastructure setup...${NC}"

# Install deps
apt update && apt install -y docker.io docker-compose git ufw fail2ban

echo -e "${BLUE}Adding $REAL_USER to the docker group...${NC}"
if ! groups "$REAL_USER" | grep -q "\bdocker\b"; then
    groupadd -f docker
    usermod -aG docker "$REAL_USER"
    echo -e "${YELLOW}Note: You will need to log out and back in for the 'docker' group to take effect.${NC}"
else
    echo -e "${GREEN}User $REAL_USER is already in the docker group.${NC}"
fi

# Establish system directories
mkdir -p "$PLATFORM_DIR/caddy/conf/sites" "$PLATFORM_DIR/caddy/data" "$PLATFORM_DIR/caddy/config" \
    "$PLATFORM_DIR/ddclient" "$STACKS_DIR" "$WWW_DIR"
chown "$REAL_USER:$REAL_USER" "$STACKS_DIR" "$WWW_DIR"
chown -R "$REAL_USER:$REAL_USER" "$PLATFORM_DIR/caddy/conf"

# Shared network for Caddy and every app stack
if ! docker network inspect edge &>/dev/null; then
    echo -e "${BLUE}Creating the shared 'edge' Docker network...${NC}"
    docker network create edge
fi

# Copy config files
echo -e "${BLUE}Copying configuration files...${NC}"
cp configs/Caddyfile "$PLATFORM_DIR/caddy/conf/Caddyfile"
cp configs/ddclient.conf "$PLATFORM_DIR/ddclient/ddclient.conf"
cp docker-compose.yaml "$PLATFORM_DIR/docker-compose.yaml"
cp .env "$PLATFORM_DIR/.env"
# docker compose runs as $REAL_USER, so it must own what compose reads;
# secrets stay private to that user (600). caddy/data stays root-owned.
chown "$REAL_USER:$REAL_USER" "$PLATFORM_DIR" "$PLATFORM_DIR/docker-compose.yaml" "$PLATFORM_DIR/.env"
chown -R "$REAL_USER:$REAL_USER" "$PLATFORM_DIR/ddclient"
chmod 600 "$PLATFORM_DIR/.env" "$PLATFORM_DIR/ddclient/ddclient.conf"
install -m 755 bin/caddy-site /usr/local/bin/caddy-site

# replace placeholders with env vars in ddclient.conf
sed -i "s/PORKBUN_API_KEY_PLACEHOLDER/${PORKBUN_API_KEY}/" "$PLATFORM_DIR/ddclient/ddclient.conf"
sed -i "s/PORKBUN_SECRET_KEY_PLACEHOLDER/${PORKBUN_SECRET_KEY}/" "$PLATFORM_DIR/ddclient/ddclient.conf"
# Without root-domain, ddclient splits on the first dot (canter.wedding ->
# zone "wedding") and Porkbun returns 400. Assumes each zone is the host's
# last two labels, which breaks for zones like example.co.uk.
DDNS_CONF="$PLATFORM_DIR/ddclient/ddclient.conf"
IFS=',' read -ra DDNS_LIST <<< "$DDNS_HOSTS"
for host in "${DDNS_LIST[@]}"; do
    echo "root-domain=$(awk -F. '{print $(NF-1)"."$NF}' <<< "$host") $host"
done > "$DDNS_CONF.hosts"
sed -i -e "/^DDNS_HOSTS_PLACEHOLDER\$/{r $DDNS_CONF.hosts" -e 'd}' "$DDNS_CONF"
rm "$DDNS_CONF.hosts"

echo -e "${BLUE}Hardening SSH...${NC}"
groupadd -f ssh-users
usermod -aG ssh-users "$REAL_USER"
if ! id -nG "$REAL_USER" | grep -qw ssh-users; then
    echo -e "${RED}$REAL_USER is not in ssh-users; refusing to restart sshd (would lock you out)${NC}"
    exit 1
fi
mkdir -p /etc/ssh/sshd_config.d
cp configs/sshd_config /etc/ssh/sshd_config
chmod 644 /etc/ssh/sshd_config
sshd -t && systemctl restart ssh

# Create fail2ban
echo -e "${BLUE}Setting up fail2ban...${NC}"
cp configs/jail.local /etc/fail2ban/jail.local
systemctl restart fail2ban

# Secure host firewall
echo -e "${BLUE}Configuring firewall...${NC}"
ufw allow 80,443,4922,22/tcp
ufw --force enable

echo -e "${GREEN}Platform setup complete!${NC}"
echo -e "Now run \`${BLUE}cd $PLATFORM_DIR && docker compose up -d${NC}\` to start Caddy and ddclient."
echo -e "Then hook in sites/apps from their own repos with \`${BLUE}caddy-site install <name> <file>${NC}\`."
