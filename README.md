<p align="center"><img src="assets/wink-icon.png" width="160" alt="Wink icon: a semicolon wink in a teal ring"></p>

# Wink

A slim local terminal for macOS in the spirit of [Blink Shell](https://github.com/blinksh/blink):
[hterm](https://chromium.googlesource.com/apps/libapps/+/HEAD/hterm) in a WKWebView,
a real PTY running your login shell, and native macOS tabs.

![Wink displaying its icon inline after running wink-icat](assets/screenshots/terminal.png)

- **Blink hosts and keys:** a Hosts menu built from your Blink config and your
  `~/.ssh/config`, with `ssh` or `mosh` in a new tab, plus sharing your ssh
  config and keys back to Blink. One switch also makes Blink's hosts work in
  kitty, Ghostty, iTerm and other terminals.
- **Host picker:** ⇧⌘K opens a full-screen host picker drawn with kitty
  graphics. It shows a live status dot for each host, lets you edit hosts with
  all of Blink's settings including tunnels, and runs in kitty and Ghostty too.
- **Images:** kitty's graphics protocol, including inside tmux.
- **Links and mouse:** ⌘-click URLs to open them, and mouse wheel and clicks
  work in tmux, vim, htop and other mouse-aware programs.
- **tmux:** **Window ▸ Fit Window to tmux** sizes the window to a tmux
  session that a smaller client (such as an iPad) is also attached to, and
  images and the mouse work inside tmux.
- **Web apps (experimental):** isolated HTML/CSS/JavaScript plugin tabs from
  the Apps menu, with GitHub-link installation and a portable Blink/Wink API. Optional official plugins, including Browser Console and Spotify, can be installed from Apps → Manage Apps. Build a shell-free terminal UI with the [hterm TUI Starter](docs/plugins.md#build-an-hterm-tui). See [plugin development](docs/plugins.md) and the [Spotify plugin source](https://github.com/myneid/wink-spotify).
- **Blink Bell:** bells you make in Blink go into Wink's tabs, so `ring` and
  long-command hooks in Wink (locally or over ssh) ring your Blink devices.
- **Themes and fonts:** Blink's themes, and its bundled fonts (DejaVu Sans Mono,
  Fira Code, Iosevka, JetBrains Mono, Menlo, Roboto Mono, Source Code Pro) plus
  any monospace font installed on your Mac, picked from View → Font.
- **Updates:** checks for a new version once a day and installs it when you
  quit, or right away if you choose.

About 5,600 lines of Swift, C and JS. No dependencies beyond the Xcode command-line tools.

## Wink in action

**Apps** — Browse the official catalog and launch an installed app.

![Wink Apps listing official plugins and installed apps](assets/screenshots/apps.png)

**Spotify** — Search for an artist without leaving the player.

![Spotify showing album art, playback controls, and search results for Miles Davis](assets/screenshots/spotify.png)

**Database Workbench** — Run a SQL query and inspect its results. This example uses a read-only SQLite jazz library in the Workbench development host.

![Database Workbench listing four albums in release order below the SQL editor](assets/screenshots/workbench.png)

## Download

Grab `Wink-x.y.z.dmg` from [Releases](https://github.com/myneid/wink/releases), open it, and
drag Wink to Applications. It's a universal build for Apple Silicon and Intel and needs macOS 13+.

It's signed with a Developer ID and notarized by Apple, so it opens normally.

### Updates

From 0.5.0, Wink updates itself from these releases. Choose **Wink ▸ Check for
Updates…**, or leave **Check for Updates Automatically** on (the default) and
Wink checks once a day.

When there's a new version you can pick **Install When I Quit** or **Install
and Restart**. Wink never restarts on its own, because restarting ends the
shells in its tabs (tmux sessions keep running). With **Install Updates
Automatically** on, Wink downloads updates without asking and installs them the
next time you quit. **Wink ▸ Restart to Update** installs one right away.

Before installing, Wink checks that the new app is signed by the same Developer
ID team, notarized by Apple, and the version the release says it is. If Wink
can't write to its own folder, or is running from the disk image, it offers the
download instead.

## Kitty graphics over Mosh

Wink can send image data over a separate OpenSSH connection while keeping
the terminal on Mosh. See [setup, tab indicators and troubleshooting](docs/mosh-graphics.md).

## Build

Install Go 1.22+ on the build Mac for the bundled wrapper and remote helpers.

```bash
./build.sh            # -> build/Wink.app
./build.sh --install  # also copies it to /Applications
./make-dmg.sh         # -> build/Wink-<version>.dmg
```

`make-dmg.sh` signs with the first "Developer ID Application" certificate in
your keychain, notarizes through the Apple account signed in to Xcode (or a
`notarytool` keychain profile named `wink-notary`), and staples the ticket.
Without a certificate, it builds an ad-hoc signed DMG.

## Use

| | |
|---|---|
| ⌘T / ⌘N / ⌘W | new tab / new window / close tab |
| ⌘1…⌘9, ⌘⇧[ ⌘⇧] | switch tabs |
| Window ▸ Fit Window to tmux (⌥⌘T) | resizes the window to exactly fit the tmux window in this tab (see [tmux window size](#tmux-window-size)) |
| ⌘C / ⌘V, ⌘K | copy the selection / paste, clear scrollback (see [Copy and paste](#copy-and-paste)) |
| hold ⌘ over a URL, ⌘-click | underlines it; opens it in your browser (see [Links](#links)) |
| ⌘+ / ⌘- / ⌘0 | font size |
| View ▸ Theme | Blink's bundled themes, your Blink custom themes, and `~/.config/wink/themes/*.js` |
| View ▸ Use Option as Meta | ⌥ sends ESC-prefixed keys (for emacs, readline ⌥B/⌥F) |
| Hosts ▸ *host* | `ssh` to it in a new tab; hold ⌥ to use `mosh` (with Blink's mosh settings for Blink hosts) |
| Hosts ▸ Edit ~/.ssh/config (⌘⇧E) | opens it in `$EDITOR` in a new tab |
| Bells ▸ Add Bell from Clipboard… | adds a `BLINK_BELL` line copied from Blink (see [Bells](#bells-blink-bell)) |

## Links

Hold ⌘ to underline the URL under the pointer, and ⌘-click to open it in
your default browser. Wink recognizes `http(s)://`, `ftp://`, `file://`,
`mailto:` and bare `www.` links, including URLs that wrap onto the next line.
Trailing punctuation isn't included (`…/wink.` opens without the period), and
parentheses that belong to the link are kept (`wiki/Foo_(bar)`).

This works in tmux with `mouse on` too: the ⌘-click opens the link and isn't
passed to tmux. Only web, mail, ftp and local file links are opened, so text
printed in the terminal can't launch other apps through custom URL schemes.

## Copy and paste

- **⌘C** copies the text you've selected with the mouse. Lines that wrapped
  are joined back into one.
- **⌘V** pastes as typed input; programs that ask for bracketed paste get it,
  so pasting into a shell or vim doesn't run each line as you paste.
- **Copying from programs:** tmux, vim/neovim and others can put text on your
  Mac's clipboard with the OSC 52 escape code, including over ssh. When tmux
  runs with `mouse on`, dragging selects in tmux, and the text is copied to
  your clipboard when you release the button. Programs can only write the
  clipboard this way, never read it.
- **Selecting in mouse-aware programs:** hold ⌥ while dragging to make a
  regular selection instead, then press ⌘C.

## Mouse

Programs that ask for mouse input get it: clicks, drags and the scroll wheel
work in tmux (`set -g mouse on`), vim (`set mouse=a`), htop, less and others.
Trackpad scrolling sends one step per line of movement, so a swipe scrolls
smoothly instead of jumping. Hold ⌥ while dragging to select text in those
programs instead of sending the drag to them.

## tmux window size

When a smaller client is attached to the same tmux session (another window,
or Blink on an iPad), tmux shrinks the session's windows to fit it, and a
bigger Wink window shows tmux with filler around it. **Window ▸ Fit Window
to tmux** (⌥⌘T) asks the tmux running in the current tab how big its window
is (plus the status line) and resizes the Wink window to fit exactly.

It works when tmux runs in the tab on this Mac, including servers started
with `-L`/`-S` or a custom `TMUX_TMPDIR`. For tmux on another machine, run
`tmux resize-window -A` there, or reattach with `tmux attach -d` to detach
the other clients.

## Images (kitty graphics protocol)

Wink shows images sent with [kitty's graphics protocol](https://sw.kovidgoyal.net/kitty/graphics-protocol/),
so tools like `kitten icat`, yazi, timg (`-pk`), chafa (`-f kitty`), image.nvim and
viu can draw pictures right in the terminal.

- **Supported:** PNG and raw RGB/RGBA data, with or without zlib compression,
  sent inline (works over ssh) or by local file, temp file or shared memory.
  You can also place, crop, scale to cells, layer images behind or above the
  text, place images relative to each other, and delete them every way the
  protocol defines.
- **Behavior:** images scroll with the text and are cleared by `clear`. Images
  on the main screen are hidden while vim or less use the alternate screen,
  and come back when you return.
- **Reporting sizes:** Wink reports the window and cell sizes in pixels
  (`TIOCGWINSZ`, `CSI 14/16/18 t`), so tools size their images correctly.
- **Not supported:** animation.

To try it, use the `wink-icat` script in this repo (no dependencies; converts
JPEG, HEIC, GIF and other formats with macOS's `sips`):

```bash
tools/wink-icat some.png
tools/wink-icat --cols 40 photo.jpg
```

or any kitty-protocol tool, such as `chafa -f kitty some.png` or `kitten icat some.png`.

### Images inside tmux

tmux needs two settings in `~/.tmux.conf` for images to work inside it:

```
set -g allow-passthrough on
set -as terminal-features ',xterm*:RGB'
```

The first lets image data through tmux. The second keeps true colors intact:
tools that draw images in tmux use Unicode placeholder characters, and the
image id is carried in the text color.

The program also has to support tmux. Inside tmux it must wrap the image data
in tmux's passthrough escape and display it with placeholder characters;
images drawn the plain way are dropped by tmux or painted over when it
redraws. `wink-icat`, yazi, image.nvim and `kitten icat` do this. Simple
scripts that print the escape codes directly, such as the example
`send-png` script in kitty's protocol docs, work only outside tmux.

## Bells (Blink Bell)

[Blink Bell](https://blink.sh) extends the terminal bell over the network:
anything holding a bell's `BLINK_BELL` value can ring your phone (`ring
"build finished"`, or plain `curl`). Bells are created and received in Blink,
which holds their keys. Wink only **uses** them, the way any sender does: it
never registers, creates bells or talks to the relay's management API.

1. In Blink, create a bell (**New bell**) and choose **Copy ring Setup**. It
   copies the `BLINK_BELL=…` line plus a `BLINK_BELL_ID=…` line, which lets
   Wink encrypt. (Older Blink builds only copy the `BLINK_BELL=…` line.)
2. In Wink, choose **Bells ▸ Add Bell from Clipboard…**. Give it a name,
   optionally the hosts it's for, and whether it's the default.
3. That's it:
   - **New tabs** get the bell in `BLINK_BELL`: a tab opened from the Hosts
     menu gets its host's bell, any other tab the default bell.
   - **Remote shells** set up with Blink Bell's shell integration ask the
     terminal for a bell (`OSC 1337;BlinkBell=query;nonce=…`). Wink answers
     with the bell for the host the tab is talking to: the `ssh`/`mosh`
     destination running in the foreground (even one you typed yourself),
     else the tab's Hosts-menu host, else the default. Replies quote the
     shell's nonce, work through tmux, and are limited to 5 per minute per tab.
     With no matching bell, Wink stays silent and the shell moves on.
   - **Rings** go to the devices the bell is bound to in Blink.

**Encryption.** With the Bell ID and the bell's encryption secret, Wink's rings
are end-to-end encrypted the same way `ring` does it: the relay and Apple see
only the state, never the title, text or host. Bells made by current Blink
builds refuse anything else. A bell's submenu says whether its rings are
encrypted. To add the ID to a bell you added from a `BLINK_BELL=…` line alone,
copy its ring Setup in Blink and choose **Add Bell from Clipboard…** again.
New tabs also get `BLINK_BELL_ID`, so `ring` in a Wink tab encrypts too.
Encrypted rings also carry the host the tab is connected to, so tapping one in
Blink reconnects there.

Each bell's submenu can make it the default, assign hosts, send a test ring,
copy its line (cleared from the clipboard after 90 seconds) or remove it from
Wink; the bell itself stays in Blink. Values are kept in your Keychain.
Test rings go to `https://bell.blink.sh`; to use another relay:

```bash
defaults write sh.wink.Wink BellRelay https://staging.example
```

Tabs then also get `BLINK_BELL_RELAY`, so `ring` uses the same relay.

### Terminal bells

Every plain terminal bell (`printf '\a'`, `tput bel`, a build tool's beep) posts a
macOS notification, even in the focused tab. Consecutive bells generate separate
requests. Click a notification to bring its tab forward. Choose **Bells ▸ Mobile Notifications** to control automatic pushes for
terminal bells, ClawChat replies and other OSC 7501 events. **Always** allows pushes even while using the Mac,
**Only When Away** (default) waits for two minutes of inactivity, and **Never**
disables automatic pushes without silencing macOS notifications. The three
source switches still apply, with a shared 30-second cooldown per tab.

When allowed, the bell also rings the tab's Blink Bell, chosen the same way as for
the bell query, so it reaches your phone. The ring says "Terminal bell" and the
host (plus the tab title when it's encrypted), at most once every 30 seconds
per tab. Turn it off with
**Bells ▸ Ring When a Terminal Rings Its Bell**.

tmux passes on a bell from any of its windows to the attached client by
default (`bell-action any`, `monitor-bell on`), so a job in a background tmux
window rings too. This needs Wink to be attached: for jobs that ring while no
client is attached, call the sender from tmux's `alert-bell` hook on the
server instead: `ring tmux-bell` from blinksh/bell (see its
`docs/tmux-bells.md`).

### ClawChat reply previews

Wink treats ClawChat OSC 7501 replies as individual local alerts, even when
focused. Clicking one brings the tab forward. If the foreground process is a
local tmux client on the default server and the pane is still in that session,
Wink selects its window and pane. This changes the view for other clients
sharing that session. Remote shells and custom sockets only get tab focus.
**Bells ▸ Ring for ClawChat Replies** controls forwarding independently of plain
terminal bells. Both switches inherit your previous terminal bell setting until
you change them. Muting either leaves local notifications alone.
Reply text stays local by default. For an encrypted bell, enable **Bells ▸
[bell name] ▸ Include ClawChat Previews** to send the conversation title and
reply excerpt to all paired receivers. These may appear on lock screens. Use ClawChat’s --private-alerts to
avoid displaying previews. Hidden panes require tmux passthrough set to all.

### Program status (OSC 7501)

Programs that speak the [Program Status
Protocol](https://www.superlogical.com/rex/docs/build/program-status)
(OSC 7501, spec rev 0.4), such as coding agents, tell the terminal whether
they're working, blocked on you (permission, a question, a sign-in), done or
failed. Wink:

- puts the most urgent status on the tab: `◐ 40%` working, `⚠︎` blocked,
  `✓` done, `✗` failed;
- notifies you when a program in a tab you aren't looking at becomes blocked,
  finishes or fails;
- when mobile notifications are allowed,
  also rings that tab's bell, chosen the same way as for the bell query, so it
  reaches your phone. The ring says which program and what it needs (for
  example "claude needs permission"), and the host. Only encrypted rings
  also include the program's own message. Turn it off
  with **Bells ▸ Ring When a Program Needs You**. To change how long counts as
  away:

  ```bash
  defaults write sh.wink.Wink ProgramStatusAwaySeconds 300
  ```

Wink answers the protocol's feature query, and a new prompt (OSC 133;A) or a
terminal reset clears working and blocked statuses.

tmux drops sequences it doesn't know, OSC 7501 included, so inside tmux a
program has to wrap them for passthrough, and tmux has to allow it
(`set -g allow-passthrough on` in `~/.tmux.conf`; `all` also covers panes
you aren't looking at, tmux 3.4 or later). A shell helper that does both
cases:

```bash
ps7501() {
  local seq=$'\e]7501;'"$1"$'\a'
  [ -n "$TMUX" ] && seq=$'\ePtmux;'"${seq//$'\e'/$'\e\e'}"$'\e\\'
  printf '%s' "$seq" > /dev/tty
}
# ps7501 'state=blocked:kind=permission:app=claude'
```

## Hosts

The Hosts menu lists two groups:

- **Blink and Wink**: hosts from your Blink config (see below), with hosts you
  added or edited in the host picker marked "Wink".
- **~/.ssh/config**: every concrete `Host` in your own config, including files it `Include`s.

To add or change hosts, use the [host picker](#host-picker) (⇧⌘K), or edit
`~/.ssh/config` (**Hosts ▸ Edit ~/.ssh/config**).
Your local settings override Blink's: to change a Blink host, add a `Host` block
with the same name to `~/.ssh/config`.

## Host picker

**Hosts ▸ Connect to Host…** (⇧⌘K) opens a full-screen host picker in a new
tab. It shows every host as a card: Blink's hosts, hosts you added in Wink, and
the hosts in your `~/.ssh/config`. Each card shows a dot for whether the host
answers on its ssh port right now: green if it does, red if not, blue if it's
reached through a jump host or proxy (not checked).

| Key | Action |
| --- | --- |
| type | filter by name, address or user |
| arrows, mouse | move; click a selected card to connect |
| ↵ | connect: the tab becomes the ssh (or mosh) session |
| ⇥ | switch between ssh and mosh |
| ^E | edit the host |
| ^N | add a host |
| ^X | delete a Wink host, undo your edits to a Blink host, or hide a Blink host |
| ^A | show hidden hosts (^X on one shows it again) |
| ^R | reload hosts and check them again |
| esc | clear the filter, then close |

The editor has everything Blink's host settings have:
- **Host:** name, HostName, user, port and key.
- **Route:** ProxyJump, ProxyCommand and agent forwarding.
- **Tunnels:** `L 8080 localhost:80`, `R 9000 localhost:3000`, `D 1080` for SOCKS.
- **Mosh:** server path, UDP ports, prediction, remote IP and startup command.
- **More ssh config:** any other ssh config lines.

Use ↑↓ to move between fields, type to edit, ←→ to change a choice, ^S to save
and esc to cancel.

**Where edits go.** Wink never writes to Blink's own host database, which is an
archive Blink syncs through iCloud. Hosts you add or edit are kept in
`~/.config/wink/hosts.json`:
- A Wink entry with the same name as a Blink host replaces that host.
- Hidden Blink hosts are listed there too, and are left out.
- Renaming a Blink host hides the old name.

Wink writes all of this into `~/.config/wink/blink_hosts.conf`. Your edits
reach:
- **Wink's connections**, which read that file.
- **Other terminals**, if you turn on
  [Use Blink Hosts in Other Terminals](#blinks-hosts-in-other-terminals).
- **Blink**, if you turn on
  [Share ~/.ssh/config with Blink](#sharing-your-sshconfig-with-blink-wink--blink).
  Wink hosts go into the copy Blink reads, after your own `~/.ssh/config`.

Hosts from `~/.ssh/config` are shown but not edited here: use
**Hosts ▸ Edit ~/.ssh/config**.

**In other terminals.** The picker is part of the Wink app, and it runs
anywhere: `/Applications/Wink.app/Contents/MacOS/Wink --hosts`.
- In kitty and Ghostty it draws the cards with the kitty graphics protocol.
- In other terminals, and inside tmux, it draws them with box characters.
- In kitty, bind it to a key in `kitty.conf`:

  ```
  map cmd+shift+k launch --type=tab --tab-title Hosts /Applications/Wink.app/Contents/MacOS/Wink --hosts
  ```
- Anywhere else, use a shell alias:

  ```
  alias hosts='/Applications/Wink.app/Contents/MacOS/Wink --hosts'
  ```

The picker reads Blink's hosts from the copy Wink saves when it reads them,
`~/.config/wink/blink_hosts.json`. Open Wink once after changing hosts in
Blink. With output piped, `Wink --hosts` just prints the host names, for fzf
and scripts.

## Blink config (Blink → Wink)

Blink keeps its config in its App Group container
(`~/Library/Group Containers/group.Com.CarlosCabanero.BlinkShell/home/.blink`).
macOS blocks other apps from reading it, so on first launch Wink offers two options:

- **Import…**: pick the `.blink` folder once. Wink copies `hosts`, `keys`,
  `defaults` and `Themes` to `~/.config/wink/blink-snapshot`. Use
  **Hosts ▸ Blink ▸ Import Blink Config…** again after you change hosts in Blink.
- **Full Disk Access**: add Wink under System Settings ▸ Privacy & Security ▸
  Full Disk Access to read Blink's config live. Release builds are Developer ID
  signed, so the permission carries over when you update. Builds you make
  yourself with `./build.sh` are ad-hoc signed and may need it granted again.

You can also point Wink at any copy of `.blink`:
`defaults write sh.wink.Wink BlinkConfigPath /path/to/.blink`.

From that, Wink generates:

- `~/.config/wink/blink_hosts.conf`: one `Host` block per Blink host (HostName,
  User, Port, IdentityFile, ProxyJump/ProxyCommand, agent forwarding, and the
  host's raw "SSH Config" lines).
- `~/.config/wink/ssh_config`: what the Hosts menu passes to `ssh -F`. It
  includes your `~/.ssh/config` first, then Blink's hosts.
- `~/.config/wink/keys/<name>.pub`: your Blink public keys.

### Blink's hosts in other terminals

Turn on **Hosts ▸ Blink ▸ Use Blink Hosts in Other Terminals** and plain
`ssh <blink-host>` works in kitty, Ghostty, iTerm, Terminal or any other
terminal, along with everything else that reads `~/.ssh/config`: `mosh`,
`kitten ssh`, `scp`, `rsync`, VS Code Remote and shell tab completion.

Wink adds a marked block to the **end** of `~/.ssh/config`:

```
# >>> Wink: Blink hosts. …
Match all
  Include ~/.config/wink/blink_hosts.conf
# <<< Wink
```

- ssh uses the first value it finds, so your own `Host` blocks still win over Blink's.
- If `~/.ssh/config` is a symlink (dotfiles), Wink edits the file it points to
  and keeps its permissions.
- Before changing the file for the first time, Wink saves a copy next to it as
  `config.before-wink`.
- Turning the item off removes the block.
- Wink refreshes `blink_hosts.conf` when it starts and on **Reload Blink Config**,
  so other terminals see Blink changes after that.
- Keys work as they do in Wink (below): a saved key file, or a matching key in
  your ssh-agent.

### Blink's keys

Blink keeps private keys in its own keychain group, which no other app can
read. Blink doesn't sync them between devices either. To use one in Wink:

1. In Blink: Settings ▸ Keys ▸ *key* ▸ **Copy Private Key**.
2. In Wink: **Hosts ▸ Blink ▸ Save Private Key from Clipboard…**, using the
   key's Blink name. Wink saves it as `~/.config/wink/keys/<name>` (mode 600),
   checks it against Blink's public key, and clears the clipboard.

Without that, Wink uses `~/.ssh/<name>` if it's the same key, or else the exported
`.pub`, so ssh can use a matching key loaded in your ssh-agent (for example
1Password or Secretive).

## Sharing your ~/.ssh/config with Blink (Wink → Blink)

Blink's host database syncs through a private iCloud store that other apps can't
reach, so Wink can't add hosts to Blink's host list. It can do the next best
thing: Blink reads a standard `~/.ssh/config` inside its own home folder, and
that file can `Include` a file from Blink's iCloud Drive folder, which Wink can write.

1. Turn on **Hosts ▸ Blink ▸ Share ~/.ssh/config with Blink**. Wink writes a
   Blink-safe copy to Blink's iCloud Drive (`~/iCloud/wink/ssh_config` inside
   Blink) and keeps it updated while Wink runs.
2. Once per device, run these in a Blink shell (**Copy Blink Setup Command** puts
   them on the clipboard):

   ```
   echo 'Host *' >> ~/.ssh/config
   echo '  Include ../iCloud/wink/ssh_config' >> ~/.ssh/config
   ```

   The `Host *` line is required: Blink attaches an `Include` to the `Host`
   block it sits in. Hosts you define in Blink's UI keep priority.
3. For each key those hosts use, choose **Hosts ▸ Blink ▸ Copy Private Key for
   Blink ▸ *name***, then in Blink: Settings ▸ Keys ▸ + ▸ **Import from
   Clipboard**, with the same name. Universal Clipboard carries it to an iPad.
   Wink marks the clipboard entry as concealed and clears it after 90 seconds.

The copy is adapted for Blink's parser, which rejects the whole config on
anything it doesn't support:

- `Include`s are inlined.
- `Match` blocks and Mac-only options (`IdentityAgent`, `UseKeychain`,
  `ControlPath`, ...) are dropped, as are values Blink rejects.
- `IdentityFile ~/.ssh/id_work` becomes the Blink key name `id_work`.

On iPad, iCloud may not download the shared file until something opens it. If
hosts are missing, open Blink's folder in the Files app once.

## Layout

- `Sources/main.swift`: app setup, menus and tabs
- `Sources/TerminalWindowController.swift`: one tab = one PTY + one WKWebView, with output batching and backpressure
- `Sources/pty.c`: `forkpty` + exec, window size in cells and pixels, shared-memory helper
- `Sources/HostsMenu.swift`: the Hosts menu and the Blink key and config actions
- `Sources/BlinkConfig.swift`: reads Blink's NSKeyedArchiver files and writes the ssh config
- `Sources/LocalSSHConfig.swift`: reads `~/.ssh/config` and writes the Blink-safe copy
- `Sources/ImageFiles.swift`: reads image files and shared memory for the graphics protocol
- `Sources/TmuxSize.swift`: asks the tmux in a tab for its window size (Fit Window to tmux)
- `Sources/Bells.swift`, `Sources/BellsMenu.swift`: Blink Bell values, which tab gets which, and the Bells menu
- `Sources/Processes.swift`: reads the arguments of processes in a tab (tmux, ssh)
- `Sources/Settings.swift`: font, theme and option settings
- `Sources/Updater.swift`: daily update check, download, signature checks and the install-on-quit swap
- `Resources/wink.js`: the hterm ↔ native bridge, links, mouse-wheel and size reporting, Nerd Font icon cells
- `Resources/kitty.js`: the kitty graphics protocol (images, placements, Unicode placeholders)
- `tools/wink-icat`: shows an image with the kitty protocol, in or out of tmux

## License

GPL-3.0 (see `LICENSE`), because it bundles Blink Shell's GPLv3 themes.
hterm is BSD-licensed (`LICENSE.hterm`, from Chromium libapps 1.70).
Symbols Nerd Font Mono (fallback for Nerd Font icons) is MIT-licensed
(`Resources/LICENSE.SymbolsNerdFont`, from ryanoasis/nerd-fonts).
The terminal fonts in `Resources/Fonts`, copied from Blink Shell, are under the
SIL Open Font License, Apache 2.0 (Roboto Mono) and the Bitstream Vera/DejaVu
license (`Resources/LICENSE.Fonts`).
Wink isn't affiliated with Blink Shell.

### Official plugins

Wink ships the app manager, not the plugins. Open **Apps → Manage Apps…** and choose **Install** under Official plugins. Wink fetches its [catalog](plugins/catalog.json) from GitHub and verifies the publisher’s signature before installation. Installed plugins remain available offline.

The optional Spotify companion supports OAuth login, artwork, and Spotify Connect controls. A registered Spotify client ID is required. See [plugin setup and limitations](docs/plugins.md#bundled-spotify-example-experimental).

### EliteMail notifications
Local EliteMail can offer Archive and Delete (move to Trash) through its
OSC 7501 extension. Both actions expire after five minutes and act on one
message. Only the first response is accepted. With mobile rings enabled,
an encrypted Bell and a form-capable `~/.local/bin/ring`, open the Blink
notification to choose an action. The existing mobile delivery policy applies.
Remote sessions without the matching local socket get ordinary alerts.
