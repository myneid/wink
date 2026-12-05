# Portable web plugins — API 1 (experimental)

Wink implements the first host. Blink for iOS does **not** yet include an Apps host.
The package, JavaScript contract and capability names are platform-neutral:
a future Blink host should load the same package without changes to its code.
Do not branch on host name when capability detection suffices.

## Try it

Build Wink and choose **Apps → Plugin Playground**. Each plugin has its own
tab in the current Wink window (one instance per ID). Reopening an app selects
its existing tab. If no Wink window exists, a new window is created. **Apps → Open Apps Folder…** reveals
`~/Library/Application Support/Wink/Plugins/`. Copy a package directory there;
the menu rescans when opened. No restart, registry or install script is needed.
Bundled IDs take precedence; duplicate user IDs are ignored. Invalid packages
appear disabled with the validation reason in their tooltip.

## Build an hterm TUI

To try it on Wink, paste this URL into **Apps → Install from GitHub…**:

```text
https://github.com/myneid/wink/tree/main/examples/hterm-tui
```

Choose **Download for Review**, then **Install**. The starter requests no native
permissions and runs on Wink 0.9.1; no app upgrade is needed.

Copy [the TUI Starter package](../examples/hterm-tui/) into your repository.
Change the ID and name in `manifest.json`, then replace the sample checklist
in `app.js` with your own app. Keep `terminal.js`, the vendored hterm script
and its license alongside the app. No generator or build step is required.

`terminal.js` mounts hterm and passes your app terminal input and resize
events. Write text or ANSI escape sequences with `write(text)` and query
columns and rows with `size()`. The sample includes touch buttons for users
without a hardware keyboard. Keep scripts in local files, not inline script
tags or CDN URLs.

For local testing, copy the package into **Apps → Open Apps Folder…** and
open **TUI Starter** from the Apps menu. To distribute it, put the
ready-to-run package in a public GitHub repository and share the repository
(or package-folder) URL for **Apps → Install from GitHub…**.

This uses the existing API 1 manifest with no extra permissions. hterm
renders in the plugin's own WebView, never in the user's login-shell tab.
App logic runs as JavaScript in that WebView: there is no shell, PTY, Node,
or native process. The package does not call Wink-only APIs; Blink still
needs an API 1 Apps host before it can install or open these packages. The
starter was tested in an iPhone simulator WKWebView test host, not in Blink.

## Install from GitHub

Choose **Apps → Install from GitHub…** and paste either:

- `https://github.com/owner/plugin` (manifest at repository root; default branch)
- `https://github.com/owner/repo/tree/main/path/to/plugin` (manifest in that folder)
- `https://github.com/owner/repo/tree/<40-character-commit>/path/to/plugin`

Choose **Download for Review** to contact GitHub, then review the app name,
version, ID, repository, pinned commit and permissions. **Install** moves the
validated snapshot into the Apps folder and opens it. Cancel leaves it
uninstalled. Downloads are staged in Wink's `PluginDownloads` sibling folder;
cancelled/failed staging files are retained, not shown in the Apps menu.

Public repositories only; no GitHub login, Git executable, package manager,
submodule, build script or remote code execution during installation. Publish
ready-to-run HTML/JS/CSS assets alongside `manifest.json`. Files are pinned to
one commit even if the branch moves during download. Branch names containing
slashes require a commit-SHA link (tree URLs otherwise treat the first segment
after `tree` as the reference). Link folder names use letters, digits, dots,
underscores or hyphens. Private repositories and GitHub release ZIP links are
not supported in this version.

The installer rejects symlinks/submodules, traversal, incomplete repository
trees, over 256 files, files over 8 MiB, packages over 32 MiB and invalid
manifests. An existing or bundled plugin ID cannot be replaced. There are no
automatic updates yet. Installed packages record repository/path/commit/time
in a host-written `.wink-source.json`; packages cannot supply that filename.
This receipt is provenance, not proof of publisher identity or code safety.
GitHub requests use an ephemeral unauthenticated session; rate limits apply.
The plugin itself still has **no network capability** after installation.

## Package contract

```
org.example.myapp/
  manifest.json
  index.html
  app.js
  style.css
```

```json
{
  "manifestVersion": 1,
  "id": "org.example.myapp",
  "name": "My App",
  "version": "1.0.0",
  "entry": "index.html",
  "permissions": ["storage"]
}
```

IDs are lowercase reverse-domain identifiers (letters, digits and hyphens in
segments; first segment starts with a letter). Entry must be a relative `.html`
file inside the package. Symlinks resolving outside the package, parent traversal,
unknown permissions and unsupported manifest versions are rejected. Manifest
limit: 64 KiB; individual asset limit: 8 MiB. Use separate script/style files:
inline scripts, inline styles, eval and remote assets are intentionally blocked.
Asset paths are case sensitive; use relative URLs, not host-specific paths.

