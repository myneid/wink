package main

import (
	"bytes"
	"os"
	"strings"
	"testing"
)

func TestVideoPackets(t *testing.T) {
	var out, frames, reply bytes.Buffer
	p := parser{push: func(s string) { frames.WriteString(s) }, reply: &reply}
	b := []byte("\x1b_Ga=V,q=2,i=7,S=3072,O=0;" + strings.Repeat("A", 4096) + "\x1b\\")
	if path := os.Getenv("VIDEO_APC"); path != "" {
		var err error
		b, err = os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
	}
	for i := 0; i < len(b); i += 173 {
		p.feed(b[i:min(len(b), i+173)], &out)
	}
	expected := bytes.ReplaceAll(bytes.ReplaceAll(b, []byte("\x1b_G"), nil), []byte("\x1b\\"), []byte("\n"))
	if !bytes.Equal(frames.Bytes(), expected) || out.Len() != 0 || reply.Len() != 0 {
		t.Fatal("video corrupted or sent to shell")
	}
}
