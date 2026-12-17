#!/bin/bash

# Restarts the Omarchy shell with a fake `twingate` (and `pkexec`) on PATH,
# opens the Twingate panel with made-up data, and waits for you to take a
# screenshot. Press Enter (or Ctrl-C) to restart the shell normally.
#
#   test/screenshot.sh                   # connected, with resources and
#                                        # all traffic routed through London
#   test/screenshot.sh offline           # disconnected
#   test/screenshot.sh online ""         # connected, no exit network in use
#   test/screenshot.sh online Frankfurt  # routed through another exit network
#
# Picking or stopping an exit network in the panel works too.
#
# The plugin must be installed and enabled on the bar.

set -euo pipefail

state=${1:-online}
fake=$(mktemp -d -t twingate-fake-XXXXXX)
echo "$state" >"$fake/state"
# The exit network in use; empty while all traffic is not routed.
echo "${2-London}" >"$fake/exit-node"

cat >"$fake/twingate" <<EOF
#!/bin/bash
state_file=${fake@Q}/state
EOF
cat >>"$fake/twingate" <<'EOF'
exit_file=${state_file%/*}/exit-node
state=$(<"$state_file")
case "$1 ${2:-}" in
  "status "*)
    echo "$state" ;;
  "resources "*)
    if [[ $state != online ]]; then
      echo "Twingate must be connected to display available resources."
      exit 0
    fi
    cat <<'OUT'
RESOURCE NAME         	ADDRESS                 	ALIAS	AUTH STATUS
Grafana               	grafana.internal.acme.io	-    	Auth expires in 6 days
Production database   	10.20.0.15              	-    	Auth expires in 2 days
Staging cluster       	10.30.0.0/16            	-    	Auth expires in 2 days
Internal wiki         	wiki.internal.acme.io   	-    	Auth expires in 18 hours
CI runners            	ci.internal.acme.io     	-    	Auth expires in 45 minutes
Admin console         	admin.internal.acme.io  	-    	Not authenticated
Office network        	192.168.10.0/24         	-    	-

2 background resources have been hidden, run twingate resources --all to show them
OUT
    ;;
  "account list")
    printf 'EMAIL           \tNETWORK\tNETWORK URL\n'
    printf 'jane@acme.io    \tAcme   \tacme.twingate.com\n' ;;
  "exit-node list")
    if [[ $state != online ]]; then
      echo "Twingate must be connected to display available resources."
      exit 0
    fi
    exit_node=$(<"$exit_file")
    if [[ -n $exit_node ]]; then
      echo "Routing all traffic through Twingate for 8 hours"
    else
      echo "Non-Resource traffic currently isn’t being routed through Twingate"
    fi
    echo
    printf 'EXIT NETWORK NAME\tTIME LEFT\n'
    for node in Frankfurt London "New York"; do
      left=--
      [[ $node == "$exit_node" ]] && left="8 hours"
      printf '%-17s\t%s\n' "$node" "$left"
    done
    echo ;;
  "exit-node start" | "exit-node switch")
    sleep 1; echo "$3" >"$exit_file" ;;
  "exit-node stop")
    sleep 1; : >"$exit_file" ;;
  "connect "*)
    sleep 1; echo online >"$state_file" ;;
  "disconnect "*)
    sleep 1; echo "not running" >"$state_file" ;;
  "account add")
    read -r _; sleep 300 ;;
  "account logout")
    read -r _ ;;
  *)
    echo "fake twingate: unsupported: $*" >&2; exit 1 ;;
esac
EOF

# The panel runs connect/disconnect through pkexec; skip the password prompt.
cat >"$fake/pkexec" <<'EOF'
#!/bin/bash
exec "$@"
EOF
chmod +x "$fake/twingate" "$fake/pkexec"

restore() {
  trap - EXIT INT TERM
  echo "Restarting the shell normally…"
  omarchy restart shell || true
  rm -rf "$fake"
}
trap restore EXIT INT TERM

echo "Stopping the shell…"
while timeout 30 quickshell kill -p "$OMARCHY_PATH/shell" --any-display >/dev/null 2>&1; do :; done

# Launch from Hyprland, as omarchy-restart-shell does, but with the fakes first
# on PATH.
command="export PATH=${fake@Q}:\$PATH; exec omarchy-launch-shell"
hyprctl dispatch "hl.dsp.exec_cmd($(jq -Rn --arg c "bash -c ${command@Q}" '$c'))" >/dev/null

echo "Waiting for the shell…"
for _ in {1..300}; do
  OMARCHY_SHELL_IPC_TIMEOUT=0.5s omarchy-shell crbelaus.twingate status >/dev/null 2>&1 && break
  sleep 0.2
done
# Let the first status poll land before opening.
sleep 1.5
omarchy-shell crbelaus.twingate open >/dev/null

echo
echo "The Twingate panel is open with fake data. Take your screenshot."
read -rp "Press Enter to restore the shell… " _
