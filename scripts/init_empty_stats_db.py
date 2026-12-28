#!/usr/bin/env python3
"""Create a clean, empty KOReader statistics.sqlite3 (schema 20221111).

Pre-creating a valid empty schema avoids the first-run startup race where
Simple UI's stats_ledger touches statistics.sqlite3 before KOReader's
statistics plugin initializes the database (causing a 'no such table: page_stat'
warning and an empty-database confirmation dialog).
"""

import pathlib
import sqlite3
import sys

SCHEMA_VERSION = 20221111

DDL_STATEMENTS = [
    """
    CREATE TABLE book (
        id integer PRIMARY KEY autoincrement,
        title text,
        authors text,
        notes integer,
        last_open integer,
        highlights integer,
        pages integer,
        series text,
        language text,
        md5 text,
        total_read_time integer,
        total_read_pages integer
    )
    """,
    "CREATE UNIQUE INDEX book_title_authors_md5 ON book(title, authors, md5)",
    """
    CREATE TABLE page_stat_data (
        id_book integer,
        page integer NOT NULL DEFAULT 0,
        start_time integer NOT NULL DEFAULT 0,
        duration integer NOT NULL DEFAULT 0,
        total_pages integer NOT NULL DEFAULT 0,
        UNIQUE (id_book, page, start_time),
        FOREIGN KEY(id_book) REFERENCES book(id)
    )
    """,
    "CREATE INDEX page_stat_data_start_time ON page_stat_data(start_time)",
    """
    CREATE TABLE numbers (
        number INTEGER PRIMARY KEY
    )
    """,
    """
    CREATE VIEW page_stat AS
        SELECT id_book, first_page + idx - 1 AS page, start_time,
               duration / (last_page - first_page + 1) AS duration
        FROM (
            SELECT id_book, page, total_pages, pages, start_time, duration,
                ((page - 1) * pages) / total_pages + 1 AS first_page,
                max(((page - 1) * pages) / total_pages + 1, (page * pages) / total_pages) AS last_page,
                idx
            FROM page_stat_data
            JOIN book ON book.id = id_book
            JOIN (SELECT number AS idx FROM numbers) AS N ON idx <= (last_page - first_page + 1)
        )
    """,
    "CREATE INDEX idx_simpleui_book_md5 ON book(md5)",
]


def init_db(dest: pathlib.Path) -> None:
    dest.parent.mkdir(parents=True, exist_ok=True)
    if dest.exists():
        dest.unlink()

    con = sqlite3.connect(str(dest))
    try:
        for stmt in DDL_STATEMENTS:
            con.execute(stmt)
        con.executemany("INSERT INTO numbers (number) VALUES (?)", [(i,) for i in range(1, 1001)])
        con.execute(f"PRAGMA user_version = {SCHEMA_VERSION}")
        con.commit()

        ver = con.execute("PRAGMA user_version").fetchone()[0]
        books = con.execute("SELECT count(*) FROM book").fetchone()[0]
        stats = con.execute("SELECT count(*) FROM page_stat_data").fetchone()[0]
        assert ver == SCHEMA_VERSION and books == 0 and stats == 0
    finally:
        con.close()


def main() -> int:
    if len(sys.argv) != 2:
        print(f"Usage: {sys.argv[0]} <output-path/statistics.sqlite3>", file=sys.stderr)
        return 2
    out = pathlib.Path(sys.argv[1])
    init_db(out)
    print(f"Created clean empty statistics.sqlite3 at {out} (schema {SCHEMA_VERSION}, 0 rows)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
