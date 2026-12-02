package agy

import "testing"

func TestBrainACPToolPermissionIsolation(t *testing.T) {
	opts := []PermOption{
		{OptionID: "allow_once", Name: "Allow once", Kind: "allow_once"},
		{OptionID: "reject_once", Name: "Reject once", Kind: "reject_once"},
	}

	// 1. Frog Bot MCP tools MUST be allowed
	for _, tc := range []permWireToolCall{
		{Name: "frog_memory_manage", Title: "frog_memory_manage"},
		{Name: "frog_focus_manage", Title: "frog_focus_manage"},
		{Name: "frog_dispatch_cli_task", Title: "Dispatch task"},
		{Name: "mcp__frog_bot__frog_merge_cli_task", Title: "Merge branch"},
	} {
		got := chooseBrainPermOption(permWireRequest{ToolCall: tc, Options: opts}, "frog_")
		if got != "allow_once" {
			t.Fatalf("expected allow_once for Frog MCP tool %+v, got %q", tc, got)
		}
	}

	// 2. Built-in CLI file-write / terminal tools MUST be rejected (physical hand stripping)
	for _, tc := range []permWireToolCall{
		{Name: "run_command", Title: "Run shell command"},
		{Name: "write_file", Title: "Write main.go"},
		{Name: "edit_file", Title: "Edit server.go"},
		{Name: "bash", Title: "Execute bash"},
	} {
		got := chooseBrainPermOption(permWireRequest{ToolCall: tc, Options: opts}, "frog_")
		if got != "reject_once" {
			t.Fatalf("expected reject_once for built-in CLI tool %+v, got %q", tc, got)
		}
	}
}
