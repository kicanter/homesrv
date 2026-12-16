# Migrating from the single-compose setup

One-time move from the old layout (everything in `/opt/stacks/kicanter.dev`
on `kicanter_net`) to the platform + separate stacks layout. Expect a few
minutes of downtime for kicanter.dev and Forgejo.

**Keep your current SSH session open the whole time.** Step 3 changes sshd;
test a new login from a second terminal before closing anything.

## 0. Before you start
On the server, pull the latest of each repo:

```sh
git -C ~/homesrv pull
git clone https://github.com/kicanter/forgejo ~/forgejo   # or pull
```

Back up what matters:

```sh
sudo tar -C /opt/stacks/kicanter.dev -czf ~/pre-migration-$(date +%F).tgz caddy forgejo .env
```

## 1. Stop the old stack
```sh
cd /opt/stacks/kicanter.dev && docker compose down
```

## 2. Move data to the new locations
```sh
sudo mkdir -p /opt/homesrv/caddy /opt/stacks/forgejo
sudo mv /opt/stacks/kicanter.dev/caddy/data /opt/homesrv/caddy/data      # keeps TLS certs
sudo mv /opt/stacks/kicanter.dev/forgejo/data /opt/stacks/forgejo/data   # repos, DB, config
```

## 3. Platform (homesrv)
```sh
cd ~/homesrv
# .env: remove SITE_DOMAIN and FORGEJO_DOMAIN, add DDNS_HOSTS (see .env.example)
sudo ./setup.sh
```

**Now, from a second terminal**, confirm you can still log in on port 4922.

```sh
cd /opt/homesrv && docker compose up -d
```

## 4. Forgejo
```sh
cd ~/forgejo
cp .env.example .env   # PUID/PGID: same values as homesrv
sudo ./setup.sh
cd /opt/stacks/forgejo && docker compose up -d
caddy-site install forgejo /opt/stacks/forgejo/forgejo.caddy
```

Check: `ssh -T git@git.kicanter.dev` and https://git.kicanter.dev.

## 5. kicanter.dev
Push to `main` (or re-run the workflow). The deploy now rsyncs as before and
then runs `caddy-site install kicanter.dev ...`. To do it by hand once:

```sh
caddy-site install kicanter.dev /srv/www/kicanter.dev/main/deploy/kicanter.dev.caddy
```

The workflow needs a new repo secret, `SERVER_KNOWN_HOSTS`: the output of
`ssh-keyscan -p <port> <server>` (verify the fingerprint against the server's
`ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`).

## 6. Verify, then clean up
```sh
caddy-site list                         # forgejo, kicanter.dev
curl -sI https://kicanter.dev | head -1
curl -sI https://git.kicanter.dev | head -1
```

Once everything works:

```sh
docker network rm kicanter_net
sudo rm -r /opt/stacks/kicanter.dev     # old compose, Caddyfile, ddclient.conf
```
