# SkinCare-APP — AI Skincare Companion (Final Year Project, IUL University)

Solo FYP. The user takes a face photo; an AI model detects visible skin concerns
(acne, oiliness, dryness, redness, dark spots, wrinkles), and a rule-based engine builds a
personalized routine. NOT disease diagnosis, no medicine; serious cases are referred to
dermatologists through the clinic locator, with a visible disclaimer.

## How to work with the user
- Act as an FYP instructor/mentor: honest, push back with reasons, explain the *why* (the user must defend it to examiners).
- One step at a time; wait for confirmation before moving on. Max 1-2 questions at a time.
- Claude runs the commands and writes the code, but **explains what it will do before running anything**.
- Everything must be free (free tiers / open-source). No feature cuts; extra features only after the scope is done.
- At the end of each session, write a documentation summary for the FYP report
  (saved per day in `OneDrive\Desktop\Final Year Project\Documentation\Day N(date)\`).

## Git workflow (agreed 2026-10-11)
- One branch per step, created from an up-to-date `main`:
  `mostafa/<type>/phase<P>-step<S>-<short-desc>` (type = feature | bug | spike | docs | chore),
  e.g. `mostafa/feature/phase2-step2-models`.
- Small, tested commits on the branch, pushed after each part. Never commit directly to `main`.
- **One PR per step, only when the whole step is finished** (no PRs for individual parts).
  Claude creates it with the gh CLI (`gh pr create --base main --head <branch> --title ...
  --body-file ...`), shows the user the summary, and **merges only after the user says "merge"**
  (`gh pr merge <n> --squash`, one commit per step on main, no `--delete-branch`).
  Then Claude runs `git checkout main; git pull`, tags main (e.g. `phase2-step3`), pushes the tag
  and creates the next step's branch. Branches are **kept** for later debugging.
- gh 2.102.0 is installed at `C:\Program Files\GitHub CLI\` and logged in as MostafaNassar1.
- Bug found during a step: fix it in that step's branch. Bug in an already-merged step:
  its own `mostafa/bug/...` branch and PR.

## Stack
Flutter (mobile, Phase 4-6) · React admin (Phase 7) · FastAPI on Python 3.12 · PostgreSQL 16
(port 5433, database `skincare_app`, user `postgres`) · SQLAlchemy 2 + Alembic · Cloudinary ·
JWT access + refresh tokens · Google Sign-In + email/password (bcrypt) · FCM (push only) ·
OpenStreetMap/Overpass (clinics + pharmacies) · AI (Phase 3): YOLO pimple detector + U-Net
segmentation trained locally on public datasets, YuNet face detector, ONNX on the server.

## Backend architecture (agreed)
`Middleware → routes/ (endpoints only, no logic) → controllers/ (logic per endpoint) →
services/ (shared logic + external APIs) → repositories/ (DB queries) → models/ → PostgreSQL`
- A controller never imports another controller; logic needed in two places goes to services/.
- Auth = FastAPI dependency `Depends(get_current_user)`, not middleware. Middleware = CORS, logging, errors.
- Settings in `backend/.env` (git-ignored) via `app/core/config.py`; `get_db()` lives in `app/core/dependencies.py`.
- App built by `create_app(settings)` in `app/main.py` (tests build their own copies).
- Protect a route with `user: CurrentUser` / `admin: CurrentAdmin` (`app/core/dependencies.py`):
  401 for missing/invalid/expired/wrong-type tokens, 403 for disabled accounts.
- Errors: every error is `{"error": {"code", "message", "details"}}`
  (`app/middleware/error_handlers.py`). Raise `AppError(status, "specific_code", "message")`
  (`app/core/exceptions.py`) when the client needs a specific code; plain HTTPException gets a code
  from its status. Validation errors never echo the input; crashes return a generic 500.
- Logging: one line per request (method, path without query string, status, ms, request id);
  every response has `X-Request-ID`; uvicorn's access log is silenced (it logs query strings).
- Security helpers in `app/core/security.py`: bcrypt (max 72 bytes), JWT HS256 (fixed in code,
  claims `sub`, `sub_type` user/admin), `generate_token()` + `hash_token()` (SHA-256) for
  refresh/email tokens. `JWT_SECRET` only in `.env`. `CORS_ORIGINS` is a JSON list, empty by default.
- Auth endpoints (users): `/auth/register` (unverified account + emailed code, no tokens),
  `/auth/verify-email` {email, password, code} → tokens, `/auth/resend-verification`
  {email, password}, `/auth/forgot-password` {email} (always the same 202),
  `/auth/reset-password` {email, code, new_password} → logs out all devices + tokens,
  `/auth/login` (403 `email_not_verified` if unverified), `/auth/refresh|logout|me`,
  `/auth/google` {id_token} → tokens + `is_new_user` (linking policy in
  `controllers/google_auth_controller.py`, token check in `services/google_auth_service.py`).
  Admins: `/admin/auth/login|refresh|logout|me`. Shared logic: `services/token_service.py`
  (issue / rotate with reuse detection / revoke; a user's rotated token may be retried for
  `REFRESH_RETRY_SECONDS` = 30 s while its replacement was never used: the replacement is
  cancelled, so a thief retrying is detected at the owner's next refresh; admins never), `services/auth_service.py`
  (`check_password_login`: same 401 `invalid_credentials` + dummy bcrypt for unknown emails),
  `services/email_code_service.py` (issue / check codes, resend wait), `services/email_service.py`
  + `email_templates.py` (emails sent via FastAPI BackgroundTasks after the response).
  Sessions: access 15 min; refresh 30 days (users) / 12 hours (admins). Passwords: 8+ chars
  (users), 12+ (admins), max 72 bytes. Error codes so far: `email_taken`, `email_undeliverable`,
  `invalid_credentials`, `email_not_verified`, `already_verified`, `invalid_code`
  (details.attempts_left), `code_expired`, `code_recently_sent` (429, details.retry_after),
  `account_disabled`, `invalid_refresh_token`, `unauthorized`, `validation_error`,
  `invalid_google_token`, `google_email_not_verified`, `google_account_mismatch`,
  `google_sign_in_unavailable` (503).
- Tests: an autouse `outbox` fixture catches every email; `tests/auth/conftest.py` has
  `sign_up`, `last_code(outbox)`, `verify`, `age_codes` and the `unverified` / `registered`
  (verified + logged in) fixtures. `fake_google` (tests/conftest.py + tests/google_fake.py)
  signs Google ID tokens with a generated RSA key for the real google-auth verification.
- Check email settings: `python -m app.scripts.send_test_email --to <address>`. The user's `.env`
  uses `EMAIL_BACKEND=smtp` (real Gmail): never sign up made-up addresses against the dev server.
- Create admins (the user runs it; password typed hidden):
  `python -m app.scripts.create_admin --name "..." --email ... [--role moderator]` (default super_admin; clinic managers cannot use the website).
- Profile endpoints (Step 7): `GET/PATCH /me/profile` (PATCH changes only sent fields; null
  clears optional ones; extra fields rejected; IANA time zone; age 13+; `has_password`),
  `GET /skin-quiz` + `POST /me/skin-quiz`, `GET /ingredients` (public) + `GET/PUT /me/allergies`
  (PUT replaces the whole list), `GET/PUT /me/location` (stored rounded to 2 decimals ≈ 1 km),
  `POST /me/devices` (token moves to the last account that logged in on that phone) +
  `DELETE /me/devices/{token}` (at logout), `DELETE /me` {password | google_id_token} → hard
  delete via ON DELETE CASCADE + "account deleted" email; 403 `reauthentication_failed` on a wrong
  proof. Shared test fixtures: `app_user`, `user_headers` (tests/conftest.py).
- Reference endpoints (Step 8, public): `GET /skin-concerns`, `GET /ingredients`,
  `GET /achievements` send `Cache-Control: public, max-age=3600` (dependency `reference_cache`;
  never on personal data or errors). `GET /me/achievements` = every active badge with
  earned/earned_at (progress + automatic awarding come in Step 9).
- Routine endpoints (Step 9): `GET/PATCH /me/reminders`, `GET /me/routine[?date=]` (past days
  view-only, future refused, each day uses the routine that applied then), `POST/DELETE
  /me/routine/steps/{id}/log` (today only, no date parameter; step must be in the ACTIVE routine
  and scheduled today: 409 `step_not_scheduled_today`; returns {day, new_achievements}),
  `GET /me/streak`, `GET /me/routine/history?from=&to=` (default 30 days, max 92).
  Services: `local_time` (user's today), `weekdays` (7-bit mask, 127 = every day),
  `routine_service` (routine on a day), `streak_service` (shared by streak, history and badges),
  `achievement_service` (progress + `award_new`, also to be called after scans in Phase 3),
  `routine_reminder_service` (reminder text). Dev: `python -m app.scripts.create_sample_routine
  --email ...` (saves the engine's Top picks for the user's current concerns; tests use the FIXED
  routine in `tests/sample_routine.py`, retinol Mon/Wed/Fri). Use `RETURNING` (not rowcount) to
  detect ORM inserts.
- Map & appointment endpoints (Step 10): `GET /places?bbox=s,w,n,e&type=clinics|pharmacies|all`
  (max 500 markers + `truncated`), `GET /places/nearby?lat=&lon=&type=&radius_km=&limit=` (closest
  first, `distance_km`), `GET /places/{id}` (+ `osm_url`); public, cached, every answer carries
  "© OpenStreetMap contributors" (ODbL). Appointment tracker: `POST/GET /me/appointments
  [?when=upcoming|past]`, `GET/PATCH/DELETE /me/appointments/{id}`, `POST .../complete|cancel`
  (status "scheduled" → completed/cancelled; only clinics/doctors/hospitals; aware datetimes, within
  365 days; 409 `appointment_closed` / `appointment_not_yet`). Map tiles: OSM tiles are free for
  light use only; a provider's free tier would be needed at scale (limitation for the report).
- Recommendation & routine-saving endpoints (Phase 3 Step 2): `GET /me/recommendations` (concerns
  with about/routine_focus/expect/advice, steps with every safe product best first: image_url,
  directions, key_ingredients, top_pick, where_to_buy = "Available in pharmacies" +
  `/places/nearby?type=pharmacies`; skipped steps with reason + message; see_dermatologist;
  disclaimer), `PUT /me/routine` (save = edit: the whole routine as the user wants it; each step =
  time_of_day + mapping_id + product_id | own_product {name, ingredient_ids} + has_product + days;
  409 `steps_conflict`, 422 `unknown_step` / `product_not_suitable` / `empty_routine`),
  `POST /me/routine/steps/{id}/product-ready` ("I have it now"; ticking before it: 409
  `product_not_ready`). Services: `recommendation_service.propose` (proposal), `concern_service`
  (latest scan + quiz), `routine_builder_service.save` (checks, own-product warnings, alternate
  nights, new version), `concern_explanation_service`, `routine_service.step_counts_on` (needs_product
  steps never counted). Tests in `tests/recommendations/` (`add_scan` helper in its conftest).
- Product pictures: Cloudinary (`CLOUDINARY_CLOUD_NAME/API_KEY/API_SECRET` in `.env`, key needs the
  upload/"create" permission), `services/image_storage_service.py` (downloads with a browser UA,
  max 10 MB, shrunk to 800 px). `python -m app.scripts.upload_product_images [--force] [--dry-run]`
  reads `app/scripts/data/product_images.json` (brand websites only) → `products.image_url`
  (+ `image_source_url`, internal). Dev DB: all 32 pictures uploaded on 2026-10-29.
- Never commit when the test run reports failures (a commit went through once on 2026-10-15, and
  again on 2026-10-29 because the suite and the commit ran in parallel: always wait for the result).
- No login rate limiting (user's decision): list it as a known limitation in the report.
- Settings added in Step 5: `BCRYPT_ROUNDS` (default 12; tests use 4 for speed),
  `EMAIL_CHECK_DELIVERABILITY` (DNS domain check at sign-up, `services/email_domain_service.py`;
  off in tests, which never use the internet). Test env overrides live at the top of `tests/conftest.py`.
- Migrations: review every autogenerated file (autogenerate misses CHECK constraints; give
  constraints their full convention name with `op.f(...)`). `0003` = email_tokens.attempts +
  non-unique token_hash. `0004` = user_profiles.skin_notes. `0005` = routine_steps.days_of_week +
  user_profiles reminder settings. `0006` = clinics.category. `0007` = appointments status
  "scheduled" (default) + doctor_name. `0008` = notifications title + dedupe_key. `0009` = weather tips skin_type + priority,
  conditions windy/polluted, 12 new tips (18 total), user_profiles.daily_forecast_enabled.
  `0010` = whiteheads + pustules concerns, detection_method photo/questionnaire, ingredients.kind
  + 9 allergens, rules.days_of_week, products / product_ingredients / rule_products /
  routine_step_products, routine_steps.product_id/needs_product/product_ready_on. `0011` = cosmetics
  only (acne adapalene rule off; whiteheads/acne/pustules rules → non-prescription products, no
  ingredient), Lactic Acid / LHA / Retinal / Retinyl Palmitate + 24 conflicts (32 total),
  products.suitable_for_sensitive/image_url/image_source_url, routine_steps.custom_product_name,
  routine_step_ingredients, product_suggestions. `0012` = the catalogue from
  `alembic/versions/data/0012_catalogue.json` (32 products, 86 ingredient links, 44 rule links).
  `0013` = dark_spots detection_method questionnaire. `0014` = scan_results.image_url dropped,
  scan_photo_deletions + trigger. `0015` = referrals + routine_step_pauses. `0016` = routine_step_pauses.reason.
  `0017` = oiliness cleanse rule (CeraVe Foaming, then Effaclar gel: in the approved matrix but no rule used
  it; now 24 rules of which 23 active, 46 links; a test checks that every active product is used by a rule).
  `0018` = refresh_tokens.replaced_by_id (retry after a lost refresh answer). `0019` =
  user_profiles.appointment_reminders_enabled (default true; the scheduler skips appointment reminders when off).
  `0020` = the 5 ingredient_conflicts reasons in plain words (shown to users since Phase 5 Step 1.5; approved
  by the student 2026-12-08; texts only, downgrade restores the old ones exactly).
  `0021` = notifications.details (JSONB, nullable): the daily forecast keeps its numbers and parts for screen 29.
  `0022` = scan_consents (who agreed to which consent version, when; withdrawn_at; one open agreement per user).
  `0023` = appointments.clinic_id nullable (the place is optional; downgrade DELETES appointments without one).
  `0024` = calendar_events.clinic_id (optional place, SET NULL) + remind_before + notification type `event_reminder`
  (downgrade deletes those notifications).
  `0025` = admin_login_attempts (login lock).
  `0026` = admins.must_change_password.
  `0027` = notification type `routine_paused` (downgrade deletes those notifications).
  Dev DB has the 1,332 imported places.
- Run: `cd backend; .venv\Scripts\activate; uvicorn app.main:app --reload` → http://127.0.0.1:8000/docs
- Mobile (`mobile/`, see its README): Flutter **3.47.9** at `C:\flutter\3.47.9\flutter\bin` (user PATH;
  old 3.35.7 in `C:\flutter\fluttersdk` unused), Java = Android Studio's jbr (`flutter config --jdk-dir`),
  analytics off. Emulator `Pixel_9a` (Android 16). Phone/emulator → laptop: backend on 127.0.0.1:8000 +
  `adb reverse tcp:8000 tcp:8000` (adb: `%LOCALAPPDATA%\Android\Sdk\platform-tools`), then `flutter run`.
  Checks: `flutter analyze` (no issues allowed), `flutter test`. Package `com.mostafanassar.skincare`
  (permanent: Google sign-in + Firebase). Android SDK packages: use `cmdline-tools\latest\bin\android.exe
  --sdk=<sdk> sdk install ndk/28.2.13676358` (the old `sdkmanager.bat` splits names at `;`). A debug app's
  first start on the emulator takes ~10-30 s.
- Tests: `cd backend; .venv\Scripts\activate; pytest`. `tests/conftest.py` recreates
  `skincare_app_test` (name must end in `_test`) with `alembic upgrade head` each run, drops it at
  the end; each test runs in a rolled-back transaction (fixtures `db`, `client`).
  Tests are organized in one folder per area (each with `__init__.py`): `tests/database/`
  (migrations, models, constraints), `tests/api/` (endpoints); new areas get their own folder
  (e.g. `tests/security/`, `tests/middleware/`, `tests/auth/`, `tests/scripts/`). Shared fixtures
  stay in `tests/conftest.py` (area fixtures in that folder's own conftest.py). The test session
  uses the same settings as `SessionLocal` (`expire_on_commit=False`, `autoflush=False`).

## Key decisions (with reasons, for the report)
- **Phase 3 design (decided 2026-10-18 → 2026-10-24; full plan with reasons in
  `Final Year Project\Documentation\Phase 3 Plan (AI Model and Scans).md`):**
  - 8 concerns. From the PHOTO: acne, whiteheads, pustules (YOLO pimple detector → circles; acne
    severity = lesion count → Hayashi grade, checked against ACNE04 expert grades), wrinkles and
    dark spots (U-Net segmentation, 2 channels, masked loss → lines / patches; severity = % of the
    face; **changed 2026-11-29: dark spots moved to the quiz, see Phase 3 Step 4**). From the SKIN QUIZ: oiliness + dryness (skin type, already built) and redness (new
    question, quiz v2) — no reliable licensed photo data for them (replaces the earlier
    "oiliness/dryness hybrid" idea). Out of scope: blackheads, pores, dark circles (possible extra
    later), cysts/nodules (only as severe acne → clinic), diseases.
  - 2 models, not a whole-face classifier and not one YOLO for everything: each model matches the
    form of the existing expert labels (circles per pimple / pixel masks); one detector for all
    classes would need every class boxed by hand on every photo. YuNet (MIT) crops the face.
  - Datasets (licences verified 2026-10-25, details + inspection results in `ml/DATASETS.md`):
    ACNE04 ("free for academic usage") + ACNE04-v2 (no licence stated: academic use, cited, not
    redistributed; the user chose not to email the authors; fallback = original ACNE04 boxes; all
    circles labelled "acne": types whitehead/pustule/other labelled by us on ~200 photos),
    FFHQ-Wrinkle (1,000 manual masks, CC BY-NC-SA 4.0), MEMI-DS (131 melasma photos + masks,
    CC BY 4.0), YuNet (MIT), SFace (Apache 2.0, only to group ACNE04 photos by person). Excluded: DermNet (forbids AI training), ISIC, Fitzpatrick17k/SD-198/SCIN (disease),
    Nexdata (paid), Kaggle re-uploads. Reuses the user's own research kit
    (`Final Year Project\Skincare_Starter_Kit_Final`: sources, checksums, audits, labelling app).
  - Data lives in `C:\SkinCareData` (outside OneDrive), never committed. Code in `ml/` (own venv,
    Python 3.12). Training on another laptop with an NVIDIA GPU (dev laptop: i5-8365U, Intel UHD
    620, no CUDA); no Kaggle/Colab (user's decision). Models exported to ONNX, run on the server.
  - AI detects, rules advise; no LLM. Routine steps show 2-3 REAL over-the-counter products from a
    hand-curated catalogue (user brings products sold in Lebanon, Claude checks official pages);
    ingredients kept internally for pregnancy / allergy / conflict filtering with safe substitution;
    severe → clinic + gentle basics only. Wording: "visible concern", never disease/diagnose/cure;
    never "healthy skin". Photos private in Cloudinary.
  - Steps: 1 datasets & licences (spike) · 2 rules engine + product catalogue + quiz v2 ·
    3 YOLO detector · 4 U-Net · 5 scans in the backend · 6 integration.
- **Rules engine & catalogue (Phase 3 Step 2, decided 2026-10-27 → 2026-10-29; product research
  and the case-by-case matrix in `Final Year Project\Documentation\Phase 3 Product Recommendation
  Matrix.pdf`):**
  - Cosmetics only: Differin (adapalene) and benzoyl peroxide are medicines in Lebanon → no
    medicine is ever recommended; moderate acne/whiteheads get "ask a pharmacist or dermatologist".
  - Catalogue: 32 real products, 10 brands sold in Lebanon (CeraVe, La Roche-Posay, Bioderma,
    Cetaphil, Avène, A-Derma, COSRX, Anua, SKIN1004, L'Oréal Paris), every INCI list checked on
    the brand's official page (2026-10-28). Left out: unverifiable lists (CeraVe HA serum + Oil
    Control, SKIN1004 sun serum, Eucerin) and 8 products with no slot or unsafe extras.
  - The app NEVER shows where products were found (no shop names/links anywhere, tested); where to
    buy = "Available in pharmacies" + the map of the nearest pharmacies (user's GPS).
  - Every safe product of a step is shown, best first, "Top pick" on the first; the user chooses
    one or "I'll use my own product" (ticked ingredients → pregnancy/allergy warnings; the name
    goes to the admin review list `product_suggestions`, reviewed in Phase 7).
  - Filters: pregnancy (retinoids), declared allergies (a fragrance allergy also removes essential
    oils), sensitive skin (`suitable_for_sensitive` = false for fragrance, alcohol denat. and strong
    products). Unsafe products are removed, never moved down. A treatment without a safe product
    is skipped with its reason; cleanse/moisturize/protect fall back to the base products.
  - Several concerns = one combined routine. Treatments with the same products are merged (acne +
    whiteheads; redness + dark spots azelaic). Clashing treatments (ingredient_conflicts) go on
    different nights (retinol Mon/Wed/Fri, acid treatment the other nights; two daily ones split
    4 + 3 nights); no night left → 409, the user picks another product (never chosen silently).
  - Severe concern → no treatment step, gentle base routine + dermatologist referral.
  - Concerns are decided by the SERVER (latest scan + skin quiz), never sent by the phone. Quiz:
    oily/combination → oiliness, dry → dryness (mild); quiz v2 redness question → redness mild /
    moderate / severe (most of the time + visible small blood vessels = severe = referral).
  - Saving = editing (change product, own product, remove a step with a warning in the app,
    change days without clashes, bring a step back): each save is a new routine version; past
    days keep theirs; today's ticks move to the new version; a version replaced on its own day is
    deleted. "I don't have it yet" steps don't count until "I have it now".
  - Pictures: our own Cloudinary copies of the brands' official packshots (delivery works in
    Lebanon without VPN; the dashboard needs a VPN). Sensibio Defensive Rich uses the French
    "Créaline" pack picture (same cream). Copyright of packshots = limitation for the report.
  - Labelling for Step 3: done by the student (pimple types on ~200 photos), with a
    self-consistency check; described honestly in the report (no dermatologist).
- **Routines & streaks (decided 2026-10-14):** a streak day = ALL steps scheduled for that day done
  (the user's rule); steps have scheduled weekdays so retinoids advised "2-3 nights a week" are
  never needed on rest days (Claude's safety fix, agreed). Only today can be ticked; past days are
  view-only. Reminders at 08:00 / 21:00 local by default (user-editable), sent by the Step 11
  scheduler. Badges: streak badges awarded on the LONGEST streak, progress shows the current one;
  earned badges are kept forever; each award saves an "achievement" notification row.
- **Skin quiz v3 (Phase 3 Step 5.1, 2026-11-29):** + `dark_patches` (dark_spots none / mild / moderate /
  severe), `changing_spot` (yes = dermatologist warning, dark spots not treated, nothing else changes)
  and `severe_acne` (yes = acne severe: referral; also holds back whiteheads / pustules treatments, as
  any severe acne does). Separate questions so one answer never hides another. Saved answers older
  than v3 give none of them; `GET /me/profile` → `skin.skin_quiz_up_to_date`. `GET /me/recommendations`
  → `changing_spot_warning` (text or null; show first). The forecast uses scan + quiz concerns
  (`concern_service.current_concern_ids`). A routine saved before such an answer: its
  treatment steps are paused (Step 5.5).
- **Skin quiz v2 (Phase 3 Step 2, 2026-10-29):** + the "redness" question (after "reactions"),
  `QUIZ_VERSION = 2`; the result shows `redness`; v1 answers give no redness until retaken.
- **Skin quiz v1 (Step 7):** 7 original questions defined only in
  `services/skin_quiz_service.py` (served by `GET /skin-quiz`; `POST /me/skin-quiz` scores and
  saves, retaking replaces). Rules: reactions "often" → sensitive (safety first); oil ≥ 4 and
  oil > dry → oily; ≥ 2 T-zone signs → combination; dry ≥ 3 and dry > oil → dry; else normal.
  The sun question (6 options) gives the Fitzpatrick type 1-6. Answers stored with a version.
  Pregnancy "prefer not to say" leaves the flag unchanged (the user's decision, 2026-10-13;
  Claude had suggested treating it as "yes" for ingredient safety).
- Recommendations = rules engine, no LLM. Phase 2 stored **product types + ingredient +
  concentration**; Phase 3 Step 2 adds REAL products from a curated catalogue (see "Phase 3 design").
- **Map of clinics & pharmacies (decided 2026-10-14, Step 10):** REAL OpenStreetMap data only,
  IMPORTED (not live Overpass: the public server answered 504 busy repeatedly) from Geofabrik's free
  daily Lebanon extract into `clinics` with a `category` (clinic/doctor/hospital/pharmacy; migration
  0006). Real counts (2026-10-13 extract): 1,032 pharmacies, 201 hospitals, 66 clinics, 33 doctors,
  0 tagged dermatology. The app shows two filters: "Clinics" (clinic + doctor + hospital, user's
  choice) and "Pharmacies"; no dermatologist filter (user's decision). Import/refresh:
  `python -m app.scripts.import_osm_places [--file x.osm.pbf] [--dry-run]` (upsert by osm_id,
  vanished places → inactive, aborts if < 80% of the previous count). NO in-app booking (no real
  partner clinics): appointments = a personal tracker of real appointments made by phone;
  clinic_manager/accept-reject stay in the schema as future work.
- Schema v2 (26 tables) in `database/schema_v2.sql` + `seed_v2.sql`; the rules-engine algorithm is
  described in the seed file. Migration `0001` runs schema_v2.sql, `0002` runs seed_v2.sql
  (reference data the app needs). Both SQL files are **FROZEN**: every schema/data change is a new
  Alembic migration. Commands (from `backend/`): `alembic upgrade head`, `alembic current`,
  `alembic check` (models vs DB), `alembic revision --autogenerate -m "..."`.
- Recommended libraries: google-auth (Google ID tokens), PyJWT, bcrypt used directly (not passlib / python-jose), cloudinary (MIT, pictures).
- **Sign-up/login = Instagram-style (decided 2026-10-12):** email/password (any real provider) OR
  "Continue with Google". Email sign-up creates an UNVERIFIED account and emails a 6-digit code;
  the user enters it in the app → verified + logged in. Login of an unverified account → 403
  `email_not_verified` (app shows the code screen, "Resend code"). Forgot password = code by email
  + new password. Codes: 10 min expiry, max 5 wrong attempts (needed: 6 digits = 1M options),
  stored hashed. Re-registering an UNVERIFIED email replaces that account (no email squatting).
  Plus a DNS domain check at sign-up (rejects e.g. user@exasad.com). Google users are verified by
  Google. NOT an allowlist of providers (blocks university/work emails, proves nothing).
- Email sender = **Gmail SMTP** with a dedicated Gmail account + App Password (free, ~500/day);
  the App Password lives only in `.env`.
- **Account linking (decided 2026-10-12, Step 6):** "Continue with Google" with a new email →
  new verified account (no password). Known google_sub → log in. Email of a VERIFIED password
  account → link automatically (both methods work). Email of an UNVERIFIED password account → the
  Google user takes it over and the unproven password is DELETED (prevents pre-account takeover).
  Google-only users may add a password through forgot-password (inbox proven by the code).
  Google tokens with email_verified=false are refused. Admins never use Google login.
- **Daily skin forecast (decided 2026-10-12, like Flo's weather insights):** every day at
  **11:00 in the user's time zone** (`users.timezone`), a push notification combines today's
  weather (Open-Meteo: temperature, humidity, UV, wind) **+ air quality** (Open-Meteo air-quality
  API, free) with the user's skin profile (quiz skin type + latest scan concerns) → a personal
  message + tip, e.g. "Humidity 82%: your oily skin may feel greasier by midday...". Rule-based
  (no LLM), saved in `notifications` and shown as a "Today's skin forecast" card. Built in
  Step 11; needs the background scheduler, a richer `weather_skin_tips` (skin type, thresholds,
  priority, new conditions like windy/polluted: migration) and a user on/off setting.
  Step 7 already collects its inputs (location, skin quiz, FCM devices).
- **Scheduler & push (decided 2026-10-17, Step 11; real FCM sending since Phase 4 Step 8):** APScheduler inside the backend for now; the
  "run what is due" logic is written once so an external free trigger (GitHub Actions / cron-job.org
  calling a protected endpoint) can be added if the host sleeps. Push = `PUSH_BACKEND=console`
  (printed in the log + saved in the inbox) until Phase 4, when the Firebase project is created with
  the Flutter app. Every automatic notification has a `dedupe_key` (unique per user) so nothing is
  ever sent twice; pushes are sent only after the commit (`notification_service.notify` →
  commit → `push_all`).
- **Scheduler (Step 11 Part 2):** `app/core/scheduler.py` (started in `create_app`'s lifespan when
  `SCHEDULER_ENABLED`, off in tests) runs every 5 min `scheduler_service.run_due(db, now)` (routine
  reminders at each user's local times listing only steps not yet done, 60-min late window, keys
  `routine-morning|evening:YYYY-MM-DD`; appointment reminders 24 h + 2 h before, type
  `appointment_update`, key includes the time so a moved appointment is reminded again, skipped if
  recorded after the reminder moment), daily 03:00 `maintenance_service.cleanup_unverified`, Sunday
  04:00 `maintenance_service.refresh_places` (Asia/Beirut). Manual: `python -m
  app.scripts.run_scheduler_once [--now ISO]`. External trigger: `POST /internal/scheduler/run`
  with header `X-Scheduler-Key` = `SCHEDULER_SECRET` (404 otherwise, hidden from /docs).
- **Daily skin forecast (Step 11 Part 3):** `scheduler_service.due_forecasts` at 11:00 user-local
  (window to 13:00 so Open-Meteo failures are retried; key `forecast:YYYY-MM-DD`, type
  `weather_alert`; only users with a location and `daily_forecast` on; one weather request per
  place per run). `services/weather_service.py` (Open-Meteo forecast + air quality, User-Agent must
  be `name/version` or Open-Meteo answers 503; air quality optional), `services/skin_forecast_service.py`
  (thresholds: hot ≥ 30 °C max, cold ≤ 10 °C min, humid ≥ 70 %, dry ≤ 35 %, high UV ≥ 6 (rounded,
  WHO), windy ≥ 30 km/h, polluted EAQI ≥ 60; tip = own skin type > concern of the latest scan >
  priority; sunscreen line when UV ≥ 3). Endpoints: `GET /me/skin-forecast` (today's saved
  forecast or null, `has_location`, Open-Meteo attribution), public cached `GET /weather-tips`,
  `daily_forecast` in `GET/PATCH /me/reminders`. Tests never call Open-Meteo (autouse
  `no_weather_api`). Open-Meteo free plan = non-commercial + attribution (limitation for the report).
- **Calendar (Step 11 Part 4, decided 2026-10-17: in-app calendar + .ics export, no Google
  Calendar API):** `GET /me/calendar?month=YYYY-MM` (default current month, user's time zone):
  every day with `routine` = complete/partial/missed/today/planned/rest/null (past days from
  `streak_service.day_statuses`, so it always agrees with the streak; future from the active
  routine) + `events` = appointments (read from the tracker, never copied; all statuses) and
  personal events (`calendar_events`, type "custom"). `POST /me/calendar/events`,
  `PATCH/DELETE /me/calendar/events/{id}` (404 `calendar_event_not_found`, 422
  `invalid_event_time` beyond 5 years). `GET /me/calendar.ics` (RFC 5545 by hand in
  `services/ics_service.py`: CRLF, 75-byte folding, escaping, UTC times, stable UIDs; last 30 days +
  next 365; appointments 1 h with a 2 h alarm, cancelled = STATUS:CANCELLED; `no-store`).
- **Hosting (CHANGED by the student 2026-12-14, Phase 6 Step 1):** the LAPTOP is the production server, reached through
  **ngrok's free tunnel** at the fixed address `https://fame-battalion-corridor.ngrok-free.dev` (ngrok account = the
  same Google account as the Google Cloud project; free plan: no card, no time limit, 1 GB out + 20,000 HTTP requests a
  month per its docs page, its pricing page says a one-time $5 credit instead: unresolved; `*.ngrok-free.*`
  interstitial only for browser User-Agents). It runs ONLY when the student starts it (testing, the presentation):
  online only while the laptop and its internet are on; reminders / the 11:00 forecast only while it runs.
  Why: the student has NO payment card, so Oracle (card check required, Oracle Academy students excepted: ask IUL) is
  impossible; Azure for Students refused the university email at Microsoft sign-in; no free host without a card has
  the ~550 MB the scan needs (Render 512 MB / 0.1 CPU / sleeps; HF Docker Spaces paid; Koyeb none). Supabase not used
  (the database stays next to the laptop backend). Rejected option 2 (API on Render + Supabase, scans forwarded to the
  laptop). The 2026-12-13 Oracle A1 + Supabase Frankfurt plan stays in the report as the intended production setup.
  ngrok ends the https connection, so its servers could read the traffic (Traffic Inspector "full capture" checked OFF
  by the student; local viewer off: `web_addr: false`): say it in the privacy notice. iPhone: not supported (needs a Mac
  + $99/year Apple account). Vercel only for the Phase 7 React admin.
