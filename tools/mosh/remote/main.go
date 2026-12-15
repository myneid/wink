// SPDX-License-Identifier: GPL-3.0-or-later
package main

import (
	"bytes"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"os/signal"
	"regexp"
	"strings"
	"sync"
	"syscall"
	"time"
	"unsafe"
)

const version = "blink-graphics/1"
const limit = 32 << 20

var validID = regexp.MustCompile("^[a-f0-9]{32}$")
var validBody = regexp.MustCompile("^[A-Za-z0-9,=+-]+(;[A-Za-z0-9+/=]*)?$")

// Each connection replays the session's recent commands, then follows live.
// Never stall the interactive PTY on a disconnected or slow SSH reader.
type relay struct {
	sync.Mutex
	frames []string
	size   int
	live   chan string
}

func (r *relay) push(s string) {
	r.Lock()
	defer r.Unlock()
	for r.size+len(s) > limit || len(r.frames) >= 16384 {
		r.size -= len(r.frames[0])
		r.frames[0] = ""
		r.frames = r.frames[1:]
	}
	r.frames = append(r.frames, s)
	r.size += len(s)
	if r.live != nil {
		select {
		case r.live <- s:
		default:
			close(r.live)
			r.live = nil
		}
	}
}
func (r *relay) serve(c net.Conn) {
	defer c.Close()
	r.Lock()
	if r.live != nil {
		close(r.live)
	}
	q := make(chan string, 256)
	r.live = q
	snapshot := append([]string(nil), r.frames...)
	r.Unlock()
	done := make(chan struct{})
	go func() { io.Copy(io.Discard, c); close(done) }()
	send := func(s string) bool {
		c.SetWriteDeadline(time.Now().Add(10 * time.Second))
		_, e := io.WriteString(c, s)
		return e == nil
	}
	for _, s := range snapshot {
		if !send(s) {
			return
		}
	}
	for {
		select {
		case <-done:
			return
		case s, ok := <-q:
			if !ok || !send(s) {
				return
			}
		}
	}
}

type parser struct {
	pending []byte
	discard bool
	push    func(string)
	reply   io.Writer
}

var start = []byte("\x1b_G")
var stop = []byte("\x1b\\")

func (p *parser) feed(b []byte, out io.Writer) {
	p.pending = append(p.pending, b...)
	for len(p.pending) > 0 {
		a := p.pending
		if !p.discard {
			i := bytes.Index(a, start)
			if i < 0 {
				n := len(a)
				for k := 2; k > 0; k-- {
					if bytes.HasSuffix(a, start[:k]) {
						n -= k
						break
					}
				}
				out.Write(a[:n])
				p.pending = a[n:]
				return
			}
			out.Write(a[:i])
			a = a[i:]
			p.pending = a
		}
		j := bytes.Index(a, stop)
		if j < 0 {
			if len(a) > 16384 {
				p.discard = true
				p.pending = a[len(a)-1:]
			}
			return
		}
		if !p.discard && j <= 16384 {
			p.command(string(a[len(start):j]))
		}
		p.pending = a[j+2:]
		p.discard = false
	}
}
func (p *parser) command(body string) {
	if !validBody.MatchString(body) {
		return
	}
	head, _, _ := strings.Cut(body, ";")
	fields := map[string]string{}
	for _, part := range strings.Split(head, ",") {
		k, v, _ := strings.Cut(part, "=")
		fields[k] = v
	}
	if fields["a"] == "q" {
		if id := fields["i"]; id != "" && fields["q"] != "2" {
			fmt.Fprintf(p.reply, "\x1b_Gi=%s;OK\x1b\\", id)
		}
		return
	}
	if t := fields["t"]; t != "" && t != "d" {
		return
	}
	p.push(body + "\n")
}