Optional `"commands": ["dbw"]` (Blink): up to four shell commands, each 2–32
lowercase letters, digits or dashes, that open the app full screen in a new
Blink tab. A name Blink already has, or one another installed app claimed
first, is never taken; Blink shows conflicts when reviewing an install and
refuses it. Everything after the command is passed to the app as
`blink.host.info().launch` = `{command, args}`. Blink also has `apps` (list
apps) and `apps open <id|name|command> [args…]`. Wink ignores the field.

## JavaScript contract

`window.blink` is available before the entry document runs. Methods return
Promises and reject with an error on unsupported operations, invalid arguments
or missing permissions. No SDK dependency or build system is required.

```js
const info = await blink.host.info();
// {apiVersion: 1, host: 'wink', platform: 'macos', pluginID: '...',
//  capabilities: ['host.info', 'storage.get', 'storage.set']}
if (info.capabilities.includes('storage.set')) {
  await blink.storage.set('note', 'hello');
  const note = await blink.storage.get('note');
}
```

- `blink.apiVersion`: 1.
- `blink.host.info()`: always available, no permission required.
- `blink.storage.get(key)`: string or null when missing; requires `storage`.
- `blink.storage.set(key, value)`: resolves true; string values only, requires
  `storage`. Keys: 1–256 UTF-8 bytes. Aggregate serialized quota: 64 KiB/plugin.
  Use JSON.stringify/parse for structured values. Data persists across windows
  and launches in native UserDefaults, namespaced by manifest ID; no cloud sync.

Storage is not a secrets vault. Packages claiming the same ID share its stored
data; there is no publisher identity/signature verification in this local-only
prototype. Install trusted packages only. Permission declarations are validated
and enforced, not an interactive approval/publisher trust system.

## Isolation and limits

Each window uses a fresh nonpersistent WebKit data store and a custom
`blink-plugin://<id>/` resource handler limited to that package's regular files.
The host applies CSP to served documents: no network connections, remote
resources, frames, media, forms or object embedding. Navigation outside that
plugin origin is cancelled. Native bridge messages must come from the main
frame and its plugin origin. It exposes no shell, PTY, SSH state, arbitrary
filesystem access, clipboard or native music controls.

Thus v1 is **not yet a Spotify/Apple Music player**. Those need separately
specified, capability-detected native services plus an authentication and
permission design. Network capability, background audio, plugin signatures,
marketplace, lifecycle events and iOS/App Store distribution are
future work, not promises made by this implementation. This is a web-app
extension host, not a runtime for native TUI binaries.

## Verification

`tools/check-plugins.sh` runs package boundary checks, offline GitHub installer fixtures, plus a real macOS
WKWebView loading the example, querying the host, saving a note, and closing.
It needs a logged-in macOS GUI session. Fixtures and binaries are retained in
/tmp. Full Swift type-check:

```
swiftc -typecheck -swift-version 5 -import-objc-header Sources/pty.h Sources/*.swift
```

## Bundled Spotify example (experimental)

**Apps → Spotify** opens a keyboard-driven Spotify player. This is a
web plugin with directly rendered artwork, not a PTY or Kitty-graphics backend.
It provides OAuth login, track search, liked songs, playlist browsing, queue
browsing/addition, device transfer, play/pause, skipping, seek, volume,
shuffle and repeat. **Play in Wink** connects Spotify’s Web Playback SDK and transfers
playback to Wink; Spotify Premium is required. Existing accounts must disconnect
and reconnect once to grant the new `streaming`, email and profile scopes.
Playlist editing, library mutation and podcasts are not implemented.

Streaming is experimental: a real WKWebView probe confirms secure custom-origin
FairPlay support and SDK loading. Account authorization, DRM license acquisition
and audible playback still require a live Premium-account test; SDK loading
alone is not proof of successful audio.

The bundled plugin includes Wink’s public Spotify client ID; users click
**Connect with Spotify** without registering their own app. Its registered redirect
URI is `http://127.0.0.1:43821/callback`. No client secret is used (PKCE).
Development-app user restrictions still apply; bundling does not confer public Spotify access. API availability
and Premium requirements depend on Spotify's current access policy.

The host opens browser OAuth authorization-code flow with S256 PKCE and random
state. A loopback-only listener runs for up to three minutes on port 43821;
closing the plugin cancels login. Credentials and refresh tokens live in macOS
Keychain. Refresh tokens never enter JavaScript. The privileged bundled player
can request a short-lived access token for the Spotify streaming SDK. Disconnect removes local tokens;
it does not revoke consent on Spotify's website. Only explicitly allowlisted
API routes are exposed. Artwork is fetched from Spotify's artwork host and
returned as data. Only this bundled package can load scripts and the player iframe
from `https://sdk.scdn.co`; all other plugins retain their offline CSP. The SDK’s
cross-origin iframe never receives access to the native message bridge.

