# Deploying to an Ethio Telecom (or any Linux) VPS

Self-hosts the whole app locally: **Next.js app + PostgreSQL**, both on one VPS,
run with Docker Compose. Nginx terminates HTTPS and proxies to the app.

## Prerequisites (on the VPS)
- Ubuntu 22.04+ (or Debian), root/sudo, ports **80** and **443** open.
- Docker Engine + the Compose plugin:
  ```sh
  curl -fsSL https://get.docker.com | sh
  ```

## 1. Get the code + secrets
```sh
git clone <repo-url> cober && cd cober
cp deploy/env.production.example .env
nano .env      # set POSTGRES_PASSWORD and SESSION_SECRET (openssl rand -base64 32)
```

## 2. Start the stack (builds the image, runs migrations, starts app + DB)
```sh
docker compose -f docker-compose.prod.yml up -d --build
docker compose -f docker-compose.prod.yml logs -f app   # watch it come up
```
The app is now on `127.0.0.1:3000`. Migrations run automatically on start.

## 3. Point the domain
At the domain's DNS (currently Yegara), set:
- `A` record `@` (coberbusiness.org)      -> the VPS public IP
- `A` record `www`                        -> the VPS public IP

## 4. Nginx + HTTPS
The live app is `dispatch.coberfreight.com.et` (A record straight to the VPS;
the bare domain and `www` point at Vercel). The site file is named `coberfreight`.
```sh
sudo apt install -y nginx certbot
sudo cp deploy/nginx.conf /etc/nginx/sites-available/coberfreight
sudo ln -s /etc/nginx/sites-available/coberfreight /etc/nginx/sites-enabled/
sudo nginx -t && sudo systemctl reload nginx
sudo certbot certonly --webroot -w /var/www/html --cert-name coberfreight.com.et \
  -d dispatch.coberfreight.com.et --deploy-hook "systemctl reload nginx"
sudo systemctl reload nginx
```
Visit https://dispatch.coberfreight.com.et — done.

## Certificate renewal
Certbot's systemd timer renews automatically over HTTP-01 (the
`/.well-known/acme-challenge/` location in `nginx.conf`) and reloads Nginx.
**Don't** switch it back to a `manual`/DNS-01 authenticator: that needs a
person to paste TXT records into the DNS portal every 90 days, which is how
the cert expired unnoticed on 29 Nov 2026.

`deploy/cert-check.sh` emails a warning if the served cert drops below 21
days (renewal normally happens at 30). Set it up once, as coberadmin, no sudo:
```sh
chmod +x ~/cober-app/deploy/cert-check.sh
echo 'CERT_ALERT_TO=someone@example.com' >> ~/cober-app/.env   # a monitored inbox
crontab -e   # add:  15 9 * * * /home/coberadmin/cober-app/deploy/cert-check.sh >> /home/coberadmin/cert-check.log 2>&1
WARN_DAYS=999 ~/cober-app/deploy/cert-check.sh   # sends a test email
```
If an alert arrives: `sudo journalctl -u certbot.service -n 50`, fix the
cause, then `sudo certbot renew --dry-run`.

## 5. First admin user
The database starts empty. Seed a starter admin/role set (no demo data):
```sh
docker compose -f docker-compose.prod.yml exec app npx tsx prisma/seed.ts
```
(Or migrate existing data — see below.)

## Backups
```sh
chmod +x deploy/backup.sh
crontab -e   # add:  0 2 * * * /root/cober/deploy/backup.sh >> /var/log/cober-backup.log 2>&1
```

## Updating later
```sh
git pull
docker compose -f docker-compose.prod.yml up -d --build
```

## (Optional) Bring current data over from Neon
Only if you want to keep the existing records instead of starting fresh:
```sh
# from a machine that can reach Neon:
pg_dump "<NEON_CONNECTION_STRING>" --no-owner --no-privileges -Fc -f cober.dump
# copy cober.dump to the VPS, then:
docker compose -f docker-compose.prod.yml exec -T db \
  pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --no-owner --clean --if-exists < cober.dump
```
