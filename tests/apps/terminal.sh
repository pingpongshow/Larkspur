#!/bin/bash
# Runs inside the terminal that terminal_test.py drives; reports to a log of its own.
fill() { clear; for _ in $(seq 400); do printf 'LARKSPUR '; done; }
: >/tmp/terminal.log
trap 'echo interrupted >>/tmp/terminal.log; fill' INT
while true; do
  if read -r line; then echo "line: $line" >>/tmp/terminal.log; fi
done
