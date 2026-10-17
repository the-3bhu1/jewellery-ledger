#!/usr/bin/env node
// Tells installed apps that a new APK is available (read by lib/core/update_check.dart).
//   node set_app_version.js --platform-key keys/platform.json \
//     --version 1.1.0 --build 5 --url https://appdistribution.firebase.dev/i/... [--min-build 3] [--notes "..."]
// Phones on a build below --min-build must update before they can continue.
const { parseArgs } = require('node:util');
const { getFirestore, Timestamp } = require('firebase-admin/firestore');
const { appFromKey, fail } = require('./common');

const { values: args } = parseArgs({
  options: {
    'platform-key': { type: 'string' },
    version: { type: 'string' },
    build: { type: 'string' },
    'min-build': { type: 'string', default: '0' },
    url: { type: 'string' },
    notes: { type: 'string' },
  },
});

async function main() {
  if (!args['platform-key'] || !args.version || !args.build || !args.url) {
    fail('Required: --platform-key, --version, --build, --url');
  }
  const app = appFromKey(args['platform-key'], 'platform');
  await getFirestore(app).collection('appConfig').doc('android').set({
    latestVersion: args.version,
    latestBuild: Number(args.build),
    minBuild: Number(args['min-build']),
    apkUrl: args.url,
    notes: args.notes ?? null,
    updatedAt: Timestamp.now(),
  });
  console.log(`✔ Latest Android version set to ${args.version} (build ${args.build}, minimum build ${args['min-build']})`);
  process.exit(0);
}

main().catch((e) => fail(e.stack ?? e.message));
