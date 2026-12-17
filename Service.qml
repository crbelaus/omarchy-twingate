import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "Model.js" as Model

// Polls `twingate status`, `twingate resources`, `twingate account list`, and
// `twingate exit-node list`, and drives connection, login, logout, and exit
// network routing via the `twingate` CLI.
Item {
  id: root

  property var settings: ({})
  // Bound by the panel. While it is closed only the bar icon is visible, so
  // the polls fetch just the status; the lists are fetched again on open.
  property bool panelOpen: false
  onPanelOpenChanged: if (panelOpen) refresh()

  property bool installed: false
  property bool running: false

  // Optimistic state so the icon reacts the instant you click, rather than
  // waiting for the next poll. _desired is -1 while we just follow the real
  // state, or 0/1 while a toggle is still catching up. It is cleared when the
  // status catches up, when the action fails, or by desiredTimeout.
  property int _desired: -1
  readonly property bool active: _desired === -1 ? running : (_desired === 1)
  readonly property bool pending: _desired !== -1

  // Hero text while a toggle is pending: the client's own in-between state
  // ("Authenticating…", "Connecting…") when it reports one.
  readonly property string pendingText: {
    if (!pending) return ""
    if (_desired === 1) {
      var state = statusText.toLowerCase()
      if (state === "authenticating" || state === "connecting") return statusText + "…"
      return "Connecting…"
    }
    return "Disconnecting…"
  }

  // How long the client gets to reach the requested state after the action
  // command has exited.
  readonly property int _desiredTimeoutSec: 20

  property string statusText: "Checking…"
  property var resources: []
  property int hiddenResourceCount: 0
  property var accounts: []
  // Exit networks offered by the network, each { name, timeLeft, active }.
  // exitRouting is true while all traffic goes through one of them, and
  // activeExitNode names it ("" if the CLI did not say which).
  property var exitNodes: []
  property bool exitRouting: false
  property string activeExitNode: ""
  // The network last selected here, so the panel still knows which one is in
  // use if the CLI only says that routing is on.
  property string _lastExitNode: ""
  // The network a start/switch is heading to, or "" while stopping.
  property string exitTarget: ""
  // actionStatus is progress ("Connecting…") or a short note that clears
  // itself. lastError stays until the next action starts, so a failure is
  // still there when the panel is opened after a right-click toggle.
  property string actionStatus: ""
  property string lastError: ""
  property string loggingOutEmail: ""

  readonly property int refreshIntervalSec: intSetting("refreshIntervalSec", 15, 5, 300)
  // True while a command the user started is running. Background polls are
  // left out: they run every few seconds, and counting them made the switch
  // spinner flicker and dropped clicks on the other controls.
  readonly property bool busy: actionProcess.running || logoutProcess.running || exitProcess.running
  readonly property bool exitChanging: exitProcess.running
  // Kept out of busy: a login waits on the browser for minutes, and the other
  // controls stay usable meanwhile. The panel offers to cancel it instead.
  readonly property bool loggingIn: loginProcess.running

  property string _statusOutput: ""
  property string _resourcesOutput: ""
  property string _accountsOutput: ""
  property string _actionOutput: ""
  property string _loginOutput: ""
  property bool _loginUrlOpened: false
  property bool _loginCancelled: false
  property string _logoutOutput: ""
  property string _exitNodesOutput: ""
  property string _exitOutput: ""

  // Hard ceiling on how much a single command may hand back.
  readonly property int _maxOutputBytes: 65536

  // `head` writes through stdio, which fully buffers into a pipe and would
  // hold every line back until the command exits; `stdbuf -o0` makes it pass
  // each line on at once, which the login flow needs to see its URL.
  //
  // Every command runs behind `head -c`, so the ceiling is enforced by the
  // kernel pipe rather than by us: once the limit is reached head exits, the
  // read end closes, and the producer takes SIGPIPE. A compromised or
  // malfunctioning `twingate` binary therefore cannot make the shell buffer
  // unbounded output anywhere — not in a parser, not in a property.
  //
  // The command is passed as bash's positional arguments (`bash -c <script>
  // <argv0> <argv...>`) and referenced as "$@", so nothing that came out of
  // the CLI is ever spliced into a shell string.
  //
  // Commands that must not hang run under `timeout`. Stopping a Process only
  // kills the `bash -c` wrapper, and the `twingate` child would outlive it.
  // `timeout` kills the child itself: SIGTERM at the deadline, then SIGKILL 2s
  // later. It exits 124 (or 137 after SIGKILL), and `exit ${PIPESTATUS[0]}`
  // passes that on.
  readonly property int _pollTimeoutSec: 10
  readonly property int _logoutTimeoutSec: 30
  readonly property int _exitTimeoutSec: 30
  // `twingate account add` waits until the browser sign-in completes.
  readonly property int _loginTimeoutSec: 300

  function _runner(argv, mergeStderr, timeoutSec) {
    var limit = timeoutSec > 0 ? 'timeout -k 2 ' + Math.floor(timeoutSec) + ' ' : ''
    var script = (mergeStderr ? '' : 'exec 2>/dev/null; ')
      + limit + '"$@"' + (mergeStderr ? ' 2>&1' : '')
      + ' | stdbuf -o0 head -c ' + _maxOutputBytes + '; exit ${PIPESTATUS[0]}'
    return ["bash", "-c", script, "twingate-panel"].concat(argv)
  }

  // Bounded, stderr discarded — for commands whose stdout we parse.
  // timeoutSec of 0 means no timeout.
  function boundedQuiet(argv, timeoutSec) {
    return _runner(argv, false, timeoutSec || 0)
  }

  // Bounded, stderr folded into stdout — for commands whose failure message we
  // want to show the user.
  function boundedMerged(argv, timeoutSec) {
    return _runner(argv, true, timeoutSec || 0)
  }

  function timedOut(exitCode) {
    return exitCode === 124 || exitCode === 137
  }

  // Second layer of defence: even inside the ceiling, never let a property
  // grow past it, and stop reading once we are at the limit.
  function appendBounded(current, chunk) {
    if (current.length >= root._maxOutputBytes) return current
    var next = current + chunk
    return next.length > root._maxOutputBytes ? next.substring(0, root._maxOutputBytes) : next
  }

  // The Repeaters rebuild every row whenever their model is assigned, even
  // with equal contents, which resets hover and tooltips on each poll. Only
  // assign when something really changed. The lists are small plain objects,
  // so comparing their JSON is cheap and exact.
  function assignIfChanged(name, value) {
    if (JSON.stringify(root[name]) !== JSON.stringify(value)) root[name] = value
  }

  function setting(name, fallback) {
    var value = settings ? settings[name] : undefined
    return value === undefined || value === null ? fallback : value
  }

  function intSetting(name, fallback, min, max) {
    var n = parseInt(String(setting(name, fallback)), 10)
    if (!isFinite(n)) n = fallback
    if (n < min) n = min
    if (n > max) n = max
    return n
  }

  function showError(message) {
    lastError = message
    actionStatus = ""
    actionStatusTimer.stop()
  }

  function showNote(message) {
    actionStatus = message
    actionStatusTimer.restart()
  }

  function elideStatus(text) {
    var value = String(text || "").replace(/\s+/g, " ").trim()
    return value.length > 140 ? value.substring(0, 137) + "…" : value
  }

  function copyToClipboard(value) {
    var text = String(value || "")
    if (text === "") return
    // argv, not a shell string: the address is never parsed by a shell.
    Util.execArgv(["wl-copy", "--", text])
  }

  function refresh() {
    if (installed) {
      poll()
      return
    }
    if (!whichProcess.running) {
      // `command` is a bash builtin (`which` is a separate package on Arch), so
      // it runs with no timeout in front: timeout can only start programs.
      whichProcess.command = boundedQuiet(["command", "-v", "twingate"])
      whichProcess.running = true
    }
  }

  // A poll still running from the last tick is left alone. Its timeout
  // guarantees that it exits, so the next tick starts it again.
  function poll() {
    if (!installed) return
    if (!statusProcess.running) {
      _statusOutput = ""
      statusProcess.command = boundedQuiet(["twingate", "status"], _pollTimeoutSec)
      statusProcess.running = true
    }
    if (!panelOpen) return
    if (!resourcesProcess.running) {
      _resourcesOutput = ""
      resourcesProcess.command = boundedQuiet(["twingate", "resources"], _pollTimeoutSec)
      resourcesProcess.running = true
    }
    if (!accountsProcess.running) {
      _accountsOutput = ""
      accountsProcess.command = boundedQuiet(["twingate", "account", "list"], _pollTimeoutSec)
      accountsProcess.running = true
    }
    if (!exitNodesProcess.running) {
      _exitNodesOutput = ""
      exitNodesProcess.command = boundedQuiet(["twingate", "exit-node", "list"], _pollTimeoutSec)
      exitNodesProcess.running = true
    }
  }

  function applyExitNodes(parsed) {
    assignIfChanged("exitNodes", parsed.nodes)
    exitRouting = parsed.routing
    activeExitNode = parsed.activeName
    if (parsed.activeName !== "") _lastExitNode = parsed.activeName
  }

  function parseStatus(raw, exitCode) {
    var text = String(raw || "").split("\n")[0].trim()
    if (exitCode !== 0 || text === "") {
      running = false
      statusText = timedOut(exitCode) ? "Not responding" : "Unavailable"
      return
    }
    running = text.toLowerCase().indexOf("online") === 0
    // A status that worked and says we are not online means any listed
    // resources are stale. (A failed status check above leaves them alone.)
    if (!running) {
      assignIfChanged("resources", [])
      hiddenResourceCount = 0
      applyExitNodes({ routing: false, nodes: [], activeName: "" })
    }
    // Reality caught up to the pending toggle — stop overriding.
    if (_desired !== -1 && running === (_desired === 1)) {
      _desired = -1
      desiredTimeout.stop()
    }
    statusText = running ? "Connected" : (text.charAt(0).toUpperCase() + text.slice(1))
  }

  function toggle() {
    if (!installed || actionProcess.running) return
    if (active) stop()
    else start()
  }

  function start() {
    if (!installed || actionProcess.running) return
    _desired = 1
    runAction(["pkexec", "twingate", "connect"], "Connecting…")
  }

  function stop() {
    if (!installed || actionProcess.running) return
    _desired = 0
    runAction(["pkexec", "twingate", "disconnect"], "Disconnecting…")
  }

  // No timeout here: pkexec waits for the polkit password prompt for as long
  // as it is open. Once authorized, pkexec becomes the root `twingate`
  // process, and a timeout running as the user could not signal it anyway.
  function runAction(command, label) {
    desiredTimeout.stop()
    lastError = ""
    actionStatus = label || ""
    actionStatusTimer.stop()
    _actionOutput = ""
    actionProcess.command = boundedMerged(command)
    actionProcess.running = true
  }

  function login(network) {
    var name = String(network || "").trim()
    if (!installed || name === "" || loginProcess.running) return
    _loginOutput = ""
    _loginUrlOpened = false
    _loginCancelled = false
    lastError = ""
    actionStatus = "Starting Twingate login…"
    actionStatusTimer.stop()
    loginProcess.networkName = name
    loginProcess.command = boundedMerged(["twingate", "account", "add"], _loginTimeoutSec)
    loginProcess.running = true
  }

  // Stopping the Process would kill only the bash wrapper and leave
  // `twingate account add` waiting until its timeout. Signal the wrapper's
  // `timeout` child instead: it passes SIGTERM on to the command, the
  // pipeline ends, and loginProcess exits normally.
  function cancelLogin() {
    if (!loginProcess.running || loginProcess.processId === undefined) return
    _loginCancelled = true
    Quickshell.execDetached(["pkill", "-TERM", "-P", String(loginProcess.processId), "-x", "timeout"])
  }

  function lastLine(text) {
    var lines = String(text || "").split("\n").filter(function(line) { return line.trim() !== "" })
    return lines.length > 0 ? lines[lines.length - 1] : ""
  }

  function logout(email) {
    var id = String(email || "").trim()
    if (!installed || id === "" || logoutProcess.running) return
    _logoutOutput = ""
    lastError = ""
    loggingOutEmail = id
    logoutProcess.command = boundedMerged(["twingate", "account", "logout", id], _logoutTimeoutSec)
    logoutProcess.running = true
  }

  // Route all traffic through an exit network: `start` when routing is off,
  // `switch` when another network is in use. Runs as the user — the CLI talks
  // to the daemon over its own socket, without root.
  function selectExitNode(name) {
    var node = String(name || "").trim()
    if (!installed || !running || node === "" || exitProcess.running) return
    if (exitRouting && node === activeExitNode) return
    runExitCommand(["twingate", "exit-node", exitRouting ? "switch" : "start", node], node,
      "Routing all traffic through " + node + "…")
  }

  function stopExitNode() {
    if (!installed || !running || !exitRouting || exitProcess.running) return
    runExitCommand(["twingate", "exit-node", "stop"], "", "Stopping exit network…")
  }

  function runExitCommand(argv, target, label) {
    lastError = ""
    actionStatus = label
    actionStatusTimer.stop()
    exitTarget = target
    _exitOutput = ""
    exitProcess.command = boundedMerged(argv, _exitTimeoutSec)
    exitProcess.running = true
  }

  function openAuthUrlFrom(text) {
    if (_loginUrlOpened) return true
    if (_loginCancelled) return false
    var url = Model.findAuthUrl(text)
    if (url !== "") {
      _loginUrlOpened = true
      Qt.openUrlExternally(url)
      showNote("Opened Twingate login")
      return true
    }
    return false
  }

  Timer {
    id: refreshTimer
    interval: root.refreshIntervalSec * 1000
    repeat: true
    running: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  Timer {
    id: delayedRefresh
    interval: 600
    repeat: false
    onTriggered: root.refresh()
  }

  // Started once the connect/disconnect command exits 0, not when it starts:
  // until then pkexec may still be showing its password prompt. If the
  // client has not reached the requested state by then (it got stuck, or it
  // was changed from a terminal meanwhile), stop overriding and show the
  // real state.
  Timer {
    id: desiredTimeout
    interval: root._desiredTimeoutSec * 1000
    repeat: false
    onTriggered: {
      if (root._desired === -1) return
      var wanted = root._desired === 1
      root._desired = -1
      if (root.running !== wanted) {
        root.showError((wanted ? "Twingate did not connect" : "Twingate did not disconnect")
          + " (status: " + root.statusText + ")")
      }
      root.refresh()
    }
  }

  Timer {
    id: actionStatusTimer
    interval: 2200
    repeat: false
    onTriggered: root.actionStatus = ""
  }

  Process {
    id: whichProcess
    running: false
    command: []
    onExited: function(exitCode) {
      root.installed = exitCode === 0
      if (root.installed) root.poll()
      else {
        root.running = false
        root.statusText = "Not installed"
      }
    }
  }

  Process {
    id: statusProcess
    running: false
    command: []
    stdout: SplitParser {
      onRead: function(line) {
        root._statusOutput = root.appendBounded(root._statusOutput, line + "\n")
        if (root._statusOutput.length >= root._maxOutputBytes) statusProcess.running = false
      }
    }
    onExited: function(exitCode) {
      root.parseStatus(root._statusOutput, exitCode)
    }
  }

  Process {
    id: resourcesProcess
    running: false
    command: []
    stdout: SplitParser {
      onRead: function(line) {
        root._resourcesOutput = root.appendBounded(root._resourcesOutput, line + "\n")
        if (root._resourcesOutput.length >= root._maxOutputBytes) resourcesProcess.running = false
      }
    }
    onExited: function(exitCode) {
      var parsed = Model.resourcesAfterRun(root._resourcesOutput, exitCode)
      if (parsed === null) return
      root.assignIfChanged("resources", parsed.resources)
      root.hiddenResourceCount = parsed.hiddenCount
    }
  }

  Process {
    id: accountsProcess
    running: false
    command: []
    stdout: SplitParser {
      onRead: function(line) {
        root._accountsOutput = root.appendBounded(root._accountsOutput, line + "\n")
        if (root._accountsOutput.length >= root._maxOutputBytes) accountsProcess.running = false
      }
    }
    onExited: function(exitCode) {
      var parsed = Model.accountsAfterRun(root._accountsOutput, exitCode)
      if (parsed !== null) root.assignIfChanged("accounts", parsed)
    }
  }

  Process {
    id: actionProcess
    running: false
    command: []
    stdout: SplitParser {
      onRead: function(line) {
        root._actionOutput = root.appendBounded(root._actionOutput, line + "\n")
        if (root._actionOutput.length >= root._maxOutputBytes) actionProcess.running = false
      }
    }
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        root._desired = -1
        root.showError(root.elideStatus(root._actionOutput || "Twingate command failed"))
      } else {
        root.lastError = ""
        root.actionStatus = ""
        if (root._desired !== -1) desiredTimeout.restart()
      }
      root._actionOutput = ""
      delayedRefresh.restart()
    }
  }

  Process {
    id: exitNodesProcess
    running: false
    command: []
    stdout: SplitParser {
      onRead: function(line) {
        root._exitNodesOutput = root.appendBounded(root._exitNodesOutput, line + "\n")
        if (root._exitNodesOutput.length >= root._maxOutputBytes) exitNodesProcess.running = false
      }
    }
    onExited: function(exitCode) {
      var parsed = Model.exitNodesAfterRun(root._exitNodesOutput, exitCode, root._lastExitNode)
      if (parsed !== null) root.applyExitNodes(parsed)
    }
  }

  Process {
    id: exitProcess
    running: false
    command: []
    stdout: SplitParser {
      onRead: function(line) {
        root._exitOutput = root.appendBounded(root._exitOutput, line + "\n")
        if (root._exitOutput.length >= root._maxOutputBytes) exitProcess.running = false
      }
    }
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        root.showError(root.timedOut(exitCode) ? "Twingate exit network change timed out"
          : root.elideStatus(root.lastLine(root._exitOutput) || "Twingate exit network change failed"))
      } else {
        root.lastError = ""
        if (root.exitTarget !== "") {
          root._lastExitNode = root.exitTarget
          root.showNote("Routing all traffic through " + root.exitTarget)
        } else {
          root._lastExitNode = ""
          root.showNote("Stopped routing all traffic")
        }
      }
      root.exitTarget = ""
      root._exitOutput = ""
      delayedRefresh.restart()
    }
  }

  // The network name goes over stdin — `twingate account add` has no
  // non-interactive flag for it.
  Process {
    id: loginProcess
    property string networkName: ""
    running: false
    command: []
    stdinEnabled: true
    stdout: SplitParser {
      onRead: function(line) {
        root._loginOutput = root.appendBounded(root._loginOutput, line + "\n")
        root.openAuthUrlFrom(line)
        if (root._loginOutput.length >= root._maxOutputBytes) loginProcess.running = false
      }
    }
    onStarted: {
      write(networkName + "\n")
      networkName = ""
    }
    onExited: function(exitCode) {
      if (root._loginCancelled) {
        root.showNote("Login cancelled")
      } else if (root.timedOut(exitCode)) {
        root.showError("Twingate login timed out")
      } else {
        // Catches a URL on a last line that had no newline.
        var opened = root.openAuthUrlFrom(root._loginOutput)
        if (exitCode !== 0) {
          // The output starts with the sign-in URL; the reason is at the end.
          root.showError(root.elideStatus(root.lastLine(root._loginOutput) || "Twingate login failed"))
        } else {
          root.lastError = ""
          if (!opened) root.actionStatus = ""
        }
      }
      root._loginCancelled = false
      delayedRefresh.restart()
    }
  }

  // The confirmation prompt goes over stdin — `twingate account logout` has
  // no non-interactive "yes" flag.
  Process {
    id: logoutProcess
    running: false
    command: []
    stdinEnabled: true
    stdout: SplitParser {
      onRead: function(line) {
        root._logoutOutput = root.appendBounded(root._logoutOutput, line + "\n")
        if (root._logoutOutput.length >= root._maxOutputBytes) logoutProcess.running = false
      }
    }
    onStarted: write("y\n")
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        root.showError(root.timedOut(exitCode) ? "Twingate logout timed out"
          : root.elideStatus(root._logoutOutput || "Twingate logout failed"))
      } else {
        root.lastError = ""
        root.actionStatus = ""
        // Drop the account now: a failed `account list` poll would keep it.
        var email = root.loggingOutEmail
        root.assignIfChanged("accounts", root.accounts.filter(function(a) { return a.email !== email }))
      }
      root.loggingOutEmail = ""
      delayedRefresh.restart()
    }
  }
}
