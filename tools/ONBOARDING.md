# Onboarding and operations

How it fits together:

- **Platform project** (one, shared). Holds the directory of companies (`clients/{CODE}`) and the latest app version (`appConfig/android`). The app's built-in Firebase config (`lib/firebase_options.dart`, `android/app/google-services.json`) points here.
- **Client project** (one per company). Holds that company's data and users. The app connects to it after the company code is entered.

Service-account keys live in `keys/` at the repo root. It's git-ignored, so never commit it. To get a key: **Project settings → Service accounts → Generate new private key**. Save it as `keys/<name>.json`.

Run every script from `tools/onboard_client/` (run `npm install` there once).

**Current setup** (all owned by komarlatribhuvan@gmail.com, Spark plan, Firestore in `asia-south1`):

| Role | Project | Company code |
|---|---|---|
| Platform (directory) | `shop-ledger-platform` | n/a |
| Test company | `shop-ledger-demo` | `DEMO` |
| Komarla (live since 18 Oct 2026, rules locked) | `komarla-jewellers-cd8ae` | `KOMARLA` |

The Firebase CLI must be logged in as that account (`firebase login:list`). The scripts use it for two steps the service-account keys aren't allowed to do: registering the Android app and deploying rules.

---

## One-time setup

### 1. Firebase CLI
The CLI at `/usr/local/bin/firebase` is an Intel-only build and won't run on this Mac. Replace it:
```sh
sudo rm /usr/local/bin/firebase
npm install -g firebase-tools
firebase login
dart pub global activate flutterfire_cli
```

### 2. Platform project
1. In the [Firebase console](https://console.firebase.google.com), **Add project**, e.g. `shop-ledger-platform`, on the Spark plan.
2. Go to **Build → Firestore Database → Create database** (production mode, a region near your clients).
3. Save its key as `keys/platform.json`.
4. Deploy its rules:
   ```sh
   node deploy_rules.js --key ../../keys/platform.json --platform
   ```
5. From the repo root, point the app at it:
   ```sh
   flutterfire configure --project=<platform-project-id> --platforms=android,ios
   ```
   This rewrites `lib/firebase_options.dart` and `android/app/google-services.json`.

---

## Onboard a new company

1. **Create the project.** **Add project**, e.g. `shop-ledger-acme`, on the Spark plan.
2. **Firestore.** Go to **Build → Firestore Database → Create database** (production mode).
3. **Sign-in.** Go to **Build → Authentication → Get started → Sign-in method → Email/Password → Enable**.
4. **Key.** Save the service-account key as `keys/acme.json`.
5. **Run the script.** It registers the Android app, deploys the rules, creates the first admin, and lists the company:
   ```sh
   node onboard.js --code ACME --name "Acme Jewellers" \
     --client-key ../../keys/acme.json --platform-key ../../keys/platform.json \
     --admin-name "Ramesh" --admin-login ramesh --deploy-rules
   ```
   It prints the company code, the admin login and a generated password. Send these to the company's owner. From then on, they add their own staff in **Account menu → Users**.

Re-running the script is safe. It reuses the existing app and user, and updates the directory entry. Use `--logo-url https://…` to show the company's logo.

---

## Komarla cutover (existing data, no migration)

Komarla's data stays in its current project (`komarla-jewellers-cd8ae`). The order of these steps matters. **The old app has no login, so it stops working the moment the locked-down rules go live.**

1. Do the one-time setup above first.
2. In Komarla's project, enable **Email/Password** sign-in (step 3 of onboarding).
3. Save Komarla's key as `keys/komarla.json` and run the script **without `--deploy-rules`**:
   ```sh
   node onboard.js --code KOMARLA --name "Komarla Jewellers" \
     --client-key ../../keys/komarla.json --platform-key ../../keys/platform.json \
     --admin-name "Sridhar" --admin-login sridhar --admin-password '<at least 6 characters>' \
     --logo-file logos/komarla.png
   ```
   `logos/komarla.png` is the original KJ logo. It's stored as Komarla's company logo, so only Komarla's phones show it.
4. Log in as the admin and add every staff member under **Users**.
5. On every Komarla phone, open the **old** app → Notes and make sure no photo shows the ☁︎↑ (not uploaded) badge.
6. Install the new APK on every phone and sign each person in. The rules are still open, so both apps work during this step.
   It must be an APK built after 17 Oct 2026 (it records who made each change). The locked rules require that record, so older builds can't save under them.
7. Take a backup (see below). Then, when everyone is on the new app, lock it down:
   ```sh
   node deploy_rules.js --key ../../keys/komarla.json
   ```
8. Optionally, after confirming, delete the leftover test data in Komarla's console: `dummyCollection`, `dummyNotes`, `dummyNoteImages`, `dummyNoteImageData`. The new rules already block access to these.

---

## Shipping an update

1. Bump `version:` in `pubspec.yaml`. Both numbers go up: `1.1.0+5` means version name 1.1.0, build 5.
2. Build it:
   ```sh
   flutter build apk --release --target-platform android-arm64
   ```
   The app is for 64-bit phones only, to keep the download small (see `packaging` in `android/app/build.gradle`). It's always signed with the same release key; otherwise phones can't install it over the old version.
3. On GitHub, open **Releases → Draft a new release**:
   - **Tag**: the version from `pubspec.yaml` with a `v`, e.g. `v1.1.0+5` (or just `v1.1.0`).
   - **Description**: what's new, in plain text. People see it in the update popup.
   - Attach `build/app/outputs/flutter-apk/app-release.apk`.
   - Leave **Set as a pre-release** off and **Set as the latest release** on, then **Publish**.

That's all. Each phone checks once a day, when the app is opened, and offers to download and install it. The repo must be public for phones to see its releases.

**Forcing an update** (optional). Phones below `--min-build` can't continue until they update:
```sh
node set_app_version.js --platform-key ../../keys/platform.json \
  --version 1.1.0 --build 5 --min-build 5 --url "<link to the APK in the GitHub release>"
```

## Backups

The free plan has no Firebase backups, so take your own before every new release and before a rules change. It only reads; nothing in the project changes.
```sh
node backup.js --key ../../keys/komarla.json --key ../../keys/platform.json
```
Each run writes one file per project at the repo root (git-ignored), e.g. `backups/komarla-jewellers-cd8ae_2026-10-17_2346.json`. It holds every document, including photos and the activity log. Keep a copy off this Mac too, e.g. on a drive.

To put data back:
```sh
# Everything in the backup:
node restore.js --key ../../keys/komarla.json --file ../../backups/<file>.json
# Just one wholesaler and its transactions:
node restore.js --key ../../keys/komarla.json --file ../../backups/<file>.json --only wholesalers/<wholesalerId>
```
Restored documents replace the current ones. Anything added after the backup is kept, and nothing is deleted. You must type the project id to confirm.

Deleted transactions and wholesalers are also kept in full in the app's activity log (Account menu → **Activity**, admins only).

## Changing the security rules

1. Edit `firestore.rules`.
2. Run the tests (they use the local emulator only):
   ```sh
   cd tools/rules_test && npm install && npm test
   ```
3. Deploy to every company:
   ```sh
   node deploy_rules.js --key ../../keys/acme.json --key ../../keys/komarla.json ...
   ```

## Testing safely

Create a **DEMO** company exactly like a new client (its own project), and use it for every test. Never test on a real company's data.
