//! What is known about all files, in a database that can be made anew at any
//! time. One thread changes it; others may ask meanwhile.

use std::path::{Path, PathBuf};

use rusqlite::{params, params_from_iter, types::Value, Connection, OptionalExtension, Result};

use crate::{kinds::{Kind, Reader}, words};

/// A new one is made when this changes.
const VERSION: i64 = 2;

pub struct Index {
    db: Connection,
}

/// What the disk says about a file.
#[derive(Clone, PartialEq, Debug)]
pub struct Seen {
    pub name: String,
    pub is_folder: bool,
    pub inode: i64,
    pub size: i64,
    /// In nanoseconds, as a file may change twice within a second.
    pub modified: i64,
    pub changed: i64,
}

/// What the index knew about it.
#[derive(Clone, Debug)]
pub struct Known {
    pub id: i64,
    pub seen: Seen,
}

#[derive(Debug, Clone, Default)]
pub struct Question {
    pub text: String,
    /// Only below this folder.
    pub folder: Option<String>,
    pub kinds: Vec<Kind>,
    pub tag: Option<String>,
    /// Look into the files too.
    pub contents: bool,
    pub limit: usize,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Found {
    pub path: String,
    pub name: String,
    pub kind: Kind,
    pub size: i64,
    /// In seconds.
    pub modified: i64,
    pub score: f64,
    /// What was asked for is in the file, not in its name.
    pub in_text: bool,
}

/// Another way in for asking, once `open` has made sure that it is whole.
pub fn attach(file: &Path) -> Result<Index> { Ok(Index { db: connect(file)? }) }

pub fn open(file: &Path) -> Result<Index> {
    if let Some(index) = open_existing(file)? {
        return Ok(index);
    }
    for ending in ["", "-wal", "-shm"] {
        let _ = std::fs::remove_file(PathBuf::from(format!("{}{ending}", file.display())));
    }
    let db = connect(file)?;
    db.execute_batch(&format!(
        "CREATE TABLE files(id INTEGER PRIMARY KEY, parent TEXT NOT NULL, name TEXT NOT NULL, path TEXT NOT NULL UNIQUE, kind INTEGER NOT NULL,
            inode INTEGER NOT NULL, size INTEGER NOT NULL, modified INTEGER NOT NULL, changed INTEGER NOT NULL, tags TEXT NOT NULL DEFAULT '',
            waits INTEGER NOT NULL DEFAULT 0, uses REAL NOT NULL DEFAULT 0, used INTEGER NOT NULL DEFAULT 0);
         CREATE INDEX by_parent ON files(parent);
         CREATE INDEX by_waiting ON files(modified) WHERE waits = 1;
         CREATE INDEX by_tag ON files(tags) WHERE tags != '';
         CREATE VIRTUAL TABLE names USING fts5(words, content='', contentless_delete=1, tokenize='unicode61 remove_diacritics 2', prefix='1 2 3');
         CREATE VIRTUAL TABLE texts USING fts5(words, content='', contentless_delete=1, tokenize='unicode61 remove_diacritics 2', prefix='3');
         PRAGMA user_version = {VERSION};"
    ))?;
    Ok(Index { db })
}

fn open_existing(file: &Path) -> Result<Option<Index>> {
    if !file.exists() {
        return Ok(None);
    }
    let was_cut_off = std::fs::metadata(format!("{}-wal", file.display())).is_ok_and(|facts| facts.len() > 0);
    let Ok(db) = connect(file) else { return Ok(None) };
    let version: i64 = db.query_row("PRAGMA user_version", [], |row| row.get(0)).unwrap_or(0);
    // Left over only if the last one did not end in order, as after a power cut.
    let is_whole = version == VERSION && (!was_cut_off || db.query_row("PRAGMA quick_check(1)", [], |row| row.get::<_, String>(0)).is_ok_and(|text| text == "ok"));
    Ok(is_whole.then_some(Index { db }))
}

fn connect(file: &Path) -> Result<Connection> {
    let db = Connection::open(file)?;
    db.busy_timeout(std::time::Duration::from_secs(10))?;
    db.execute_batch("PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL; PRAGMA cache_size = -16000; PRAGMA temp_store = MEMORY; PRAGMA journal_size_limit = 16000000;")?;
    db.set_prepared_statement_cache_capacity(64);
    Ok(db)
}

pub fn join(parent: &str, name: &str) -> String {
    if parent == "/" { format!("/{name}") } else { format!("{parent}/{name}") }
}

impl Index {
    pub fn in_one_go<T>(&mut self, work: impl FnOnce(&mut Self) -> Result<T>) -> Result<T> {
        self.db.execute_batch("BEGIN IMMEDIATE")?;
        let result = work(self);
        self.db.execute_batch(if result.is_ok() { "COMMIT" } else { "ROLLBACK" })?;
        result
    }

