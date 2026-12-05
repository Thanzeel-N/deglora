# De'glora deployment

One backend, MySQL 8.4 database, Redis service and web app. No deployment has
been performed by preparing these files. Run commands from the repository root.

1. Copy backend/.env.example to backend/.env. Set a unique secret key of at least
   50 characters, strong MySQL database/root passwords (`DB_NAME`, `DB_USER`,
   `DB_PASSWORD`, `MYSQL_ROOT_PASSWORD`), and verify `deglora.thanzeel.site` in
   `ALLOWED_HOSTS`, `CSRF_TRUSTED_ORIGINS`, and `CORS_ORIGINS`. Keep this file
   private and preserve the values across updates.
2. Copy flutter/production-defines.example.json to flutter/production-defines.json
   (already targeting `https://deglora.thanzeel.site`) and build the web app as
   described in the main README.
3. Transfer backend/, deployment/ and flutter/build/web/ to the server. Exclude
   .maintenance/, local databases and test artifacts.
4. Point the existing HTTPS gateway to 127.0.0.1:8102, forwarding Host,
   X-Forwarded-Proto and WebSocket upgrades. Verify that port is available.
   Keep the existing PharmBuds service unchanged.

```sh
docker compose --env-file backend/.env -f deployment/compose.json config --quiet
docker compose --env-file backend/.env -f deployment/compose.json build backend
docker compose --env-file backend/.env -f deployment/compose.json up -d db redis
docker compose --env-file backend/.env -f deployment/compose.json run --rm backend python manage.py migrate --noinput
docker compose --env-file backend/.env -f deployment/compose.json run --rm backend python manage.py collectstatic --noinput
docker compose --env-file backend/.env -f deployment/compose.json run --rm backend python manage.py check --deploy
docker compose --env-file backend/.env -f deployment/compose.json run --rm backend python manage.py create_client_owner --username owner --email your-email@example.com
docker compose --env-file backend/.env -f deployment/compose.json up -d
```

Create the owner only for the first installation. Daphne supports WebSockets.
Only the gateway exposes a loopback port; MySQL and Redis stay internal.
The Compose project name remains deglora across updates, preserving its volumes.

Back up the database, media volume, configuration and signing keys before updates.
Never run docker compose down -v on the deployed app. Apply migrations, collect
static files and restart using the updated code and web build.

## Rollback & Backup Verification

1. Before upgrading, tag the current working image (`docker tag deglora-backend:latest deglora-backend:prev`)
   and back up `flutter/build/web` (`cp -a flutter/build/web flutter/build/web.prev`) plus MySQL:
   `docker compose --env-file backend/.env -f deployment/compose.json exec db mysqldump -u"$DB_USER" -p"$DB_PASSWORD" "$DB_NAME" > backup_pre_deploy.sql`.
2. Keep Django schema migrations additive/backwards-compatible (expand-and-contract) so the previous image
   can still run against the migrated schema without data loss.
3. To roll back immediately if `/api/health/` or smoke tests fail:
   - Restore `flutter/build/web` from `web.prev`, re-tag `deglora-backend:prev` to `deglora-backend:latest`,
     and run `docker compose --env-file backend/.env -f deployment/compose.json up -d --no-build gateway backend`.
   - Only restore `backup_pre_deploy.sql` if a destructive data change occurred.

Verify login, `/api/health/`, `/healthz`, permissions, doctors, offline sync, attendance, uploads, reports and
WebSockets after deployment. SMS and optional visit-location backfill need provider
settings. Media retains the existing URL-based access behavior. The Docker stack
still needs a server smoke test; local tests do not validate the hosting environment.
