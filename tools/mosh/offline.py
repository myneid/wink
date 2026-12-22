"""Run from tools/mosh with a built app path. No network: an overlay
replaces only the ssh executable and PATH selects a fake Mosh process."""
import os,sys,subprocess as sp,tempfile,pathlib,json
P=pathlib.Path
app=P(sys.argv[1]).resolve()
d=P(tempfile.mkdtemp(prefix='wink-offline-',dir='/tmp'))
(d/'Helpers').mkdir()
(d/'Resources').symlink_to(app/'Contents'/'Resources')
exe=d/'Helpers'/'wink-mosh'
source=P('main.go').resolve()
fake=d/'ssh'
(d/'main.go').write_text(source.read_text().replace('/usr/bin/ssh',str(fake)))
overlay=d/'overlay.json'
overlay.write_text(json.dumps({'Replace':{str(source):str(d/'main.go')}}))
sp.run(['go','build','-overlay',overlay,'-o',exe,'.'],check=True,env=dict(os.environ,GOPROXY='off'))
fake.write_text("""#!/bin/bash
set -eu
remote="$(printf '%s' "${!#}")"
case "$remote" in
  *WINK-READER*)
    if ! test -f "$HOME/first"; then
      touch "$HOME/first"
      printf 'WINK-READER\\na=t,i=7;/wAA\\n'
    else
      printf 'WINK-READER\\na=p,U=1,i=7\\n'
      exec sleep 10
    fi
    ;;
  *) exec /bin/sh -c "$remote" ;;
esac
""")
mosh=d/'mosh'
mosh.write_text("""#!/bin/sh
printf '%s\\n' "$@" > "$HOME/argv"
sleep 3
""")
for p in [fake,mosh]:p.chmod(0o700)
r,w=os.pipe()
env=dict(os.environ,PATH=str(d)+':/usr/bin:/bin',HOME=str(d),WINK_GRAPHICS_FD=str(w))
res=sp.run([exe,'--install-graphics','host','--','sh','-c','tmux new -As main'],env=env,pass_fds=[w],timeout=8,check=True)
os.close(w)
data=os.read(r,4096)
os.close(r)
print(data)
assert data==b'!start\n!live\na=t,i=7;/wAA\n!retry\n!live\na=p,U=1,i=7\n!end\n'
installed=d/'.local/blink/blink-graphics'
assert sp.check_output([installed,'version']).strip()==b'blink-graphics/1'
assert (d/'argv').read_text().splitlines()[-3:]==['sh','-c','tmux new -As main']
print('PASS: isolated install, reader interruption, reconnect, cleanup, startup command')
