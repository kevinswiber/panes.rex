#!/bin/sh
# Run the actions for real, in a scratch Rex server, and check what they did to the layout.
#
#   tests/integration.sh
#
# Starts a Rex server of its own (temp socket, state, HOME, and XDG dirs) with tests/config.lua
# as its config, which loads this checkout. Then it builds windows and splits with the rex CLI,
# runs each action with `rex do`, and stops the server. It never talks to your own Rex server.
# Needs `rex` and `jq` on PATH; set PANES_TEST_REX to pick another rex binary.

set -u

root=$(cd "$(dirname "$0")/.." && pwd)
rex_bin=${PANES_TEST_REX:-rex}
base=
server_pid=
failures=0
checks=0

for tool in "$rex_bin" jq; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "integration: $tool is not on PATH" >&2
    exit 1
  fi
done

rex_() {
  "$rex_bin" --autostart=false "$@"
}

cleanup() {
  trap '' INT TERM HUP PIPE
  if [ -n "$server_pid" ]; then
    rex_ api call server.stop >/dev/null 2>&1
    i=0
    while kill -0 "$server_pid" 2>/dev/null && [ $i -lt 50 ]; do
      sleep 0.1
      i=$((i + 1))
    done
    kill "$server_pid" 2>/dev/null
    wait "$server_pid" 2>/dev/null
  fi
  if [ -n "$base" ]; then
    rm -rf "$base"
  fi
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 141' PIPE
trap 'exit 143' TERM

# Never act on the caller's own Rex session, block, or client.
unset REX_BLOCK REX_SESSION REX_CLIENT REX_CONFIG

# A Unix socket path must fit in about 100 bytes, so not under a long TMPDIR.
base=$(mktemp -d /tmp/panes-test.XXXXXX) || exit 1
mkdir -p "$base/home/work" "$base/xdg/config" "$base/xdg/data" "$base/xdg/state"
REX_SERVER="unix://$base/rex.sock"
export REX_SERVER
HOME="$base/home" XDG_CONFIG_HOME="$base/xdg/config" XDG_DATA_HOME="$base/xdg/data" \
  XDG_STATE_HOME="$base/xdg/state" \
  "$rex_bin" server run --listen "$REX_SERVER" --state-dir "$base/state" --restore=false \
  --config "$root/tests/config.lua" > "$base/server.log" 2>&1 < /dev/null &
server_pid=$!
i=0
until rex_ api call server.status >/dev/null 2>&1; do
  if [ $i -ge 200 ] || ! kill -0 "$server_pid" 2>/dev/null; then
    echo "scratch Rex server did not start; its log:" >&2
    cat "$base/server.log" >&2
    exit 1
  fi
  sleep 0.05
  i=$((i + 1))
done

# Blocks get one-letter names as they are made, so that a layout reads as h0.7(a,b).
names='{}'

name_block() {
  names=$(printf '%s' "$names" | jq -c --arg id "$1" --arg name "$2" '. + {($id): $name}')
}

# Every terminal runs sleep, so that no shell startup file is read.
new_session() {
  result=$(rex_ new panes-test --cwd "$base/home/work" --shell=none --json -- /bin/sleep 600) || exit 1
  session=$(printf '%s' "$result" | jq -r .session_id)
  name_block "$(printf '%s' "$result" | jq -r '.initial_windows[0].block_ids[0]')" "$1"
}

# split NAME ANCHOR DIRECTION PCT: a new block beside ANCHOR that takes PCT percent.
split() {
  result=$(rex_ split -s "$session" -b "$(id_of "$2")" --split="$3" --ratio "$4" --focus=false \
    --shell=none --json -- /bin/sleep 600) || exit 1
  name_block "$(printf '%s' "$result" | jq -r '.block_ids[0]')" "$1"
}

new_window() {
  result=$(rex_ window new -s "$session" --focus=false --shell=none --json -- /bin/sleep 600) || exit 1
  name_block "$(printf '%s' "$result" | jq -r '.block_ids[0]')" "$1"
}

id_of() {
  printf '%s' "$names" | jq -r --arg name "$1" 'to_entries[] | select(.value == $name) | .key'
}

# The layout of every window, such as "h0.7(a,b) | c".
layout() {
  rex_ window ls --json -s "$session" | jq -r --argjson names "$names" '
    def shape:
      if .split then
        "\(.split.direction[0:1])\(.split.ratio)(\(.split.before | shape),\(.split.after | shape))"
      else $names[.block_id] // .block_id end;
    [.windows[] | .layers[0].layout | shape] | join(" | ")'
}

# The focused block of the active window.
focused() {
  rex_ window ls --json -s "$session" | jq -r --argjson names "$names" '
    .active_window_id as $active | .windows[] | select(.window_id == $active)
    | $names[.focused_block_id] // .focused_block_id'
}

# act BLOCK ACTION [KEY=VALUE...]: run an action as if BLOCK were focused.
act() {
  block=$1
  shift
  rex_ --timeout 20s do -s "$session" -b "$(id_of "$block")" "$@" 2>&1
}

expect() {
  checks=$((checks + 1))
  if [ "$2" != "$3" ]; then
    failures=$((failures + 1))
    printf 'FAIL %s\n     expected: %s\n     got:      %s\n' "$1" "$3" "$2" >&2
  fi
}

expect_match() {
  checks=$((checks + 1))
  case "$2" in
    *"$3"*) ;;
    *)
      failures=$((failures + 1))
      printf 'FAIL %s\n     expected text containing: %s\n     got: %s\n' "$1" "$3" "$2" >&2
      ;;
  esac
}

