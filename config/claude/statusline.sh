#!/usr/bin/env bash
# Claude Code status line: model and live context-window usage.
# Reads the session JSON Claude Code pipes in on stdin.
jq -r '.context_window as $c
  | "\(.model.display_name) · ctx \(($c.total_input_tokens // 0) / 1000 | floor)k/\(($c.context_window_size // 0) / 1000 | floor)k (\($c.used_percentage // 0 | floor)%)"'
