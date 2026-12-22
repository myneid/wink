package main

import (
	"fmt"
	"os"
	"syscall"
	"unsafe"
)

const getAttr = syscall.TCGETS
const setAttr = syscall.TCSETS

func openPTY() (*os.File, *os.File, error) {
	m, e := os.OpenFile("/dev/ptmx", os.O_RDWR|syscall.O_NOCTTY, 0)
	if e != nil {
		return nil, nil, e
	}
	var num uint32
	for _, op := range []uintptr{syscall.TIOCSPTLCK, syscall.TIOCGPTN} {
		if e = ioctl(m, op, unsafe.Pointer(&num)); e != nil {
			m.Close()
			return nil, nil, e
		}
	}
	s, e := os.OpenFile(fmt.Sprintf("/dev/pts/%d", num), os.O_RDWR|syscall.O_NOCTTY, 0)
	if e != nil {
		m.Close()
	}
	return m, s, e
}
