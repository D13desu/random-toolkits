"""Generate synthetic SQLite/WAL evidence while a native connection is open."""
import pathlib, sqlite3, tempfile
out=pathlib.Path(__file__).parent
with tempfile.TemporaryDirectory() as directory:
    path=pathlib.Path(directory)/'snapshot.db'
    db=sqlite3.connect(path)
    db.execute('PRAGMA journal_mode=WAL')
    db.execute('PRAGMA wal_autocheckpoint=0')
    db.execute('CREATE TABLE events(id INTEGER PRIMARY KEY, message TEXT)')
    db.execute("INSERT INTO events VALUES(1,'checkpointed')")
    db.commit()
    db.execute('PRAGMA wal_checkpoint(TRUNCATE)')
    db.execute("INSERT INTO events VALUES(2,'committed in WAL')")
    db.commit()
    db.execute("INSERT INTO events VALUES(3,'second WAL commit')")
    db.commit()
    (out/'snapshot.db').write_bytes(path.read_bytes())
    (out/'snapshot.db-wal').write_bytes(pathlib.Path(str(path)+'-wal').read_bytes())
    db.close()
