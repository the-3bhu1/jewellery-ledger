#!/usr/bin/env node
// Onboards a company: registers the Android app in its Firebase project, optionally deploys
// the security rules, creates its first admin, and lists it in the platform directory.
// Safe to re-run: existing apps, users and directory entries are reused/updated.
// See tools/ONBOARDING.md for the full checklist.
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const { execFileSync } = require('node:child_process');
const { parseArgs } = require('node:util');
const { getAuth } = require('firebase-admin/auth');
const { getFirestore, Timestamp } = require('firebase-admin/firestore');
const { getProjectManagement } = require('firebase-admin/project-management');
const { appFromKey, emailForLogin, deployRules, fail } = require('./common');

const USAGE = `
Usage:
  node onboard.js --code DEMO --name "Demo Jewellers" \\
    --client-key keys/demo.json --platform-key keys/platform.json \\
    [--admin-name "Owner"] [--admin-login owner] [--admin-password secret123] \\
    [--package com.jewelleryledger.app] [--logo-file logos/acme.png] [--deploy-rules]

  --logo-file     PNG or JPEG (under 900 KB, ideally ~512px) shown as the company logo.
                  The company's admin can also change it later in the app.
  --deploy-rules  Also deploy firestore.rules to the client project. Use it for NEW companies.
                  Leave it off for a company whose staff still use the old app without login
                  (e.g. KOMARLA before cutover); deploy later with deploy_rules.js.
`;

const { values: args } = parseArgs({
  options: {
    code: { type: 'string' },
    name: { type: 'string' },
    'client-key': { type: 'string' },
    'platform-key': { type: 'string' },
    'admin-name': { type: 'string', default: 'Owner' },
    'admin-login': { type: 'string', default: 'owner' },
    'admin-password': { type: 'string' },
    package: { type: 'string', default: 'com.jewelleryledger.app' },
    'logo-url': { type: 'string' },
    'logo-file': { type: 'string' },
    'deploy-rules': { type: 'boolean', default: false },
    help: { type: 'boolean', default: false },
  },
});

async function main() {
  if (args.help || !args.code || !args.name || !args['client-key'] || !args['platform-key']) {
    console.log(USAGE);
    process.exit(args.help ? 0 : 1);
  }
  const code = args.code.trim().toUpperCase();
  if (!/^[A-Z0-9_-]{2,20}$/.test(code)) fail('Company code must be 2–20 letters, digits, - or _');

  const clientApp = appFromKey(args['client-key'], 'client');
  const platformApp = appFromKey(args['platform-key'], 'platform');
  const projectId = clientApp.options.projectId;
  console.log(`Onboarding ${code} ("${args.name}") → Firebase project ${projectId}`);

  // 1. Firestore must exist (created in the console; it can't be created on Spark via API).
  const clientDb = getFirestore(clientApp);
  try {
    await clientDb.listCollections();
  } catch (e) {
    fail(`Firestore isn't set up in ${projectId}. Open the console → Firestore Database → Create database, then re-run.\n  (${e.message})`);
  }
  console.log('✔ Firestore database found');

  // 2. Android app registration → connection details the app needs.
  const options = await androidAppOptions(clientApp, args.package, args.name);
  console.log(`✔ Android app registered (${args.package})`);

  // 3. Security rules.
  if (args['deploy-rules']) {
    await deployRules(clientApp, path.join(__dirname, '..', '..', 'firestore.rules'));
    console.log('✔ Security rules deployed');
  } else {
    console.log('• Security rules NOT deployed (no --deploy-rules). Deploy later with deploy_rules.js');
  }

  // 4. Company logo (same place the in-app "Company logo" setting saves to).
  if (args['logo-file']) {
    const logo = fs.readFileSync(path.resolve(args['logo-file']));
    if (logo.length > 900 * 1024) fail('Logo file must be under 900 KB');
    await clientDb.collection('settings').doc('branding').set({ logo, updatedAt: Timestamp.now() });
    console.log(`✔ Company logo set (${Math.round(logo.length / 1024)} KB)`);
  }

  // 5. First admin.
  const admin = await ensureAdmin(clientApp, clientDb, code);
  console.log(`✔ Admin user ready (${admin.login})`);

  // 6. Directory entry in the platform project.
  await getFirestore(platformApp).collection('clients').doc(code).set(
    {
      name: args.name,
      logoUrl: args['logo-url'] ?? null,
      ...options,
      updatedAt: Timestamp.now(),
    },
    { merge: true },
  );
  console.log(`✔ Listed in the platform directory as ${code}`);

  console.log(`
Done. Staff open the app and enter:
  Company code: ${code}
  Admin login:  ${admin.login}
  Password:     ${admin.password ?? '(unchanged — user already existed)'}

Reminder: Authentication → Sign-in method → Email/Password must be ENABLED in ${projectId},
otherwise sign-in fails with "operation-not-allowed".
`);
  process.exit(0);
}

