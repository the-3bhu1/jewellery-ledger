// Run with: npm test   (starts the Firestore emulator, no real project is touched)
const fs = require('node:fs');
const path = require('node:path');
const { before, after, describe, it } = require('node:test');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { doc, getDoc, setDoc, collection, getDocs } = require('firebase/firestore');

const platformRules = fs.readFileSync(path.join(__dirname, '..', 'platform', 'firestore.rules'), 'utf8');

describe('platform project rules', () => {
  let env;

  before(async () => {
    env = await initializeTestEnvironment({
      projectId: 'demo-platform-test',
      firestore: { rules: platformRules, host: '127.0.0.1', port: 8085 },
    });
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await setDoc(doc(db, 'clients/DEMO'), { name: 'Demo' });
      await setDoc(doc(db, 'appConfig/android'), { latestBuild: 2 });
    });
  });
  after(() => env.cleanup());

  it('lets anyone look up one company code and the app version', async () => {
    const db = env.unauthenticatedContext().firestore();
    await assertSucceeds(getDoc(doc(db, 'clients/DEMO')));
    await assertSucceeds(getDoc(doc(db, 'appConfig/android')));
  });

  it('does not let anyone list companies or change the directory', async () => {
    const db = env.authenticatedContext('someone').firestore();
    await assertFails(getDocs(collection(db, 'clients')));
    await assertFails(setDoc(doc(db, 'clients/EVIL'), { name: 'x' }));
    await assertFails(setDoc(doc(db, 'appConfig/android'), { latestBuild: 99 }));
  });
});
