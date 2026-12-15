//go:build windows

package clipool

import (
	"io"
	"os/exec"

	"frogbot/internal/procutil"
)

type ptyHandle struct {
	cmd   *exec.Cmd
	stdin io.WriteCloser
}

func startCommandPTY(cmd *exec.Cmd, _, _ int) (*ptyHandle, io.Reader, io.Writer, error) {
	procutil.HideWindow(cmd)
	stdin, err := cmd.StdinPipe()
	if err != nil {
		return nil, nil, nil, err
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		_ = stdin.Close()
		return nil, nil, nil, err
	}
	cmd.Stderr = cmd.Stdout
	if err := cmd.Start(); err != nil {
		_ = stdin.Close()
		return nil, nil, nil, err
	}
	return &ptyHandle{cmd: cmd, stdin: stdin}, stdout, stdin, nil
}

func (h *ptyHandle) Resize(_, _ int) error { return nil }

func (h *ptyHandle) Close() {
	if h == nil {
		return
	}
	if h.stdin != nil {
		_ = h.stdin.Close()
	}
	if h.cmd != nil && h.cmd.Process != nil {
		_ = h.cmd.Process.Kill()
	}
}
