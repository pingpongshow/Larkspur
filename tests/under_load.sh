#!/bin/bash
# Runs a command while every CPU is kept busy, to bring out timing bugs.
for _ in $(seq $(( $(nproc) * 2 ))); do (exec timeout 600 sh -c 'while :; do :; done') & pids+=($!); done
"$@"; status=$?
kill "${pids[@]}" 2>/dev/null
exit $status
