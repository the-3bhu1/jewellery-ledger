// Run with: npm test   (starts the Firestore emulator, no real project is touched)
const fs = require('node:fs');
const path = require('node:path');
const { before, after, beforeEach, describe, it } = require('node:test');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { doc, getDoc, setDoc, updateDoc, deleteDoc, collection, getDocs } = require('firebase/firestore');

const clientRules = fs.readFileSync(path.join(__dirname, '..', '..', 'firestore.rules'), 'utf8');

const user = (role, active = true) => ({ name: role, email: `${role}@demo.users.app`, role, active });

describe('client project rules', () => {
  let env;

  before(async () => {
    env = await initializeTestEnvironment({
      projectId: 'demo-rules-test',
      firestore: { rules: clientRules, host: '127.0.0.1', port: 8085 },
    });
  });
  after(() => env.cleanup());

  beforeEach(async () => {
    await env.clearFirestore();
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await setDoc(doc(db, 'users/admin1'), user('admin'));
      await setDoc(doc(db, 'users/staff1'), user('staff'));
      await setDoc(doc(db, 'users/gone1'), user('staff', false));
      await setDoc(doc(db, 'wholesalers/w1'), { name: 'Kalpana' });
      await setDoc(doc(db, 'wholesalers/w1/transactions/t1'), { metalGivenTaken: 1 });
      await setDoc(doc(db, 'notes/n1'), { text: 'hi', category: 'newOrder' });
    });
  });

  const as = (uid) => (uid ? env.authenticatedContext(uid) : env.unauthenticatedContext()).firestore();

  it('blocks people who are not signed in', async () => {
    await assertFails(getDoc(doc(as(null), 'wholesalers/w1')));
    await assertFails(getDocs(collection(as(null), 'notes')));
  });

  it('blocks signed-in accounts that are not listed as users', async () => {
    await assertFails(getDoc(doc(as('stranger'), 'wholesalers/w1')));
    await assertFails(setDoc(doc(as('stranger'), 'users/stranger'), user('admin')));
  });

  it('blocks deactivated users, but lets them see their own profile', async () => {
    await assertFails(getDoc(doc(as('gone1'), 'wholesalers/w1')));
    await assertFails(getDocs(collection(as('gone1'), 'notes')));
    await assertSucceeds(getDoc(doc(as('gone1'), 'users/gone1')));
  });

  it('lets staff read, add and edit, but not delete wholesalers or transactions', async () => {
    const db = as('staff1');
    await assertSucceeds(getDoc(doc(db, 'wholesalers/w1')));
    await assertSucceeds(setDoc(doc(db, 'wholesalers/w2'), { name: 'New', createdBy: 'staff1' }));
    await assertSucceeds(updateDoc(doc(db, 'wholesalers/w1/transactions/t1'), { metalBalance: 5 }));
    await assertFails(deleteDoc(doc(db, 'wholesalers/w1')));
    await assertFails(deleteDoc(doc(db, 'wholesalers/w1/transactions/t1')));
  });

  it('records who added or edited wholesalers and transactions, and it cannot be faked', async () => {
    const db = as('staff1');
    const t = 'wholesalers/w1/transactions';
    // Adding: must be recorded as the person signed in.
    await assertSucceeds(setDoc(doc(db, `${t}/t2`), { metalGivenTaken: 2, createdBy: 'staff1' }));
    await assertFails(setDoc(doc(db, `${t}/t3`), { metalGivenTaken: 2 }));
    await assertFails(setDoc(doc(db, `${t}/t4`), { metalGivenTaken: 2, createdBy: 'admin1' }));
    await assertFails(setDoc(doc(db, 'wholesalers/w3'), { name: 'No creator' }));
    // Editing: must record the editor and a new edit time; the creator can't be changed.
    await assertSucceeds(updateDoc(doc(db, `${t}/t2`), { metalGivenTaken: 3, editedBy: 'staff1', editedAt: 1 }));
    await assertFails(updateDoc(doc(db, `${t}/t2`), { metalGivenTaken: 4 }));
    await assertFails(updateDoc(doc(db, `${t}/t2`), { metalGivenTaken: 4, editedBy: 'admin1', editedAt: 2 }));
    await assertFails(updateDoc(doc(db, `${t}/t2`), { metalGivenTaken: 5, editedBy: 'staff1' })); // Same edit time
    await assertFails(updateDoc(doc(db, `${t}/t2`), { createdBy: 'admin1', editedBy: 'staff1', editedAt: 3 }));
    await assertSucceeds(updateDoc(doc(db, 'wholesalers/w1'), { name: 'Renamed', editedBy: 'staff1', editedAt: 1 }));
    await assertFails(updateDoc(doc(db, 'wholesalers/w1'), { name: 'Unrecorded' }));
    // Refreshing the stored balances alone needs no record, also on transactions from the old app.
    await assertSucceeds(updateDoc(doc(db, `${t}/t1`), { metalBalance: 9, cashBalance: 9 }));
    await assertFails(updateDoc(doc(db, `${t}/t1`), { metalBalance: 9, metalGivenTaken: 9 }));
    // Same for the wholesaler's totals shown in the list, but nothing else without a record.
    const totals = { metalBalance: 1, cashBalance: 2, transactionCount: 3, lastTransactionAt: 4 };
    await assertSucceeds(updateDoc(doc(db, 'wholesalers/w1'), totals));
    await assertFails(updateDoc(doc(db, 'wholesalers/w1'), { ...totals, name: 'Sneaky' }));
  });

  it('keeps an activity log that only admins can read and nobody can change', async () => {
    const entry = (by) => ({ action: 'transaction.add', by, byName: by, at: 1 });
    await assertSucceeds(setDoc(doc(as('staff1'), 'activity/a1'), entry('staff1')));
    await assertFails(setDoc(doc(as('staff1'), 'activity/a2'), entry('admin1')));
    await assertFails(setDoc(doc(as('staff1'), 'activity/a3'), { by: 'staff1' }));
    await assertFails(setDoc(doc(as('gone1'), 'activity/a4'), entry('gone1')));
    await assertFails(getDocs(collection(as('staff1'), 'activity')));
    await assertSucceeds(getDocs(collection(as('admin1'), 'activity')));
    await assertFails(updateDoc(doc(as('admin1'), 'activity/a1'), { byName: 'x' }));
    await assertFails(deleteDoc(doc(as('admin1'), 'activity/a1')));
  });

  it('lets staff add, edit and delete notes and photos', async () => {
    const db = as('staff1');
    await assertSucceeds(setDoc(doc(db, 'notes/n2'), { text: 'x', category: 'repair' }));
    await assertSucceeds(deleteDoc(doc(db, 'notes/n1')));
    await assertSucceeds(setDoc(doc(db, 'noteImages/i1'), { createdAt: 1 }));
    await assertSucceeds(setDoc(doc(db, 'noteImageData/i1'), { data: 'x' }));
    await assertSucceeds(deleteDoc(doc(db, 'noteImages/i1')));
  });

  it('does not let staff manage users or promote themselves', async () => {
    const db = as('staff1');
    await assertSucceeds(getDocs(collection(db, 'users')));
    await assertFails(setDoc(doc(db, 'users/new1'), user('staff')));
    await assertFails(updateDoc(doc(db, 'users/staff1'), { role: 'admin' }));
    await assertFails(updateDoc(doc(db, 'users/gone1'), { active: true }));
  });

  it('lets admins delete data and manage other users', async () => {
    const db = as('admin1');
    await assertSucceeds(deleteDoc(doc(db, 'wholesalers/w1/transactions/t1')));
    await assertSucceeds(deleteDoc(doc(db, 'wholesalers/w1')));
    await assertSucceeds(setDoc(doc(db, 'users/new1'), { ...user('staff'), username: 'ravi' }));
    await assertSucceeds(updateDoc(doc(db, 'users/staff1'), { role: 'admin' }));
    await assertSucceeds(updateDoc(doc(db, 'users/staff1'), { active: false }));
  });

  it('rejects invalid user records, even from admins', async () => {
    const db = as('admin1');
    await assertFails(setDoc(doc(db, 'users/new1'), { ...user('staff'), role: 'owner' }));
    await assertFails(setDoc(doc(db, 'users/new2'), { name: 'No role', email: 'x@y.z', active: true }));
    await assertFails(deleteDoc(doc(db, 'users/staff1')));
  });

  it('stops admins locking themselves out', async () => {
    const db = as('admin1');
    await assertFails(updateDoc(doc(db, 'users/admin1'), { role: 'staff' }));
    await assertFails(updateDoc(doc(db, 'users/admin1'), { active: false }));
    await assertSucceeds(updateDoc(doc(db, 'users/admin1'), { name: 'Owner' }));
  });

  it('shows the company logo to anyone, but only admins can change it', async () => {
    await assertSucceeds(getDoc(doc(as(null), 'settings/branding')));
    await assertFails(getDocs(collection(as(null), 'settings')));
    await assertFails(getDoc(doc(as(null), 'settings/other')));
    await assertFails(setDoc(doc(as('staff1'), 'settings/branding'), { logo: 'x' }));
    await assertFails(setDoc(doc(as(null), 'settings/branding'), { logo: 'x' }));
    await assertSucceeds(setDoc(doc(as('admin1'), 'settings/branding'), { logo: 'x' }));
    await assertFails(setDoc(doc(as('admin1'), 'settings/other'), { a: 1 }));
  });

  it('keeps unknown collections closed, even to admins', async () => {
    await assertFails(getDoc(doc(as('admin1'), 'dummyCollection/x')));
    await assertFails(setDoc(doc(as('admin1'), 'anything/x'), { a: 1 }));
  });
});
