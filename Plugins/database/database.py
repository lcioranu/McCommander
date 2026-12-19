#!/usr/bin/env python3
"""McCommander plugin: databases as folders.

/<connection>                      SQLite: one CSV file per table or view, and schema.sql
/<connection>/<schema>             PostgreSQL: one CSV file per table or view of that schema

The connections are listed in ~/Library/Application Support/McCommander/databases.json.
Everything is read-only: the plugin only runs SELECT.
"""
import csv
import json
import os
import shutil
import sqlite3
import subprocess
import sys

SETTINGS = os.path.expanduser("~/Library/Application Support/McCommander/databases.json")


def fail(message):
    sys.stderr.write(message + "\n")
    sys.exit(1)


def settings():
    path = os.environ.get("MCC_DATABASES", SETTINGS)
    try:
        with open(path, encoding="utf-8") as handle:
            data = json.load(handle)
    except FileNotFoundError:
        fail("No database is set up yet.\n\nChoose Plugins › Settings of Databases and list your databases there.")
    except ValueError as error:
        fail("The settings file is not valid JSON: %s\n%s" % (error, path))
    return data


def connection(name):
    for entry in settings().get("connections", []):
        if entry.get("name") == name:
            return entry
    fail("There is no database called “%s” in the settings." % name)


def quoted(identifier):
    return '"' + identifier.replace('"', '""') + '"'


def table_of(file_name):
    if not file_name.endswith(".csv"):
        fail("“%s” is not a table." % file_name)
    return file_name[:-4]


# ---- SQLite

def sqlite_open(entry):
    path = os.path.expanduser(entry.get("path", ""))
    if not os.path.isfile(path):
        fail("The database file is not there: " + path)
    return sqlite3.connect("file:" + path.replace("?", "%3f").replace("#", "%23") + "?mode=ro", uri=True), path


def sqlite_list(entry):
    db, path = sqlite_open(entry)
    modified = os.path.getmtime(path)
    names = [row[0] for row in db.execute(
        "SELECT name FROM sqlite_master WHERE type IN ('table', 'view') AND name NOT LIKE 'sqlite_%' ORDER BY name")]
    rows = [{"name": name + ".csv", "modified": modified} for name in names if "/" not in name]
    return rows + [{"name": "schema.sql", "modified": modified}]


def sqlite_get(entry, file_name, target, limit):
    db, _ = sqlite_open(entry)
    if file_name == "schema.sql":
        with open(target, "w", encoding="utf-8") as out:
            for (sql,) in db.execute("SELECT sql FROM sqlite_master WHERE sql IS NOT NULL ORDER BY type, name"):
                out.write(sql + ";\n\n")
        return
    cursor = db.execute("SELECT * FROM %s LIMIT ?" % quoted(table_of(file_name)), (limit,))
    with open(target, "w", encoding="utf-8", newline="") as out:
        writer = csv.writer(out)
        writer.writerow([column[0] for column in cursor.description])
        for row in cursor:
            writer.writerow(["" if value is None else value.hex() if isinstance(value, bytes) else value
                             for value in row])


# ---- PostgreSQL

def psql(entry, script, variables, output=None):
    tool = shutil.which("psql") or next((p for p in ("/opt/homebrew/bin/psql", "/usr/local/bin/psql",
                                                     "/Applications/Postgres.app/Contents/Versions/latest/bin/psql")
                                         if os.access(p, os.X_OK)), None)
    if not tool:
        fail("psql is not installed. Install it with:  brew install libpq")
    # -w: never stop to ask for a password; it comes from ~/.pgpass or the url.
    command = [tool, "-X", "-w", "-q", "-A", "-t", "-v", "ON_ERROR_STOP=1", "-d", entry.get("url", "")]
    for key, value in variables.items():
        command += ["-v", "%s=%s" % (key, value)]
    if output:
        command += ["-o", output]
    result = subprocess.run(command + ["-f", "-"], input=script, capture_output=True, text=True)
    if result.returncode != 0:
        fail(result.stderr.strip() or "psql ended with status %d" % result.returncode)
    return [line for line in result.stdout.splitlines() if line]


def postgres_list(entry, parts):
    if not parts:
        names = psql(entry, "SELECT schema_name FROM information_schema.schemata WHERE schema_name NOT LIKE 'pg\\_%' "
                            "AND schema_name <> 'information_schema' ORDER BY 1;\n", {})
        return [{"name": name, "dir": True} for name in names if "/" not in name]
    if len(parts) > 1:
        fail("A table is a file, not a folder.")
    names = psql(entry, "SELECT table_name FROM information_schema.tables WHERE table_schema = :'s' ORDER BY 1;\n",
                 {"s": parts[0]})
    return [{"name": name + ".csv"} for name in names if "/" not in name]


def postgres_get(entry, parts, target, limit):
    if len(parts) != 2:
        fail("Choose a table inside a schema.")
    psql(entry, 'COPY (SELECT * FROM :"s".:"t" LIMIT :n) TO STDOUT WITH (FORMAT csv, HEADER);\n',
         {"s": parts[0], "t": table_of(parts[1]), "n": str(int(limit))}, output=target)


# ---- Requests

def main(arguments):
    if len(arguments) < 2:
        fail("usage: database.py list <path> | get <path> <file>")
    verb = arguments[0]
    parts = [part for part in arguments[1].split("/") if part]
    limit = int(settings().get("maxRows", 100000))
    if verb == "list":
        if not parts:
            rows = [{"name": entry["name"], "dir": True} for entry in settings().get("connections", [])
                    if entry.get("name") and "/" not in entry["name"]]
        else:
            entry = connection(parts[0])
            if entry.get("type") == "sqlite":
                if len(parts) > 1:
                    fail("A table is a file, not a folder.")
                rows = sqlite_list(entry)
            elif entry.get("type") == "postgres":
                rows = postgres_list(entry, parts[1:])
            else:
                fail("“%s” has an unknown type. Use sqlite or postgres." % parts[0])
        print(json.dumps(rows))
    elif verb == "get":
        if len(parts) < 2 or len(arguments) < 3:
            fail("Choose a table.")
        entry = connection(parts[0])
        if entry.get("type") == "sqlite":
            sqlite_get(entry, parts[1], arguments[2], limit)
        elif entry.get("type") == "postgres":
            postgres_get(entry, parts[1:], arguments[2], limit)
        else:
            fail("“%s” has an unknown type. Use sqlite or postgres." % parts[0])
    else:
        fail("Databases are shown for reading only.")


if __name__ == "__main__":
    main(sys.argv[1:])
