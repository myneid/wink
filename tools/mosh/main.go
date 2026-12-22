// SPDX-License-Identifier: GPL-3.0-or-later
// wink-mosh owns only the extra SSH stream. The stock mosh command still
// owns stdin, terminal modes, the Mosh key exchange and the UDP connection.
package main

import (
	"bufio"
	"compress/gzip"
	"context"
	"crypto/rand"
	"fmt"
	"io"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"syscall"
	"time"
)

const version = "blink-graphics/1"
const helper = "$HOME/.local/blink/blink-graphics"
const usage = "usage: wink-mosh [--install-graphics] [--config=FILE] [mosh options] HOST [-- COMMAND ...]"

type launch struct {
	host             string
	config           string
	install          bool
	options, command []string
}

func parse(args []string) (l launch, err error) {
	for i, a := range args {
		switch {
		case a == "--install-graphics":
			l.install = true
		case strings.HasPrefix(a, "--config="):
			l.config = strings.TrimPrefix(a, "--config=")
		case strings.HasPrefix(a, "--server="), strings.HasPrefix(a, "--port="), strings.HasPrefix(a, "--predict="), strings.HasPrefix(a, "--experimental-remote-ip="):
			l.options = append(l.options, a)
		case a == "" || strings.HasPrefix(a, "-") || strings.ContainsAny(a, " \t\r\n"):
			return l, fmt.Errorf("%s", usage)
		default:
			l.host = a
			l.command = args[i+1:]
			if len(l.command) > 0 && l.command[0] == "--" {
				l.command = l.command[1:]
			}
			return l, nil
		}
	}
	return l, fmt.Errorf("%s", usage)
}
func quote(s string) string { return "'" + strings.ReplaceAll(s, "'", "'\\''") + "'" }
func (l launch) mosh(token string) []string {
	args := append([]string{}, l.options...)
	if l.config != "" {
		args = append(args, "--ssh=/usr/bin/ssh -F "+quote(l.config))
	}
	args = append(args, l.host)
	if token != "" {
		// Mosh quotes every argument, so expand HOME in a constant shell
		// program, never by concatenating the user's startup command.
		args = append(args, "--", "sh", "-c", "exec \""+helper+"\" run \"$@\"", "wink", token)
	} else if len(l.command) > 0 {
		args = append(args, "--")
	}
	return append(args, l.command...)
}
func (l launch) ssh(ctx context.Context, background bool, remote string) *exec.Cmd {
	a := []string{"-T", "-oClearAllForwardings=yes", "-oRemoteCommand=none", "-oConnectTimeout=12", "-oServerAliveInterval=10", "-oServerAliveCountMax=2"}
	if l.config != "" {
		a = append(a, "-F", l.config)
	}
	if background {
		a = append(a, "-oBatchMode=yes", "-oStrictHostKeyChecking=yes")
	}
	return exec.CommandContext(ctx, "/usr/bin/ssh", append(a, "--", l.host, remote)...)
}
func target(s string) string {
	f := strings.Fields(strings.ToLower(s))
	if len(f) != 2 {
		return ""
	}
	cpu := map[string]string{"arm64": "arm64", "aarch64": "arm64", "x86_64": "amd64", "amd64": "amd64", "armv7l": "arm", "riscv64": "riscv64"}[f[1]]
	if cpu == "" || !(f[0] == "linux" || (f[0] == "darwin" || f[0] == "freebsd") && (cpu == "amd64" || cpu == "arm64")) {
		return ""
	}
	return f[0] + "-" + cpu
}
func (l launch) prepare(ctx context.Context, token string) error {
	probe := l.ssh(ctx, false, "if test -x \""+helper+"\"; then \""+helper+"\" version; else uname -s && uname -m; fi")
	probe.Stderr = os.Stderr
	out, err := probe.Output()
	if err != nil {
		return err
	}
	if strings.TrimSpace(string(out)) == version {
		return nil
	}
	if !l.install {
		return fmt.Errorf("missing or incompatible helper; try --install-graphics")
	}
	name := target(string(out))
	if name == "" {
		return fmt.Errorf("unsupported target or incompatible helper")
	}
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	f, err := os.Open(filepath.Join(filepath.Dir(exe), "..", "Resources", "MoshGraphics", name+".gz"))
	if err != nil {
		return err
	}
	defer f.Close()
	z, err := gzip.NewReader(f)
	if err != nil {
		return err
	}
	defer z.Close()
	// Stage with a random name and link only if no other installation won.
	script := "set -e; umask 077; d=\"$HOME/.local/blink\"; mkdir -p \"$d\"; f=\"$d/.wink-" + token + "\"; set -C; cat > \"$f\"; chmod 700 \"$f\"; test \"$(\"$f\" version)\" = '" + version + "'; test ! -e \"$d/blink-graphics\"; mv -n \"$f\" \"$d/blink-graphics\"; \"$d/blink-graphics\" version"
	cmd := l.ssh(ctx, false, "sh -c "+quote(script))
	cmd.Stdin = z
	cmd.Stderr = os.Stderr
	out, err = cmd.Output()
	if err != nil {
		return err
	}
	if strings.TrimSpace(string(out)) != version {
		return fmt.Errorf("helper version check failed")
	}
	return nil
}