    // MARK: Files

    pub fn children(&self, folder: &str) -> Result<Vec<Known>> {
        let mut query = self.db.prepare_cached("SELECT id, name, kind, inode, size, modified, changed FROM files WHERE parent = ?")?;
        let rows = query.query_map([folder], |row| {
            Ok(Known {
                id: row.get(0)?,
                seen: Seen {
                    name: row.get(1)?, is_folder: [Kind::Folder as i64, Kind::App as i64].contains(&row.get(2)?), inode: row.get(3)?, size: row.get(4)?,
                    modified: row.get(5)?, changed: row.get(6)?,
                },
            })
        })?;
        rows.collect()
    }

    pub fn add(&self, folder: &str, seen: &Seen, tags: &str) -> Result<i64> {
        let waits = !seen.is_folder && seen.size > 0 && Reader::of(&seen.name).is_some();
        self.db.prepare_cached(
            "INSERT INTO files(parent, name, path, kind, inode, size, modified, changed, tags, waits) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?)")?
            .execute(params![folder, seen.name, join(folder, &seen.name), Kind::of(&seen.name, seen.is_folder) as i64, seen.inode, seen.size, seen.modified, seen.changed, tags, waits])?;
        let id = self.db.last_insert_rowid();
        self.db.prepare_cached("INSERT INTO names(rowid, words) VALUES(?, ?)")?.execute(params![id, words::of_name(&seen.name)])?;
        Ok(id)
    }

    /// The same file with other facts. It is only read again if its content changed.
    pub fn update(&self, known: &Known, seen: &Seen, tags: &str) -> Result<()> {
        let is_new = known.seen.size != seen.size || known.seen.modified != seen.modified || known.seen.is_folder != seen.is_folder;
        let waits = is_new && !seen.is_folder && Reader::of(&seen.name).is_some();
        self.db.prepare_cached("UPDATE files SET kind = ?, inode = ?, size = ?, modified = ?, changed = ?, tags = ?, waits = MAX(waits, ?) WHERE id = ?")?
            .execute(params![Kind::of(&seen.name, seen.is_folder) as i64, seen.inode, seen.size, seen.modified, seen.changed, tags, waits, known.id])?;
        Ok(())
    }

    /// Another name or place, with all that is in it.
    pub fn rename(&self, id: i64, folder: &str, seen: &Seen, tags: &str) -> Result<()> {
        let old: String = self.db.query_row("SELECT path FROM files WHERE id = ?", [id], |row| row.get(0))?;
        let new = join(folder, &seen.name);
        // Something else may have had the name; it is gone, or it would not be free.
        if let Some(other) = self.id(&new)?.filter(|other| *other != id) {
            self.remove(other)?;
        }
        // Another ending may mean that it can be read now, or not any more.
        let waits = !seen.is_folder && Reader::of(&seen.name) != Reader::of(Path::new(&old).file_name().unwrap_or_default().to_string_lossy().as_ref());
        self.db.prepare_cached("UPDATE files SET parent = ?, name = ?, path = ?, kind = ?, changed = ?, tags = ?, waits = MAX(waits, ?) WHERE id = ?")?
            .execute(params![folder, seen.name, new, Kind::of(&seen.name, seen.is_folder) as i64, seen.changed, tags, waits, id])?;
        self.db.prepare_cached("DELETE FROM names WHERE rowid = ?")?.execute([id])?;
        self.db.prepare_cached("INSERT INTO names(rowid, words) VALUES(?, ?)")?.execute(params![id, words::of_name(&seen.name)])?;
        if seen.is_folder {
            let length = old.chars().count() as i64 + 1;
            self.db.execute(
                "UPDATE files SET path = ?1 || substr(path, ?2), parent = ?1 || substr(parent, ?2) WHERE path >= ?3 || '/' AND path < ?3 || '0'",
                params![new, length, old])?;
        }
        Ok(())
    }

    pub fn remove(&self, id: i64) -> Result<()> {
        let path: Option<String> = self.db.query_row("SELECT path FROM files WHERE id = ?", [id], |row| row.get(0)).optional()?;
        let Some(path) = path else { return Ok(()) };
        self.remove_below(&path)?;
        self.remove_row(id)
    }
    pub fn remove_below(&self, folder: &str) -> Result<()> {
        let ids: Vec<i64> = self.db.prepare_cached("SELECT id FROM files WHERE path >= ?1 || '/' AND path < ?1 || '0'")?
            .query_map([folder], |row| row.get(0))?.collect::<Result<_>>()?;
        ids.into_iter().try_for_each(|id| self.remove_row(id))
    }
    fn remove_row(&self, id: i64) -> Result<()> {
        for query in ["DELETE FROM files WHERE id = ?", "DELETE FROM names WHERE rowid = ?", "DELETE FROM texts WHERE rowid = ?"] {
            self.db.prepare_cached(query)?.execute([id])?;
        }
        Ok(())
    }

