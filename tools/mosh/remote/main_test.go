package main

import (
	"bytes"
	"strings"
	"testing"
)

func TestSplit(t *testing.T) {
	const body = "a=T,i=1,U=1,m=1;/wAA"
	input := "a\x1b[31m\x1b_Ga=q,i=9;AAAA\x1b\\\x1b_G" + body + "\x1b\\\x1b_Gm=0;AAAA\x1b\\\U0010eeee\u0305"
	for n := 1; n <= len(input); n++ {
		var plain, frames, reply bytes.Buffer
		p := parser{push: func(s string) { frames.WriteString(s) }, reply: &reply}
		for b := input; len(b) > 0; {
			k := min(n, len(b))
			p.feed([]byte(b[:k]), &plain)
			b = b[k:]
		}
		if plain.String() != "a\x1b[31m\U0010eeee\u0305" || frames.String() != body+"\nm=0;AAAA\n" || reply.String() != "\x1b_Gi=9;OK\x1b\\" {
			t.Fatal(n, plain.String(), frames.String(), reply.String())
		}
	}
}
func TestReject(t *testing.T) {
	var out bytes.Buffer
	p := parser{push: func(s string) { t.Fatal(s) }, reply: &out}
	p.feed([]byte("\x1b_Gt=f;AAAA\x1b\\\x1b_Ga=t;bad\nline\x1b\\\x1b_G"+strings.Repeat("x", 20000)), &out)
	p.feed([]byte("\x1b\\ok"), &out)
	if out.String() != "ok" {
		t.Fatal(out.String())
	}
}