- **Production (Phase 6 Step 1, `deploy/README.md`):** database `skincare_app_prod` (own login `skincare_app`, no admin
  rights, cannot open the dev DB) on the same PostgreSQL 16; settings in `C:\SkinCareData\secrets\backend-production.env`
  (ENVIRONMENT=production, DB_*, its own JWT_SECRET; overrides backend/.env), ngrok key in `...\secrets\ngrok.yml`.
  Start = `Desktop\Start SkinCare server.cmd` → `deploy/start-production.ps1`: pg_dump backup to
  `C:\SkinCareData\backups\production` (keeps 14; no backup = no start; restore tested 2026-12-14, 36 tables identical),
  `python -m app.scripts.migration_status` (0 up to date / 10 code adds migrations: asks y/N / 20 DB newer than the
  code: refuses), uvicorn on 127.0.0.1:**8001** with one worker (dev keeps 8000), logs in `C:\SkinCareData\logs\production`,
  then ngrok in the same window (closing it stops both). `ENVIRONMENT=production` refuses unsafe settings
  (`Settings.production_is_safe`: JWT secret >= 43 chars, not the postgres login, strong DB password, smtp, fcm, domain
  check, bcrypt >= 12, models dir, Google client, no CORS "*") and hides /docs, /redoc, /openapi.json; tests force
  ENVIRONMENT=development. Dev data never goes to production (copy only reference data: places imported with
  `import_osm_places`, product picture links copied). Run a production script: load the env file first (see README).
- PostgreSQL 16 hardened 2026-12-14: the `postgres` password is strong (in backend/.env; old .env copy in the secrets
  folder), `pg_hba.conf` 127.0.0.1 `trust` → `scram-sha-256` (before: any local program connected with no password),
  `listen_addresses = 'localhost'` (backups `*.bak-step1.2` in the data folder). pgAdmin needs the new password.

## Progress
- Phase 1 (database): done, then rebuilt as v2 on 2026-10-08.
- Phase 2 Step 1 (setup + DB connection + /health): done, commit e6c9746, pushed to
  github.com/MostafaNassar1/SkinCare-APP (**public** repo, kept public by the user's choice:
  never commit secrets; `.env` is git-ignored).
- Phase 2 Step 2 (models + Alembic + tests): done 2026-10-11, PR #2 squash-merged, tag `phase2-step2`.
  Models in `app/models/` (12 files, allowed values in `choices.py`), shared `Base` in
  `app/db/base.py` (PostgreSQL-default constraint names, eager_defaults for trigger-set
  `updated_at`, passive_deletes on owned children). Dev DB stamped at `0002`.
- Phase 2 Step 3 (security helpers + current-user dependencies + middleware): done 2026-10-11 on
  branch `mostafa/feature/phase2-step3-security`, 60 tests passing; PR #3 squash-merged, tag `phase2-step3`.
- Phase 2 Step 4 (register, login, refresh rotation + reuse detection, logout, /me, admin login,
  create_admin script): done 2026-10-11 on branch `mostafa/feature/phase2-step4-email-auth`,
  127 tests passing; PR #4 squash-merged, tag `phase2-step4`. The first super admin is not created yet
  (the user runs create_admin when needed).
- Phase 2 Step 5 (steps 5 and 6 swapped on 2026-10-12): Instagram-style email codes —
  verification at sign-up, resend, forgot/reset password, DNS domain check, Gmail SMTP sender
  (skincare.app.noreply1@gmail.com, tested OK). Done 2026-10-12 on branch
  `mostafa/feature/phase2-step5-email-verification`, 195 tests; PR #5 squash-merged, tag
  `phase2-step5`.
- Phase 2 Step 6 (Google sign-in + account linking + Google-only users add a password via
  forgot-password): done 2026-10-12 on branch `mostafa/feature/phase2-step6-google-auth`,
  222 tests; PR #6 squash-merged, tag `phase2-step6`. Google Cloud project
  "SkinCare App", Web client id in `.env` (`GOOGLE_CLIENT_IDS`), JS origin http://localhost:5500,
  consent screen in Testing mode (only listed test users can sign in).
- Phase 2 Step 7 (profile, skin quiz, allergies + ingredient list, location, devices, delete
  account; migration 0004 skin_notes, dev DB at 0004): done 2026-10-13 on branch
  `mostafa/feature/phase2-step7-profile`, 318 tests; PR #7 squash-merged, tag `phase2-step7`.
- Phase 2 Step 8 (reference APIs: skin concerns, achievements, cache headers): done 2026-10-13
  on branch `mostafa/feature/phase2-step8-reference`, 332 tests; PR #8 squash-merged, tag `phase2-step8`.
  Moved on purpose: achievement progress + awarding → Step 9 (needs the streak logic);
  weather tips endpoint + table changes → Step 11 (designed together with the forecast engine).
- Phase 2 Step 9 (reminder settings, scheduled days, routine view, logging, streaks, history,
  achievement progress + awarding; migration 0005): done 2026-10-14 on branch
  `mostafa/feature/phase2-step9-routines`, 403 tests; PR #9 squash-merged, tag `phase2-step9`.