    fn id(&self, path: &str) -> Result<Option<i64>> {
        self.db.prepare_cached("SELECT id FROM files WHERE path = ?")?.query_row([path], |row| row.get(0)).optional()
    }
    pub fn path(&self, id: i64) -> Result<Option<String>> {
        self.db.prepare_cached("SELECT path FROM files WHERE id = ?")?.query_row([id], |row| row.get(0)).optional()
    }
    /// All folders in a folder, however deep.
    pub fn folders_below(&self, folder: &str) -> Result<Vec<String>> {
        self.db.prepare_cached("SELECT path FROM files WHERE path >= ?1 || '/' AND path < ?1 || '0' AND kind = 1")?.query_map([folder], |row| row.get(0))?.collect()
    }
    pub fn count(&self) -> Result<(u64, u64)> {
        let count = |what: &str| self.db.query_row(what, [], |row| row.get::<_, i64>(0)).map(|n| n as u64);
        Ok((count("SELECT count(*) FROM files")?, count("SELECT count(*) FROM files WHERE waits = 1")?))
    }

    // MARK: Contents

    /// The next file to read, the newest first.
    pub fn next_waiting(&self) -> Result<Option<(i64, String, i64)>> {
        self.db.prepare_cached("SELECT id, path, modified FROM files WHERE waits = 1 ORDER BY modified DESC LIMIT 1")?
            .query_row([], |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?))).optional()
    }
    /// `modified` is from when reading began. If it changed since, it waits again.
    pub fn set_text(&self, id: i64, modified: i64, text: Option<&str>) -> Result<()> {
        let done = self.db.prepare_cached("UPDATE files SET waits = 0 WHERE id = ? AND modified = ?")?.execute(params![id, modified])?;
        if done == 0 {
            return Ok(());
        }
        self.db.prepare_cached("DELETE FROM texts WHERE rowid = ?")?.execute([id])?;
        if let Some(text) = text {
            // With the name, so that one word may be there and one in the text.
            let name: String = self.db.query_row("SELECT name FROM files WHERE id = ?", [id], |row| row.get(0))?;
            self.db.prepare_cached("INSERT INTO texts(rowid, words) VALUES(?, ?)")?.execute(params![id, format!("{}\n{}", words::of_name(&name), words::spaced(text))])?;
        }
        Ok(())
    }
    pub fn forget_texts(&self) -> Result<()> {
        self.db.execute_batch("DELETE FROM texts")
    }
    /// All documents wait to be read, after that was switched on again.
    pub fn read_all_again(&mut self) -> Result<()> {
        let files: Vec<(i64, String)> = self.db.prepare("SELECT id, name FROM files WHERE kind != 1 AND size > 0")?.query_map([], |row| Ok((row.get(0)?, row.get(1)?)))?.collect::<Result<_>>()?;
        self.in_one_go(|index| {
            for (id, _) in files.iter().filter(|(_, name)| Reader::of(name).is_some()) {
                index.db.prepare_cached("UPDATE files SET waits = 1 WHERE id = ?")?.execute([id])?;
            }
            Ok(())
        })
    }
    /// Makes the index smaller and faster. Cheap if there is little to do.
    pub fn tidy(&self) -> Result<()> {
        self.db.execute_batch("INSERT INTO names(names, rank) VALUES('merge', 200); INSERT INTO texts(texts, rank) VALUES('merge', 500); PRAGMA optimize; PRAGMA wal_checkpoint(TRUNCATE);")
    }

    // MARK: Use

    /// Someone opened it. What is used often and lately comes first.
    pub fn was_used(&self, path: &str, now: i64) -> Result<()> {
        // Half of it is forgotten in two weeks.
        self.db.execute("UPDATE files SET uses = uses * pow(0.5, (?2 - used) / 1209600.0) + 1, used = ?2 WHERE path = ?1", params![path, now])?;
        Ok(())
    }

    // MARK: Asking

    pub fn interrupt(&self) -> rusqlite::InterruptHandle { self.db.get_interrupt_handle() }

    pub fn find(&self, question: &Question, now: i64) -> Result<Vec<Found>> {
        let limit = question.limit.clamp(1, 10_000);
        let mut filter = String::new();
        let mut values: Vec<Value> = Vec::new();
        if let Some(folder) = question.folder.as_deref().filter(|f| *f != "/") {
            filter += " AND f.path >= ? || '/' AND f.path < ? || '0'";
            values.extend([Value::from(folder.to_string()), Value::from(folder.to_string())]);
        }
        if !question.kinds.is_empty() {
            let list: Vec<String> = question.kinds.iter().map(|kind| (*kind as i64).to_string()).collect();
            filter += &format!(" AND f.kind IN ({})", list.join(","));
        }
        if let Some(tag) = &question.tag {
            filter += " AND f.tags != '' AND instr(',' || f.tags || ',', ',' || ? || ',') > 0";
            values.push(Value::from(tag.clone()));
        }
        const FACTS: &str = "f.path, f.name, f.kind, f.size, f.modified, f.uses, f.used";
        let read = |query: String, values: Vec<Value>, in_text: bool| -> Result<Vec<(i64, Found)>> {
            let mut query = self.db.prepare_cached(&query)?;
            let rows = query.query_map(params_from_iter(values), |row| {
                let mut found = Found {
                    path: row.get(1)?, name: row.get(2)?, kind: Kind::from_number(row.get(3)?), size: row.get(4)?,
                    modified: row.get::<_, i64>(5)? / 1_000_000_000, score: 0.0, in_text,
                };
                found.score = score(&found, &question.text, row.get(6)?, row.get(7)?, now);
                Ok((row.get(0)?, found))
            })?;
            rows.collect()
        };

        let Some(names) = words::query(&question.text, true) else {
            // Nothing but filters.
            if question.kinds.is_empty() && question.tag.is_none() {
                return Ok(Vec::new());
            }
            let query = format!("SELECT f.id, {FACTS} FROM files f WHERE 1 {filter} ORDER BY f.modified DESC LIMIT {limit}");
            return Ok(read(query, values, false)?.into_iter().map(|(_, found)| found).collect());
        };
        // So many that the best are among them, also for a single letter.
        let many = 5000.max(limit * 4);
        let query = format!("SELECT f.id, {FACTS} FROM names JOIN files f ON f.id = names.rowid WHERE names MATCH ? {filter} ORDER BY f.uses > 0 DESC, f.modified DESC LIMIT {many}");
        let mut out = read(query, [vec![Value::from(names)], values.clone()].concat(), false)?;
        if question.contents && question.text.chars().count() > 2 {
            if let Some(texts) = words::query(&question.text, false) {
                let known: std::collections::HashSet<i64> = out.iter().map(|(id, _)| *id).collect();
                let query = format!("SELECT f.id, {FACTS} FROM texts JOIN files f ON f.id = texts.rowid WHERE texts MATCH ? {filter} ORDER BY texts.rank LIMIT {limit}");
                let found = read(query, [vec![Value::from(texts)], values].concat(), true)?;
                let count = found.len().max(1) as f64;
                // The order in which the index gives them tells how well they fit.
                out.extend(found.into_iter().enumerate().filter(|(_, (id, _))| !known.contains(id)).map(|(i, (id, mut found))| {
                    found.score += 10.0 * (1.0 - i as f64 / count);
                    (id, found)
                }));
            }
        }
        let mut out: Vec<Found> = out.into_iter().map(|(_, found)| found).collect();
        out.sort_by(|a, b| b.score.total_cmp(&a.score).then(b.modified.cmp(&a.modified)).then(a.path.cmp(&b.path)));
        out.truncate(limit);
        Ok(out)
    }
}

/// How likely it is that someone meant this file.
fn score(found: &Found, text: &str, uses: f64, used: i64, now: i64) -> f64 {
    let (name, text) = (words::plain(&found.name), words::plain(text.trim()));
    let stem = name.rsplit_once('.').filter(|(stem, _)| !stem.is_empty()).map_or(name.as_str(), |(stem, _)| stem);
    let fit = match () {
        _ if found.in_text => 15.0,
        _ if name == text || stem == text => 100.0,
        _ if name.starts_with(&text) => 70.0,
        _ if name.contains(&text) => 55.0,
        _ => 45.0,
    };
    let days = |since: i64| (now - since).max(0) as f64 / 86400.0;
    let use_lately = uses * 0.5f64.powf(days(used) / 14.0);
    let depth = found.path.matches('/').count() as f64;
    fit + 15.0 * 0.5f64.powf(days(found.modified) / 30.0) + 25.0 * (1.0 - (-use_lately / 2.0).exp())
        + if found.kind == Kind::Folder { 4.0 } else { 0.0 }
        // Parts of programs are many, and seldom what someone looks for.
        - if found.kind == Kind::Code { 6.0 } else { 0.0 }
        - depth.min(12.0) * 0.8
}
