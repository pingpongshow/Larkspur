#!/bin/bash
# Run the Chinese typing test, or the test named first, with a fresh fcitx5 profile that has Pinyin.
here="$(cd "$(dirname "$0")" && pwd)"
"$here/ssh.sh" 'mkdir -p ~/.local/share/larkspur-test/fcitx5 && cat > ~/.local/share/larkspur-test/fcitx5/profile' <<'P'
[Groups/0]
Name=Default
Default Layout=us
DefaultIM=pinyin

[Groups/0/Items/0]
Name=keyboard-us
Layout=

[Groups/0/Items/1]
Name=pinyin
Layout=

[GroupOrder]
0=Default
P
LARKSPUR_INPUT_METHOD='env XDG_CONFIG_HOME=$HOME/.local/share/larkspur-test fcitx5' "$here/test.sh" ${1:-input_method_test}