var frame = regexp.MustCompile("^[A-Za-z0-9,=+-]+(;[A-Za-z0-9+/=]*)?$")

func stream(src io.Reader, dst io.Writer) bool {
	scan := bufio.NewScanner(src)
	scan.Buffer(make([]byte, 16384), 16385)
	if !scan.Scan() || scan.Text() != "WINK-READER" {
		return false
	}
	fmt.Fprintln(dst, "!live")
	for scan.Scan() {
		s := scan.Text()
		if !frame.MatchString(s) {
			return false
		}
		if _, e := fmt.Fprintln(dst, s); e != nil {
			return false
		}
	}
	return scan.Err() == nil
}
func (l launch) follow(ctx context.Context, token string, dst *os.File) {
	delay := time.Second
	remote := "test -S /tmp/blink-graphics-" + token + ".sock && printf 'WINK-READER\\n' && exec \"" + helper + "\" read " + token
	for ctx.Err() == nil {
		cmd := l.ssh(ctx, true, remote)
		pipe, e := cmd.StdoutPipe()
		if e == nil && cmd.Start() == nil {
			live := stream(pipe, dst)
			pipe.Close()
			if !live {
				cmd.Process.Kill()
			} else {
				delay = time.Second
			}
			cmd.Wait()
		}
		if ctx.Err() != nil {
			return
		}
		fmt.Fprintln(dst, "!retry")
		select {
		case <-ctx.Done():
			return
		case <-time.After(delay):
		}
		delay = min(30*time.Second, delay*2)
	}
}
func run() int {
	if len(os.Args) == 2 && os.Args[1] == "--help" {
		fmt.Println(usage)
		return 0
	}
	l, err := parse(os.Args[1:])
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 2
	}
	if _, err = exec.LookPath("mosh"); err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	ctx, cancel := signal.NotifyContext(context.Background(), syscall.SIGHUP, syscall.SIGTERM)
	defer cancel()
	token := ""
	var dst *os.File
	fd, _ := strconv.Atoi(os.Getenv("WINK_GRAPHICS_FD"))
	if fd >= 3 {
		dst = os.NewFile(uintptr(fd), "wink-graphics")
		if dst != nil {
			st, e := dst.Stat()
			if e != nil || st.Mode()&os.ModeNamedPipe == 0 {
				dst = nil
			} else {
				syscall.CloseOnExec(fd)
			}
		}
	}
	if dst == nil {
		fmt.Fprintln(os.Stderr, "wink-mosh: no Wink tab pipe; using ordinary Mosh")
	} else {
		var key [16]byte
		if _, err = rand.Read(key[:]); err != nil {
			return 1
		}
		token = fmt.Sprintf("%x", key)
		if err = l.prepare(ctx, token); err != nil {
			fmt.Fprintln(os.Stderr, "wink-mosh: graphics unavailable; using ordinary Mosh:", err)
			token = ""
		}
	}
	cmd := exec.CommandContext(ctx, "mosh", l.mosh(token)...)
	cmd.Stdin = os.Stdin
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	if err = cmd.Start(); err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	done := make(chan struct{})
	if token != "" {
		fmt.Fprintln(dst, "!start")
		go func() { defer close(done); l.follow(ctx, token, dst) }()
	}
	err = cmd.Wait()
	cancel()
	if token != "" {
		<-done
		fmt.Fprintln(dst, "!end")
	}
	if err != nil {
		if exit, ok := err.(*exec.ExitError); ok && exit.ExitCode() > 0 {
			return exit.ExitCode()
		}
		return 1
	}
	return 0
}
func main() { os.Exit(run()) }
