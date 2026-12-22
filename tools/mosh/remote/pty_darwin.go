package main

import (
	"bytes"
	"os"
	"syscall"
	"unsafe"
)

const getAttr = syscall.TIOCGETA
const setAttr = syscall.TIOCSETA

func openPTY() (*os.File, *os.File, error) {
	m, e := os.OpenFile("/dev/ptmx", os.O_RDWR|syscall.O_NOCTTY, 0)
	if e != nil {
		return nil, nil, e
	}
	var name [128]byte
	for _, op := range []uintptr{syscall.TIOCPTYGRANT, syscall.TIOCPTYUNLK, syscall.TIOCPTYGNAME} {
		if e = ioctl(m, op, unsafe.Pointer(&name)); e != nil {
			m.Close()
			return nil, nil, e
		}
	}
	s, e := os.OpenFile(string(bytes.TrimRight(name[:], "\x00")), os.O_RDWR|syscall.O_NOCTTY, 0)
	if e != nil {
		m.Close()
	}
	return m, s, e
}
