# De'glora Cosmed

One Flutter app and one Django backend for De'glora Cosmed, with a white and
burgundy theme. Includes PharmBuds features synced through c6e7b981. Hospital
management screens remain disabled; doctors accept an optional clinic name.

## Run locally

Install backend/requirements.txt, then run from backend/:

```powershell
python manage.py migrate --settings=appserver.local_settings
python manage.py runserver 127.0.0.1:8102 --settings=appserver.local_settings
```

From flutter/:

```powershell
flutter pub get
flutter run -d chrome --dart-define-from-file=local-defines.json
```

Local development uses `flutter/local-defines.json` (`http://127.0.0.1:8102`);
default production endpoints in `AppConfig` and `production-defines.example.json`
point to `https://deglora.thanzeel.site`. For a physical phone on LAN, use
a defines file with API_URL and SERVER_URL reachable from the device.

For a fresh installation only, create the owner interactively from backend/:

```powershell
python manage.py create_client_owner --settings=appserver.local_settings --username owner --email your-email@example.com
```

The existing local database and uploads remain under backend/.local/.

## Project layout

- backend/: API, admin, WebSockets, migrations, business logic and tests.
- flutter/: application source, brand assets, mobile projects and tests.
- deployment/: Docker Compose deployment for this app (MySQL 8.4, Redis, Daphne, Nginx).

Identity is fixed in flutter/lib/core/config/app_config.dart; colors live in
flutter/lib/core/constants/app_colors.dart. Only endpoints vary by build. Existing
mobile identifiers and offline storage names are preserved for installed app data.
There is no client generator, client selector or generated release workflow.

## Production

Follow [deployment/README.md](deployment/README.md). Copy
flutter/production-defines.example.json to flutter/production-defines.json and
replace its placeholder URLs. Build directly from flutter/:

```powershell
flutter build web --release --no-wasm-dry-run --dart-define-from-file=production-defines.json
flutter build appbundle --dart-define-from-file=production-defines.json
```

Keep mobile signing configuration private. Production backend settings belong in
backend/.env; local development uses appserver.local_settings.

## Checks and recovery

Run python manage.py test core --settings=appserver.test_settings from backend/
and flutter test from flutter/. See [VALIDATION.md](VALIDATION.md).

Removed generator files, example-client setup, old generated copies and temporary
merge files are kept in the ignored .maintenance/before-single-client.zip recovery
archive. It may contain old example credentials and must not be published.
Required source, migrations, fonts, brand logo, databases and uploads remain active.
