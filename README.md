## hp prodesk 600 g3 mini pc
* intel i5-7500T cpu
* 8gb DDR4 RAM
* 256 GB SSD

## what homesrv does
homesrv sets up the server itself and the shared platform. Sites and apps
live in their own repos and hook in without changes here.

* host: packages, SSH hardening, fail2ban, firewall, Docker
* `caddy`: the only thing listening on 80/443; TLS and routing for every site
* `ddclient`: keeps DNS pointed at the home IP
* `edge`: shared Docker network for Caddy and every app stack
* `caddy-site`: installs a site's Caddy snippet and reloads Caddy (rolls back if the config is rejected)

## hooked-in projects
| project | repo | type | server path |
|---|---|---|---|
| `kicanter.dev` | kicanter/kicanter.dev | static site | `/srv/www/kicanter.dev` |
| `git.kicanter.dev` | kicanter/forgejo | app stack | `/opt/stacks/forgejo` |
| `canter.wedding` | kicanter/nuptials | app stack | `/opt/stacks/nuptials` |

## domains through [porkbun](https://porkbun.com/)
* `kicanter.dev` - personal website
* `git.kicanter.dev` - [forgejo](https://forgejo.org/) instance mirroring my github
* `kierancanter.dev` - redirect to above domain
* `canter.wedding` - wedding site

## tools used
* [`caddy`](https://github.com/caddyserver/caddy) - Reverse proxy
* [`ddclient`](https://github.com/ddclient/ddclient) - Dynamic DNS
* [`fail2ban`](https://github.com/fail2ban/fail2ban) - Ban suspicious IPs
* [`docker`](https://github.com/docker) - Containerization

## server layout
```
/opt/homesrv/                  this repo's platform (compose, .env)
  caddy/conf/Caddyfile         imports sites/*.caddy
  caddy/conf/sites/<name>.caddy  one snippet per site, managed by caddy-site
  caddy/data/                  certificates
  ddclient/ddclient.conf
/opt/stacks/<app>/             each app stack's compose, data, secrets
/srv/www/<domain>/             each static site's files
/usr/local/bin/caddy-site
```

## pre-deployment
1. port forward 80 (http), 443 (https), 22 (git passthrough), 4922 (direct ssh), and 2222 (alt ssh for forgejo) via router config
1. lock in static LAN IP for server via router config (change from DHCP)
1. generate API keys in porkbun and enable API access for each domain ddclient updates

## steps
1. `cp .env.example .env` and fill it in
1. `sudo ./setup.sh`
1. `cd /opt/homesrv && docker compose up -d`
1. hook in projects from their repos (see below)

Migrating from the old single-compose setup? See `MIGRATION.md`.

## adding a site or app
In the project's repo:

1. **App stack:** a `compose.yaml` that joins the external `edge` network and
   publishes no ports (Caddy reaches it by container name):
   ```yaml
   services:
     myapp:
       container_name: myapp
       networks: [edge]
   networks:
     edge:
       external: true
   ```
   **Static site:** rsync files to `/srv/www/<domain>/` (mounted read-only into Caddy).
1. A Caddy snippet, e.g. `deploy/myapp.caddy`:
   ```caddyfile
   myapp.example.com {
       reverse_proxy myapp:8080
   }
   ```
1. Deploy, then register it (a GitHub Action can do this over SSH; add the repo to `deploy-repos.txt` and run `scripts/sync-deploy-secrets.sh` for its credentials):
   ```sh
   caddy-site install myapp deploy/myapp.caddy
   ```
1. DNS: point the domain at the server (see below).

Remove a site with `caddy-site remove <name>`; list with `caddy-site list`.

## deploy secrets for GitHub Actions
Every repo in `deploy-repos.txt` gets the same deploy credentials, pushed from
your laptop by `scripts/sync-deploy-secrets.sh`:

| name | kind | value |
|---|---|---|
| `SERVER_SSH_PRIVATE_KEY` | secret | the deploy key (`DEPLOY_KEY_FILE`) |
| `SERVER_KNOWN_HOSTS` | secret | the server's host keys, read from the server over SSH |
| `SERVER_USER` | secret | the server login |
| `SERVER_HOST` | variable | e.g. `kicanter.dev` |
| `SERVER_SSH_PORT` | variable | e.g. `22` |

One-time:
1. create a deploy key and authorize it on the server:
   ```sh
   ssh-keygen -t ed25519 -f ~/.ssh/homesrv_deploy -C homesrv-deploy -N ''
   ssh-copy-id -i ~/.ssh/homesrv_deploy.pub -p 22 <user>@kicanter.dev
   ```
1. `cp deploy.env.example deploy.env` and fill it in
1. `gh auth login` as the repos' owner

Then, whenever you hook in a new repo (add it to `deploy-repos.txt`) or rotate
the key:

```sh
scripts/sync-deploy-secrets.sh                  # every listed repo
scripts/sync-deploy-secrets.sh kicanter/nuptials # just one
```

## DNS for new sites
ddclient keeps an `A` record pointed at this server for every host in
`DDNS_HOSTS`. Each domain gets its own entry, so no domain depends on another:

1. In Porkbun, enable **API Access** for the domain.
1. Add the apex (e.g. `canter.wedding`) to `DDNS_HOSTS` in the repo clone's `.env` (setup copies it over `/opt/homesrv/.env`)
   and re-run `sudo ./setup.sh` (it rewrites `ddclient.conf`), then
   `docker compose restart ddclient`. Setup writes a `root-domain=` line per host
   (its last two labels), so zones like `example.co.uk` need a manual edit.
1. Subdomains either go in `DDNS_HOSTS` too, or get a `CNAME` to their own
   apex (`www.canter.wedding` → `canter.wedding`).

To alias a site under another domain later (e.g. `wedding.kicanter.dev`), add a
`CNAME` to that site's apex and list the extra hostname in the site's Caddy
snippet.
