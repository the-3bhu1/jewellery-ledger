const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const { execFileSync } = require('node:child_process');
const { initializeApp, cert } = require('firebase-admin/app');
const { getSecurityRules } = require('firebase-admin/security-rules');
const { Timestamp, GeoPoint, DocumentReference } = require('firebase-admin/firestore');

/** Initializes a named Admin SDK app from a service-account key file. */
function appFromKey(keyPath, name) {
  const resolved = path.resolve(keyPath);
  if (!fs.existsSync(resolved)) fail(`Service account key not found: ${resolved}`);
  const key = JSON.parse(fs.readFileSync(resolved, 'utf8'));
  return initializeApp({ credential: cert(key), projectId: key.project_id }, name);
}

/** Same username → email mapping as TenantService.emailForLogin in the app. */
function emailForLogin(login, code) {
  const trimmed = login.trim().toLowerCase();
  return trimmed.includes('@') ? trimmed : `${trimmed}@${code.toLowerCase()}.users.app`;
}

/**
 * Deploys Firestore rules to the app's project. Falls back to the Firebase CLI (which runs as
 * you, via `firebase login`) because the default service account usually lacks the Service
 * Usage permission the Rules API needs.
 */
async function deployRules(app, rulesFile) {
  const source = fs.readFileSync(rulesFile, 'utf8');
  try {
    await getSecurityRules(app).releaseFirestoreRulesetFromSource(source);
  } catch (e) {
    if (!/permission|403/i.test(e.message)) throw e;
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'rules-'));
    fs.writeFileSync(path.join(dir, 'firestore.rules'), source);
    fs.writeFileSync(path.join(dir, 'firebase.json'), JSON.stringify({ firestore: { rules: 'firestore.rules' } }));
    execFileSync('firebase', ['deploy', '--only', 'firestore:rules', '--project', app.options.projectId], {
      cwd: dir,
      stdio: 'inherit',
    });
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

function fail(message) {
  console.error(`\n✖ ${message}\n`);
  process.exit(1);
}

/** Firestore value → plain JSON, keeping types JSON lacks (dates, images, ...) recoverable. */
function encodeValue(value) {
  if (value === null || typeof value !== 'object') return value;
  if (value instanceof Timestamp) return { __type: 'timestamp', seconds: value.seconds, nanoseconds: value.nanoseconds };
  if (Buffer.isBuffer(value) || value instanceof Uint8Array) {
    return { __type: 'bytes', base64: Buffer.from(value).toString('base64') };
  }
  if (value instanceof GeoPoint) return { __type: 'geopoint', latitude: value.latitude, longitude: value.longitude };
  if (value instanceof DocumentReference) return { __type: 'reference', path: value.path };
  if (Array.isArray(value)) return value.map(encodeValue);
  return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, encodeValue(v)]));
}

/** Reverses encodeValue. */
function decodeValue(value, db) {
  if (value === null || typeof value !== 'object') return value;
  if (Array.isArray(value)) return value.map((v) => decodeValue(v, db));
  switch (value.__type) {
    case 'timestamp': return new Timestamp(value.seconds, value.nanoseconds);
    case 'bytes': return Buffer.from(value.base64, 'base64');
    case 'geopoint': return new GeoPoint(value.latitude, value.longitude);
    case 'reference': return db.doc(value.path);
  }
  return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, decodeValue(v, db)]));
}

module.exports = { appFromKey, emailForLogin, deployRules, fail, encodeValue, decodeValue };
