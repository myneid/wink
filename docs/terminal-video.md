# Video clips

Use tools/kitty-video --demo (requires ffmpeg) or tools/kitty-video example.mp4
on the machine running the shell. Python 3 is required. Use MP4 with H.264 and
AAC. A Play video button appears after the entire file arrives. Press it to
start playback, then use the native controls. Close stops and discards the clip.
Sending a new clip replaces the previous one. Sound follows device settings.

This is a Blink/Wink extension, not standard Kitty. Use graphics-enabled Mosh;
inside tmux enable allow-passthrough. Like other graphics, clips may reach
other clients attached to the same window or be replayed by a Mosh helper.
Use a private session for private footage. No external URL or path is sent.

Each direct APC G packet carries a=V,q=2,i=ID,S=totalBytes,O=byteOffset
and up to 3072 bytes encoded as base64. A transfer begins at offset zero.
Only one upload at a time, up to 16 MiB. A missing chunk prevents playback;
resend after interruption. A partial transfer expires after 30 seconds idle.
Recent completed IDs are ignored on replay within the same renderer.

## Offline checks

    export VIDEO_APC="$(mktemp)"
    env -u TMUX tools/kitty-video --demo --capture > "$VIDEO_APC"
    swift Tests/KittyEraseChecks/main.swift "$PWD/Resources" "$VIDEO_APC"
    (cd tools/mosh/remote && go test -count=1 ./...)
