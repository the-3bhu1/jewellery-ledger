#!/usr/bin/env node
// Deploys Firestore security rules to one or more projects.
//   Client projects:  node deploy_rules.js --key keys/demo.json [--key keys/acme.json ...]
//   Platform project: node deploy_rules.js --key keys/platform.json --platform
const path = require('node:path');
const { parseArgs } = require('node:util');
const { appFromKey, deployRules, fail } = require('./common');

const { values: args } = parseArgs({
  options: {
    key: { type: 'string', multiple: true },
    platform: { type: 'boolean', default: false },
  },
});

async function main() {
  if (!args.key?.length) fail('Pass at least one --key <service-account.json>');
  const rulesFile = args.platform
    ? path.join(__dirname, '..', 'platform', 'firestore.rules')
    : path.join(__dirname, '..', '..', 'firestore.rules');

  for (const [index, key] of args.key.entries()) {
    const app = appFromKey(key, `project_${index}`);
    await deployRules(app, rulesFile);
    console.log(`✔ ${path.relative(process.cwd(), rulesFile)} deployed to ${app.options.projectId}`);
  }
  process.exit(0);
}

main().catch((e) => fail(e.stack ?? e.message));
