import json
import os
import shutil
import sqlite3
import time
from contextlib import closing
from pathlib import Path

import kscl

MAX_BYTES = 32 * 1024**2
MIN_FREE = 512 * 1024**2
MAX_ROWS = 50000
DATABASE = Path('/var/lib/kscl-monitor/events.db')


def check_space(path):
    # Reserve room for growth and a rollback journal, in addition to the OS reserve.
    if shutil.disk_usage(path.parent).free < MIN_FREE + 3 * MAX_BYTES:
        raise RuntimeError('Archive: low disk space')
    if path.exists() and path.stat().st_size > MAX_BYTES:
        raise RuntimeError('Archive: existing database exceeds limit')


def batch(db, api, target, condition, limit):
    pages = MAX_BYTES // db.execute('PRAGMA page_size').fetchone()[0]
    if db.execute(f'PRAGMA max_page_count={pages}').fetchone()[0] != pages:
        raise RuntimeError('Archive: cannot enforce size limit')
    db.execute('PRAGMA temp_store=MEMORY')
    db.execute('PRAGMA journal_mode=DELETE')
    db.execute('CREATE TABLE IF NOT EXISTS events(id INTEGER PRIMARY KEY, stamp INTEGER NOT NULL, kind TEXT NOT NULL, severity INTEGER NOT NULL)')
    db.execute('CREATE TABLE IF NOT EXISTS progress(singleton INTEGER PRIMARY KEY CHECK(singleton=1), through INTEGER NOT NULL)')
    with db:
        db.execute('INSERT OR IGNORE INTO progress VALUES (1,?)', (target-1800,))
    start = db.execute('SELECT through FROM progress').fetchone()[0]
    if target < start:
        raise RuntimeError('clock moved backwards')
    end = min(start+300, target)
    # Re-read one minute for late arrivals. Commit the cursor only with the full batch.
    query = kscl.event_query(api, end, condition, ['GNRL_EA_SEVERITY'], days=(end-start+60)/86400)
    with db:
        before = db.total_changes
        for row in kscl.records(api, query, limit):
            stamp = kscl.epoch(row['rise_time'])
            if not start-60 <= stamp <= end:
                raise RuntimeError('event outside requested range')
            db.execute('INSERT INTO events VALUES (?,?,?,?) ON CONFLICT(id) DO NOTHING',
                       (int(row['event_db_id']), stamp, row['event_type'], int(row['GNRL_EA_SEVERITY'])))
        added = db.total_changes-before
        db.execute('UPDATE progress SET through=?', (end,))
        db.execute('DELETE FROM events WHERE stamp<?', (end-7*86400,))
        db.execute('DELETE FROM events WHERE id IN (SELECT id FROM events ORDER BY stamp DESC,id DESC LIMIT -1 OFFSET ?)', (MAX_ROWS,))
        stored = db.execute('SELECT count(*) FROM events').fetchone()[0]
    return dict(ok=1, through=end, lag=target-end, added=added, stored=stored)


def run():
    os.umask(0o077)
    check_space(DATABASE)
    cfg = json.loads(Path('/etc/zabbix/kscl/hybrid.json').read_text())
    api = kscl.API(cfg, kscl.counters())
    try:
        with closing(sqlite3.connect(DATABASE, timeout=1)) as db:
            return batch(db, api, int(time.time())-30, kscl.EVENT_FILTER, cfg.get('event_limit',25000))
    finally:
        api.conn.close()
