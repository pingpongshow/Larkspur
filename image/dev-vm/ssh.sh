#!/bin/bash
# Run a command in (or log in to) the dev VM.
d="$(cd "$(dirname "$0")" && pwd)/.local"
exec ssh -q -i "$d/id_ed25519" -p 2222 -o UserKnownHostsFile="$d/known_hosts" -o StrictHostKeyChecking=accept-new -o ConnectTimeout=5 dev@127.0.0.1 "$@"
