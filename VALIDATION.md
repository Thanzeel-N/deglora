# Validation record

## Expense claim detail design on 2026-12-04

Redesigned claim details with a burgundy total summary, readable status badge,
staff/date metadata, grouped item breakdown and a separate notes panel. Desktop
uses a constrained two-column layout; mobile stacks the sections. Quantity display
removes unnecessary decimal zeroes while retaining fractional values. Receipt links
and error handling remain intact; no approval or data mutation was added.

All 20 focused design/expense-workflow tests passed, followed by 10 final layout
tests after alignment refinement. Rendered and inspected 360px and 959px previews.
The prior source is retained in .maintenance/expense-claim-detail-before-redesign.dart.

## Header filter controls on 2026-12-04

Moved list/report filtering into panels controlled from the top-right header:
Doctors, Products, Samples, Expenses, Attendance, Leave History, Salary, Team,
Staff Timeline, Visit Report and Prescribing. Report cards place their scoped
filter button beside PDF. Samples includes the view selector inside the toggle;
existing request approval and stock flows remain available. Hiding filters
preserves selected criteria. Visit Report groups day/date-range/staff in its sheet.

The full 196-test Flutter suite passed. Subsequent focused tests passed for the
additional selection-persistence regression and device layouts (48 tests), with
phone, landscape and tablet coverage and enlarged text on Android/iOS. Mobile
Samples and Reports renders were inspected. Repaired the narrow-screen attendance
period label found by the expanded-filter tests. Recovery copies are under
.maintenance/filter-placement. No backend or database changes were needed.
The final report-layout checks (8 tests) and release web build passed; the existing
optional Cupertino font warning remains.

## Latest working-tree UI sync on 2026-12-04

Synced the local PharmBuds working-tree UI changes beyond commit 9a9f8181:
collapsible filters for expenses and samples, the updated leave request layout,
responsive visit controls and doctor status dialog, and product picker sizing.
Three-way merges preserved this app's branding, month defaults and compact sample
request list with editable approval popup. Recovery snapshots are stored under
.maintenance/ui-sync; the source PharmBuds checkout was not edited.

All 172 Flutter tests passed, including Android/iOS narrow, landscape and tablet
layouts with enlarged text. Fixed expense filter text overflow discovered by those
checks. Visually inspected the updated mobile Samples list with collapsed filters.
The release web build passed with the existing optional Cupertino font warning.
The independent local backend started on http://127.0.0.1:8102 using local_settings;
migrations were current and the API responded with the expected 405 for GET login.

## Latest local PharmBuds update and sample approval on 2026-12-04

Integrated local PharmBuds commit 9a9f8181 (leave workflow hardening and visit
product picker). Leave history, scoped supervisor review, duplicate application
protection, repeat-decision handling and protection for recorded work are included.
The visit picker loads all catalogue pages, supports cached products and retry,
and confirms removal when changing doctors or clearing products. Single-client
branding, independent deployment and disabled hospital navigation remain intact.

Staff sample requests use compact list rows. Approve opens a popup with an editable
quantity and optional remarks; Confirm approval submits the edited count. Invalid
counts are rejected locally, submission is disabled while saving, and failed saves
retain the entry for retry. The list refreshes after success. Mobile list and popup
renders were visually inspected. The regression test covers 10 requested / 7 issued,
invalid zero, API failure and retry. All 182 backend tests and 152 Flutter tests
passed. The release web build passed; the existing optional Cupertino font warning
remains. Source recovery copies are in .maintenance/latest-update.

## Samples, visit products and leave total on 2026-12-03

Samples now groups workflows into Requests, Stock and Distribution, with compact
secondary selectors. Staff requests, doctor demand, inventory, product summaries,
distribution logs and stock assignment remain available. Desktop and mobile
layouts were rendered and inspected at 1100px and 390px.

The Home visit form now offers searchable product selection from the doctor's
preferred products or the full catalogue. Selected products can be removed;
cancelling the picker preserves the previous selection. Changing doctors clears
the previous doctor's product and sample selections.

Attendance now reads the backend's `leaves` summary field. Approved future leave
already creates an attendance record and counts immediately in its period: a
single approved December 10 leave counts as 1 before and after December 10, not
twice. This total is not the employee's remaining leave allowance. A tooltip
explains this in the screen. No backend or database changes were required.

All 146 Flutter tests passed, including responsive Samples navigation, product
selection/cancellation and the leave summary regression. One-time editing scripts
were removed; source recovery copies remain in .maintenance.

## Single-client De'glora cleanup and theme on 2026-12-03

The app now has one fixed De'glora Cosmed identity and one backend deployment.
Removed the client generator, generator-only tests/dependency file, example-client
configuration, old generated release copies, temporary merge files, unused generic
logo and obsolete client configuration class. The optional source comparison tool
now writes to verification/parity. Previous generated/ and tmp/ paths in the
historical entries below are preserved inside .maintenance/before-single-client.zip.
The recovery archive was checked for corruption before and after cleanup.

