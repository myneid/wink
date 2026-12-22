"""Run with python3 smoke.py /path/to/helper."""
import os, pty, select, subprocess, sys, uuid

helper = os.path.abspath(sys.argv[1])
token = uuid.uuid4().hex
frame = b'a=T,f=24,s=1,v=1,i=1193046,U=1,c=1,r=1,q=2;/wAA'
cell = '\x1b[38;2;18;52;86m\U0010eeee\u0305\u0305\x1b[0m'.encode()
pid, fd = pty.fork()
if not pid:
    sample = b'\x1b_G' + frame + b'\x1b\\' + cell
    os.execv(helper, [helper, 'run', token, sys.executable, '-c',
                       f'import os; os.write(1,{sample!r}); input()'])
try:
    received = b''
    while len(received) < len(cell):
        assert select.select([fd], [], [], 5)[0], 'PTY timeout'
        received += os.read(fd, 4096)
    assert received == cell, received
    for _ in range(2):
        with subprocess.Popen([helper, 'read', token], stdout=subprocess.PIPE) as reader:
            try:
                assert select.select([reader.stdout], [], [], 5)[0], 'reader timeout'
                assert reader.stdout.readline() == frame + b'\n'
            finally:
                reader.terminate()
    os.write(fd, b'\n')
    assert os.waitpid(pid, 0)[1] == 0
    assert not os.path.exists('/tmp/blink-graphics-' + token + '.sock')
    print('PASS: clean PTY, image replay on both connections, socket cleanup')
finally:
    os.close(fd)
