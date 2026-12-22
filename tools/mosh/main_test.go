package main

import (
	"bytes"
	"reflect"
	"strings"
	"testing"
)

func TestPlan(t *testing.T) {
	l, e := parse([]string{"--install-graphics", "--config=/some path/wink", "--port=60099", "user@mac", "--", "sh", "-c", "tmux new -As main"})
	if e != nil || !l.install {
		t.Fatal(e)
	}
	if !reflect.DeepEqual(l.mosh(""), []string{"--port=60099", "--ssh=/usr/bin/ssh -F '/some path/wink'", "user@mac", "--", "sh", "-c", "tmux new -As main"}) {
		t.Fatal(l.mosh(""))
	}
	a := l.mosh("id")
	if !reflect.DeepEqual(a[len(a)-4:], []string{"id", "sh", "-c", "tmux new -As main"}) {
		t.Fatal(a)
	}
	for _, v := range []string{"-F", "--ssh=bad", "x y", ""} {
		if _, e := parse([]string{v}); e == nil {
			t.Fatal(v)
		}
	}
}
func TestTarget(t *testing.T) {
	for input, want := range map[string]string{"Linux\naarch64": "linux-arm64", "FreeBSD\namd64": "freebsd-amd64", "Darwin arm64": "darwin-arm64", "Linux armv6l": "", "Other arm64": "", "Linux ../evil": ""} {
		if target(input) != want {
			t.Fatal(input)
		}
	}
}
func TestStream(t *testing.T) {
	for _, data := range []string{"!end\n", "a=t;AAAA\x1b[H\n", strings.Repeat("A", 18000)} {
		var out bytes.Buffer
		if stream(strings.NewReader("WINK-READER\na=t,i=42;AAAA\n"+data), &out) || out.String() != "!live\na=t,i=42;AAAA\n" {
			t.Fatal(out.String())
		}
	}
	var b bytes.Buffer
	if stream(strings.NewReader("login error\n"), &b) || b.Len() != 0 {
		t.Fatal("false live")
	}
}
