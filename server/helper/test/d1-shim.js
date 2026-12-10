// A minimal D1 stand-in over node:sqlite, running the real migration SQL. Implements the parts of the
// D1 API the Worker uses: prepare().bind().first()/all()/run(), batch() (as one transaction).
import { DatabaseSync } from "node:sqlite";
import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const MIGRATIONS = join(fileURLToPath(new URL(".", import.meta.url)), "..", "migrations");

const plain = (row) => (row ? { ...row } : row);

class Stmt {
  constructor(db, sql, params = []) {
    this.db = db;
    this.sql = sql;
    this.params = params;
  }
  bind(...params) {
    return new Stmt(this.db, this.sql, params);
  }
  _exec() {
    const s = this.db.prepare(this.sql);
    if (/\breturning\b/i.test(this.sql) || /^\s*select\b/i.test(this.sql)) {
      const rows = s.all(...this.params).map(plain);
      return { results: rows, success: true, meta: { changes: rows.length } };
    }
    const r = s.run(...this.params);
    return { results: [], success: true, meta: { changes: Number(r.changes), last_row_id: Number(r.lastInsertRowid) } };
  }
  async first(col) {
    const row = this._exec().results[0] ?? null;
    return row && col ? row[col] : row;
  }
  async all() {
    return this._exec();
  }
  async run() {
    return this._exec();
  }
}

export class D1Shim {
  constructor() {
    this.sqlite = new DatabaseSync(":memory:");
    for (const f of readdirSync(MIGRATIONS).filter((n) => n.endsWith(".sql")).sort()) {
      this.sqlite.exec(readFileSync(join(MIGRATIONS, f), "utf8"));
    }
  }
  prepare(sql) {
    return new Stmt(this.sqlite, sql);
  }
  async batch(stmts) {
    this.sqlite.exec("BEGIN");
    try {
      const out = stmts.map((s) => s._exec());
      this.sqlite.exec("COMMIT");
      return out;
    } catch (e) {
      this.sqlite.exec("ROLLBACK");
      throw e;
    }
  }
  // test helpers
  tables() {
    return this.sqlite.prepare("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'").all().map((r) => r.name);
  }
  dump(table) {
    return this.sqlite.prepare(`SELECT * FROM ${table}`).all().map(plain);
  }
  exec(sql) {
    this.sqlite.exec(sql);
  }
}
