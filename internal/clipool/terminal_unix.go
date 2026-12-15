//go:build !windows

package clipool

import (
	"io"
	"os"
	"os/exec"
	"syscall"

	"github.com/creack/pty"
)

type ptyHandle struct {
	file *os.File
	cmd  *exec.Cmd
}

func startCommandPTY(cmd *exec.Cmd, cols, rows int) (*ptyHandle, io.Reader, io.Writer, error) {
	if cols <= 0 {
		cols = 80
	}
	if rows <= 0 {
		rows = 24
	}
	ptmx, err := pty.StartWithSize(cmd, &pty.Winsize{
		Cols: uint16(cols),
		Rows: uint16(rows),
	})
	if err != nil {
		return nil, nil, nil, err
	}
	return &ptyHandle{file: ptmx, cmd: cmd}, ptmx, ptmx, nil
}

func (h *ptyHandle) Resize(cols, rows int) error {
	if h == nil || h.file == nil {
		return nil
	}
	if cols < 20 {
		cols = 20
	}
	if rows < 8 {
		rows = 8
	}
	return pty.Setsize(h.file, &pty.Winsize{
		Cols: uint16(cols),
		Rows: uint16(rows),
	})
}

func (h *ptyHandle) Close() {
	if h == nil {
		return
	}
	if h.cmd != nil && h.cmd.Process != nil {
		// Kill entire process group started by pty.StartWithSize (which sets Setsid: true)
		_ = syscall.Kill(-h.cmd.Process.Pid, syscall.SIGTERM)
		_ = h.cmd.Process.Kill()
	}
	if h.file != nil {
		_ = h.file.Close()
	}
}
