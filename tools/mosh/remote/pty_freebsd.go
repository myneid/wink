package main

import (
	"fmt"
	"os"
	"syscall"
	"unsafe"
)

const getAttr = syscall.TIOCGETA
const setAttr = syscall.TIOCSETA

func openPTY() (*os.File, *os.File, error) {
	fd, _, err := syscall.Syscall(syscall.SYS_POSIX_OPENPT, syscall.O_RDWR|syscall.O_CLOEXEC, 0, 0)
	if err != 0 {
		return nil, nil, err
	}
	m := os.NewFile(fd, "ptmx")
	var num uint32
	if e := ioctl(m, syscall.TIOCGPTN, unsafe.Pointer(&num)); e != nil {
		m.Close()
		return nil, nil, e
	}
	s, e := os.OpenFile(fmt.Sprintf("/dev/pts/%d", num), os.O_RDWR|syscall.O_NOCTTY, 0)
	if e != nil {
		m.Close()
	}
	return m, s, e
}