- Phase 2 Step 10 (OSM import of Lebanon's clinics & pharmacies, map endpoints, appointment
  tracker; migrations 0006-0007): done 2026-10-15 on branch `mostafa/feature/phase2-step10-clinics`;
  PR #11 squash-merged, tag `phase2-step10`. Bug PR #10 (weekday-dependent Step 9 tests) merged; awarding
  tests now run on all 7 weekdays.
- Phase 2 Step 11 (notification inbox + push service, background scheduler with routine /
  appointment reminders and maintenance jobs, daily skin forecast, calendar + .ics; migrations
  0008-0009): done 2026-10-17 on branch `mostafa/feature/phase2-step11-notifications`, 673 tests;
  PR #12 squash-merged, tag `phase2-step11`.
- **Phase 2 (backend) COMPLETE on 2026-10-17** (Steps 1-11, 673 tests).
- **Admin APIs moved to Phase 7 (the user's decision, 2026-10-17):** built together with the React
  admin (rules, ingredients + conflicts, weather tips, badges, users, audit logs); scan reports need
  Phase 3 data. Only admin login/refresh/logout/me exist so far.
- **Phase 3 planned 2026-10-18 → 2026-10-24** (see "Phase 3 design" above).
- Phase 3 Step 1 (datasets, licences & setup): done 2026-10-26 on branch
  `mostafa/spike/phase3-step1-datasets`, 44 ml tests + 673 backend tests. `ml/` package
  (`config`, `acne04`, `faces`, `memi`, `splits`), scripts `inspect_datasets.py` and
  `build_manifests.py` (run from `ml/` with `$env:PYTHONPATH = "."`). Data in `C:\SkinCareData`:
  `starter_kit/` (copy of the kit + downloads), `sources/` (ACNE04 extracted, ACNE04-v2 from GitHub),
  `models/` (SFace), `prepared/` (reports, manifests `pimples.json` + `segmentation.json`).
  Key findings: ACNE04 real grades are in the split files (42 file names wrong); counting all v2
  circles over-grades (31% agreement with experts → Step 3 counts inflamed lesions or calibrates);
  MEMI colours = face regions, cheeks only in side views (region-wise masked loss); YuNet needs a
  ~640 px copy and OpenCV 4 (pinned); ACNE04 grouped by person with SFace ≥ 0.65 (615 groups,
  largest = one patient, 15 visits); YOLO trains on whole ACNE04 photos (13% have no detectable face).
  Rules for manual corrections in DATASETS.md (log every change, never edit expert grades or
  frozen test labels).
  PR #14 squash-merged, tag `phase3-step1`.
- Bug PR #15 (2026-10-29): routine test helper made "N days ago" with N x 24 h, which crossed local
  midnight after the daylight-saving change (failed 22:00-24:00 only); now local noon N days ago.
- Phase 3 Step 2 (rules engine + 32-product catalogue + pictures + quiz v2 + explanations;
  migrations 0010-0012): done 2026-10-29 on branch `mostafa/feature/phase3-step2-rules-engine`,
  813 tests (see "Rules engine & catalogue").
- Phase 3 Step 3 (pimple finder + lesion-type model): done 2026-11-22 on branch
  `mostafa/feature/phase3-step3-pimple-detector`, 127 ml tests. Student labelled pimple types (5
  rounds, scout active learning, drift check, frozen test labels `70d40513…`) and missed pimples
  (41 added, frozen `730c4cd7…`). Type model MobileNetV3-large (CPU), test balanced accuracy 0.655.
  YOLO11s v1 + fine-tuning runs A/B/C on the GPU laptop; **C chosen** (tiles + phone copies) on
  validation with YuNet face crops + bootstrap ranges; frozen settings
  (`C:\SkinCareData\models\pimple_detector_settings.json`: display cutoff 0.20, count cutoff 0.13,
  grade limits mild ≤ 14 / moderate ≤ 69 / severe above, learned because the Hayashi table on our
  count agreed only 23%); final test ONCE: 80% of dots on real pimples, ~half the pimples found,
  grade agreement 65%; ONNX `yolo_pimples_final.onnx` (one 1,024 px tile) matches PyTorch.
  Everything in `ml/DATASETS.md`; the plain-language selection report is
  `Final Year Project\Documentation\Pimple Model Selection.pdf`.
  **Carried into Step 5:** run C on TILES of the YuNet face crop (whole-photo C is much worse);
  send the full-resolution photo; capture rules (close, sharp, well lit, relaxed neutral face:
  no smile, as expression lines are drawn as wrinkles in FFHQ; refuse blurry / small faces: C is
  weak on blurry selfies); wording "visible spots detected", never "all pimples";
  severe acne is under-graded on selfie-quality photos → the dermatologist referral must ALSO come
  from the skin quiz (new question, e.g. painful / deep / widespread spots), not only the photo.
  Future work (not done, user's decision 2026-11-21): YOLO11m, a consented real-selfie test set.
  PR #17 squash-merged, tag `phase3-step3`.
- Phase 3 Step 4 (U-Net for wrinkles and dark spots) on branch
  `mostafa/feature/phase3-step4-segmentation`. Part 4.1 done 2026-11-22 (details in `ml/DATASETS.md`):
  `skincare_ml/segmentation_data.py` (loading, U-Net crop 20% sides/below + 50% above, MEMI ignore
  zones from YuNet landmarks), `scripts/inspect_segmentation.py`, `scripts/check_masks.py` (student's
  visual check: zones OK, no mask corrected); input size 512 px. The authors' 50k automatic wrinkle
  masks are not used and not mentioned in the report (user's decision). Part 4.2 done 2026-11-29: U-Net v1 (friend's
  GPU) painted ~49% of every normal face as dark patches; v2 (label rules v2, CPU, from v1) fixed that
  but learned "clinic photo" instead of "dark patch" (82% of the ignored MEMI areas painted, 0% of
  added patches found). **Decision: dark patches are NOT detected from the photo; they move to the skin
  quiz** (still 8 concerns; MEMI stays in the report as a rejected experiment). Wrinkles: v2
  (`models/unet_v2_state.pt`, validation Dice 0.618), dark output ignored. Part 4.3 done 2026-11-29: frozen
  `models/wrinkle_settings.json` (cutoff 0.60, specks < 30 px dropped, amount = % of YuNet's face box:
  mild from 1.0, moderate from 2.5, NO severe level for wrinkles); final test ONCE: Dice 0.604, 87% of
  marks / 80% of lines within 3 px, same level as experts 71% (phone-like 63%), never two off.
  Part 4.4 done 2026-11-29: `models/unet_wrinkles_final.onnx` (wrinkle output only, identical to
  PyTorch, ~0.5 s per scan on the laptop CPU; the server must copy `wrinkles.app_input` exactly).
  Step 4 finished, 168 ml tests, PR #18 squash-merged, tag `phase3-step4`.
  **Carried into Step 5:** show wrinkle trends, never "got worse" from one level (17% of faces change level
  between original and phone-like copies; smiling inflates the amount); quiz v3 = dark patches question (replaces the photo for `dark_spots`; severe
  or changing spots → dermatologist) + the severe-acne question; migration: `dark_spots`
  detection_method photo → questionnaire; concern_service reads it from the quiz.
- **Phase 3 Step 5** (scans in the backend) on branch `mostafa/feature/phase3-step5-scans`. Parts: 5.1 quiz v3
  (done 2026-11-29, 835 backend tests) · 5.2 models on the server (done 2026-11-29, 876 backend
  tests) · 5.3 photo checks (done 2026-11-29, 924 tests) · 5.4 scan endpoints (done 2026-11-30, 1,003 tests) · 5.5 referral pause, badges, trends (done 2026-11-30, 1,064 tests) · 5.6 unsafe products paused
  (done 2026-11-30, 1,086 tests).
  **5.2:** `ml/scripts/build_server_models.py` -> `C:\SkinCareData\server_models\` (4 ONNX + models.json: SHA-256,
  frozen settings, version); setting `SCAN_MODELS_DIR` (empty in tests), `SCAN_THREADS`. Package
  `backend/app/services/skin_ai/` (`analyzer.get_analyzer()`, one photo at a time, `ModelsUnavailable`);
  no PyTorch; Pillow resize for close-ups. Same as ml/ on 40 validation photos
  (`ml/scripts/write_server_reference.py` then `python -m app.scripts.check_models`). Laptop CPU: ~1.3 s for
  a 1,280 px selfie, ~0.65 s per 1,024 px tile (20-tile 12 MP close-up = 13 s); memory ~500 MB (server
  126 MB + models): does not fit a 512 MB host. How found spots become concerns (acne / whiteheads /
  pustules levels, 0 spots = no acne) is decided in 5.4: `grade()` alone says "mild" for 0 spots.
  **5.3:** `skin_ai/photo_checks.py` (`Analyzer.check_photo(bytes)` -> `CheckedPhoto` or `PhotoRefused` with every
  problem: `photo_too_large`, `unsupported_photo`, `unreadable_photo`, `no_face`, `several_faces`,
  `face_turned`, `face_too_small`, `photo_too_dark`, `photo_too_bright`, `photo_blurry`). JPEG/PNG, 15 MB, 50 MP,
  EXIF-turned; one face >= 700 px (`low_detail` below 1,000), shrunk to 1,000 px (same level as experts
  73.7%, as full size; median 3.5 s per scan). Limits measured on validation
  (`python -m app.scripts.measure_photo_checks`, tables in `ml/DATASETS.md`). Known: movement blur on a sharp
  large photo is mostly not refused (app: "Is it sharp?" before sending); too-bright limit provisional.
  **5.4:** endpoints `POST /me/scans` (the request body IS the JPEG/PNG file; 422 `photo_refused` with
  details.problems, 503 `scan_unavailable`), `GET /me/scans?limit=&before_id=`, `GET/DELETE
  /me/scans/{id}` (404 `scan_not_found`), all `no-store`. Rules in `services/scan_rules.py` (measured,
  `ml/DATASETS.md`): spots wider than 13% of the face ignored; acne = 3+ drawn spots anywhere (level = all
  counted spots); whiteheads / pustules = acne + 2+ drawn spots of that type >= 60% sure, level as acne but at
  most moderate; papules never named; wrinkles unchanged. 1-2 spots are drawn but not called acne. Positions
  are shares (0-1) of the kept photo. `services/scan_service.run`: check, models, crop of the face (GPS and
  hidden data gone), upload, save. Photos: `services/scan_photo_storage.py`, Cloudinary type
  "authenticated", random names, links that expire after 10 min (checked live on 2026-11-30: expired,
  changed or plain links refused, deletion works). Nothing forgotten: a DB trigger queues the photo of
  every deleted scan / account in `scan_photo_deletions`, and each upload is queued before it starts
  (taken out when the scan is saved); `maintenance_service.delete_scan_photos` runs every 5 min, retries
  forever. `Analysis.acne_level` was removed (the level is decided in scan_rules). Tests in `tests/scans/`
  (fakes `ai`, `storage`, `scan`); Cloudinary settings are emptied in tests. Scan ~4-6 s on the laptop.
  Known: no limit on the number of scans per user; one scan at a time per server.
  **5.5:** (the student's decision: ask the user, paused until they answer) `services/referral_service.py`:
  a NEW reason (severe concern, or changing_spot) pauses the TREAT steps of the saved routine that serve it
  (acne also whiteheads / pustules; changing_spot = dark_spots); cleanse / moisturize / protect always go
  on. `GET /me/referral` (reasons, choice, needs_choice, paused_steps, message), `PUT /me/referral` {choice:
  pause | continue} (changeable; 409 `no_referral`). Paused steps: not scheduled, 409 `step_paused` when
  ticked, `paused` in `GET /me/routine`; periods in `routine_step_pauses` so past days stay judged as they
  were. Same reason never asks twice while it lasts; one that came back is new; when all reasons are gone
  the steps stay paused until "continue"; saving the routine starts afresh. `refresh` is called after a
  scan, a deleted scan, the quiz and a saved routine. `POST /me/scans` also returns `new_achievements` and
  `referral_needs_choice`. `GET /me/scans/progress?days=90` (7-365): points + careful trends
  (`scan_progress_service`, noise measured). Wrinkle lines are sent only with a wrinkle concern (student's
  decision). Never show the AI's confidence to users. `python -m app.scripts.draw_scan <photo|folder>` draws a
  scan locally (C:\SkinCareData\prepared\reports\scan_pictures, nothing uploaded).
  Known: scan-to-scan noise with real retakes never measured (limitation).
  **5.6:** (student's decision: no "continue") `services/routine_safety_service.py`: a pregnancy or an allergy declared
  after a routine was saved pauses every step (base steps too) whose product contains such an ingredient.
  `before = snapshot(db, user)`, change the answers, `refresh(db, user, before)` in the profile, allergy and
  quiz controllers (any new place that changes them must do the same). Solved only by saving the routine
  (safe product or step removed) or by correcting the answer (un-paused automatically). Own products are paused
  when the problem is new (per reason), never again after the user saved them with the warning. `GET
  /me/routine/paused` (steps, problems, message); `pause_reason` safety | referral in `GET /me/routine` and in
  the `step_paused` details. Pauses are per reason (`routine_pause_repository`): "continue" on a referral never
  unlocks an unsafe product. Not covered: products too strong for skin that became sensitive in a retaken quiz,
  and free-text allergy notes; Phase 7: an ingredient flagged by an admin must refresh the saved routines.
  PR #19 squash-merged, tag `phase3-step5`.
- **Phase 3 Step 6** (integration) on branch `mostafa/feature/phase3-step6-integration`. 6.1 journey tests (done
  2026-11-30): `tests/journeys/` (12 tests through the API only, a fresh DB session per request so a forgotten
  commit is noticed, `night()` makes everything stored a day older, fixtures `join`, `phone`, `face()`); checked with
  18 deliberate breaks of the app. PR #20 (oiliness
  cleanser, 0017) merged on 2026-11-30. 6.2 real run (done 2026-11-30, 1,118 tests): real server, models, Cloudinary
  and Open-Meteo on a temporary copy of the dev DB, emails printed, the student's own selfie (permission given;
  all photos deleted and checked gone). Found and fixed: two first scans at once loaded the models twice (903 MB
  peak; now ~550 MB, `get_analyzer` locked); tilted faces (> 20 degrees, measured) and upside-down faces
  (YuNet more sure of the photo turned 180 degrees) are refused as `face_turned` (`ml/DATASETS.md`). A host needs
  >= 1 GB. Two scans at once: the second waits (~18 s for both on the laptop). 6.3 done 2026-11-30:
  `Final Year Project\Documentation\Phase 3 Summary (AI Model and Scans).docx`. Redness keeps fragranced products
  (the student's decision, 2026-11-30): listed as a limitation.
- **AI models review for the professor (2026-11-30):** `Final Year Project\Documentation\AI Models Review.pdf`; the
  student will ask whether to improve a model (options: continue, consented selfies + dermatologist labels,
  YOLO11m, relabelled types). A new model = choose on validation, re-measure the 5.3-5.5 limits (scripts
  exist), report honestly that the tests were already used once.
- **Phase 3 COMPLETE on 2026-11-30** (Steps 1-6; PR #21 squash-merged, tag `phase3-step6`; 1,118 backend
  + 169 ml tests). The professor's answer on the models is still awaited: model work = its own branch from main.
- **Phase 4 planned 2026-12-01 (Flutter app foundation; Android only, iOS = future work: needs a Mac and a
  paid Apple account for push).** Emulator Pixel 9a first; a real Android phone (with Google services) is
  needed by Phase 6. Phase 4 = accounts, onboarding, profile, push + inbox; Phase 5 = routines, calendar, map,
  appointments, referral + unsafe-product alerts (the quiz alone can trigger them); Phase 6 = scans, real
  phone tests, release APK. Steps: 0 backend refresh fix · 1 setup · 2 design · 3 core (API client, tokens,
  router) · 4 email login · 5 Google sign-in · 6 onboarding · 7 profile · 8 push (Firebase) · 9 integration.
  - Step 2: a PowerPoint of the WHOLE app's design, screen by screen (Phases 4-6: design rules, navigation
    map, every screen as a phone mockup, special cases), approved by the student before any screen is coded.
  - Step 1: ask the student before any download (~4-4.5 GB; Flutter 3.47.9 pinned, old 3.35.7 in
    `C:\flutter`); keep OneDrive closed while building (else move the repo to `C:\dev`).
  - Structure: `mobile/lib/core` + `features/<area>/{data,controllers,screens}`: screen → controller
    (Riverpod) → repository → ApiClient (Dio); go_router; a feature never imports another's screens.
  - Tokens: access in memory only, refresh in flutter_secure_storage (no backup); one refresh at a time; new
    token saved before use; decide by error code, only an ended session / disabled account logs out.
  - Phone reaches the laptop by `adb reverse tcp:8000 tcp:8000` (no open port); release builds https only.
  - Push: FCM HTTP v1 with google-auth (no firebase-admin), in the existing Google Cloud project; sent AFTER
    the response (today `push_all` runs inside the tick / scan request); delete dead device tokens.
  - The app hard-codes no concern, level, quiz question or message (all from the server); unknown values get
    a neutral style. English only (server texts).
  - Step 0 (bug branch `mostafa/bug/phase4-step0-refresh-retry`): refresh retry (0018), `no_routine` text.
    PR #22 squash-merged 2026-12-01, tag `phase4-step0`, 1,135 backend tests. Explainer video for the student:
    `Final Year Project\Documentation\Phase 4 Step 0 - Refresh Token Fix Explained.mp4`.
  - Step 1 (setup, 2026-12-02, branch `mostafa/feature/phase4-step1-setup`): tools installed (~9 GB on C:);
    `mobile/` created. Android build: `compileSdk = 37` + core library desugaring +
    `android.suppressUnsupportedCompileSdk=37` (flutter_local_notifications, permission_handler and
    androidx.core 1.19 need API 37; minSdk stays Flutter's 24 = Android 7), Gradle heap 4 GB. Backups off
    (`allowBackup=false` + `data_extraction_rules.xml`). INTERNET permission added to the MAIN manifest (the
    template had it in debug only). Backend address = `--dart-define=API_BASE_URL=...` (default
    `http://127.0.0.1:8000`), checked by `checkBaseUrl` (lib/core/config/app_config.dart): plain http only in
    debug and only to 127.0.0.1 / localhost / 10.0.2.2, release = https only; same rule in Android's debug-only
    `network_security_config.xml` (Dart's own HTTP client does not always follow Android's rule, so both).
    Temporary connection screen (`/health`) until Step 3. Packages are added in the step that needs them (only
    `dio` so far); all planned ones were checked to build together. `.gitignore`: google-services.json,
    *.jks, *.keystore, key.properties. 11 Flutter tests. PR #23 squash-merged 2026-12-02, tag `phase4-step1`.
  - Step 2 (design, branch `mostafa/feature/phase4-step2-design`): the student APPROVED the design deck
    `Final Year Project\Documentation\Phase 4 Step 2 - SkinCare App Design.pptx` (2026-12-02: 29 slides, 50
    numbered screens; it is the reference for every screen of Phases 4-6). Tokens: deep teal #2F6F6A (buttons,
    selected, links), ink #1C2B29, muted #5E6E6B, warm peach #E8927C (decoration only, never text: 2.4:1),
    alert red #B3412F (dermatologist and safety ONLY), teal mist #E1EFEC, background #F6F8F7, white cards;
    every text colour >= 4.5:1, checked by `mobile/test/core/theme_test.dart` (it caught the deck's success green
    #2E7D5B = 4.3:1 on its soft card: now #276B4E; warn now #8A570F). Theme in `mobile/lib/core/theme/` (colours,
    text sizes, every standard component; `AppPalette.of(context)` for warn/success/peach/alert). Font Figtree (OFL, bundled in `mobile/assets/fonts`, never fetched at runtime),
    Flutter's built-in rounded Material icons. Severity = dots + word, never colour alone. 5 tabs: Today ·
    Calendar · Scan (centre button) · Map · Profile. App name "SkinCare". Light theme only (dark = extra later).
    **Scan consent = recorded on the SERVER (student's choice B, 2026-12-02):** who agreed, when, to which
    consent-text version; `POST /me/scans` refused without it; built in Phase 6 (migration + endpoint).
    Shared widgets in `mobile/lib/core/widgets/` (Tone colour pairs, LevelTag: dots only for mild/moderate/severe,
    any other level shown as its word; AppTag, IconCircle, MessageCard: red = alert only, tested; EmptyState,
    ErrorState with the 8-character request id; CodeInput: one invisible TextField under 6 drawn boxes so paste and
    SMS/email code autofill work). App icon: Material Symbols "spa" leaf, white on teal, adaptive + monochrome,
    pictures in `mobile/assets/icon/`, regenerate with `dart run flutter_launcher_icons` (MIT, dev only). Debug-only
    "Design gallery" screen (`features/dev/`) linked from the connection screen. On a fresh emulator the system
    Phone app may show "isn't responding": close it (not our app). 32 Flutter tests.
    PR #24 squash-merged 2026-12-03, tag `phase4-step2`.
  - **Design v2 (approved 2026-12-03, coded screen by screen from Step 4 on):** reference deck
    `Final Year Project\Documentation\Phase 4 Step 2 - SkinCare App Design v2.pptx` (30 slides, 55 numbered
    screens; replaces v1 as the reference). Botanical look with REAL photos: 11 free Unsplash photos (each page
    says "Free to use under the Unsplash License", checked 2026-12-03; no brand names, no people; rejected: brand
    labels and a company's "whitening cream" photo): WdJ4WnLxyDs Content Pixie, g6q3lFAe3kA + Z7u2bpbE65Q ibnu ihza,
    njhPkg0Oe5M Augustine Wong, Ce3wzkvxNHk Heather Newsom, VRnf9ErHwUE Eveling Salazar (3D render), MkuwnDkT1s0
    Avtar Singh, MXA9SOvua4I Istvan Hernek, 4uN0JxJGRQE Birgith Roosipuu, GAnCCU7mqIU Milad Fakurian, G46PxOQSdnA
    Iain Robertson (download `https://unsplash.com/photos/<id>/download?force=true&w=1200`; WebP 1000 px q72 =
    193 KB for all 11; bundled in `mobile/assets/photos/` + a CREDITS file and a report appendix). Photos NEVER on
    alert / medical screens. **Logo = the three white leaves (Material Symbols "spa", filled) in a teal rounded
    square = the app icon** (the student's choice; not a round badge): logo + "SkinCare" on splash, logo on welcome,
    logo + name in the top bar of the account screens, logo alone in the home / Today headers, profile, analysing.
    Serif titles = Lora (OFL, bundled); body Figtree. Cream #F6F1E9 for decoration. New screens: splash, routine
    saved, Skin tips (fixed general tips, text to be checked by the student), No scans yet, Today top + steps. App
    name stays "SkinCare" for now (renaming discussed 2026-12-03, no name chosen; the package id never changes).
  - Step 3 (core, 2026-12-03/04, branch `mostafa/feature/phase4-step3-core`): `lib/core/network/` ApiClient
    (getMap/getList/post/put/patch/delete/send) + ApiException (backend `code`/`message`/`details`/request id; app codes
    network_unavailable / timeout / cancelled / insecure_connection / unexpected_response; `isConnectionProblem`;
    HTML pages never shown). `lib/core/auth/`: TokenStore (SecureTokenStore = flutter_secure_storage, AES-GCM key in
    the Android Keystore; MemoryTokenStore for tests), SessionManager (ChangeNotifier: refresh token saved BEFORE use,
    access token in memory, renewed 30 s early, ONE shared refresh, a late refresh answer after a logout is thrown
    away, signs out ONLY on `invalid_refresh_token` / `account_disabled`, `signOutLocally` works offline),
    AuthInterceptor (Bearer token; 401 + code `unauthorized` → one refresh + one retry, reuses a token another request
    already got; any other 401 such as invalid_credentials / invalid_google_token is just an answer). ProfileGate
    (after sign-in GET /me/profile → `skin_quiz_up_to_date`; offline = let in). `lib/core/router/`: `appRedirect`
    (unknown → /splash; signed out → /welcome or /auth/*; signed in: loading → /splash, needsQuiz → /onboarding,
    ready → tabs, never back to /welcome or /auth; /dev/* always), go_router StatefulShellRoute with 5 tabs
    (`AppTabBar`: Scan = raised centre circle). Riverpod providers in `lib/core/providers.dart` (tests override
    `tokenStoreProvider` + `httpAdapterProvider`). Logo = `AppLogo` using `assets/logo/leaves.png` (the app icon's
    leaves, redrawn at 829 px: identical to the icon). Placeholders: welcome (Step 4), onboarding (Step 6), tabs.
    Debug pages /dev/connection, /dev/gallery. Tests: `test/support/fake_backend.dart` (scripted or `serve`d answers,
    delays); session logic checked with 9 deliberate breaks (all caught). 75 Flutter tests. Emulator: scripted runs
    use `-no-window`; for the student, `Desktop\Start Emulator (Pixel 9a).cmd` resets the window to fit a 1280x720
    screen (the emulator rewrites `emulator-user.ini` on every exit, even read-only).
    PR #25 squash-merged, tag `phase4-step3`.
  - Step 4 (email sign-up and login, 2026-12-04, branch `mostafa/feature/phase4-step4-email-login`):
    4.1 design v2 look (11 photos in `assets/photos/` + CREDITS.md, also on the licences page; Lora titles; real
    splash + welcome). 4.2 `features/auth/data/auth_repository.dart` (register, verifyEmail, resendCode, login,
    forgotPassword, resetPassword, logout) + `controllers/auth_form.dart` (AuthRules = the server's rules: name, email,
    8+ chars, max 72 BYTES, 6-digit code; `formErrorFor` maps error CODES to field / form messages, never the text) +
    `controllers/auth_controllers.dart` (Riverpod Notifiers; PendingAccount keeps the password IN MEMORY only between
    the form and the code screen, as the backend wants it with the code; unverified login → fresh code → code screen;
    countdowns use `clockProvider`; a double tap sends once). **Account calls are "public"**
    (`ApiClient.post(public: true)`, read by AuthInterceptor): no token, no refresh, no forced sign-out. Reason: a
    logout with an expired access token would have refreshed first, cancelling the old refresh token and leaving the
    new one alive 30 days. Logout = `signOutLocally` FIRST, then POST /auth/logout (errors ignored, works offline).
    4.3 screens 3-7 in `features/auth/screens/` on one `AuthScaffold` (logo bar, serif title, button at the bottom,
    scrolls on small phones); code screen sends at the 6th digit; autofill (name, email, new password, one-time
    code); messages clear when their field is edited; `GoogleMark` in core/widgets (hidden from screen readers).
    4.4 real run (temporary copy of the dev DB `skincare_app_run44`, console emails, access tokens 2 min; dropped
    after): sign-up + code, restart with the saved login, logout (every token revoked in the DB), wrong/right login,
    forgot + reset (old password 401, new 200), unverified login → code screen; 0 server errors. psql on this
    laptop: use `-h 127.0.0.1` (localhost = ::1 is refused). 132 Flutter tests.
    **Privacy notice (the student's decision, 2026-12-04):** no "you accept the terms and privacy notice" line yet
    (none exists); written in Phase 6 with the scan consent, stating what each piece of data is used for.
    PR #26 squash-merged 2026-12-04, tag `phase4-step4`.
  - Step 5 (Continue with Google, 2026-12-04, branch `mostafa/feature/phase4-step5-google-signin`): the Google Cloud
    project (number 234927050582) is on the student's OTHER Google account. Android OAuth client "SkinCare Android
    (debug)" = package + debug SHA-1 `4A:6F:A2:A0:D4:1E:F1:4F:C3:E5:82:7E:6E:89:CC:BC:EB:28:68:1A` (the release key
    needs its own client in Phase 6). Consent screen in Testing: only listed test users can use the Google button
    (email sign-up is open to anyone); Phase 6 = add examiners or publish (basic scopes, no review expected).
    `google_sign_in` 7.2.0 (Credential Manager) behind `GoogleAccountPicker` (`features/auth/data/
    google_account_picker.dart`; tests use `test/support/fake_google.dart`, never Google). serverClientId = the
    backend's Web client ID, default in `AppConfig.googleServerClientId` (public value; `--dart-define=
    GOOGLE_SERVER_CLIENT_ID` overrides). `AuthRepository.google` (public call); logout also signs out of Google in
    the app (the sheet asks again). `GoogleSignInController` (closing the sheet = no message) + one
    `GoogleSignInButton` (welcome + login, snack bar messages). Button = Google's "Light" spec with the official G
    (`assets/brand/google_g.png` cut unchanged from Google's signin-assets.zip, source + rules in
    `assets/brand/README.md`); text font stays Figtree (guidelines suggest Google Sans). The quiz placeholder has
    "Log out". Real run with the student's Google account on a DB copy: new account (provider google, no password),
    logout, sign in again = same account; then email sign-up with the SAME Gmail + code → Google sign-in LINKED it
    (one account, password kept, google_sub set, no duplicate), password login still works, a registered email is
    refused (409). **Open item:** `/auth/google` took 6-11 s on the dev laptop (server-side;
    key download measured 0.06-0.66 s, so the cause is not found; student's decision 2026-12-04: re-check on the
    real phone + hosted server in Phase 6). 145 Flutter tests.
    PR #27 squash-merged 2026-12-04, tag `phase4-step5`.
  - Step 6 (onboarding, branch `mostafa/feature/phase4-step6-onboarding`): 6.1 backend: `POST /me/skin-quiz` also returns
    `summary` (`services/skin_summary_service.py`: skin type label + description, skin tone "Type N" + why it is asked,
    the quiz's concerns with database display names, most severe first, `dermatologist_message` when one is severe,
    `changing_spot_warning`), so the app hard-codes no result text (texts to be checked by the student).
    6.1 app: `features/onboarding/data/onboarding_repository.dart` (quiz, result, ingredients, allergies; a wrong-shaped
    answer = `unexpected_response`) + `controllers/onboarding_controllers.dart` (`SkinQuizController`: one question at a
    time, back keeps answers, sends all at the end; 422 `validation_error` = questions changed: reload, keep what fits,
    go to the first missing one; `AllergiesController`: two groups, saved list pre-ticked, whole list saved at once,
    notes max 1,000; `OnboardingFinisher.finish()` → `ProfileGate.quizCompleted()`). Router: every `/onboarding/...`
    page belongs to onboarding (`/onboarding/result`, `/onboarding/allergies`). Known: the app closed after the quiz
    is sent but before the allergies opens on the tabs next time (allergies editable in the profile, Step 7).
    160 Flutter tests (5 deliberate breaks caught).
    6.2 screens 8-11 in `features/onboarding/screens/onboarding_screens.dart`: `SkinQuizScreen` (/onboarding: progress
    "N of M", answer cards, Back / Next / "See my result", Android back = previous question, "Log out" on the first
    question), `SkinResultScreen` (/onboarding/result: skin type + tone cards, "What the quiz noticed" with LevelTag;
    changing-spot / dermatologist alerts first and then NO photo; back allowed to change answers = resent), `AllergiesScreen`
    (/onboarding/allergies, reusable with `onSaved` for Step 7: chips in two groups, first 6 actives + "Show all", a
    ticked one never hidden, notes say honestly that only ticked ingredients filter products), `OnboardingReadyScreen`
    (/onboarding/ready: forecast + reminders explained, NO Android permission prompt: asked when first used, the student's
    decision 2026-12-04; Continue = `finish()`). No per-question topic tag (the server sends none). Theme fix: Material 3
    chips ignore `secondaryLabelStyle`, so a ticked chip had dark text on teal; `labelStyle` colour now depends on the
    selected state (tested). 168 Flutter tests (5 more deliberate breaks caught).
    6.3 real run (2026-12-04, temporary copy `skincare_app_run63`, console emails, dropped after): new email account →
    code → the real 11-question quiz v3 (Android back = previous question) → result in the server's words → real
    ingredient list (9 allergens + "Show all 17") → 2 ticked + a note → forecast screen → Today; DB had all 11 answers
    (version 3), the 2 allergies and the note; restart → refresh + profile → Today directly; 0 server errors. Emulator
    note: Google Password Manager / "Use strong password?" sheets pop up on the sign-up fields (autofill hints): close
    them, never save to the student's account.
    PR #28 squash-merged 2026-12-04, tag `phase4-step6`.
  - Step 7 (profile, branch `mostafa/feature/phase4-step7-profile`, screens 14-18 of deck v2). Decisions (2026-12-05):
    a working "Appointment reminders" switch (the approved deck has it; until now always sent) = migration 0019 +
    `appointment_reminders` in `GET/PATCH /me/reminders`; packages `flutter_timezone` (phone's IANA zone, sent as
    the profile time zone) and `geolocator` (forecast location now, the Phase 5 map later). The location is shown as
    "saved (about 1 km)", not a place name (that would need another online service). Password: "Add a password"
    (Google-only) / "Change password" (email) both use the existing forgot → reset code flow.
    7.1 done: backend 1,143 tests (switch + `skin.skin_type_label` in GET /me/profile, from
    `skin_summary_service.skin_type_label`). App: `lib/core/device/` (`DeviceTimeZone` = flutter_timezone,
    `DeviceLocation` = geolocator, APPROXIMATE location only: `ACCESS_COARSE_LOCATION` in the main manifest, low
    accuracy, 20 s limit; `LocationProblem` serviceOff / denied / deniedForever / failed + the right settings page;
    tests use `test/support/fake_device.dart`). ProfileGate sends the phone's zone (PATCH /me/profile {timezone})
    when it differs, quietly. `features/profile/data/profile_repository.dart` (Profile, Reminders, ClockTime,
    SavedLocation = saved or not, never a place name) + `controllers/profile_controllers.dart`: ProfileController
    (profile + allergy names + reminders; quiet `refresh()`; `setPregnant`), EditProfileController (server rules
    first: name, phone pattern, age 13+, notes 1,000; sends ONLY changed fields, emptied = null; no change = no
    request), RemindersController (switches move at once, a refusal puts back ONLY its own setting; a success keeps
    the screen, never the answer, since two answers can arrive in either order: a test found that; morning < 12:00,
    evening >= 12:00; `updateLocation`), DeleteAccountController (password, or Google sheet for Google-only; 403
    `reauthentication_failed` by code; success = `signOutLocally` + Google sign-out, no /auth/logout). Password
    screens reuse ForgotPasswordController / ResetPasswordController. `AuthHarness(overrides: [...])`. 204 Flutter
    tests (8 deliberate breaks caught).
    7.2 screens 14-18 in `features/profile/screens/` (profile_screen, edit_profile_screen, reminders_screen,
    account_screens = password intro + delete, profile_widgets = SettingsCard/SettingsRow, `dayText`, gender labels,
    `appVersionLabel` checked against pubspec by a test). Routes `/profile/edit|reminders|allergies|quiz|quiz/result|
    password|password/new|delete` are children of /profile opened on the ROOT navigator (above the tabs, no tab bar);
    the Profile passes itself in `extra` (missing = the Profile tab). Reused with options: `SkinQuizScreen(retake:
    true)` (back arrow, no Log out), `SkinResultScreen(onDone:)` ("Done" → refresh + /profile), `AllergiesScreen(onSaved:
    pop)`, `ResetPasswordScreen(onSaved:, saveLabel:)` ("Password saved. Your other phones were logged out."). Edit
    profile asks "Discard your changes?" on back; pregnancy = bottom sheet (scroll-controlled: the default half-height
    sheet overflowed, found by a test); licences via `showLicensePage`; the old placeholder Log out is gone (logout is
    on the Profile tab). Test helper `test/support/profile_answers.dart` (`profileJson`, `serveProfileTab`). 227 Flutter
    tests (7 deliberate breaks caught).
    7.3 real run (2026-12-05, temporary copy `skincare_app_run73`, console emails, dropped after): edit profile (only
    changed fields in the DB), reminders + times + 3 switches, location (stored rounded), phone time-zone change synced,
    allergies, quiz retake, pregnancy, change password by code, delete with a wrong then the right password (cascade
    checked, email printed); 0 server errors. Fixed: location = Android's own LocationManager (`forceLocationManager`,
    no Google "Location Accuracy" prompt) + last known position as fallback (~25 s on the emulator: re-check on the
    real phone in Phase 6); pregnancy sheet and licences open on the root navigator (were under the tab bar); whole
    rows toggle switches / open the time picker; pull-to-refresh on the Profile tab; gender box same style as the
    others; reset screen in the profile says where the code went. 229 Flutter tests.
    PR #29 squash-merged 2026-12-05, tag `phase4-step7`.
  - Step 8 (push notifications, branch `mostafa/feature/phase4-step8-push`). 8.1 Firebase setup (2026-12-06, by the
    student, guided): Firebase ADDED to the existing Google Cloud project (id `skincare-app-511414`, number
    234927050582) on the free Spark plan; no billing account linked (checked first: linking one would auto-upgrade
    to the paid Blaze plan; FCM = "No-cost" on Firebase's pricing page, Spark needs no card and does not expire).
    Google Analytics off. **Never delete the Firebase project: it deletes the Google Cloud project and the Google
    sign-in clients.** Android app registered WITHOUT a SHA-1 (not needed for push; the debug key already belongs
    to the Google sign-in client). `mobile/android/app/google-services.json` (git-ignored). Backend key = service
    account `skincare-push@skincare-app-511414.iam.gserviceaccount.com` with ONLY the role "Firebase Cloud Messaging
    API Admin" (least privilege, not Firebase's all-powerful admin key), file
    `C:\SkinCareData\secrets\fcm-service-account.json` (outside OneDrive + repo); FCM API (V1) enabled.
    8.2 backend (2026-12-06): `PUSH_BACKEND=console|fcm` + `FCM_CREDENTIALS_FILE` (tests force console; the
    student's `.env` = fcm). `services/push_service.py`: FcmSender (google-auth + requests, one request per phone,
    token renewed only when expired; google-auth's Request CLOSES the session it is given when thrown away, so token
    renewal has its own session), message = notification + data {notification_id, type} + Android channel per type
    (reminders / forecast / achievements / appointments / general: the app creates them in 8.3) + ttl (reminder 1 h,
    appointment 2 h, forecast 6 h, badges default), `is_dead` (checked on the real API: 404 UNREGISTERED,
    SENDER_ID_MISMATCH, 400 with a field violation on `message.token`; any other 400 is our bug and never deletes
    phones). Failures logged and skipped (the inbox has it), never retried; tokens never logged.
    `notification_service`: `push_all` (scheduler, waits) and `push_after_response(background, db, notifications)`
    (ticks and scans: FastAPI BackgroundTasks, after the answer; the background deletes dead phones in its own
    session, `open_session`). Tests: `fake_fcm` fixture (tests/conftest.py + tests/push_fake.py), 4 deliberate
    breaks caught. 1,174 backend tests.
    8.3 app (2026-12-06): packages firebase_core 5.2, firebase_messaging 17.1, flutter_local_notifications 23 (BSD) +
    Gradle plugin `com.google.gms.google-services` 4.4.4; manifest POST_NOTIFICATIONS + Firebase defaults (icon
    `@drawable/ic_notification` = the logo's white leaves, made from assets/logo/leaves.png; teal; channel "general").
    `lib/core/push/`: `push_channels.dart` (5 Android categories, ids = the server's CHANNELS, checked by a test),
    `push_messaging.dart` (PushMessaging interface; FirebasePushMessaging started in main(), never throws: no Google
    services = no pushes; shows pushes that arrive while the app is open; taps from the tray, the open app and the
    launch), `push_registrar.dart` (signed in + allowed: POST /me/devices once per address, again on a new address,
    after failures and on return to the app; NOBODY signed in = Firebase address deleted (`forget`), the server's next
    push gets UNREGISTERED and removes the phone: no signed-in call at logout, an offline logout is finished at the
    next start; DELETE /me/devices stays unused), `push_permission.dart` (asked only when needed: a reminder switch
    turned on, or "Turn on" on the Today card; refused twice = settings page), `push_taps.dart` (a tap waits until
    signed in + profile ready; dropped when signed out). **Registration tokens on purpose:** firebase_messaging 17
    deprecates getToken/deleteToken for register() (Firebase Installation IDs); the server is built and checked for
    the v1 `token` field, so the 3 calls carry `// ignore: deprecated_member_use` + reasons (moving both = future
    work). `features/notifications/` (screen 13 inbox: newest first, pages on scroll, tinted unread rows with a dot,
    "Mark all read", tap = read; server titles shown without their leading emoji since the icon shows the kind;
    `NotificationBell` with the unread number; `TurnOnNotificationsCard` (Today) and `NotificationsOffCard`
    (Reminders) in `widgets/`). Route `/notifications` above the tabs; a tapped push marks it read and opens the inbox
    (Phase 5: the matching screen). `TodayTab` placeholder has the bell + card. app.dart: registrar, taps, pushes
    while open (`pushArrivalsProvider`), return to the app (permission, address, bell), bell reset at sign-out.
    Tests: `test/support/fake_push.dart` (FakePush, in every harness: allowed, no address), push_test (15),
    notifications_test (17); 5 deliberate breaks caught. 261 Flutter tests.
    8.4 real run (2026-12-06, temporary copy `skincare_app_run84`, real FCM, reminders sent with
    `run_scheduler_once --now ...`, emulator WINDOW watched by the student; dropped after): "Turn on" → Android's
    question → Allow → device row; pushes with the app open (banner + bell), in the background (tray, leaves icon)
    and closed (process ended); taps open the inbox and mark read; the old install's address was removed by the
    server (UNREGISTERED); logout → next push not delivered, row deleted; login again → new address; 0 server errors.
    Fixed: a tap that STARTS the app opened the inbox above the splash and Back stayed on the splash (pops are not
    redirected) → `_pushOnTabs` in app.dart waits until the router has settled; return to the app now refreshes an
    open inbox too (`pushArrivals`); the bell's bare number was its screen-reader name (ExcludeSemantics). Known
    (Android): tapping a collapsed GROUP of notifications opens the app without saying which one (no read mark; the
    bell shows it). The launcher's emulator boots from its snapshot: an app installed in a `-no-snapshot-save` run is
    gone there (reinstall). 264 Flutter tests (3 new ones fail on the old code). After a demo, the student chose
    unread rows on teal mist (read = white; the first light grey was hardly visible); opening the inbox still marks
    nothing read (only a tap or "Mark all read", the student's decision 2026-12-06).
    PR #30 squash-merged 2026-12-06, tag `phase4-step8`.
  - Step 9 (integration, branch `mostafa/feature/phase4-step9-integration`). 9.1 journey tests (2026-12-06):
    `mobile/test/journeys/` = 7 whole-app journeys (real app, screen by screen) on a `PretendServer` that REMEMBERS
    (accounts, codes, rotating refresh tokens with reuse = session ended, quiz version, allergies, profile, devices
    moving to the last account, inbox; `notify()` pushes to `Phone`s and removes addresses Firebase no longer knows).
    `Phone` = its own MemoryTokenStore + `JourneyPush` (like real Firebase: a deleted address is replaced by a NEW one
    when asked again; the plain FakePush keeps none). Journeys: new email user (+ Turn on, restart), Google (+ logout,
    same account), quiz version raised, password reset on another phone, offline start, two accounts on one phone,
    tap from a closed app. 8 deliberate breaks of the app all caught. 271 Flutter tests.
    9.2 real run (2026-12-06/07, temporary copy `skincare_app_run92`, console emails, emulator WINDOW; dropped after,
    0 server errors): fresh install → sign-up + code → real quiz v3 → result → allergies → forecast → Today (DB = what
    was typed); Turn on → device row → push with the app open; profile edit, switches, location (~11 s), change
    password (old refused, new works), new Firebase address replaces the old row; server stopped → "No connection" +
    Try again, never logged out. Hard cases: landscape OK on Profile / inbox / Edit profile (the Today PLACEHOLDER is
    hidden under the tab bar in landscape: the Phase 5 Today must scroll); 200 % text: welcome scrolls, login /
    inbox / Profile / Reminders OK. **Fixed (96f2d56):** tab bar labels follow the text size up to 130 %
    (`AppTabBar.maxTextScale`), one line, shrunk to fit (at 200 % "Calendar" wrapped, overflow 26 px, "Scan" hit the
    circle); bell number same limit; `AppTag` minimum height (word cut off); field help / error lines wrap up to 5
    (theme). Noted, not fixed: register ~3.2 s and reset-password ~2 s on the server (bcrypt + email; re-check on the
    host in Phase 6); the quiz progress bar is read as "9, Quiz progress" (minor). Emulator note: the launcher boots
    from its snapshot, so the font size / rotation and any app installed in an earlier run are reset (reinstall).
    275 Flutter tests.
    9.3 done 2026-12-07: `Final Year Project\Documentation\Phase 4 Summary (Flutter App Foundation).docx` (6 pages,
    same layout as the Phase 3 summary; made with python-docx, checked through Word's PDF export).
    PR #31 squash-merged 2026-12-07, tag `phase4-step9`. **Large text (the student's decision, 2026-12-07):** the
    app follows the phone's text size up to 200 %; only the 5 tab labels and the bell's number stop at 130 %
    (`AppTabBar.maxTextScale`). Keep it that way; every new screen must work at 200 %.
- **Phase 4 COMPLETE on 2026-12-07** (Steps 0-9; 275 Flutter + 1,174 backend tests; last daily summary = Day 18,
  7 December 2026, the next one is Day 19).
- **Phase 5 planned 2026-12-07 (daily care, screens 12 and 19-41 of deck v2).** Steps, each on its own branch
  `mostafa/feature/phase5-step<N>-...`: 1 recommendations + saving / editing the routine (12, 19-24; first, because
  Today needs a routine a real user can create) · 2 Today: routine, ticks, "I have it now", new badge, streak and
  badges, forecast, Skin tips (25-30; must scroll in landscape) · 3 safety alerts: referral, paused for safety,
  changing spot (39-41) · 4 calendar + personal events + .ics export (31, 32) · 5 map, place details, pharmacies
  nearby (35-37) · 6 appointments (33, 34, 38) · 7 a tapped push / inbox row opens the matching screen · 8
  integration: journey tests, real run, accessibility pass, hosting decision, Phase 5 summary. Every new screen works
  at 200 % text. Screens not drawn in the deck (edit routine, Find nearby, change the referral answer) reuse
  approved patterns and are shown to the student as screenshots before the PR. Decisions taken at their step:
  map = flutter_map + OSM tiles (recommended) · calls / directions = url_launcher · push → exact appointment or
  only the list (recommended: by type, no migration) · Today's mood card (fixed text or dropped; no mood tracking) ·
  Skin tips text (to be checked by the student) · .ics export = share_plus.
  - Step 1 (branch `mostafa/feature/phase5-step1-recommendations`). 1.1: CLAUDE.md, the quiz progress bar is read as
    "Question N of M" (one Semantics label, the bar's percentage hidden; test fails on the old code),
    `mobile/devtools_options.yaml` committed (Flutter's DevTools settings; its header says to commit it).
    1.2 backend (no migration, 1,176 tests): `GET /me/routine` steps + `mapping_id` (the recommendation step it was
    saved from; null if its rule is gone) + `own_product_ingredients` [{id, name}] (what the user ticked: the app MUST
    send them back when editing, or the pregnancy / allergy warnings are lost); `GET /me/recommendations` concerns +
    `sources` ["photo"] / ["quiz"] / both (`concern_service.CurrentConcerns.sources`; the more severe level still
    wins). Test `test_the_saved_routine_can_be_sent_back_unchanged` rebuilds the save body from GET /me/routine
    alone, as the app's edit screen will. 2 deliberate breaks caught.
    1.3 app logic: `features/routine/data/routine_repository.dart` (Recommendations, Concern + sources, Product,
    RecommendedStep, StepKey = (timeOfDay, mappingId), RoutineDay / RoutineStep (also for Step 2's Today), RoutineSaved
    + OwnProductWarning, StepChoiceBody; `today()` = null on 404 `no_routine`) + `controllers/routine_builder.dart`
    (RoutineBuilder: first time = every step in with its Top pick; editing = each step as saved, a recommended step
    the routine lacks starts OUT ("Add"), saved steps no longer recommended in `leaving` = "removed when you save"
    (the student's choice a, 2026-12-07); a saved product no longer safe = `productGone`, never swapped silently, save
    blocked until chosen; days sent only when they differ from the recommended ones; 409 `steps_conflict` →
    `conflict` (screen 23); 422 `unknown_step` / `product_not_suitable` → recommendations reloaded, fitting choices
    kept; own-product warnings only from the server's save answer). Test JSON in `test/support/routine_answers.dart`.
    300 Flutter tests (6 deliberate breaks caught).
    1.4a backend (the student's choice A, 2026-12-07: the deck's screen 21 warns WHILE ingredients are ticked):
    `POST /me/routine/own-product-check` {ingredient_ids (max 50)} → {warnings: [{ingredient, reason, message}]},
    nothing saved, 422 `unknown_ingredient`. ONE rule `routine_builder_service.ingredient_warnings` used by the save
    AND the check (never copied into the app: B rejected; C = warnings only after saving, rejected). 1,180 tests.
    1.4b screens (`features/routine/screens/`): `routine_card.dart` (12 on the Today placeholder: "Get your routine" /
    "Edit my routine", `savedRoutineProvider`), `routine_screens.dart` (19 SkinTodayScreen: concern cards with
    sources, alerts first, skipped steps, server disclaimer; 20 ChooseProductScreen: first time = step-by-step walk
    "Choose · i of N" (deck), from the review = one step + "Leave this step out"; Top pick, key ingredients,
    directions of the chosen one, "Available in pharmacies", own product, "I don't have it yet", days for treat /
    non-daily steps; 22 ReviewRoutineScreen: morning / evening, pencil, day chips, "Not in your routine · Add",
    "No longer recommended"; 23 `showStepsConflict` dialog; 24 RoutineReadyScreen via `go` + extra RoutineSaved,
    reminder times, the save's warnings), `own_product_sheet.dart` (21: live check through
    `OwnProductSheetController`, numbered checks so a late answer never wins; a failed check says the save checks
    again). Routes `/routine`, `/routine/choose` (extra ChooseStepArgs), `/routine/review`, `/routine/ready` above the
    tabs. `AppTag` text now wraps (overflowed on a 360 px phone: found by the small-phone test). Old tests find Today
    by `TodayTab`, not the placeholder text. 311 Flutter tests at 100 % and 200 % text (6 + 1 deliberate breaks caught;
    the first late-answer test did NOT catch its break: rewritten until it did).
    1.5 real run (2026-12-07, temporary copy `skincare_app_run15`, dropped after, 0 server errors): screens 12, 19-24
    with real products and pictures, the live own-product warning (Fragrance ticked), save, edit, a real 409 clash.
    Found and fixed: day pills stretched to the full width (a Container with `alignment` fills its room); LevelTag
    had a fixed 24 px height (word cut at 200 %: now min 24, tested); the small-phone test had tapped an off-screen
    chip at 200 % unnoticed (now closes the keyboard and checks the warning). **The server moved the acne gel to the
    nights without retinol silently** → `PUT /me/routine` answers `kept_apart` (steps whose days the SERVER changed,
    never the user's own days: days, apart_from, reason = ingredient_conflicts.reason, whole sentence), the 409
    `steps_conflict` message + details carry the reason; screen 24 shows an info card per moved step (the student
    asked for the WHY). Reasons reworded in plain words (migration 0020). Choosing all 7 days = the recommended days
    (no days sent), so the server may still split them (reported by kept_apart).
    Checked against a dermatologist's "don't mix" chart (2026-12-08): all 7 rows agree for the products the app
    recommends. Kept as is (the student's decision): the evening salicylic-acid CLEANSER on retinol / acid nights
    (cleansers are rinsed off, not in the clash check; the chart says "one exfoliant per night") and vitamin C + AHA
    is not a stored clash (they are morning vs evening steps anyway): both listed as limitations in the report;
    the report cites published sources (e.g. AAD), not the social-media chart. Final real run skipped (student).
    PR #32 squash-merged 2026-12-08, tag `phase5-step1`.
  - Step 2 (Today, screens 25-30, branch `mostafa/feature/phase5-step2-today`). Decisions (2026-12-08): the deck's mood
    card ("Good skin, good mood, good day") stays as FIXED decoration (no mood tracking; option A); the Reminder card
    shows the user's REAL reminder times, never invented advice. Forecast numbers kept (A): `skin_forecast_service.build`
    returns the unchanged push text + `details` (temp_max/min, humidity, uv_index + WHO uv_level, wind_max,
    air_quality + EEA air_level, conditions, headline e.g. "Humid and strong sun", tip, sunscreen line), saved in
    notifications.details (0021); `GET /me/skin-forecast` → `weather` (null before 11:00 and for older forecasts:
    the app then shows the text only). Skin tips on the SERVER (A): `services/skin_tips_service.py` (8 general tips:
    title, accent in italics, text; wording rules tested; tip 2 = the order cleanser → serum → moisturizer → sunscreen,
    the student asked for it; no "reapply every 2 hours" in tip 1, the student's choice), public cached `GET /skin-tips`;
    texts approved by the student 2026-12-08.
    2.2 app logic: `RoutineRepository` logStep / unlogStep / productReady (+ `Achievement`, `StepLogged`);
    `features/today/data/today_repository.dart` (Streak, MyAchievement, SkinForecast + ForecastWeather, SkinTip) +
    `controllers/today_controllers.dart` (`TodayController`: a tick is shown only after the server answers, ticks
    sent ONE at a time in order, `step_paused` / `step_not_scheduled_today` / `product_not_ready` / `step_not_found` /
    `no_routine` reload the day, new badges queued and shown one by one, streak re-read only when the day's
    completeness changes; `canTick` = today + scheduled + not paused + has the product; reloads after a routine save
    through `routineSavedSignalProvider`). 2.3 screens (`features/today/screens/`): `today_screen.dart` (25-26: header
    with greeting from the profile's first name, streak pill, banner "N of M steps done", the REAL reminder times,
    fixed mood card, forecast card, morning / evening steps with "I have it now", links; pull-to-refresh and refresh on
    return to the app), `today_more_screens.dart` (28 streak and badges, 29 forecast with the numbers + switch +
    location + Open-Meteo attribution, 30 Skin tips), `today_widgets.dart` (GridRows: columns follow the text size).
    Routes `/streak`, `/forecast`, `/tips` above the tabs. `ProductPicture` moved to core/widgets. The splash scrolls
    (overflowed in landscape at 200 %).
    2.4 real run (2026-12-08, temporary copy `skincare_app_run24`, dropped after, 0 server errors): 2 complete past
    days made in the DB, ticks (5 fast taps sent strictly in order), "I have it now", the 20th log earned Consistent
    Care and the last evening tick the 3-Day Streak (one window each), untick, real Beirut forecast, screens 28-30,
    server off = "No connection" with nothing changed, 200 % text and landscape. Fixed (each with a test that fails
    on the old code): the streak pill was no button for screen readers, then (after the first fix) swallowed the
    logo, date and greeting into the button (`container: true`); "0 of 1 scans" → "0 of 1 scan"; a long air word
    ("Moderate") wrapped in its tile at 200 % (FittedBox); reminder times broke off their line (now name, then time
    below). Badge wording (the student's choice, 2026-12-08): an earned badge says what the user DID,
    `achievement_service.earned_text` ("You completed your routine 3 days in a row.", "You've ticked 20 routine
    steps.", "You took your first skin scan."; built from criteria_type + value, None for an unknown kind), used in
    the push / inbox text and sent as `earned_text` in `new_achievements` (ticks and scans) for the app's "New badge"
    window; `description` stays the goal for badges still to earn. 1,216 backend + 358 Flutter tests.
    PR #33 squash-merged 2026-12-08, tag `phase5-step2`. Daily summary Day 20 (8 December 2026, evening) written.
  - Step 3 (safety alerts, screens 39-41, branch `mostafa/feature/phase5-step3-safety-alerts`). Decisions (2026-12-09):
    "Find a clinic near me" opens the Map tab now (its placeholder until Step 5: written and tested once); a Today card
    "Treatment paused: see a dermatologist" with "Change my answer" reopens screen 39 (not drawn in the deck; the student
    needs no screenshots for it). 3.1 logic: backend `GET /me/routine/paused` steps + `mapping_id` + `image_url`;
    `lib/core/care_signal.dart` (`careChangedSignalProvider` REPLACES routineSavedSignal: bumped after a saved routine, a
    referral answer, a sent quiz, a pregnancy change, saved allergies; the signal is read BEFORE the request so it fires
    even if the screen closed; Today and the alerts listen). `features/safety/` (`SafetyRepository`: Referral,
    PausedForSafety, UnsafeStep with `key`; `SafetyController`: both alerts at once, a failing one never blocks Today,
    numbered loads so an older read never wins, `askNow` = server asks and this question (reasons + paused steps) was not
    closed already, `choose` pause | continue, 409 `no_referral` re-reads). `RoutineBuilder.leaveOut(key)` waits for the
    first load ("Remove" on screen 40 opens the review with the step out; the USER saves, so steps no longer recommended
    are seen first). 4 deliberate breaks caught. 1,217 backend + 375 Flutter tests.
    3.2 screens (`features/safety/screens/safety_screens.dart`): 39 `showReferralSheet` / `ReferralSheet` (root
    navigator, scroll-controlled: reasons + the server's message + the steps it pauses, "Pause treatment (recommended)",
    "Continue my treatment", the clinic link; closes on an answer; closed without one = `closedWithoutAnswer`); 40
    `SafetyPausedScreen` (route `/safety/paused` above the tabs: server message, `UnsafeStepCard` = picture, product, why,
    "Choose another product" (pushes the review THEN screen 20 for that step: the user chooses, then saves; hidden when
    `mapping_id` is null) and "Remove" (confirm, then the review with `ReviewArgs(leaveOut:)`), "Nothing is paused",
    "Go to my profile"); `SafetyAlerts` (red cards at the top of Today: "Paused for your safety" → 40; "See a
    dermatologist" / "Treatment steps paused" with "Answer" / "Change my answer" + clinic link; opens 39 by itself only
    when Today is in front: tab selected, screen current AND nothing open on the root navigator, e.g. the new-badge
    dialog; Riverpod 3 already pauses widgets of hidden tabs / covered screens). 41: `FindClinicButton`
    (`core/widgets`, goes to the Map tab) on the changing-spot and severe alerts of "Your skin today". The shell passes
    `alerts` + `refreshAlerts` to `TodayScreen` and keeps `safetyProvider` alive with the tab (a lazy list rebuilds the
    cards on scroll: re-reads otherwise, found by a pending-timer test). `ChooseStepArgs` + `ReviewArgs` moved to
    `features/routine/routine_args.dart` (re-exported by routine_screens) so other features open those screens without
    importing them; `ReviewRoutineScreen` is stateful (`leaveOut`). Tests at 360x640 and landscape, 100 % and 200 %;
    6 deliberate breaks caught (the first "never over another screen" test did NOT catch its break: Riverpod's pause
    did the work; the dialog test was added). 391 Flutter tests.
    3.3 real run (2026-12-09, temporary copy `skincare_app_run33`, dropped after, 0 server errors): quiz retaken IN the
    app with severe acne = yes → result alert → Today opened 39 by itself → Pause (step "paused") → "Change my answer"
    → Continue (Today reloaded); pregnancy yes → retinol card → 40 → Remove → review → save; fragrance allergy → 40
    "Choose another product" → 20 → save; changing spot → 19 alerts + clinic button → Map tab; 200 % text + landscape.
    Fixed (each with tests that fail on the old code): **a paused step with NO safe product left** (during a pregnancy
    every anti-aging product is a retinoid, so the step is skipped) opened an empty "This step changed" screen →
    `GET /me/routine/paused` steps + `can_choose_another` (the recommendations still offer that step) + `note` (server
    text); the app shows only "Remove" and the note. **"You chose to continue" with nothing left to pause** (a routine
    saved since then has no treatment for the reason) → the CONTINUED message only while the routine has such a
    treatment step (`referral_service.State.treatment`), so no card, as for a user who saved after the referral (the
    "Your skin today" alert stays). Two stacked clinic buttons on screen 19 → one, on the first alert. Noted, not
    changed: in landscape at 200 % the review's list window is small (message + button pinned; it scrolls). Open
    question for the student: a saved cleanser whose rule changed (acne cleanser → oiliness cleanser after severe acne)
    leaves as "No longer recommended" and the new Cleanse starts OUT ("Add"), so a user who does not notice saves
    without a cleanser (Step 1 behaviour). 1,220 backend + 394 Flutter tests.
    PR #34 squash-merged 2026-12-10, tag `phase5-step3`.
  - Bug `mostafa/bug/phase5-step1-base-step-swap` (2026-12-10, the student's design: a SWAP card, not a silent add):
    a saved cleanser / moisturizer / sunscreen whose recommendation changed (other rule, same time of day and kind,
    `baseCategories` in routine_builder) is never lost: the new step starts IN with no product and
    `StepDraft.replaces` = the old step (not listed again under "No longer recommended"); the review shows
    "Cleanse: new product suggested", old product struck through → the new Top pick, why, "Replace" (Top pick) /
    "Choose another" (screen 20 with the reason; "I don't have it yet" as usual); save blocked until chosen
    (`RoutineBuilder.chooseSwaps`); the row then says "Replaces ...". Keeping the OLD product is not offered on
    purpose (e.g. the salicylic-acid cleanser after severe acne goes against "gentle products only"; an own product
    with its warnings stays possible). Treatment steps unchanged ("Add"). App only, no server change. Real run
    (temporary copy, dropped, 0 server errors): severe acne → 2 swap cards → Replace + Choose another → both
    cleansers saved (checked in the DB). 3 deliberate breaks caught. 1,220 backend + 400 Flutter tests.
  - Step 4 (calendar, screens 31-32, branch `mostafa/feature/phase5-step4-calendar`, app only): the student chose our OWN
    month grid (not table_calendar). `features/calendar/` (`CalendarRepository`: event times kept as the server's WALL
    CLOCK, so an event stays on the day the server grouped it in; times sent with the phone's offset for that date
    (`withOffset`; the profile zone follows the phone); PATCH sends only changed fields, empty notes = null;
    `CalendarController`: one month at a time, numbered loads, arrows / swipe within 5 years (the events limit), a saved
    event's day is shown afterwards; the tab re-reads on return (hidden tabs have tickers off) only if nothing was read
    while hidden; `EventEditorController`: 404 `calendar_event_not_found` = "already deleted", 422 `invalid_event_time`
    under the date, a double tap sends once). Grid Monday first; routine marks by SHAPE (filled = all done, light = some,
    grey ring = missed), today = teal ring, chosen day = rounded square, peach dot = event (cancelled appointments do not
    count); every day is read out in words. Appointments are shown (cancelled crossed out + tag) but open nothing until
    Step 6. "Add to my phone's calendar" = `GET /me/calendar.ics` → share sheet (`share_plus` 13, BSD, behind
    `core/device/file_sharer.dart`); MOVED from screen 32 to 31 (an event being typed would be missing from the file) and
    worded truthfully ("appointments and personal events": the server exports no routine days). Date texts in one place
    (`core/format/date_text.dart`, used by Today, Profile, inbox, Calendar). Real run (2026-12-10, temporary copy
    `skincare_app_run4`, dropped, 0 server errors): marks matched the DB, create / edit / delete checked in the DB, share
    sheet with `skincare-calendar.ics` (no calendar app on the emulator: check Google / Samsung Calendar on the real
    phone in Phase 6), 200 % text, landscape, server off. Noted, not changed: Material's date picker starts on Sunday
    (en_US) while our grid starts on Monday. 437 Flutter tests (11 deliberate breaks caught).
    **Time sheet (the student's choice, 2026-12-10):** Android's round clock was disliked; 5 AM / PM designs in
    `Final Year Project\Documentation\Phase 5 Step 4 - Time Picker Designs (AM PM).pdf`, Option 3 chosen:
    `features/calendar/screens/time_sheet.dart` (tap only: AM "before noon" / PM "after noon", a grid of 12 hours,
    minutes every 5; a saved odd minute such as :32 is kept until another is tapped; Cancel / Done pinned). The
    CALENDAR now writes times on the 12-hour clock ("4:30 PM", `hourMinuteText` / `clockText` in date_text); the
    Profile reminder times are NOT changed (the student's decision). 441 Flutter tests (7 more breaks caught).
    PR #36 squash-merged 2026-12-10, tag `phase5-step4`.
  - Step 5 (map, screens 35-37, branch `mostafa/feature/phase5-step5-map`). Decisions (2026-12-10): `flutter_map` 8.4
    (BSD) + latlong2 + OSM tiles, `url_launcher` 6.3 (BSD) behind `core/device/link_opener.dart`; Directions = open
    Google Maps (`https://www.google.com/maps/dir/?api=1&destination=lat,lon`); in-app turn-by-turn not realistic, a
    route preview (OpenRouteService / OSRM) = possible extra after the scope (not agreed). 5.1 logic:
    `features/map/data/places_repository.dart` (PlaceFilter clinics | pharmacies, `placeType`, PlaceMarker, MapArea,
    NearbyPlace, PlaceDetail with `phoneNumbers` split on `;,/`, FoundPlace), `place_text.dart` (distances, OSM hours
    in words, `openStatus` "Open until 21:00" / "Closed · opens 08:00" / null when a rule is not understood, PH never
    guessed; tel / directions / website links, haversine), `controllers/map_controllers.dart` (`PlacesMapController`:
    named so because flutter_map exports `MapController`; numbered loads, the last filter stays on, a hidden kind
    closes its card; NearbyController: 10 km then 50 km; PlaceSearchController: 2+ letters, 350 ms wait, numbered;
    `placeDetailProvider` without automatic retry). Backend `GET /places/search?q=&type=&lat=&lon=&limit=` (every word
    ILIKE with `\ % _` escaped, closest to lat/lon first else by name, 422 `search_too_short`; 1,230 backend tests).
    5.2 screens: `map_screen.dart` (35: tiles via `mapTilesProvider` (tests: `test/support/fake_map.dart` BlankTiles),
    places asked 300 ms after the map stops, start Beirut zoom 15, no rotation, search box + results, filter chips,
    "Show as list", "Zoom in" when truncated, my location (approximate), the tapped place's card; the top / bottom
    boxes scroll with `hitTestBehavior: deferToChild` so their empty parts stay the map: found by the tests),
    `place_sheet.dart` (36: hours, address, phones, website, Call + Directions, out-of-date note, "Improve this place
    on OpenStreetMap", a closed place said plainly), `nearby_screen.dart` (37: from "Show as list" = map centre, or
    `/map/nearby?type=pharmacies` = the user's location from the chosen product's "Find pharmacies nearby" on screen
    20). `core/map_request.dart` (`mapRequestProvider`): "Find a clinic near me" shows clinics only AND moves the map
    to the user, used once. Android `<queries>` for tel / https VIEW intents.
    5.3 real run (2026-12-11, temporary copy `skincare_app_run55`, dropped, 0 server errors): real tiles and pins,
    permission (approximate only), search, "Open until 21:00" from real hours, Call (dialer filled, nothing called),
    Directions (Google Maps with the destination), list, clinic button, 200 % text, landscape. Fixed (tests fail on the
    old code): start zoom 14 → 15 (pins piled up), tapped pin drawn on top, hidden kind closes its card, clinic button
    locates, product link on the chosen product only. Noted, not changed: in landscape at 200 % the boxes cover most of
    the map (the bottom box scrolls); the first opening took ~10 s on the emulator's debug build (server 30 ms: re-check
    on the real phone in Phase 6); flutter_map prints its OSM tile-policy warning (light use only: limitation, CLAUDE.md
    Step 10). 476 Flutter tests (10 + 4 deliberate breaks caught).
    PR #37 squash-merged 2026-12-12, tag `phase5-step5`. Daily summary Day 22 (11 December 2026) written.
  - Bug `mostafa/bug/phase5-step5-nearby-details` (2026-12-12, missed design of screen 37): `GET /places/nearby` places +
    `opening_hours`; the list rows (`NearbyRow` in map_widgets) = name, open status ("Open until 23:00" green / "Hours
    not listed" / "See opening hours" when the rules are not read), distance on the right, the kind only in a mixed
    list, one sentence for screen readers; from a product, `/map/nearby?type=pharmacies&product=<name>` → note
    "<product> is available in pharmacies. Call ahead to check it's in stock." (`NearbyArgs.product`, not part of the
    equality). Real run: most Beirut pharmacies have no hours in OSM (said honestly). Emulator note: after a restart
    `adb emu geo fix` was ignored (GPS stayed at Google HQ, California): use the map's "Show as list" instead.
    PR #38 squash-merged 2026-12-12. 1,231 backend + 477 Flutter tests.
  - Step 6 (appointments, screens 33, 34, 38, branch `mostafa/feature/phase5-step6-appointments`, app only: the
    Step 10 endpoints were complete). Entrance = a "My appointments" card on the Calendar tab (the student's choice)
    + "I booked an appointment" on the place sheet of clinics / doctors / hospitals (never pharmacies) + an appointment
    row of the calendar opens it (`/appointments/view?id=`). 6.1 logic: `features/appointments/data/
    appointments_repository.dart` (times shown in the phone's local time, sent with `withOffset` (moved to
    core/format/date_text); update sends only changed fields by minute, nothing changed = no request; the place
    cannot change: the server's PATCH has none) + `controllers/appointments_controllers.dart` (AppointmentsController:
    both lists at once, numbered loads, a failure of either = "No connection"; AppointmentActionsController (busy id,
    one action at a time; `appointment_not_found` / `appointment_closed` said plainly + re-read); AppointmentEditor
    (double tap sends once; `invalid_appointment_time` under the date, `place_not_found` / `not_a_clinic` on the place);
    `appointmentErrors` = the server's limits (the phone's last day is today + 364, a little stricter than the server's
    exact 365 days); `nextReminderText` (24 h / 2 h, a reminder whose moment passed is skipped, as the scheduler
    does); `appointmentProvider(id)`; `core/appointments_signal.dart` makes the Calendar, the list and the page re-read
    after any change). 6.2 screens (`features/appointments/screens/`): 33 Upcoming / Past (SegmentedButton), card =
    date badge, place, "Thursday · 4:00 PM · Dr. Khoury", next-reminder tag, notes, "Call to reschedule" (first number,
    `phoneNumbersIn` now shared in place_text), More menu (Change / Cancel appointment (asks; says the clinic is not
    called) / Delete); a scheduled one whose time passed asks "Did you go?" (Mark as done / I didn't go = cancelled);
    38 photo + "Find a clinic" (`FindClinicButton(teal:, text:)`) + "Add an appointment" (not in the deck, kept so a
    user can record without the map); 34 place card (search sheet of clinics only; "Change" only while adding),
    date, the AM / PM time sheet (MOVED to `core/widgets/time_sheet.dart`: features never import each other's
    screens), doctor, notes, the reminder line said truthfully (24 h + 2 h / only 2 h / none / reminders off), pinned
    "Save appointment", discard question; from the map the snack bar has "View". `AppointmentArgs` in
    `features/appointments/appointment_args.dart` (the map opens 34 without importing it). Real run (2026-12-12,
    temporary copy `skincare_app_run6`, dropped, 0 server errors): screen 38, Find a clinic, the place sheet link, add
    (stored 14:30 UTC = 4:30 PM Beirut), call (dialer filled), change (only the time), "Did you go?" (an appointment
    moved to yesterday in the DB), mark as done, the calendar row → page → cancel → delete, 200 % text, landscape.
    Fixed (tests fail on the old code): the extended "+ Add" took the theme's CircleBorder and cut its word off (now a
    StadiumBorder); screen 38 title in Lora; "Did you go?" buttons side by side, the menu beside the place on cards
    without a Call row. Noted: in landscape at 200 % screen 34's scrolling window is small (it scrolls). 55
    appointment tests, 532 Flutter tests (8 + 10 + 4 deliberate breaks caught). Push taps → the matching screen = Step 7.
    PR #39 squash-merged 2026-12-12, tag `phase5-step6`.
  - Step 7 (a tapped push / inbox row opens its screen, branch `mostafa/feature/phase5-step7-push-taps`). Decisions
    (2026-12-12): an appointment reminder opens THAT appointment; an old forecast opens today's forecast screen (old ones
    are not kept, the student's choice). 7.1 backend (no migration): appointment reminders save `details.appointment_id`;
    `NotificationOut.appointment_id` (a whole number from details, else null) and the FCM data carries it as a string
    (`notification_service.push_data`). 1,238 backend tests. 7.2 app: `core/push/notification_route.dart`
    (`notificationTarget(type, appointmentId:)`: reminder → the Today TAB (`go`), weather_alert → /forecast,
    achievement → /streak, appointment_update → /appointments/view?id= (the list without an id), unknown kind → stays
    in the inbox), used by a tapped push (app.dart `_openOnTabs`, still waits until the router has settled) and a
    tapped inbox row (screens open above the inbox, Back comes back to it; the row is marked read as before).
    `PushMessage` / `AppNotification` read `appointment_id`. Tests count offstage pages too (a duplicate pushed under
    the visible one was not seen at first). 537 Flutter tests (11 deliberate breaks caught).
    7.3 real run (2026-12-12, temporary copy `skincare_app_run7`, REAL FCM, reminders by `run_scheduler_once --now`,
    dropped, 0 server errors): appointment reminder with the app open → that appointment; evening reminder with the app
    in the background → Today; forecast with the process ended → forecast (real Open-Meteo), Back → Today; a badge sent
    through `notify` + `push_all` (the real path needs 3 complete days) → Streak and badges; every inbox row → its
    screen and Back → inbox. Nothing to fix. Emulator note: a heads-up banner disappears after a few seconds: tap the
    notification in the shade (`adb shell cmd statusbar expand-notifications`); `am kill` does not end the app, use
    `run-as com.mostafanassar.skincare kill -9 <pid>`.
    PR #40 squash-merged 2026-12-12, tag `phase5-step7`.
  - Step 8 (integration, branch `mostafa/feature/phase5-step8-integration`, 2026-12-12/13). 8.1 journey tests: the
    PretendServer learned daily care in `test/journeys/pretend_care.dart` (`part of` pretend_server.dart: a 4-product
    catalogue, saved routine with today's ticks moved by (time, mapping), logs / streak / badges, the retinol step's days
    = today +0/+2/+4 so no weekday dependence, pregnancy → retinol unsafe with no other product, calendar, place search,
    appointments; `notify(appointmentId:)`). 3 new journeys (10 in total): first routine built, ticked, streak + calendar
    mark, kept after a restart; pregnancy declared after saving → Paused for your safety → Remove → save; appointment from
    the calendar → its reminder tapped → that appointment → cancelled. 9 of 10 deliberate breaks caught (the routine-saved
    signal is covered by the tabs' re-reads). 8.2 real run (temporary copy `skincare_app_run82`, dropped, 0 server errors
    in 189 requests): new account → quiz → 7-step routine → all ticked (1-day streak) → forecast (`run_scheduler_once`)
    and tips → fragrance allergy paused both moisturizer steps → another product chosen (DB checked) → personal event →
    appointment from the map (stored 16:30+02 = 4:30 PM). **Fixed:** Flutter 3.47 keeps a SnackBar with an action open
    until tapped (`persist` defaults to true): "Appointment added · View" followed the user to other tabs → `persist:
    false` + 6 s on that one and the notifications-refused note (tests fail on the old code); every new SnackBar with an
    action must do the same. 8.3 accessibility: every Phase 5 screen at 200 % text OK, icon-only buttons and calendar days
    have spoken names; landscape at 200 % = small scrolling windows (known, accepted). 8.4 hosting decided (see
    "Hosting"). 8.5 `Final Year Project\Documentation\Phase 5 Summary (Daily Care).docx` (6 pages, same layout as Phase 4).
    541 Flutter + 1,238 backend tests. PR #41 squash-merged 2026-12-13, tag `phase5-step8`.
- **Phase 5 COMPLETE on 2026-12-13** (Steps 1-8 + 2 bug fixes; 541 Flutter + 1,238 backend tests). Next: Phase 6 Step 1
  = deployment (Oracle A1 + Supabase, Frankfurt), then scans in the app, privacy notice, real phone, release APK. Model
  improvements (if the professor asks) = their own branch from main at any time before the defence.
- **Phase 6 Step 1** (deployment, branch `mostafa/feature/phase6-step1-deploy`, 2026-12-13/14): hosting changed to the
  laptop + ngrok (see "Hosting" and "Production"). 1.1 ngrok account + agent 3.39 (winget's package installs 3.3.1:
  `ngrok update`). 1.2 production DB + login, passwords, PostgreSQL hardened, migrations, 1,338 places, 32 picture
  links. 1.3 production checks + hidden docs (backend) and `User-Agent: SkinCare/<pubspec version>` (`appUserAgent` in
  api_client.dart, checked against pubspec by a test). 1.4 start script, backups, migration check. 1.5 real run through
  the tunnel (emulator, `adb reverse` removed; debug APK built with `--dart-define=API_BASE_URL=https://fame-...`): real
  sign-up + Gmail code, quiz, routine, tick, real FCM reminder (`run_scheduler_once --now` with the production env), Google
  sign-in linked to the email account, 0 server errors; a dev login is refused by production (own JWT secret). **Fixed:**
  with the server off ngrok answers (404 ERR_NGROK_3200 / 502 ERR_NGROK_8012, header `Ngrok-Error-Code`) and Today said
  "Something went wrong… tell us the code" → `ApiException.serverOffline` (a connection problem, never a sign-out),
  `problemTitle`, `isServerOffline`, and ONE error page `ErrorState.forFailure` on every screen (Today and screens 28-30
  had ignored the failure kind). Test answers `ngrokEndpointOffline` / `ngrokBackendStopped` in fake_backend.dart.
  Open (the student's decision: later, not an obstacle): sign-up 4.2 s, verify-email 2.0 s, `/auth/google` 6.6 s on the
  production server (same as Phase 4). Not yet tested: a scan through the tunnel (scan screens = later in Phase 6).
  1,266 backend + 551 Flutter tests. PR #42 squash-merged 2026-12-14, tag `phase6-step1`. Daily summary Day 24
  (14 December 2026) written. Branch of Step 2: `mostafa/feature/phase6-step2-scans`.
- **Phase 6 Step 2** (scans in the app, screens 42-52 of deck v2, 2026-12-14/15). Decisions: own camera screen with
  the `camera` package (CameraX, option A) + "Choose from gallery" (`image_picker`, Android's photo picker; cached copies
  deleted after reading; RECORD_AUDIO / storage permissions removed with `tools:node="remove"`); a FIXED hint "Fit your
  face inside the oval" (no ML Kit); scan consent recorded on the server (choice B), withdrawing stops only NEW scans
  (existing scans stay); consent + privacy notice texts approved 2026-12-14 with NO contact line (the student's decision).
  2.1 backend: `scan_consent_service` (VERSION 1, 7 points; `require` = 403 `scan_consent_required` details.version,
  checked BEFORE the photo body is read; `agree` 409 `consent_outdated`, idempotent; `withdraw`), `GET/POST/DELETE
  /me/scan-consent` (no-store), public cached `GET /privacy-notice` (`privacy_notice_service`, 7 sections, updated
  2026-12-14); tests agree through an autouse `agreed` fixture in tests/scans and `Person.agree_to_scans()` in journeys.
  `GET /me/scans` items + `spot_count` (drawn spots), `GET /me/scans/{id}` + `dermatologist_message` on a severe scan.
  2.2 app logic: `core/device/face_camera.dart` (FaceCamera / PhotoPicker behind providers; tests: FakeFaceCamera /
  FakePhotoPicker), `features/scans/` (ScansRepository: the request body IS the photo, 2 min send / 90 s answer limits,
  upload progress; ScanConsentController, ScanSender phases, ScansListController, ScanDetailController reads a just-taken
  scan from `justTakenScansProvider` (no provider change during build), scanProgressProvider).
  2.3 screens 42-47 (`/scan/new` = ScanFlowScreen: agreement, tips, camera with oval + switch + lifecycle, check, analysing
  with the real upload %, refused with the server's problems). 2.4 screens 48-52 (result with marks on/off, severe =
  dermatologist card + clinic button, "See my updated routine"; about; My scans = the Scan tab with pages; progress
  30/90/365 days with trends; no scans yet) + Profile rows "Scan agreement" (date, points, withdraw after a question) and
  "Privacy notice"; `showNewBadge` moved to core/widgets. A scan never changes the routine by itself: the recommendations
  follow the new concerns and the review screen shows what to add / remove / swap (a "what changed" card on the result
  was discussed and dropped for now, the student's decision 2026-12-15: an extra after the scope).
  2.5 real run (2026-12-15, PRODUCTION through ngrok, emulator WINDOW, the student's own selfie with permission): consent,
  scan, result, list, progress, about; 0 server errors. The emulator keeps the laptop CPU at ~93 %, so a scan took 48-71 s
  (pimple finder 30-38 s; the same analysis alone on the laptop: 18 s with model loading): re-measure on the real phone.
  A connection cut after ~60 s of silence made the first scan say "No connection" although the server SAVED it; "Try
  again" saved a second one (duplicate after a lost answer: the student chose not to fix it). Both scans deleted in the
  app; the photo queue ran at the next 5-min tick; Cloudinary checked: 0 private photos left; the local `draw_scan` copy
  deleted. **Windows Defender** quarantined ngrok 3.39.14 as `Trojan:Win32/Kepavll!rfn` (reputation detection; the old
  3.3.1 passed): reinstalled from winget + `ngrok update`, signature checked (Valid, EV, ngrok, Inc.), a ONE-file Defender
  exclusion added by the student as Administrator; the start script runs `ngrok version` first and stops with a clear
  message (deploy/README.md "Windows Defender and ngrok"). Fixed after the run (the student's notes): the calendar day
  number sits in the MIDDLE of the chosen-day square (Stack, cells 8 px taller; test fails on the old code); **the
  appointment place is optional** (migration 0023; reason: only 33 doctors and no dermatology in OSM Lebanon): card title =
  place, else doctor, else "Appointment"; reminders "With Dr. X, tomorrow at ..." / "Your appointment is tomorrow at ...";
  calendar / .ics without LOCATION; the place still cannot change after saving. Emulator notes: closing the launcher's
  emulator restores its old snapshot (an old app copy, pushed photos gone: reinstall); `monkey` may leave the app behind
  the launcher (use `am start -n com.mostafanassar.skincare/.MainActivity`); a fresh install asks for the notification
  permission again (normal). Production DB: 0022 applied; **0023 at the next server start (answer y)**. 1,303 backend +
  617 Flutter tests. PR #43 squash-merged 2026-12-15, tag `phase6-step2`; daily summary Day 25 (15 December 2026)
  written. The AI model improvement (the professor's request) runs in a SEPARATE session and worktree
  (`C:\dev\SkinCare-APP-models`, branch `mostafa/feature/phase3-step7-model-improvement`): never touch ml/,
  skin_ai/, scan_rules.py or the server models from this one.
- **Phase 6 Step 3** (real phone, branch `mostafa/feature/phase6-step3-real-phone`, 2026-12-25): Galaxy J7 Pro
  (SM-J730F, Android 9 / API 28, 32-bit armeabi-v7a only, ~2.9 GB RAM, Google Play services), adb without an extra
  driver; debug APK (257 MB) through the production tunnel. The student's notes from the first test, fixed one by one:
  (4) an own product with an allergy / pregnancy ingredient: the warning came only AFTER saving with no way back →
  the review row shows the server's warning (`RoutineBuilder.ownWarnings`, checked through
  `/me/routine/own-product-check` at load and after the own product is chosen) and Save asks first
  (`confirmUnsafeOwnProducts`: "Go back and change it" = nothing saved / "Save anyway"; a failed check lets the save go
  on, which checks again). (6) "No connection" now and then, "Try again" always worked, nothing in the server log = a
  request sent on a connection the network had closed → `ApiClient.send` sends it ONCE more after 300 ms, only for
  that error (`isDeadConnection`: "connection closed / reset", broken pipe; never "refused", no internet or a timeout)
  and only when repeating changes nothing: GET / PUT / PATCH / DELETE and POSTs marked `repeatable: true` (a tick, the
  own-product check); never a scan, a sign-up or another POST. Test answer `FakeAnswer.deadConnection()`.
  (2) the map's "my location" was ~1 km off (approximate permission only) → `ACCESS_FINE_LOCATION` added (Android 12+
  users may still pick approximate), `DeviceLocation.current(precise: true)` for the map and the nearby list (best
  accuracy; a last known position only if at most 2 min old), the forecast keeps `current()`. The precise position
  stays ON the phone: every coordinate sent to the server is rounded to 2 decimals (`roundedForServer`, ~1 km: the
  location save, /places/nearby, /places/search; before, 5 decimals were sent), so the privacy notice stays true; the
  nearby list is re-measured on the phone from the precise position and re-sorted (`closestFirst`).
  (1) the reminder times still used Android's round clock → the approved AM / PM sheet (`showTimeSheet(title:, pm:)`:
  `pm` locks the half of the day, morning = AM only, evening = PM only, the server's rule; the other half is greyed),
  and every reminder time is written on the 12-hour clock (`ClockTime.label` "9:00 PM"; `ClockTime.text` "21:00"
  stays what the server receives): Reminders, Today's card ("Skin forecast 11:00 AM"), screen 24. At > 130 % text the
  time sits under "Morning" / "Evening" (beside it, "9:00 PM" ran off a 360 px phone at 200 %: found by a test).
  (3) no way to skip a step while choosing the first routine → "Skip this step" under "Choose · i of N" (screen 20 in
  the walk): a treatment is skipped at once, a cleanser / moisturizer / sunscreen asks first (`confirmLeaveOut`, also
  used by the review's "Leave this step out"; "Keep this step" / "Skip it"; text to be checked by the student); a
  skipped step waits on the review under "Not in your routine · Add"; "Choose" on a step skipped before takes it again.
  (5) personal events: an optional map place of ANY kind (pharmacies too) and "Remind me 2 hours before" (on by
  default) → migration 0024; `POST/PATCH /me/calendar/events` + `place_id` (PATCH null clears; 404 `place_not_found`
  for an unknown / inactive place) + `remind`; events answer `place` + `remind`; `.ics` LOCATION + a 2 h alarm when on;
  `scheduler_service.due_event_reminders` (2 h before, skipped if created after that moment, key
  `event-2h:{id}:{UTC time}`, details.event_id, title "📅 In 2 hours" to be checked by the student), push channel
  "appointments" (now named "Appointments and events" in the app), TTL 2 h. App: screen 32 place card (search sheet of
  every kind, Choose / Change / Remove) + switch, "less than 2 hours away, so no reminder" said; a tapped event
  reminder opens the Calendar tab (on today, no screen reads one event by id). 1,317 backend + 636 Flutter tests.
  All six re-tested on the phone by the student (2026-12-25: "all working well"); production at 0024; test scans
  deleted in the app, photo queue emptied by the 5-min job, Cloudinary 0 private photos. **Speed measured on the
  RELEASE APK in Step 4, no profile build** (the student's decision: same speed, built anyway). The USB cable is only
  for installing; the app works anywhere while the laptop server runs. Daily summary Day 26 (25 December 2026) written.
  PR #44 squash-merged 2026-12-25, tag `phase6-step3`. Branch of Step 4 (release APK + speed on the phone):
  `mostafa/feature/phase6-step4-release`.
- **Phase 6 Step 4** (release APK). 4.1 (2026-12-25): release key `C:\SkinCareData\secrets\skincare-release.jks`
  (PKCS12, RSA 2048, alias `skincare`, valid to 2056) + `key.properties` there (random 40-char password, never printed;
  the student keeps a backup copy elsewhere: losing it = the app can never be updated). `build.gradle.kts` reads it
  (`SKINCARE_KEY_PROPERTIES` overrides the path; in .kts write `import java.util.Properties`, since `java.` is Gradle's
  java extension) and a release build WITHOUT it stops with a clear message (never debug-signed). Release SHA-1
  `D9:80:FE:AA:2E:BB:86:3C:0C:16:D7:56:C7:B9:B5:43:3A:65:10:D0` (public; needed for the release Google sign-in client).
  Release APK 62 MB (debug 257 MB); the first release build took ~10 min.
  4.2 (2026-12-25): Android OAuth client "SkinCare Android (release)" (package + release SHA-1) created by the student;
  the debug client stays. 4.3: `Desktop\SkinCare-1.0.0.apk` sent to the phone by Telegram, installed WITHOUT a cable
  (debug app uninstalled first: other key), Google sign-in works; the student found the release version fast. Server:
  `/auth/google` 4.8 s (was 6.6 s), /places ~10 ms, 0 server errors. **No timed speed tests** (the student's decision,
  2026-12-25: checked by use). Still open: Google consent screen in Testing (only listed test users can use the
  Google button; email sign-up is open to anyone). **The student chose B = publish it "In production", LATER: after Phase 7
  and any extra features** (before the defence; basic scopes, no review expected).
  PR #45 squash-merged 2026-12-25, tag `phase6-step4`.
- **Phase 7 planned and approved 2026-12-27 (React admin website, code in `admin/`).** Steps, each on its own branch
  `mostafa/feature/phase7-step<N>-...`: 1 design deck (approved by the student BEFORE any React code) + project setup +
  Vercel ↔ ngrok connection tested for real · 2 login, roles checked on the server, audit log, admin accounts · 3
  ingredients + conflicts, with the safety refresh of ALL affected users' routines · 4 products + review list
  (`product_suggestions`) · 5 rules · 6 weather tips + badges · 7 users + privacy notice update · 8 dashboard + reports ·
  9 integration + Phase 7 summary. If time gets short: Steps 1-5 are the core; saved report filters go first.
  - Tools: React + TypeScript + Vite, React Router, TanStack Query, Mantine (teal). Vercel hosts only the pages; the data
    comes from the laptop, so the site must say "The server is off" when it is.
  - ngrok shows its warning page to browser GET requests, `fetch` included: the site sends the header
    `ngrok-skip-browser-warning`, which CORS `allow_headers` must list; `CORS_ORIGINS` = the exact Vercel address. How
    ngrok treats the OPTIONS preflight is not documented: test it in Step 1.
  - Login: access token in memory, refresh token in `sessionStorage` (cookies between the two sites are often blocked) +
    a strict content security policy.
  - **Admin login locks for 15 minutes after 5 wrong passwords (admins only; app users keep no limit, as decided).**
  - Roles: super_admin = everything; moderator = content, but no admin accounts and no disabling users; clinic_manager =
    no access (today `CurrentAdmin` checks no role).
  - **An admin sees account data only (name, email, sign-up date, active or disabled, number of scans), never photos, scan
    results, pregnancy, allergies or notes.** Reports = totals only, very small groups hidden. The privacy notice must
    say what an admin can see before the Users page goes live.
  - Vercel Hobby is free for personal, non-commercial use; whether sign-up asks for a card is not confirmed: if it does,
    stop (the backend can serve the site itself).
  - Possible extra after the scope: a "try the rules" page (the routine for an invented user).
  - **Phase 8 = future features and app updates (the student's decision, 2026-12-30):** after Phase 7 everything that would
    be added or changed in the app is discussed there first, then planned. No app change and no new APK in Phase 7.
    Waiting for it: the app draws the badge's picture (`icon_url`, already read by the app: tiles of
    `today_more_screens.dart` grey and pale when not earned, `new_badge_dialog.dart`, icon as fallback), then remove "until
    its next update" from `BadgePage.tsx`; proposed, not decided: the goal in words under badges not earned yet. The other
    "possible extra" notes in this file belong to the same discussion.
  - Step 1 (branch `mostafa/feature/phase7-step1-setup`). 1.1 design: `Final Year Project\Documentation\Phase 7 Step 1 -
    Admin Website Design.pptx` (23 slides, 19 numbered pages) APPROVED 2026-12-27; it is the reference for every admin
    page. Rules: red = safety only (disabled / locked / not saved = amber); ingredients say "Not flagged", never
    "allowed in pregnancy"; groups under 5 users = "fewer than 5"; moderators cannot read the audit log; the audit log
    names users by number only. A demo database with invented users may be prepared in Step 9.
    1.2 project (2026-12-27): `admin/` (see its README): `src/api/client.ts` (`apiGet`; ApiError = the backend's error;
    ServerOfflineError = no answer or an answer that is not ours, e.g. an ngrok page), `src/theme/`, `components/ServerOff`
    (design page 3), a temporary connection page until the login of Step 2, `vercel.json` (content security policy;
    `connect-src` = the ngrok address). `react-router` 7 + `jsdom` 29: the next versions need Node 22.22 (laptop 22.19).
    Backend CORS allows `ngrok-skip-browser-warning`. Checked in Chrome with the real security headers and a local
    backend on and off. 17 admin + 1,318 backend tests. Checks: `npm run lint`, `npm test`, `npm run build`.
    1.3 real connection (2026-12-27): the site is https://skincare-admin-nine.vercel.app (Vercel Hobby, project root
    `admin/`; Vercel builds its PRODUCTION BRANCH setting: the step branch for this test, `main` after the merge).
    `CORS_ORIGINS` in backend-production.env = exactly that address. Checked through the real tunnel: ngrok passes the
    OPTIONS preflight on to our server (200, our header allowed), another website gets 400 "Disallowed CORS origin", a
    GET without `ngrok-skip-browser-warning` gets ngrok's page (ERR_NGROK_6024); the site says "The server is on" / "The
    server is off" correctly (seen by the student). CORS is only a browser rule: the login protects the data (Step 2).
    PR #46 squash-merged 2026-12-27, tag `phase7-step1`; Vercel's production branch is `main` again (the student).
  - Step 2 (login, roles, audit log, admin accounts; branch `mostafa/feature/phase7-step2-login`). Parts: 2.1 roles + login
    lock · 2.2 audit log + admin accounts (backend) · 2.3 website pages · 2.4 real test. 2.1 done 2026-12-27:
    `core/admin_access.py` (`check_dashboard_access` at login, refresh and every request: 403 `account_disabled` /
    `role_not_allowed` for clinic managers); `CurrentAdmin` = super_admin or moderator, `CurrentSuperAdmin` = 403
    `super_admin_required` (role read from the DB each request, so a demotion works at once). Lock:
    `services/login_lock_service.py`, table admin_login_attempts (key = SHA-256 of the lower-case email, unknown emails
    too): the 5th wrong password answers 429 `login_locked` (details.retry_after); refused for 15 min even with the right
    password, which is not checked; an attempt is counted in ONE SQL statement and committed BEFORE the password check (20
    guesses at once = 5 checked); reset by a right password or 15 min without a try; tries while locked do not extend it.
    `python -m app.scripts.unlock_admin --email ...` lifts it (production: deploy/README.md). Accepted weakness: whoever
    knows an admin's email can lock that admin out (open sessions go on). 10 deliberate breaks caught.
    2.2 done 2026-12-27 (backend): `routes/admin_routes.py` (super admins only, `no-store`): `GET/POST /admin/admins`,
    `PATCH /admin/admins/{id}` (name, role, is_active; never the email), `PUT /admin/admins/{id}/password`; 409
    `own_account` (nobody changes their own role or status, so one active super admin always remains; both rows are locked
    and re-read, so two cannot disable each other at once), 409 `email_taken`, 404 `admin_not_found`; admins are never
    deleted. A password set by someone else is TEMPORARY (`must_change_password`): only `SignedInAdmin` routes work
    (/admin/auth/me, change-password), everything else 403 `password_change_required`. `POST /admin/auth/change-password`
    ends the other sessions and returns new tokens (403 `reauthentication_failed`, counted by the login lock; 422
    `same_password`). Audit log: `audit_service.record(db, admin, "admin.updated", area=, target_id=, label=, before=,
    after=)` BEFORE the commit of the change (saved together or not at all; refuses any "password" key; users by number
    only); `GET /admin/audit-log?q=&admin_id=&area=&days=&before_id=&limit=`; no way to edit it from the website, but
    someone with the database could (limitation); logins and IP addresses are not recorded. Every later admin change
    must call `record`. Tests in `tests/admin/`; 13 deliberate breaks caught.
    2.3 done 2026-12-27 (website): `src/auth/session.ts` (Session class outside React: access token in memory, refresh token
    in sessionStorage, ONE shared refresh, one retry on `unauthorized`, signs out only on `invalid_refresh_token` /
    `account_disabled` / `role_not_allowed`, a late refresh after a logout is thrown away and revoked), `RequireAdmin`,
    `Shell` (menu per role; a page enters the menu in the step that builds it), pages 1-3, "Choose your password" (not in the
    deck, approved 2026-12-27), 18, 19 and a temporary Start page (dashboard = Step 8). Audit texts for the website =
    `src/pages/auditText.ts` (each step adds its actions, areas and fields). Mantine's error colour is amber here (red =
    safety only); use `PasswordField`, never Mantine's PasswordInput (it does not mark the field invalid for screen
    readers). Duplicating a tab copies the refresh token: both tabs are logged out at the second use (safe, limitation).
    Tests: `src/test/backend.tsx` (FakeBackend with single-use refresh tokens); 59 tests, 12 deliberate breaks caught.
    Vitest fails with "failed to find the current suite" when the folder is opened as `c:\...` instead of `C:\...`.
    Checked in Chrome with vercel.json's headers and a real local backend on a throwaway database.
    The backend suite may run in parallel parts: each part needs its own `TEST_DB_NAME` ending in `_test`
    (3 parts = about 1 min).
    2.4 real test by the student (2026-12-28, Vercel + ngrok + production, now at migration 0026, 0 server errors): first
    super admin created with create_admin, login, moderator added, temporary password replaced, disabled account refused at
    login (403) and enabled again, 5th wrong password = 429. Not repeated online, covered by automated tests only: the right
    password during a lock, and an open session ending when its account is disabled. To test a branch on Vercel: admin/README.md.
    PR #47 squash-merged 2026-12-28, tag `phase7-step2`.
  - Step 3 (ingredients + conflicts, branch `mostafa/feature/phase7-step3-ingredients`). Parts: 3.1 ingredients + safety
    refresh (server) · 3.2 conflicts (server) · 3.3 website pages · 3.4 real test. Decisions (2026-12-28): affected users get a
    push that never says why (lock screens); every admin may ADD a pregnancy flag, only a super admin may REMOVE one (or
    delete a flagged ingredient). 3.1 done 2026-12-28: `routes/admin_content_routes.py` (`CurrentAdmin`) `GET/POST
    /admin/ingredients`, `PATCH/DELETE /admin/ingredients/{id}`. Changing the flag without `confirm` = the real change, counted,
    then rolled back: 409 `confirmation_needed` (details effect pause | resume, users, steps, products; fewer than 5 users =
    null). `routine_safety_service.change_for_everyone` (reuse it in Step 4 when a product's ingredients change) pauses /
    resumes for all users in the same transaction as the flag and the audit line. Lock: users' requests take
    `ingredient_repository.hold_safety_data` (inside `snapshot` and the routine save), admins `lock_safety_data` first: a
    pregnancy declared or a routine saved at the same moment is never missed. Delete: 409 `ingredient_in_use`
    (details.used_by; the DB would delete allergies and conflicts silently). "Fragrance (Parfum)" and "Essential Oils" are found
    BY NAME by the filter: 409 `ingredient_protected` on rename / delete. Notification type `routine_paused` (0027): the
    installed app shows it in the inbox and opens the inbox on a tap. 1,429 backend tests, 19 deliberate breaks caught.
    Break scripts run on COPIES of backend/ + database/ in parallel, accept only `FAILED` (never `ERROR`: a copy that cannot
    start looks like a catch) and first check that an unbroken copy passes.
    3.2 done 2026-12-28 (no migration; dev DB at 0027): `GET/POST /admin/conflicts` {ingredient_ids: two, reason}, `PATCH`
    (reason only) / `DELETE /admin/conflicts/{id}`; answers `first` + `second` by name; 409 `conflict_exists` in any order, 404
    `conflict_not_found`. The reason is one sentence users read (a missing full stop is added). Saved routines are not touched:
    a change applies at the next save. 1,438 backend tests, 11 deliberate breaks caught.
    3.3 done 2026-12-28 (website): `pages/IngredientsPage.tsx` (pages 5-6; the edit form is a window over the list, then the
    number before saving), `pages/ConflictsPage.tsx` (page 7). Shared, reuse them: `api/useChange.ts` (send a change, re-read
    the lists + audit log), `components/Pager.tsx` + `paging.ts` (10 rows), `Notice` / `Tag` tone "alert" (red, safety only).
    Forms use `noValidate` (else the browser's own pop-up hides our message). 78 website tests, 16 deliberate breaks caught
    (copies in `admin/.tmp-breaks/`, which find node_modules above them; removed at the end). Real Chrome run on a throwaway
    database: 7 pregnant users paused + told, the not pregnant one untouched. Pictures: `Documentation\Phase 7 Step 3 -
    Ingredients and Conflicts Pages.png`.
    3.4 real test by the student (2026-12-28, Vercel + ngrok + production, now at migration 0027, 0 server errors): an ingredient
    of their own routine flagged on the website → push + red card on the real phone → flag removed → step back; a test ingredient
    and conflict added, the delete refused while the conflict used it, then both deleted; all six changes in the audit log.
    PR #48 squash-merged 2026-12-28, tag `phase7-step3`.
  - Step 4 (products + review list, branch `mostafa/feature/phase7-step4-products`). Parts: 4.1 products (server) · 4.2
    pictures + review list (server) · 4.3 website pages 8-10 · 4.4 real test. Decision (2026-12-28): every admin may make a
    product stricter; only a super admin may remove an ingredient from one or turn on "Offer to sensitive skin".
    4.1 done 2026-12-28 (no migration): `GET/POST /admin/products`, `PATCH /admin/products/{id}` (`ingredients` = the whole
    list [{id, concentration}]; `is_active` false = retired, never deleted; saved routines keep a retired product, but editing
    that step asks for another one). A changed list of ingredients asks first (409 `confirmation_needed`, effect also "both"),
    then pauses / resumes. `change_for_everyone(db, users, change)` now takes the USERS: `users_with_ingredients` for an
    ingredient, `users_with_product` for a product (an ingredient just added is in nobody's routine yet). Shared by both pages:
    `services/safety_change_service.py` (`confirm`, `tell`). 409 `product_exists`, `product_in_rule` (step cannot change while
    any rule uses it), `last_product_of_rule` (details.rules); 422 `unknown_ingredient`. A new product is offered to nobody until a
    rule uses it (Step 5). "Offer to sensitive skin" applies to new recommendations only (saved routines: known limit of 5.6).
    1,474 backend tests, 25 deliberate breaks caught. Possible extra after the scope: warn when the pasted INCI list names an
    ingredient that is not ticked.
    4.2 done 2026-12-28 (no migration): `PUT /admin/products/{id}/picture` (body = the JPEG / PNG file, max 10 MB, 422
    `picture_refused`, 503 `picture_unavailable`): a file, never a link (a server that opens any link can be sent to private
    addresses); decoded and written again at max 800 px (hidden data gone, transparency kept). Always a NEW random name
    (`skincare/products/admin-...`) and the old picture is never deleted, because development and production share one
    Cloudinary account. `GET /admin/suggestions` + `PATCH /admin/suggestions/{id}` {status: rejected | pending}: one row per name
    (capitals and extra spaces do not count), number of users, never who; `POST /admin/products` + `suggestion_id` marks it
    added in the same transaction (409 `suggestion_added`). `suggestion_repository.add`: a name already decided about keeps its
    decision (a rejected one no longer comes back at each save). `core/upload.read_body` is shared with the scans. For Step 7: the
    privacy notice must say that admins see the product names users type. 1,500 backend tests, 23 deliberate breaks caught; the
    real Cloudinary upload is checked in 4.4.
    4.3 done 2026-12-28 (website): `pages/ProductsPage.tsx` (page 8), `ProductPage.tsx` (page 9 as a full page: /products/new,
    /products/new?suggestion=4, /products/7), `ReviewListPage.tsx` (page 10; the menu shows the number waiting). The picture is saved
    as soon as it is chosen; leaving with unsaved changes asks first; a server that stops while saving never wipes the form.
    "No rule yet" = offered to nobody. Each ingredient has a concentration field (not in the deck). Shared: `components/
    SafetyQuestion.tsx` (the number before saving), `format.ts`; `apiSend` sends a File as it is. Found by the real Chrome run: after
    "Add to products" the form disappeared, because the list already said "added" (now read once, when the page opens). 103 website
    tests, 24 deliberate breaks caught. In Vitest, paste long texts instead of typing them (typing is slow and times out).
    Pictures: `Documentation\Phase 7 Step 4 - Products and Review List Pages.png`.
    4.4 online test (2026-12-28, Vercel + ngrok + production, no migration, 0 server errors): the safety pause and its return, and
    the review list, work; every product as before. The student's request after it: the picture is chosen ON the "Add a
    product" form (optional; previewed; sent right after the product is created; a refused picture keeps the product and says
    so, the product is never sent twice). The preview is a `data:` address: vercel.json's rules refuse `blob:`. FileButton must be
    reset after each choice, or the same file cannot be chosen again. Tests wait up to 5 s for something to appear (a busy
    laptop needs more than 1 s). 107 website tests, 9 more deliberate breaks caught.
    A real picture upload from the website to Cloudinary was NOT tried online (the student's decision).
    PR #49 squash-merged 2026-12-28, tag `phase7-step4`. Daily summary Day 28 (28 December 2026) written.
  - Step 5 (rules, branch `mostafa/feature/phase7-step5-rules`). Parts: 5.1 server · 5.2 website pages 11-12 · 5.3 real test.
    Decision (2026-12-30): only super admins change rules, moderators see them.
    5.1 done 2026-12-30 (no migration): `GET/POST /admin/rules`, `PATCH /admin/rules/{id}` (`products` = the whole list, best
    first; `days` = names; concern and kind of step fixed after creation; switched off, never deleted; levels mild / moderate
    only). Limits in `services/rule_limits_service.py`, details.problems = every reason: 409 `rule_without_product`,
    `product_wrong_step`, `product_is_medicine` (adapalene, benzoyl peroxide), `retinoid_too_often` (retinoids only in an evening
    treatment, max 3 days a week), `step_not_every_day` (only treatments have days off), `sunscreen_in_the_evening`,
    `rule_exists`. The 3 base steps (no concern): only products and texts change (`base_step_locked`), and one product must
    suit sensitive skin AND pregnancy (`base_step_without_safe_product`; retiring the last one = `last_product_of_rule`). An off
    rule is not checked (except the kind of product). Correcting a product's ingredients is NEVER refused because of a rule: the
    engine itself (`offered`, in `propose`) stops offering it there and the rule's `problems` say why. Retinoids and the two
    medicines are found BY NAME, so they are protected ingredients too. Saved routines change only when the user edits them.
    Limitation: the fixed text per concern may still name an ingredient whose rule is off. 1,554 backend tests, 45 deliberate
    breaks caught.
    5.2 done 2026-12-30 (website): `pages/RulesPage.tsx` (page 11), `RulePage.tsx` (page 12: /rules/new, /rules/7; "Move up / down"
    keeps the keyboard focus; moderators read only). Differs from the deck: "For" and "Step" are fixed after creation, a base
    step's locked fields are greyed out instead of refused, and Title, Kind of product and Short explanation were added (users
    read them). "Needs attention" + the reasons when a product breaks a limit. Shared: `components/LeaveQuestion.tsx` (unsaved
    changes; products too). A searchable Select that only ADDS must empty its `searchValue` itself (fixed on products too). A
    Mantine Select is always "readonly" in the DOM: test a locked one by opening it. 125 website tests, 47 deliberate breaks
    caught; real Chrome run on a throwaway database. Pictures: `Documentation\Phase 7 Step 5 - Rules Pages.png`.
    5.3 online (2026-12-30, Vercel + ngrok + production, no migration, 0 server errors): the list and a rule open.
    PR #50 squash-merged 2026-12-30, tag `phase7-step5`. Branch of Step 6:
    `mostafa/feature/phase7-step6-tips-badges`.
  - Step 6 (weather tips + badges). Parts: 6.1 server · 6.2 website pages 13-14 · 6.3 app draws the badge's picture
    (MOVED to Phase 8 by the student, 2026-12-30) · 6.4 real test. Decisions (the student, 2026-12-30): a badge's kind and goal are locked once anyone has earned it
    (its words can still be corrected); a badge can have a picture (none = the app's own icon); the form shows the badge as
    the app draws it. Moderators may change both pages.
    6.1 done 2026-12-30 (no migration): `GET/POST /admin/weather-tips`, `PATCH /admin/weather-tips/{id}`; `GET/POST
    /admin/badges`, `PATCH /admin/badges/{id}`, `PUT/DELETE /admin/badges/{id}/picture`. Both are switched off, never deleted.
    Tips: 409 `last_general_tip` (every weather keeps an active tip for any skin type, else a hot day would say "A mild day"),
    `tip_exists`. Badges: 409 `badge_goal_locked`, `badge_exists` (title), `badge_goal_exists` (two active badges, same goal);
    `users` null = fewer than 5. A switched-off badge now stays in `GET /me/achievements` for those who earned it (before, it
    disappeared). 422 `wording_not_allowed` (`services/wording_service.py`: disease, cure, medicine names...; a short list, it
    does not replace reading). `admin_picture_service.save` (was product_picture_service) serves products and badges (own
    folder, 400 px). A new badge goes to everybody who already reached its goal, at their next tick or scan. 1,618 backend
    tests, 53 deliberate breaks caught.
    6.2 done 2026-12-30 (website): `pages/WeatherTipsPage.tsx` (page 13, the form is a window), `BadgesPage.tsx` (page 14),
    `BadgePage.tsx` (/badges/new, /badges/7: form, picture, live preview). `components/BadgePreview.tsx` draws the app's two
    tiles (not earned, earned) and the "New badge" window: a change of `today_more_screens.dart` or `new_badge_dialog.dart` must
    be made there too; its sentences (`badgeText.ts`) are compared with `achievement_service.earned_text` by a test. A picture
    not earned yet is shown grey and pale (the app must do the same in Phase 8). Shared with products: `chosenPicture.ts`,
    `PictureButton.tsx`. The app never shows a badge's description today, so the form calls it "Goal in words" and says so. 145
    website tests, 53 deliberate breaks caught; real Chrome run on a throwaway database. Pictures: `Documentation\Phase 7 Step 6 -
    Weather Tips and Badges Pages.png`.
    PR #51 squash-merged 2026-12-30, tag `phase7-step6`. **6.4 not done yet: the online test of Steps 5 AND 6 is done together
    with Step 7's (the student's decision, no internet that day)**: a rule changed and put back, a weather tip changed and put
    back, the badge preview, a real picture upload to Cloudinary and "Use the app's icon". Vercel's production branch must be
    set to the step's branch for it, then back to `main`. Branch of Step 7: `mostafa/feature/phase7-step7-users`.
    Daily summary Day 29 (30 December 2026) written.
  - Step 7 (users + privacy notice, branch `mostafa/feature/phase7-step7-users`). Parts: 7.1 server · 7.2 privacy notice · 7.3
    website pages 15-16 · 7.4 online test of Steps 5, 6 and 7. Decision (2027-01-01): a short email when an account is disabled
    or enabled (the app only logs the person out; a clearer message in the app = Phase 8).
    7.1 done 2027-01-01 (no migration): `GET /admin/users?q=&status=active|disabled&limit=&offset=` (newest first, `total`;
    `q` = name, email or "#41" as in the audit log), `GET /admin/users/{id}` (every admin), `PATCH /admin/users/{id}`
    {is_active} (super admins). Account data only: `user_account_repository` reads 7 columns + the number of scans, nothing
    else leaves the database; a field added to `schemas/admin_users.py` must be in the privacy notice first. Disabling ends every
    session, deletes nothing, audit label "User #41"; 409 `email_not_confirmed` (an unconfirmed account is deleted after 24 h:
    the block would vanish with it). No push reaches a disabled account (`device_repository.list_for_user`): the "routine
    paused" push did; the inbox keeps it. Limitations: a disabled user can sign up with another email, and cannot delete
    their own account while it is disabled. 1,642 backend tests, 33 deliberate breaks caught.
    7.2 done 2027-01-01: privacy notice version 2 (`privacy_notice_service`, shown by the installed app, no new APK): new
    section "What our admins can see"; "How long we keep it" + typed product names stay without a link to the user (true since
    0011, never said before), older backups, a disabled account. A test compares the fields of `UserAccount` with the notice:
    a new field on the admin website fails until the notice says it. 1,646 backend tests, 7 deliberate breaks caught.
    7.3 done 2027-01-01 (website): `pages/UsersPage.tsx` (page 15), `UserPage.tsx` (page 16: /users/41), `api/useUsers.ts` (the
    server searches and cuts the pages, unlike the other lists), menu group "People". The page also shows the user's number as the
    audit log writes it (not in the deck). Checked in a real Chrome browser on a throwaway database: a disabled user is refused at
    login and loses the open session, and no private word is in any answer the browser received. 164 website tests, 26 deliberate
    breaks caught. Pictures: `Documentation\Phase 7 Step 7 - Users Pages.png`.
    7.4 online (2027-01-01, Vercel + ngrok + production, 0 server errors): a rule changed and put back, the student's own app
    account disabled and enabled. Found by the student and fixed: the menu could not scroll, so "Audit log" and "Log out" were
    out of reach on a 720 px high screen; lists cut their last columns off (Edit, Reject). **Responsive rule:** a list is
    `components/ListTable.tsx`: below its `minWidth` every row becomes a card (every cell needs a `data-label`, the last one
    `className="actions"`); fields side by side = `.pair`, filters = `.filters`; free text in a list = `.long`. "The page is not
    wider than the screen" is NOT a check: what does not fit is simply cut off. Check every control and text against its box, in
    Chrome, from 320 to 1,920 px, with endless names too (done for 36 views x 17 widths, menu open and closed). 166 website tests.
    Checked again by the student on 2027-01-02 (menu, audit log, resizing); rules, tips and badges in production are exactly as
    before the test. The first real picture upload from the website to Cloudinary is still to come (Step 9 at the latest).
    PR #52 squash-merged 2027-01-02, tag `phase7-step7`. Branch of Step 8: `mostafa/feature/phase7-step8-reports`.
  - Step 8 (dashboard + reports, that branch). Parts: 8.1 server · 8.2 website dashboard (page 4) · 8.3 website reports + saved
    reports (page 17) · 8.4 online test. Decisions (the student, 2027-01-02): users per skin concern are shown in steps of 5 ("30+") for
    EVERY admin, super admins too, with no way to see the exact number (34 -> 35 after one person's scan would tell what that person
    has); a person counts once, by their LATEST scan in the period (title: "Users by concern in their latest scan").
    8.1 done 2027-01-02 (no migration): `routes/admin_report_routes.py` (`CurrentAdmin`, `no-store`): `GET /admin/dashboard`,
    `GET /admin/reports/user-activity|scan-trends|appointments|badges?weeks=4|8|12|26` (default 8), `GET/POST /admin/saved-reports`,
    `DELETE /admin/saved-reports/{id}` (each admin's own; keeps report + period, never numbers; 409 `report_name_taken`, 404
    `saved_report_not_found`; audit `report.saved` / `report.deleted`, area `report_templates`). Every number goes through
    `services/report_service.py`: a count is null when 1-4 people are behind it; `*at_least` = rounded down to 5, null = fewer than 5,
    MAYBE NOBODY (else 0 -> "fewer than 5" would reveal the first person). Also rounded: people who scanned ("5 scanned, 5+ have acne"
    = all of them) and planned / done / cancelled appointments (a hidden one could be found by subtraction). Concerns are sorted by
    the number shown, never the real one. Sign-ups and the total of accounts stay exact (the Users page shows them). Weeks = Monday,
    Asia/Beirut, this week included. Active = ticked a step or scanned. Only what still exists is counted: a deleted scan or account
    leaves the past weeks too. "Latest changes" = `GET /admin/audit-log?limit=4` (super admins). Limitation: crossing a step (9 -> 10)
    can still tell something. 1,722 backend tests, 47 deliberate breaks caught.