`spotify` is a reserved permission. The host grants it only to the actual
bundled `org.blink.spotify` package path and ID, not to downloaded packages
claiming that ID or permission. This is a privileged bundled-example service,
not a general OAuth/network permission for third-party extensions. Future
publisher identity/consent design is required before opening it more broadly.

Portable JS contract (capability-detect `spotify` via `blink.host.info()`):

- `blink.spotify.status()` → `{connected, redirectURI}` (stored credential
  presence, not proof that Spotify currently accepts those credentials).
- `blink.spotify.login(clientID)` → true; browser PKCE login.
- `blink.spotify.streamingToken()` → short-lived access token for the bundled SDK.
- `blink.spotify.logout()` → true; clear credentials.
- `blink.spotify.request(verb, path, query, body?)` → API JSON or null.
  Paths are relative to `/v1`, exact-allowlisted, and never arbitrary URLs.
- `blink.spotify.artwork(url)` → bounded image data URL from `i.scdn.co`.

Blink/iOS does not yet implement this service. Its callback/authentication and
secure-storage backend will differ; the plugin-facing API need not change.

Reference: [Spotify PKCE](https://developer.spotify.com/documentation/web-api/tutorials/code-pkce-flow)
and [redirect requirements](https://developer.spotify.com/documentation/web-api/concepts/redirect_uri).

## Portable Apps manager

Apps → Manage Apps opens bundled `org.blink.apps`. Its keyboard-driven web UI calls `blink.apps.list()`, `open(id)`, `install()`, `check(id)` and `update(id)`. Only the exact bundled manager may invoke these methods. Ordinary plugins cannot manage other apps. Blink can reuse the assets and implement this Promise-based contract with native iOS installation/approval UI.

`list` returns id, name, version, source, updatable, updateVersion and permissions. `check` contacts GitHub on user action and stages a commit-pinned candidate. `update` requires source/version/permission review and retains a previous-package backup. The old tab closes; stored data remains. Bundled plugins update with Wink. New receipts preserve refs; legacy receipts follow the default branch. Commit-pinned installs stay pinned. No background auto-installation or iOS implementation.

The Apps list also includes `repositoryURL`: the canonical GitHub repository for installed apps, the Spotify source repository for the bundled player, and the source folder in Wink for Plugin Playground. The portable UI renders an accessible **Open GitHub** link. Wink opens user-clicked, validated GitHub repository/tree links in the default browser rather than navigating the Apps tab. No link is shown for apps without known source metadata.

## Database Workbench and the `database` permission

Choose **Apps → Install Database Workbench…**, or paste
`https://github.com/myneid/wink-database` into **Install from GitHub…**.
The Workbench is not bundled. Nothing else is needed: Wink and Blink talk to
MySQL and MariaDB with their own Swift client (`Sources/MySQLClient.swift`),
which supports `caching_sha2_password` (over TLS or with the server's RSA
key), `mysql_native_password` and TLS 1.2; to PostgreSQL with
`Sources/PostgresClient.swift` (protocol 3, simple queries, SCRAM-SHA-256,
md5 and cleartext passwords, optional TLS, cancel requests); and to SQLite
files with the system libsqlite3 (`Sources/SQLiteClient.swift`).

The `database` capability is portable. `Sources/DatabaseURL.swift`,
`Sources/MySQLClient.swift`, `Sources/PostgresClient.swift`,
`Sources/SQLiteClient.swift` and `Sources/DatabaseBridge.swift` are
platform-neutral and shared verbatim with Blink's Apps host
(`Blink/Database/`); each host only adds dialogs and SSH tunnels. After
changing them, run `tools/sync-blink-database.sh path/to/blink` (new files
also need adding to Blink's Xcode target).

An app with the `database` permission gets `blink.database`:

| Call | Does |
| --- | --- |
| `connections()` | Connections this app saved: id, kind (`mysql`, `postgres` or `sqlite`), name, title, host, port, user, database, ssh, readOnly, ssl, environment, color, hasPassword, lastUsed. Never a password. |
| `edit(id?)` | Native form to create or edit a connection (a URL field fills it in). Resolves to the saved connection or `null`. |
| `importURL()` | Native prompt for a `mysql://`, `mariadb://`, `jdbc:mysql://`, `postgres://`, `postgresql://`, `sqlite:///path`, `DATABASE_URL=…` or TablePlus `mysql+ssh://` / `postgres+ssh://` URL (prefilled from the clipboard), then the form. |
| `duplicate(id)`, `remove(id)`, `copyURL(id)` | Remove asks first; Copy URL asks whether to include the password and writes the clipboard natively. |
| `open(id)` | Opens the connection for this tab: `{connection, version, database, thread}`. |
| `query(sql, {params, maxRows, maxCell})` | One statement on the tab's session (SQLite and PostgreSQL run every statement in `sql` and return the last result with rows). For PostgreSQL, `USE name` reconnects to that database and the reply carries `_database`; SQLite refuses `USE`. Values are strings or `null`; long text is `{$t, n}`, non-UTF-8 bytes `{$b, n}` (base64 prefix). |
| `execute([{sql, params}])` | Statements in one transaction (`START TRANSACTION` on MySQL, `BEGIN` elsewhere), all or nothing: `{affected: [n…]}`. |
| `cancel()`, `disconnect()`, `status()`, `sshHosts()` | Cancel sends `KILL QUERY` from a second connection (PostgreSQL: a cancel request; SQLite: `sqlite3_interrupt`), then drops the session if needed. Calls on one tab run one at a time, in order. |
| `connect()` | v0.2 API: the form, then `open`. |

Connections live in `~/.config/wink/databases.json` (0600), passwords in the
login Keychain under “Wink Database”. In Blink: the app's Application
Support `PortableApps/databases.json` and the Keychain under “Blink Database”. Each app only sees the connections it
saved. A tab keeps one database session, so `USE`, variables and temporary tables
persist; if the session or tunnel drops, the next query reconnects to the same
database and the reply carries `reconnected: true`.

**SSH.** Set “Over SSH” to one of your Wink/Blink hosts (or `user@host:port`).
Wink runs `ssh -F ~/.config/wink/ssh_config -N -D 127.0.0.1:<free port>` and
connects through it, so Blink's hosts, keys, ProxyJump and your
`~/.ssh/config` all apply. Blink opens direct-tcpip channels with its own SSH
client, using your Blink keys and saved host passwords (ProxyJump and
ProxyCommand hosts aren't supported there yet). Host is
as seen from the SSH server, usually `127.0.0.1`. Tunnels use keys or your
agent (`BatchMode=yes`); password and 2FA prompts are not supported. New host
keys are accepted on first use. Tunnels close with the tab and when Wink quits.

**Read-only** connections run `SET SESSION TRANSACTION READ ONLY` (PostgreSQL:
`SET SESSION CHARACTERISTICS AS TRANSACTION READ ONLY`) and refuse
statements that lift it; SQLite opens the file read-only. For real protection,
also use an account without write grants.

**SQLite** connections keep the file's full path in `database` (`~/` allowed).
The bridge refuses `ATTACH`, `DETACH`, `VACUUM INTO`,
`PRAGMA writable_schema`, `load_extension()` and `fts3_tokenizer()`, so an app
reaches only the file the person chose. It adds a `REGEXP` function.

**SQLite over SSH.** With `ssh` set, `database` is a path on that host and the
bridge runs the host's `sqlite3 -safe -batch` (SQLite 3.37 or newer) over the
SSH connection (`DatabaseTunnel.openCommand`; Wink runs a second `ssh` with the
same options, Blink opens an exec channel). Safe mode blocks `.shell`/`.system`,
`ATTACH`, `readfile`/`writefile` and extensions, and the shell quits if one is
tried; the bridge also splits statements itself and refuses dot commands and
`PRAGMA writable_schema`. Results come back with `.mode quote`, so types
survive; `?` parameters are written in as literals; columns have no source
`table`. Cancel sends the shell SIGINT through a second command (a running
statement doesn't notice the session closing), and the next query reconnects.
`RemoteSQLiteClient` lives in `Sources/SQLiteClient.swift`.

Checks: `tools/check-plugins.sh` runs the URL parser checks always, and the
bridge checks against a live server with
`WINK_TEST_MYSQL=127.0.0.1:3306 WINK_TEST_SSH=localhost tools/check-plugins.sh`
(user `root` without a password; load `Tests/fixtures/database-shop.sql` first).
SQLite checks always run. PostgreSQL checks run with
`WINK_TEST_POSTGRES=127.0.0.1:5432` (and `WINK_TEST_POSTGRES_USER`, default
`postgres`, trusted for local sign-in; load
`Tests/fixtures/database-shop-postgres.sql` first, which also creates the
`scramuser` and `md5user` roles for the password checks).
The remote SQLite checks run the client against this Mac's own `sqlite3`
always, and through real SSH with `WINK_TEST_SSH`.

Starting with Wink 0.9.7, choose **Apps → Manage Apps… → Check for updates** for Spotify. Wink verifies the release against the pinned publisher certificate, stores it outside the application bundle, and loads only authenticated assets. If the installed release is missing, invalid, or not newer, Wink uses the bundled player. Generic GitHub installs cannot grant Spotify access.
