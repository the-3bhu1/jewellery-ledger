#!/usr/bin/env node
// Writes documents from a backup.js file back into a project.
//   node restore.js --key ../../keys/demo.json --file ../../backups/<file>.json [--only <path>]
//
// --only restores just the documents at or under a path, e.g. one wholesaler with all its
// transactions: --only wholesalers/191P4GdZIbaJB4it54IB
//
// Each restored document is replaced by its backed-up version. Documents that aren't in the
// backup (added since) are left alone, and nothing is deleted. You must type the project id
// to confirm, so it can't be run by accident.
const fs = require('node:fs');
const readline = require('node:readline/promises');
const { parseArgs } = require('node:util');
const { getFirestore } = require('firebase-admin/firestore');
const { appFromKey, decodeValue, fail } = require('./common');

const { values: args } = parseArgs({
  options: {
    key: { type: 'string' },
    file: { type: 'string' },
    only: { type: 'string' },
  },
});

async function main() {
  if (!args.key || !args.file) fail('Pass --key <service-account.json> and --file <backup.json>');
  const backup = JSON.parse(fs.readFileSync(args.file, 'utf8'));
  const app = appFromKey(args.key, 'restore');
  const projectId = app.options.projectId;

  const prefix = args.only?.replace(/^\/+|\/+$/g, '');
  const documents = prefix
    ? backup.documents.filter((d) => d.path === prefix || d.path.startsWith(`${prefix}/`))
    : backup.documents;
  if (documents.length === 0) fail(`No documents in the backup match ${prefix}`);

  console.log(`Backup of ${backup.projectId}, taken ${backup.createdAt}`);
  if (backup.projectId !== projectId) console.log(`⚠ It is from a DIFFERENT project than ${projectId}.`);
  console.log(`About to overwrite ${documents.length} document(s) in ${projectId}${prefix ? ` under ${prefix}` : ''}.`);
  const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
  const answer = await rl.question(`Type ${projectId} to continue: `);
  rl.close();
  if (answer.trim() !== projectId) fail('Cancelled. Nothing was written.');

  const db = getFirestore(app);
  const writer = db.bulkWriter();
  let failed = 0;
  writer.onWriteError((error) => {
    failed++;
    console.error(`  ✖ ${error.documentRef.path}: ${error.message}`);
    return false;
  });
  for (const { path: docPath, data } of documents) {
    writer.set(db.doc(docPath), decodeValue(data, db));
  }
  await writer.close();
  console.log(`✔ Restored ${documents.length - failed} of ${documents.length} document(s) into ${projectId}`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => fail(e.stack ?? e.message));