async function androidAppOptions(clientApp, packageName, displayName) {
  let googleServicesJson;
  try {
    googleServicesJson = await googleServicesViaAdminSdk(clientApp, packageName, displayName);
  } catch (e) {
    // The default Admin SDK service account usually lacks the Service Usage permission this
    // API needs, so fall back to the Firebase CLI, which runs as you (`firebase login`).
    if (!/permission|403/i.test(e.message)) throw e;
    googleServicesJson = googleServicesViaCli(clientApp.options.projectId, packageName, displayName);
  }

  const config = JSON.parse(googleServicesJson);
  const client = config.client.find((c) => c.client_info.android_client_info.package_name === packageName);
  if (!client) fail(`No config found for ${packageName}`);
  return {
    apiKey: client.api_key[0].current_key,
    appId: client.client_info.mobilesdk_app_id,
    messagingSenderId: config.project_info.project_number,
    projectId: config.project_info.project_id,
    storageBucket: config.project_info.storage_bucket ?? null,
  };
}

/** Registers the Android app (if needed) and returns its google-services.json. */
async function googleServicesViaAdminSdk(clientApp, packageName, displayName) {
  const projectManagement = getProjectManagement(clientApp);
  let androidApp = null;
  for (const app of await projectManagement.listAndroidApps()) {
    if ((await app.getMetadata()).packageName === packageName) {
      androidApp = app;
      break;
    }
  }
  androidApp ??= await projectManagement.createAndroidApp(packageName, displayName);
  return androidApp.getConfig();
}

/** Same as googleServicesViaAdminSdk, using the Firebase CLI's login. */
function googleServicesViaCli(projectId, packageName, displayName) {
  const firebase = (...cliArgs) => {
    const output = execFileSync('firebase', [...cliArgs, '--project', projectId, '--json'], { encoding: 'utf8' });
    const parsed = JSON.parse(output);
    if (parsed.status !== 'success') fail(`firebase ${cliArgs.join(' ')} failed: ${output}`);
    return parsed.result;
  };
  let app = firebase('apps:list', 'ANDROID').find((a) => a.packageName === packageName);
  app ??= firebase('apps:create', 'ANDROID', displayName, '--package-name', packageName);
  return firebase('apps:sdkconfig', 'ANDROID', app.appId).fileContents;
}

async function ensureAdmin(clientApp, clientDb, code) {
  const auth = getAuth(clientApp);
  const login = args['admin-login'].trim().toLowerCase();
  const email = emailForLogin(login, code);

  let user;
  let password = null;
  try {
    user = await auth.getUserByEmail(email);
    if (args['admin-password']) {
      password = args['admin-password'];
      await auth.updateUser(user.uid, { password });
    }
  } catch (e) {
    if (e.code !== 'auth/user-not-found') throw e;
    password = args['admin-password'] ?? crypto.randomBytes(6).toString('base64url');
    user = await auth.createUser({ email, password, displayName: args['admin-name'] });
  }

  await clientDb.collection('users').doc(user.uid).set(
    {
      name: args['admin-name'],
      ...(login.includes('@') ? {} : { username: login }),
      email,
      role: 'admin',
      active: true,
      createdAt: Timestamp.now(),
    },
    { merge: true },
  );
  return { login, password };
}

main().catch((e) => fail(e.stack ?? e.message));
