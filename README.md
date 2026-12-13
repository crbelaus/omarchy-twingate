# Twingate for Omarchy

Shows whether the [Twingate](https://www.twingate.com/) VPN is connected from
the Omarchy bar. Click the icon to open a panel with connection status,
authorized resources, and account login/logout — similar to the built-in
Tailscale widget.

![Omarchy's Twingate pangel](/preview.png)

## Install

```bash
omarchy plugin add https://github.com/crbelaus/omarchy-twingate --enable
```

Requires the [Twingate](https://www.twingate.com/) Linux client to be
installed via the [`twingate`](https://aur.archlinux.org/packages/twingate)
AUR package.

## Use

- The lock icon fills in when Twingate is connected.
- Click the icon to open the panel.
- The switch in the panel header connects or disconnects Twingate.
- Right-click the bar icon to toggle without opening the panel.
- The **ACCOUNT** section shows your logged-in account (email and network)
  with a log-out button, and an **Add account** row to log in — it opens your
  browser to finish authentication after you type your network name. While
  the browser sign-in is pending, the row turns into a cancel button; an
  unfinished sign-in is abandoned after 5 minutes.
- The **RESOURCES** section lists your authorized resources while connected,
  with a button to copy each address to the clipboard.

### Keyboard shortcuts

Inside the panel:

- `j` / `k` or arrows: move cursor
- `enter` / `space`: activate current row (toggle, log out, copy address)
- `t`: toggle Twingate
- `r`: refresh status
- `l`: open the login prompt
- `esc`: close (or cancel the login prompt)

## Settings

| Key                  | Description               | Default |
| --------------------- | -------------------------- | ------- |
| `refreshIntervalSec`  | How often to poll, in seconds. While the panel is closed only `twingate status` is polled; resources and accounts are fetched when it opens and on each poll while it stays open | `15` |

## Troubleshooting

- **Icon shows "Not installed"** — the `twingate` binary isn't on `PATH` for
  the shell the bar runs in. Confirm `command -v twingate` prints a path.
- **Connect/disconnect fails** — confirm `twingate connect` / `twingate
  disconnect` work from a terminal. The widget just runs those commands
  directly and surfaces whatever error they return.
- **Status shows "Not responding"** — `twingate status` can hang while the
  daemon socket is flapping. Each status, resources, and account check is
  killed after 10s and tried again on the next poll. Check that the daemon is
  running with `systemctl status twingate`.
- **Resources list is empty** — resources only load while connected, and the
  panel only requests the default (non-hidden) list; a hint in the section
  header shows how many background resources are hidden.

## Security

The plugin runs `twingate status`, `twingate resources`, and `twingate
account list` as your own user. Connecting and disconnecting run `twingate
connect` / `twingate disconnect` via `pkexec`, matching what the CLI itself
requires. Logging in runs `twingate account add` (which opens your browser
for authentication); logging out runs `twingate account logout` for the
selected account. None of this reads, stores, or transmits your Twingate
credentials — all authentication is handled by the Twingate client itself.

Every one of those commands is spawned behind `head -c 65536`, so the shell
can never read more than 64 KiB back from any single invocation: once the
limit is hit `head` exits, the pipe closes, and the producer takes `SIGPIPE`.
The cap is enforced by the kernel pipe before any of the shell's own buffers
see the data, so a malfunctioning or compromised `twingate` binary cannot
grow the shell's memory by streaming output at it. Command arguments are
passed as bash positional parameters (`"$@"`) rather than interpolated into
a shell string, so values that came out of the CLI — account emails, network
names — are never re-parsed as shell syntax.

The status, resources, and account checks run under `timeout` with a 10s
limit, logging out has a 30s limit, and logging in has a 5-minute limit for
the browser sign-in, so a hung `twingate` process is killed instead of left
running. Connecting and disconnecting have no limit,
because `pkexec` waits for as long as the password prompt is open.
