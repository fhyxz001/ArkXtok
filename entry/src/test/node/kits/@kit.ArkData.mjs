import { DatabaseSync } from 'node:sqlite';

const stores = new Map();
class Preferences {
  values = new Map();
  getSync(key, fallback) { return this.values.has(key) ? this.values.get(key) : fallback; }
  putSync(key, value) { this.values.set(key, value); }
  deleteSync(key) { this.values.delete(key); }
  hasSync(key) { return this.values.has(key); }
  async flush() { if (preferencesTest.failFlush) throw new Error('disk'); }
}
export const preferencesTest = { failFlush: false, stores };
export const preferences = {
  getPreferencesSync(_context, { name }) {
    if (!stores.has(name)) stores.set(name, new Preferences());
    return stores.get(name);
  }
};

class RdbStore {
  db = new DatabaseSync(':memory:');
  async executeSql(sql, args = []) { this.db.prepare(sql).run(...args); }
  async querySql(sql, args = []) {
    const rows = this.db.prepare(sql).all(...args);
    let index = -1;
    return { rowCount: rows.length, goToNextRow: () => ++index < rows.length, getRow: () => ({ ...rows[index] }), close() {} };
  }
  beginTransaction() { this.db.exec('BEGIN'); }
  commit() { this.db.exec('COMMIT'); }
  rollBack() { this.db.exec('ROLLBACK'); }
}
const databases = new Map();
export const relationalStore = {
  SecurityLevel: { S1: 1, S2: 2, S3: 3, S4: 4 },
  async getRdbStore(_context, { name }) {
    if (!databases.has(name)) databases.set(name, new RdbStore());
    return databases.get(name);
  }
};