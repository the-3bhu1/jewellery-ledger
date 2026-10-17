#!/usr/bin/env node
// Saves a company's whole database to one JSON file. Read-only: nothing in the project changes.
//   node backup.js --key ../../keys/komarla.json [--key ../../keys/demo.json ...] [--out ../../backups]
//
// Includes every collection and subcollection, also transactions whose wholesaler was deleted.
// Restore with restore.js.
const fs = require('node:fs');
const path = require('node:path');
const { parseArgs } = require('node:util');
const { getFirestore } = require('firebase-admin/firestore');
const { appFromKey, encodeValue, fail } = require('./common');

const { values: args } = parseArgs({
  options: {
    key: { type: 'string', multiple: true },
    out: { type: 'string', default: path.join(__dirname, '..', '..', 'backups') },
  },
});

/** Reads every document under [collections], depth first. */
async function readAll(db, collections, documents) {
  for (const collection of collections) {
    // listDocuments() also returns "missing" documents that only exist as parents of
    // subcollections (e.g. a deleted wholesaler whose transactions are still there).
    const refs = await collection.listDocuments();
    for (let start = 0; start < refs.length; start += 300) {
      const snapshots = await db.getAll(...refs.slice(start, start + 300));
      for (const snapshot of snapshots) {
        if (snapshot.exists) documents.push({ path: snapshot.ref.path, data: encodeValue(snapshot.data()) });
      }
    }
    for (const ref of refs) {
      await readAll(db, await ref.listCollections(), documents);
    }
  }
}

async function main() {
  if (!args.key?.length) fail('Pass at least one --key <service-account.json>');
  fs.mkdirSync(args.out, { recursive: true });
  const now = new Date();
  const pad = (n) => String(n).padStart(2, '0');
  const stamp = `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}_${pad(now.getHours())}${pad(now.getMinutes())}`; // Local time

  for (const [index, key] of args.key.entries()) {
    const app = appFromKey(key, `backup_${index}`);
    const projectId = app.options.projectId;
    const db = getFirestore(app);
    const documents = [];
    await readAll(db, await db.listCollections(), documents);

    const file = path.join(args.out, `${projectId}_${stamp}.json`);
    fs.writeFileSync(file, JSON.stringify({ projectId, createdAt: new Date().toISOString(), documents }));
    const counts = {};
    for (const { path: docPath } of documents) {
      const top = docPath.split('/').filter((_, i) => i % 2 === 0).join('/'); // e.g. wholesalers/transactions
      counts[top] = (counts[top] ?? 0) + 1;
    }
    console.log(`✔ ${projectId}: ${documents.length} documents → ${path.relative(process.cwd(), file)}`);
    for (const [name, count] of Object.entries(counts)) console.log(`    ${name}: ${count}`);
  }
  process.exit(0);
}

main().catch((e) => fail(e.stack ?? e.message));
