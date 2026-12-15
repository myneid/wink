# Kitty images over Mosh in Wink

Wink runs the Mac's login shell in a pseudo-terminal. It renders that shell
itself; it does not need to patch Terminal.app, your shell profile, SSH or
Mosh. This feature is optional. Ordinary `ssh` and `mosh` still work as before.

## Connect

In the Hosts editor's **Mosh** section, set **Kitty graphics** to **yes**.
Enable **Install helper** only if you want Wink to provision a missing
helper over SSH. Save, then use the Mosh connection option in the picker
or Option-click the host in the Hosts menu. The editor path uses Wink's
generated SSH configuration, including your aliases and existing startup
command. The install option has no effect if graphics is off.

Alternatively, from a fresh local shell **inside Wink**:

```sh
wink-mosh --install-graphics myhost
wink-mosh myhost
wink-mosh myhost -- tmux new -As main
```

Use one command per connection. The CLI defaults to the Mac's OpenSSH
configuration. Options before the destination are `--config=FILE` (an
OpenSSH configuration), `--server=PATH`, `--port=PORT[:PORT]`,
`--predict=MODE` and `--experimental-remote-ip=MODE`. Arguments after
the host are a remote command, not wrapper options. If your shell replaces
PATH, the executable is inside Wink.app at `Contents/Helpers/wink-mosh`.
Launch it outside any local tmux server: a pre-existing server won't own
the current tab's pipe. A remote tmux session is fine with passthrough on.

You need Mosh installed on both machines, a working SSH login and a remote
account with a writable, executable home directory for installation. The
image reader uses non-interactive OpenSSH with strict host-key checking;
use an agent, key or compatible multiplexed connection. A password-only
login can start Mosh without being able to reconnect the image stream.
The reader disables extra port forwards. Both connections must reach the
same host and account. No root access, public image server or extra inbound
port is needed.

The installer checks `~/.local/blink/blink-graphics version`. A compatible
`blink-graphics/1` is reused. If missing, an explicit install selects the
target from uname, decompresses the bundled executable locally and streams
it over SSH. It checks the staged version before moving it into place; it
does not intentionally replace an existing helper. Check failures warn
and fall back to ordinary Mosh. This is **not** a request to install Mosh.

## What the tab title means

- **[IMG …]**: starting the side channel.
- **[IMG ✓]**: the remote socket was found and the reader startup marker
  arrived. It is not a receipt for a particular image.
- **[IMG retry]**: the reader disconnected or could not start. While Mosh
  is running the wrapper retries with backoff up to 30 seconds. An initial
  retry is normal while Mosh starts. If it persists, verify the SSH alias,
  host key, agent, and remote helper. Text can work while the reader is down.
- No badge: ordinary terminal, fallback, or the wrapper has finished.

Test in the remote shell outside tmux. Expect one red cell in the brackets:

```sh
printf '\033_Ga=T,f=24,s=1,v=1,i=1193046,U=1,c=1,r=1,q=2;/wAA\033\\'
printf '[\033[38;2;18;52;86m\364\216\273\256\314\205\314\205\033[0m]\n'
```

## How it works

Mosh synchronizes terminal state rather than passing through the original
stream. Its terminal model can preserve Kitty's Unicode placeholders,
combining marks and RGB image IDs while discarding the image upload itself.
The original Blink helper intercepts those commands before Mosh consumes them.

```text
remote application → helper → text and cells → Mosh → Wink's terminal rows
                       └─ image commands → Unix socket → OpenSSH reader
                                                           ↓
                                          per-tab pipe → Kitty renderer
```

Every wrapper invocation generates a fresh random session ID. The SSH
reader uses that ID to select the helper's socket. The wrapper sends
complete frames and connection state over a separate inherited descriptor
belonging to this tab. The WebView queues inline graphics commands in order,
forces quiet replies and rejects file-backed transfers. It does not evaluate
image frames as terminal escape sequences, keystrokes or JavaScript source.

This is for direct uploads with virtual placements and Unicode placeholders.
The original helper replays recent commands within one session, not across
independent Mosh connections. It has neither the experimental shared cache
nor the placement-probe changes. If a remote tmux application already
considers its image uploaded, force a new upload (in nnw, press v twice).
Automatic detection in programs requiring placement acknowledgments can
still select a text fallback. When testing reconnection, load a new image.

## Development

Go 1.22+ is needed only on the build Mac. The wrapper and the eight remote
targets build offline using the standard library. Linux targets are amd64,
arm64, ARMv7 and riscv64; Darwin and FreeBSD are amd64 and arm64. The
GPL-3.0-or-later helper sources under `tools/mosh/remote` come from
`myneid/blink` commit `17535c6b8a6bc4f620da062d193667b6d33b1b42`,
`Tools/blink-graphics`. Cross-compilation is not a runtime test.

```sh
./build.sh
(cd tools/mosh && GOPROXY=off go test ./... && node renderer.cjs && python3 offline.py ../../build/Wink.app)
clang -c Sources/pty.c -o build/obj/pipe-test.o
swiftc -import-objc-header Sources/pty.h Sources/GraphicsPipe.swift Tests/MoshGraphicsChecks/main.swift build/obj/pipe-test.o -o build/pipe-test
build/pipe-test /bin/zsh
swiftc Tests/KittyEraseChecks/main.swift -o build/pixel-test
build/pixel-test "$PWD/build/Wink.app/Contents/Resources"
```

The offline transport fixture substitutes SSH and Mosh. A real host test
must additionally exercise authentication, a live Mosh session, and a
network interruption. Do not assume a local pixel test verifies those paths.

## Using images in the terminal

Right-click a Kitty image to use **Quick Look**, **Copy Image**, **Save Image
As…**, **Share…**, or **Open in Preview**. Option-drag from an image to
Finder to request a PNG file. The **Images** button opens a gallery of
visible images in this tab. Click a thumbnail for the same actions, or drag
it to another application. Click **Close** to return to the terminal.

The gallery also works over SSH and locally. It combines Mosh placeholder
strips for the same image and closes when the visible image IDs change.
It is not a history. The export is a PNG of the entire received bitmap,
including pixels cropped out of the terminal. Check Quick Look before
sharing. A transmitted thumbnail cannot recover an original file, filename
or metadata. ANSI color blocks are not images.

Quick Look and Preview stage temporary PNG files on the Mac. No additional
remote fetch is needed. The destination you choose may upload the image.
PNG menu and Option-drag transfers above 96 million base64 characters are
declined.
