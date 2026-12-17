# Twingate for Omarchy

Shows whether the [Twingate](https://www.twingate.com/) VPN is connected from
the Omarchy bar. Click the icon to open a panel with connection status,
authorized resources, and account login/logout — similar to the built-in
Tailscale widget.

![Omarchy's Twingate panel](/preview.png)

## Install

```bash
omarchy plugin add https://github.com/crbelaus/omarchy-twingate --enable
```

Requires the [Twingate](https://www.twingate.com/) Linux client to be
installed via the [`twingate`](https://aur.archlinux.org/packages/twingate)
AUR package.

## Use

- The bar icon shows the Twingate mark. When Twingate is disconnected it is
  dimmed and crossed by a diagonal bar.
- Click the icon to open the panel.
- The switch in the panel header connects or disconnects Twingate. While the
  client is still on its way, the header shows what it reports (for example
  "Authenticating…").
- Right-click the bar icon to toggle without opening the panel, and
  middle-click it to refresh the status.
- The **ACCOUNT** section shows your logged-in account (email and network)
  with a log-out button, and an **Add account** row to log in — it opens your
  browser to finish authentication after you type your network name. While
  the browser sign-in is pending, the row turns into a cancel button; an
  unfinished sign-in is abandoned after 5 minutes.
- The **RESOURCES** section lists your authorized resources while connected,
  with when each one's authentication expires, and a button to copy each
  address to the clipboard. A resource that needs you to sign in again is
  marked with a red lock.
- The **ROUTE ALL TRAFFIC** section lists the exit networks your Twingate
  network offers, while connected (it is hidden when there are none). Click
  one to send all your traffic through it — or pick another to switch. The
  network in use is marked, shows how long it has left, and has a stop
  button that goes back to routing only resource traffic through Twingate.
  The header then reads "All traffic via <network>".
- Errors are shown in red under the header until you start the next action.

### Keyboard shortcuts

Inside the panel:

- `j` / `k` or arrows: move cursor
- `enter` / `space`: activate current row (toggle, log out, copy address,
  add an account or cancel a pending sign-in, use an exit network or stop
  the one in use)
- `t`: toggle Twingate
- `r`: refresh status
- `l`: open the login prompt
- `esc`: close (or cancel the login prompt)

## Settings

| Key                  | Description               | Default |
| --------------------- | -------------------------- | ------- |
| `refreshIntervalSec`  | How often to poll, in seconds. While the panel is closed only `twingate status` is polled; resources, accounts, and exit networks are fetched when it opens and on each poll while it stays open | `15` |

## Troubleshooting

- **Panel says "Twingate CLI is not installed or not on PATH."** — the
  `twingate` binary isn't on `PATH` for the shell the bar runs in. Confirm
  `command -v twingate` prints a path.
- **Connect/disconnect fails** — try `pkexec twingate connect` / `pkexec
  twingate disconnect` from a terminal; those are the exact commands the
  widget runs, and it shows whatever error they return.
- **"Twingate did not connect (status: …)"** — the connect command succeeded,
  but the client had not come online 20s later. The status in brackets is
  what the client last reported; check `twingate status` and the daemon with
  `systemctl status twingate`.
- **Status shows "Not responding"** — `twingate status` can hang while the
  daemon socket is flapping. Each status, resources, and account check is
  killed after 10s and tried again on the next poll. Check that the daemon is
  running with `systemctl status twingate`.
- **Resources list is empty** — resources only load while connected and while
  the panel is open, and the panel only requests the default (non-hidden)
  list; a hint in the section header shows how many background resources are
  hidden.

- **No ROUTE ALL TRAFFIC section** — it only shows while connected and when
  `twingate exit-node list` lists at least one exit network; your admin
  decides which ones you can use.
- **Exit network change fails** — the widget runs `twingate exit-node start
  <name>`, `switch <name>` and `stop`; run them from a terminal to see the
  full error.

## Security

The plugin runs `twingate status`, `twingate resources`, `twingate account
list`, and `twingate exit-node list` as your own user. Choosing or stopping
an exit network runs `twingate exit-node start`, `switch`, or `stop`, also as
your own user, since the CLI makes that change through the daemon's socket. Connecting and disconnecting run `twingate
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
names, exit network names — are never re-parsed as shell syntax. Copying an
address runs `wl-copy` with the address as an argument, also without a shell.

Logging in opens only an `https` link on `twingate.com` or one of its
subdomains from the `twingate account add` output; any other link it might
print is ignored.

The status, resources, and account checks run under `timeout` with a 10s
limit, logging out and changing the exit network have a 30s limit, and logging in has a 5-minute limit for
the browser sign-in, so a hung `twingate` process is killed instead of left
running. Connecting and disconnecting have no limit, because `pkexec` waits
for as long as the password prompt is open.