new_session a

out=$(act a pane_rotate)
expect_match "a pane alone in its window has nothing to rotate" "$out" "isn't in a split"

# Two panes.
split b a right 30
expect "two panes side by side" "$(layout)" "h0.7(a,b)"
rex_ focus -s "$session" "$(id_of a)" >/dev/null

out=$(act a pane_rotate)
expect "rotate reports the new direction" "$(printf '%s' "$out" | jq -r .direction)" "vertical"
expect "rotated to stacked, same sizes" "$(layout)" "v0.7(a,b)"

act b pane_rotate >/dev/null
expect "rotated back from the other pane" "$(layout)" "h0.7(a,b)"
expect "focus stays where it was" "$(focused)" "a"

act a pane_rotate "block=$(id_of b)" >/dev/null
expect "rotated by block ID" "$(layout)" "v0.7(a,b)"
act a pane_rotate "block=$(id_of b)" >/dev/null

# A pane beside a group: a | (b over (c | d)).
split c b below 40
split d c right 50
expect "a beside a group" "$(layout)" "h0.7(a,v0.6(b,h0.5(c,d)))"

act a pane_rotate >/dev/null
expect "the group is laid out again below a" "$(layout)" "v0.7(a,v0.6(b,h0.5(c,d)))"
act a pane_rotate >/dev/null
expect "and beside a again" "$(layout)" "h0.7(a,v0.6(b,h0.5(c,d)))"

act c pane_rotate >/dev/null
expect "an inner split rotates alone" "$(layout)" "h0.7(a,v0.6(b,v0.5(c,d)))"
act b pane_rotate >/dev/null
expect "a split in the middle rotates its group" "$(layout)" "h0.7(a,h0.6(b,v0.5(c,d)))"
expect "focus is still on a" "$(focused)" "a"

# Pull a pane from another window.
new_window e
expect "a second window" "$(layout)" "h0.7(a,h0.6(b,v0.5(c,d))) | e"

out=$(act a pane_pull "block=$(id_of e)" direction=below size=0.25)
expect "pull reports the pane" "$(printf '%s' "$out" | jq -r .block_id)" "$(id_of e)"
expect "pulled below a, and its window closed" "$(layout)" "h0.7(v0.75(a,e),h0.6(b,v0.5(c,d)))"
expect "focus stays on the pane pulled into" "$(focused)" "a"

out=$(act a pane_pull "block=$(id_of a)")
expect_match "a pane can't be pulled beside itself" "$out" "That is the pane you are in"
out=$(act a pane_pull "block=$(id_of e)" direction=sideways)
expect_match "pull checks the direction" "$out" "direction must be"

# Jump to a pane in another window.
new_window f
rex_ focus -s "$session" "$(id_of a)" >/dev/null
act a pane_jump "block=$(id_of f)" >/dev/null
expect "jump focuses a pane in another window" "$(focused)" "f"
act f pane_jump "block=$(id_of d)" >/dev/null
expect "and back" "$(focused)" "d"

# What the list of panes is built from.
out=$(act a panes_test_list)
expect "list has every pane, in window order and then layout order" \
  "$(printf '%s' "$out" | jq -r --argjson names "$names" '[.[] | $names[.id]] | join(",")')" "a,e,b,c,d,f"
expect "list numbers the windows" "$(printf '%s' "$out" | jq -c '[.[] | .window_index]')" "[1,1,1,1,1,2]"
expect "list names the foreground program" "$(printf '%s' "$out" | jq -r '.[0].program')" "sleep"
# The directory is under the scratch HOME. Linux reports that HOME as the terminal's home, so
# the directory reads ~/work there; macOS reports the account's home, so it reads in full.
expect_match "list gives the working directory" "$(printf '%s' "$out" | jq -r '.[0].dir')" "/work"

# No Rex app is connected to the scratch server, so nothing can show a list.
out=$(act a pane_jump)
expect_match "a list needs an app" "$out" "pass block=ID"

if [ $failures -gt 0 ]; then
  echo "integration: $failures of $checks checks failed ($(rex_ version 2>/dev/null | head -n 1))" >&2
  exit 1
fi
echo "PASS integration: $checks checks ($(rex_ version 2>/dev/null | head -n 1))" >&2