func ioctl(f *os.File, op uintptr, arg unsafe.Pointer) error {
	_, _, e := syscall.Syscall(syscall.SYS_IOCTL, f.Fd(), op, uintptr(arg))
	if e != 0 {
		return e
	}
	return nil
}
func run(path string, args []string) error {
	oldMask := syscall.Umask(0077)
	l, err := net.Listen("unix", path)
	syscall.Umask(oldMask)
	if err != nil {
		return err
	}
	defer l.Close()
	var r relay
	go func() {
		for {
			c, e := l.Accept()
			if e != nil {
				return
			}
			go r.serve(c)
		}
	}()
	master, slave, err := openPTY()
	if err != nil {
		return err
	}
	defer master.Close()
	defer slave.Close()
	var saved syscall.Termios
	if err = ioctl(os.Stdin, getAttr, unsafe.Pointer(&saved)); err != nil {
		return err
	}
	if err = ioctl(slave, setAttr, unsafe.Pointer(&saved)); err != nil {
		return err
	}
	raw := saved
	raw.Iflag &^= syscall.BRKINT | syscall.ICRNL | syscall.INPCK | syscall.ISTRIP | syscall.IXON | syscall.INLCR | syscall.IGNCR | syscall.PARMRK
	raw.Oflag &^= syscall.OPOST
	raw.Cflag &^= syscall.CSIZE | syscall.PARENB
	raw.Cflag |= syscall.CS8
	raw.Lflag &^= syscall.ECHO | syscall.ICANON | syscall.IEXTEN | syscall.ISIG
	raw.Cc[syscall.VMIN] = 1
	raw.Cc[syscall.VTIME] = 0
	if err = ioctl(os.Stdin, setAttr, unsafe.Pointer(&raw)); err != nil {
		return err
	}
	defer ioctl(os.Stdin, setAttr, unsafe.Pointer(&saved))
	resize := func() {
		var ws [4]uint16
		if ioctl(os.Stdin, syscall.TIOCGWINSZ, unsafe.Pointer(&ws)) == nil {
			ioctl(master, syscall.TIOCSWINSZ, unsafe.Pointer(&ws))
		}
	}
	resize()
	sig := make(chan os.Signal, 1)
	signal.Notify(sig, syscall.SIGWINCH, syscall.SIGHUP, syscall.SIGTERM)
	defer signal.Stop(sig)
	if len(args) == 0 {
		shell := os.Getenv("SHELL")
		if shell == "" {
			shell = "/bin/sh"
		}
		args = []string{shell, "-l"}
	}
	cmd := exec.Command(args[0], args[1:]...)
	cmd.Stdin = slave
	cmd.Stdout = slave
	cmd.Stderr = slave
	cmd.Env = append(os.Environ(), "COLORTERM=truecolor", "BLINK_GRAPHICS=1")
	cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true, Setctty: true, Ctty: 0}
	if err = cmd.Start(); err != nil {
		return err
	}
	slave.Close()
	go func() {
		for s := range sig {
			if s == syscall.SIGWINCH {
				resize()
			} else {
				cmd.Process.Signal(syscall.SIGHUP)
				master.Close()
				return
			}
		}
	}()
	go func() { io.Copy(master, os.Stdin); cmd.Process.Signal(syscall.SIGHUP) }()
	p := parser{push: r.push, reply: master}
	buf := make([]byte, 8192)
	for {
		n, e := master.Read(buf)
		p.feed(buf[:n], os.Stdout)
		if e != nil {
			break
		}
	}
	return cmd.Wait()
}
func main() {
	if len(os.Args) == 2 && os.Args[1] == "version" {
		fmt.Println(version)
		return
	}
	if len(os.Args) < 3 || !validID.MatchString(os.Args[2]) {
		os.Exit(2)
	}
	path := "/tmp/blink-graphics-" + os.Args[2] + ".sock"
	switch os.Args[1] {
	case "read":
		for i := 0; i < 100; i++ {
			c, e := net.Dial("unix", path)
			if e == nil {
				defer c.Close()
				io.Copy(os.Stdout, c)
				return
			}
			time.Sleep(100 * time.Millisecond)
		}
		os.Exit(1)
	case "run":
		if err := run(path, os.Args[3:]); err != nil {
			var exit *exec.ExitError
			if errors.As(err, &exit) {
				os.Exit(exit.ExitCode())
			}
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
	default:
		os.Exit(2)
	}
}
