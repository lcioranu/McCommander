#!/usr/bin/env python3
"""McCommander plugin: cloud storage through rclone.

The top folder lists the accounts set up in rclone ("remotes"). Below an account are its folders and files.
rclone keeps the sign-in for each account; this plugin stores nothing.
"""
import json
import os
import re
import shutil
import subprocess
import sys
from datetime import datetime


def fail(message):
    sys.stderr.write(message + "\n")
    sys.exit(1)


def rclone_path():
    for candidate in (os.environ.get("MCC_RCLONE"), shutil.which("rclone"),
                      "/opt/homebrew/bin/rclone", "/usr/local/bin/rclone"):
        if candidate and os.access(candidate, os.X_OK):
            return candidate
    fail("rclone is not installed.\n\nInstall it in the terminal with:  brew install rclone\n"
         "Then open Plugins (⌘P) and choose Connect Google Drive, Connect OneDrive or another service.")


def rclone(*arguments):
    result = subprocess.run([rclone_path(), *arguments], capture_output=True, text=True)
    if result.returncode != 0:
        lines = [line for line in result.stderr.strip().splitlines() if line.strip()]
        # rclone starts its messages with the date, the time and a level.
        lines = [re.sub(r"^\d{4}/\d\d/\d\d \d\d:\d\d:\d\d \w+\s*: ", "", line) for line in lines]
        fail(lines[-1] if lines else "rclone ended with status %d" % result.returncode)
    return result.stdout


def target(path):
    """/account/folder/file  ->  account:folder/file"""
    parts = path.strip("/").split("/", 1)
    if not parts[0]:
        fail("Choose an account first.")
    return parts[0] + ":" + (parts[1] if len(parts) > 1 else "")


def inside_account(path, what):
    if "/" not in path.strip("/"):
        fail("%s is not possible in the list of accounts. Accounts are added from the Plugins menu (⌘P)."
             % what)
    return target(path)


def seconds(stamp):
    # rclone writes nine digits after the second; Python reads at most six.
    stamp = re.sub(r"(\.\d{6})\d+", r"\1", stamp or "").replace("Z", "+00:00")
    try:
        return datetime.fromisoformat(stamp).timestamp()
    except ValueError:
        return 0


def main(arguments):
    if not arguments:
        fail("usage: cloud.py list|get|put|mkdir|delete|rmdir|rename …")
    verb, rest = arguments[0], arguments[1:]
    if verb == "list":
        if rest[0].strip("/") == "":
            names = [line.rstrip(":") for line in rclone("listremotes").splitlines() if line.strip()]
            if not names:
                fail("No cloud account is connected yet.\n\nOpen Plugins (⌘P) and choose Connect Google Drive, "
                     "Connect OneDrive or another service. Your browser opens for the sign-in.")
            print(json.dumps([{"name": name, "dir": True} for name in names]))
        else:
            rows = json.loads(rclone("lsjson", target(rest[0])))
            print(json.dumps([{"name": row["Name"], "dir": row.get("IsDir", False),
                               "size": max(row.get("Size", 0), 0), "modified": seconds(row.get("ModTime"))}
                              for row in rows]))
    elif verb == "get":
        rclone("copyto", inside_account(rest[0], "Copying"), rest[1])
    elif verb == "put":
        rclone("copyto", rest[0], inside_account(rest[1], "Copying"))
    elif verb == "mkdir":
        rclone("mkdir", inside_account(rest[0], "Creating a folder"))
    elif verb == "delete":
        rclone("deletefile", inside_account(rest[0], "Deleting"))
    elif verb == "rmdir":
        rclone("purge", inside_account(rest[0], "Deleting"))
    elif verb == "rename":
        rclone("moveto", inside_account(rest[0], "Renaming"), inside_account(rest[1], "Renaming"))
    else:
        fail("Unknown request: " + verb)


if __name__ == "__main__":
    main(sys.argv[1:])
