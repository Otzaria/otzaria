"""Classify an extracted FULL installer database before fetching Bavli PDFs."""

import sqlite3
import sys
from pathlib import Path


def classify(path: Path) -> str:
    with sqlite3.connect(f"{path.resolve().as_uri()}?mode=ro", uri=True) as db:
        tables = {
            name for (name,) in db.execute("SELECT name FROM sqlite_master WHERE type = 'table'")
        }
        if "schema_meta" in tables:
            rows = db.execute(
                "SELECT value FROM schema_meta WHERE key = 'db_schema_version'"
            ).fetchall()
            if len(rows) == 1:
                value = str(rows[0][0])
                if value.isascii() and value.isdecimal() and int(value) > 0:
                    return "integrated" if int(value) >= 8 else "legacy"
        elif {"category", "book", "line"} <= tables and not any(
            name.startswith("fixed_page_") for name in tables
        ):
            return "legacy"
    raise ValueError("unrecognized library schema")


if __name__ == "__main__":
    try:
        print(classify(Path(sys.argv[1])))
    except (sqlite3.Error, ValueError) as error:
        sys.exit(f"Cannot classify Bavli assets for {sys.argv[1]}: {error}")
