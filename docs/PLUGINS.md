# Plugins

A plugin shows something that is not a folder on disk (a cloud account, a database, an API) as folders and
files in a panel. Open the list with Commands › Plugins (⌘P) or the puzzle button.

## Plugins that come with the app

| Plugin | Shows | Needs |
|---|---|---|
| Cloud Storage | Google Drive, OneDrive, Dropbox, S3 and the other services rclone supports. Browse, view, copy both ways, new folder, rename, delete. | `brew install rclone`, then Plugins › Set Up Cloud Storage to sign in to each account. rclone keeps the sign-in; McCommander stores nothing. |
| Databases | SQLite and PostgreSQL. Every table or view is a CSV file; SQLite also has `schema.sql`. Read-only. | Plugins › Settings of Databases lists the databases. PostgreSQL needs `psql` and takes its password from `~/.pgpass`. |

A table file holds at most `maxRows` rows (100 000 unless the settings say otherwise).

## Writing a plugin

A plugin is a folder in `~/Library/Application Support/McCommander/Plugins/` (Plugins › Open Plugins Folder).
The folder name is the plugin's id (letters, digits, `-`, `_`). It holds `plugin.json` and a program in any
language: a shell or Python script, or a compiled Swift, Rust or Go binary. The program must be executable.

A plugin runs with your user's rights, like any program you start. Install only plugins you trust.

### plugin.json

```json
{
  "name": "My Service",
  "description": "One line shown as a tooltip.",
  "command": "myservice.py",
  "can": ["get", "put", "mkdir", "delete", "rename"],
  "setup": "myservice-login",
  "settings": "~/Library/Application Support/McCommander/myservice.json",
  "settingsTemplate": "{}\n"
}
```

- `command`: the program, relative to the plugin folder. Required.
- `can`: what the plugin supports besides listing. Leave out what it cannot do; the app then refuses those
  commands itself.
- `setup` (optional): a command that Plugins › … Other Services and Accounts runs in a terminal window.
- `connect` (optional): a list of `{"title": "Google Drive", "command": "… {name} …"}`. Each becomes a
  "Connect Google Drive…" entry in the Plugins menu. The user is asked for a short name, which replaces `{name}`,
  and the command runs in a terminal window.
- `settings` (optional): a file that Plugins › Settings of … opens in the editor. It is created from
  `settingsTemplate` the first time.

### Requests

The app starts the program once per request, in the plugin's folder, with the request as arguments. Paths start
with `/`; `/` is the plugin's top folder. A request succeeds when the program ends with status 0. On failure it
ends with another status and writes one message for the user to standard error.

| Request | Arguments | The program must |
|---|---|---|
| `list` | `<path>` | print the folder's entries as JSON (below) |
| `get` | `<path> <local file>` | write the file at `<path>` to `<local file>` |
| `put` | `<local file> <path>` | store the local file at `<path>`, replacing one that is there |
| `mkdir` | `<path>` | create the folder |
| `delete` | `<path>` | delete one file |
| `rmdir` | `<path>` | delete a folder and everything in it (needs `delete` in `can`) |
| `rename` | `<path> <new path>` | rename or move within the plugin |

Only `list` is required. The app copies folders by listing them and calling `get` or `put` for each file.

`list` prints a JSON array, one object per entry:

```json
[
  {"name": "Photos", "dir": true},
  {"name": "report.pdf", "size": 48213, "modified": 1766147000}
]
```

`name` is required and cannot contain `/`. `dir` is false when left out. `size` is in bytes. `modified` is seconds
since 1970, or an ISO 8601 date such as `2026-12-19T14:01:00Z`.

### A complete example

`~/Library/Application Support/McCommander/Plugins/hello/plugin.json`:

```json
{"name": "Hello", "command": "hello.sh", "can": ["get"]}
```

`hello.sh` (run `chmod +x hello.sh`):

```sh
#!/bin/sh
case "$1" in
list) echo '[{"name": "greeting.txt", "size": 13}]' ;;
get)  echo "Hello, world" > "$3" ;;
*)    echo "Not supported" >&2; exit 1 ;;
esac
```

`Plugins/cloud/cloud.py` and `Plugins/database/database.py` in this repository are fuller examples.

### Limits

- The program is started for every request, so a slow start makes browsing slow. Keep a sign-in in a file or in
  the keychain, not in memory.
- There is no progress bar and no cancel for a single `get` or `put`.
- A plugin path is not restored when the app starts again.