AppConfig holds the fixed identity and configurable API endpoints. Existing mobile
identifiers and offline storage names remain unchanged. Database, uploads, all
migrations, business logic, brand logo, fonts, platform projects and app tests were
preserved. No database migration was required. The production Compose configuration
now reads backend/.env and builds directly from this repository.

White surfaces and burgundy (#800020) primary controls replace the prior cream/red
theme. White-on-burgundy contrast is 10.83:1. Mobile and desktop login previews were
rendered and visually inspected. Status and map colors retain their meanings.
All 174 backend tests and 142 Flutter tests passed without branding defines, and
local Django system checks passed. The standalone release web build passed; the
existing optional Cupertino font warning remains. Logs are in verification/. Docker is unavailable
locally; the Compose structure and build path were checked, but server startup
still requires a deployment smoke test.

## PharmBuds feature match and doctor list on 2026-12-03

Synced local PharmBuds commit c6e7b981: per-staff doctor activation, persisted
visit place names, offline location sync, local PDF font assets and repeatable
report headers, and updated removal confirmations. Expense lists now use the same
current-month defaults as PharmBuds. Existing independent branding and endpoints remain.

The doctor list shows doctor name, then hospital/clinic name, then visit recency.
Long clinic names can occupy two lines; a missing name is labelled as unspecified.
Hospital screens and navigation remain disabled; doctors still accept an optional
hospital/clinic name directly. Doctor edit uses the profile's staff status selector
instead of changing shared activation globally.

174 backend tests and 142 Flutter tests passed. The release web build passed
with local-defines.json (existing optional Cupertino font warning remains). Migration
0003_doctor_status_and_visit_location was generated for this independent schema
and applied to the local database after a SQLite backup under backend/.local/.
No additional model migrations are missing. Source backups and test/build logs
are under generated/sync/c6e7b981/. The original PharmBuds checkout was read only.

Historical GPS-only visits display Visit address pending until their names are
resolved. The imported backfill_visit_locations command supports a configured
VISIT_GEOCODER_URL; no location backfill or external provider call was run.

## PharmBuds update sync on 2026-12-03

Merged missing changes from local PharmBuds commit `1a032141`, plus the
reviewed local removal-dialog and visit-deletion fixes present during this sync.
Staff selection now follows doctor products, visit history, samples and prescribing;
handover schedules and prescribing are scoped to the proper staff. Sample approval
retries cannot duplicate inventory, and weekly requisition retries recover cleanly.
Removal dialogs now cover additional expense, sample, product and visit actions.

Preserved the doctor-only hospital setup, optional clinic name, independent branding
and endpoints, fresh-client schema, pending-first expense defaults and report location
fallbacks. No hospital screens were imported or re-enabled. The PharmBuds source was
read only; no source database, credentials or deployment settings were copied.

Validation: 158 backend tests and 132 Flutter tests passed. Django reports no missing
migrations. The release web build succeeded with local-defines.json; existing optional
Cupertino font and WebAssembly dry-run warnings remain. Pre-update file backups and the exact update manifest are in
`generated/sync/2026-12-03/`. Flutter test and web build logs are kept there too.

## Doctor-only hospital names on 2026-12-03

At the client's request, removed Hospitals from desktop/mobile navigation and
dashboard shortcuts. Old hospital URLs redirect to Doctors or Add Doctor. Doctor
creation/editing now accepts an optional hospital/clinic name without a separate
hospital selection or creation screen. Existing internal hospital links remain for
visits and reports; editing a name never renames another doctor's shared hospital.
Migration `0002_optional_doctor_hospital` makes the link optional and preserves
doctors if an old hospital record is deleted. Applied to the independent local DB.
147 backend tests passed, along with the doctor-name form test and 18 existing
navigation/doctor workflow tests. This is an intentional difference from PharmBuds.

## Deglora feature parity audit on 2026-12-02

Compared the current local `C:/PHARMBUDS` working source with this independent
application, including uncommitted source fixes. The original checkout was read
only. `tools/audit_parity.py` records normalized differences and missing backend
functions/classes in `generated/parity/inventory.json`.

Restored missing visual-aid normalization, complete album downloads, desktop save
dialogs, image-format detection, WebP conversion, and full-image product previews.
Restored the optional newest-only expense sort and made the pending sample filter
include all supervisor approval stages. Weekly sample drafts now subtract existing
stock and outstanding replenishment requests; inactive or removed supervisors route
new requests to the owner. PDF generators retain Deglora identity, readable visit
locations, and corrected report text encoding.

The final inventory has no missing Flutter application source files and no missing
backend functions/classes in compared modules. The sole excluded source file is the
original demo-data seeder, which creates PharmBuds-specific sample records and fixed
default passwords. This app instead provides `create_client_owner` and a fresh schema.
Branding, endpoints, local storage identity, migration history, and company report
headings intentionally differ. Existing pending-first defaults and the labelled
hospital-address fallback are preserved.

Validation completed:

- 124 Flutter tests passed using `local-defines.json`; the additional newest-only
  ordering assertion also passed in a focused rerun.
- 143 backend tests passed, including stock-aware weekly draft calculations,
  staff isolation, and inactive-supervisor routing.
- Four client-generator tests passed.
- Django system checks passed; no model migrations are missing.
- Deglora release web build passed. Existing optional Cupertino font warning remains.
- Targeted Dart analysis reported no errors; inherited lint/deprecation notices remain.

This verifies source feature coverage and automated behavior, not every production
integration. Physical-device background GPS and photo libraries, live SMS credentials,
OSRM road routing, signed Android/iOS builds, and production deployment remain to be
verified separately. The original production database, credentials, signing keys,
and demo accounts were not copied. The build uses the independent local API endpoint.
The feature matrix and verification logs are under `generated/parity/`.

## Feature sync on 2026-12-02

- Merged PharmBuds changes from baseline `de552089` through `08e49622`, plus
  the source working tree's compact prescribing and visit-history UI changes.
- Preserved configurable branding, independent endpoints, and the fresh initial
  schema. Original migrations and business data were not imported.
- Added local backend settings and Flutter defines for `127.0.0.1:8102`.
  Created a separate SQLite database under ignored `backend/.local/` and applied
  all migrations. No owner account is seeded; use `create_client_owner`.
- 140 backend tests and four client-generator tests pass. Django local system
  checks pass and no model migrations are missing.
- All 112 Flutter tests pass, including compact prescribing, previous visits,
  expense details, and weekly requisition coverage. Prescribing removal keeps
  its descriptive tooltip; confirmation tests target the dialog explicitly.
- A comparison of functions and classes in all 20 core backend modules found
  none missing from the source project's current feature code.
- The release web build succeeds with `local-defines.json`; output is
  `flutter/build/web`. The standard JavaScript build also succeeds with
  `--no-wasm-dry-run`. Existing optional font/WebAssembly warnings remain.
- The original-database cleanup migration test remains excluded because the
  standalone template starts with a fresh schema; new sample-isolation tests run.
- Production PostgreSQL/Redis deployment, real SMS credentials, OSRM road routing,
  physical-device GPS, and mobile signing still require their own setup.

The validation below records the earlier template extraction.

Validated on 2026-12-01. Template location: `C:\FIELDWORK-TEMPLATE`.

## Passed

- Original `C:\PHARMBUDS` Git working tree remains clean; the nested template folder is gone.
- Four client-generator tests: input validation, separate Compose projects/ports,
  unique preserved credentials, and correctly branded frontend generation.
- Django system check and initial migration on a fresh local SQLite database.
- No unrecorded model changes after generating the fresh baseline migration.
- All 125 backend tests, including fresh-client schema and owner creation checks.
- All 100 Flutter tests.
- Example client's release web build with `client-defines.json`.
- Generated deployment context, credential reference and web-build paths resolve correctly.
- Django production check has no errors; two HSTS policy warnings remain as noted below.

## Limits and remaining deployment checks

- Docker is not installed here. Compose container startup, Nginx configuration at
  runtime, and fresh PostgreSQL migration still require verification on the VPS.
- No VPS login, live deployment, DNS change or production data access was performed.
- Android/iOS store builds and signing were not tested. iOS needs macOS/Xcode.
- Flutter analysis has no reported compile errors, but inherited lint/deprecation
  warnings remain. The web build also warns about the optional Cupertino icon font.
- HSTS is enabled for the client's hostname. Subdomain-wide HSTS and browser
  preload are deliberately disabled until the domain owner's policy is known;
  Django reports W005 and W021 for these choices.
- `/media/` preserves the existing URL-accessible upload behaviour. It needs an
  access-control review before hosting sensitive documents; see deployment/README.md.
- The template retains the existing feature set; client-level feature switches
  and a full security audit are not part of this extraction.

## Maintenance notes

The standalone product uses one new initial migration for empty client databases.
Three tests for obsolete original upgrade migrations were replaced by fresh-schema
and owner-bootstrap coverage. An inherited direct-query test fixture was corrected
to attach its authenticated user. An outdated Flutter test now checks the actual
RM/ABM labels. The original application's code and tests were not changed.

The image package is pinned to 4.8.0 because automatic resolution selected an
incompatible image/archive combination with Flutter 3.41.7. Keep the generated
`flutter/pubspec.lock` with this template's source control to reproduce builds.
