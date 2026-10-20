#!/usr/bin/env node
// Deletes backup.js files older than --days from one folder, like a retention period on
// Firebase's scheduled backups.
//   node cleanup_backups.js --dir ../../backups/daily [--days 7] [--dry-run]
//
// Age comes from the time in the file name (e.g. komarla-jewellers-cd8ae_2026-10-20_2145.json),
// so copying files around doesn't change it. Each project's newest backup is always kept, even
// when it's older (e.g. the Mac was off for a while). Other files in the folder are left alone.
const fs = require('node:fs');
const path = require('node:path');
const { parseArgs } = require('node:util');
const { fail } = require('./common');

const { values: args } = parseArgs({
  options: {
    dir: { type: 'string' },
    days: { type: 'string', default: '7' },
    'dry-run': { type: 'boolean', default: false },
  },
});

const pattern = /^(.+)_(\d{4})-(\d{2})-(\d{2})_(\d{2})(\d{2})\.json$/;

function main() {
  if (!args.dir) fail('Pass --dir <backup folder>');
  const days = Number(args.days);
  if (!(days > 0)) fail('--days must be a positive number');
  if (!fs.existsSync(args.dir)) fail(`Folder not found: ${path.resolve(args.dir)}`);

  const byProject = {};
  for (const name of fs.readdirSync(args.dir)) {
    const match = pattern.exec(name);
    if (!match) continue;
    const [, projectId, year, month, day, hour, minute] = match;
    const takenAt = new Date(year, month - 1, day, hour, minute); // Local time, as backup.js names them
    (byProject[projectId] ??= []).push({ name, takenAt });
  }

  const cutoff = Date.now() - days * 24 * 60 * 60 * 1000;
  for (const [projectId, backups] of Object.entries(byProject)) {
    backups.sort((a, b) => b.takenAt - a.takenAt); // Newest first; it's never deleted
    const old = backups.slice(1).filter(({ takenAt }) => takenAt < cutoff);
    for (const { name } of old) {
      if (!args['dry-run']) fs.rmSync(path.join(args.dir, name));
      console.log(`${args['dry-run'] ? 'Would delete' : 'Deleted'} ${name}`);
    }
    console.log(`${projectId}: ${backups.length - old.length} kept`);
  }
}

main();
