// AUTH STATUS values the CLI prints: "Not authenticated" when the resource
// needs a fresh login, otherwise "Auth expires in <N minute(s)/hour(s)/day(s)>",
// "Auth expires in under 1 minute" or "Auth expires in over a week". "-" or an
// empty cell means there is nothing to authenticate.
function isAuthRequired(authStatus) {
  return /^not authenticated$/i.test(String(authStatus || "").trim())
}

// Short caption for the panel: "expires in 2 days", "not authenticated", or ""
// when the CLI has nothing to say.
function authLabel(authStatus) {
  var text = String(authStatus || "").trim()
  if (text === "" || text === "-") return ""
  var expires = text.match(/^auth\s+(expires\s+in\s+.+)$/i)
  if (expires) return expires[1].charAt(0).toLowerCase() + expires[1].slice(1)
  return text.charAt(0).toLowerCase() + text.slice(1)
}

function splitTabLine(line) {
  var parts = String(line || "").split("\t")
  for (var i = 0; i < parts.length; i++) parts[i] = parts[i].trim()
  return parts
}

// `twingate resources [--all]` prints a tab-separated table (RESOURCE NAME,
// ADDRESS, ALIAS, AUTH STATUS) and, when disconnected, a single sentence
// instead. A trailing "N background resource(s) has/have been hidden…" line
// shows up when resources were omitted (i.e. `--all` was not passed).
function parseResources(raw) {
  var text = String(raw || "").trim()
  if (text === "" || /must be connected/i.test(text)) {
    return { connected: false, resources: [], hiddenCount: 0 }
  }

  var lines = text.split(/\r?\n/)
  var headerIndex = -1
  for (var i = 0; i < lines.length; i++) {
    if (splitTabLine(lines[i])[0] === "RESOURCE NAME") {
      headerIndex = i
      break
    }
  }
  if (headerIndex === -1) return { connected: true, resources: [], hiddenCount: 0 }

  var resources = []
  var hiddenCount = 0
  for (var j = headerIndex + 1; j < lines.length; j++) {
    var line = lines[j]
    if (line.trim() === "") continue
    var hiddenMatch = line.match(/^(\d+)\s+background resources?\s+(?:has|have)\s+been\s+hidden/i)
    if (hiddenMatch) {
      hiddenCount = parseInt(hiddenMatch[1], 10) || 0
      continue
    }
    if (line.indexOf("\t") === -1) continue

    var cols = splitTabLine(line)
    resources.push({
      name: cols[0] || "",
      address: cols[1] || "",
      alias: cols[2] || "",
      authStatus: cols[3] || "",
      authLabel: authLabel(cols[3]),
      locked: isAuthRequired(cols[3])
    })
  }

  return { connected: true, resources: resources, hiddenCount: hiddenCount }
}

// `twingate account list` prints a tab-separated table (EMAIL, NETWORK,
// NETWORK URL), or nothing at all when no account has been added yet.
function parseAccounts(raw) {
  var text = String(raw || "").trim()
  if (text === "") return []

  var lines = text.split(/\r?\n/)
  var headerIndex = -1
  for (var i = 0; i < lines.length; i++) {
    if (splitTabLine(lines[i])[0] === "EMAIL") {
      headerIndex = i
      break
    }
  }
  if (headerIndex === -1) return []

  var accounts = []
  for (var j = headerIndex + 1; j < lines.length; j++) {
    var line = lines[j]
    if (line.trim() === "" || line.indexOf("\t") === -1) continue
    var cols = splitTabLine(line)
    if (cols[0] === "") continue
    accounts.push({ email: cols[0] || "", network: cols[1] || "", networkUrl: cols[2] || "" })
  }
  return accounts
}

// The sign-in link from `twingate account add` output. Only an https link to
// twingate.com or one of its subdomains (every network lives at
// <name>.twingate.com) is accepted, so other links in the output never reach
// the browser. A link with user info ("a@b") is rejected outright, since the
// host is easy to disguise that way.
function findAuthUrl(text) {
  var candidates = String(text || "").match(/https:\/\/[^\s"'<>]+/g) || []
  for (var i = 0; i < candidates.length; i++) {
    var url = candidates[i].replace(/[).,;:]+$/, "")
    var authority = url.slice("https://".length).split(/[\/?#]/)[0]
    if (authority.indexOf("@") !== -1) continue
    var host = authority.split(":")[0].toLowerCase()
    if (host === "twingate.com" || /^[a-z0-9.-]+\.twingate\.com$/.test(host)) return url
  }
  return ""
}

// What a finished `twingate resources` run means for the panel: the parsed
// result, or null to keep showing the previous one. A run that failed, was
// killed or timed out says nothing about the resources, except when the CLI
// explained that Twingate is disconnected.
function resourcesAfterRun(raw, exitCode) {
  if (/must be connected/i.test(String(raw || ""))) {
    return { connected: false, resources: [], hiddenCount: 0 }
  }
  return exitCode === 0 ? parseResources(raw) : null
}

// Same for `twingate account list`: null keeps the previous accounts.
function accountsAfterRun(raw, exitCode) {
  return exitCode === 0 ? parseAccounts(raw) : null
}

// `twingate exit-node list` prints a one-line routing summary ("Non-Resource
// traffic currently isn't being routed through Twingate", or "Routing all
// traffic through Twingate for …" while an exit network is in use), then a
// tab-separated table (EXIT NETWORK NAME, TIME LEFT). TIME LEFT is "--" for
// every network that is not in use. With none at all it prints "No exit nodes
// are available" instead.
//
// The in-use network is the row with a TIME LEFT. When routing is on but no
// row has one, `fallbackName` (the network we last selected) is used if it
// is still listed, or the only network if there is just one.
function isNoValue(text) {
  var value = String(text || "").trim()
  return value === "" || /^-+$/.test(value)
}

function parseExitNodes(raw, fallbackName) {
  var empty = { routing: false, nodes: [], activeName: "" }
  var text = String(raw || "").trim()
  if (text === "" || /no exit nodes are available/i.test(text) || /must be connected/i.test(text)) return empty

  var lines = text.split(/\r?\n/)
  var routing = false
  var headerIndex = -1
  for (var i = 0; i < lines.length; i++) {
    var cells = splitTabLine(lines[i])
    if (cells[0] === "EXIT NETWORK NAME") {
      headerIndex = i
      break
    }
    if (/^routing all traffic through twingate/i.test(lines[i].trim())) routing = true
  }
  if (headerIndex === -1) return { routing: routing, nodes: [], activeName: "" }

  var nodes = []
  var activeName = ""
  for (var j = headerIndex + 1; j < lines.length; j++) {
    var line = lines[j]
    if (line.trim() === "" || line.indexOf("\t") === -1) continue
    var cols = splitTabLine(line)
    if (cols[0] === "") continue
    var timeLeft = isNoValue(cols[1]) ? "" : cols[1]
    if (routing && timeLeft !== "" && activeName === "") activeName = cols[0]
    nodes.push({ name: cols[0], timeLeft: timeLeft, active: false })
  }

  if (routing && activeName === "") {
    var wanted = String(fallbackName || "")
    for (var k = 0; k < nodes.length; k++) {
      if (nodes[k].name === wanted) activeName = wanted
    }
    if (activeName === "" && nodes.length === 1) activeName = nodes[0].name
  }
  for (var n = 0; n < nodes.length; n++) nodes[n].active = nodes[n].name === activeName

  return { routing: routing, nodes: nodes, activeName: activeName }
}

// Same for `twingate exit-node list`: null keeps the previous exit networks,
// except that a disconnected client has none.
function exitNodesAfterRun(raw, exitCode, fallbackName) {
  if (/must be connected/i.test(String(raw || ""))) return { routing: false, nodes: [], activeName: "" }
  return exitCode === 0 ? parseExitNodes(raw, fallbackName) : null
}

if (typeof module !== "undefined") {
  module.exports = {
    isAuthRequired: isAuthRequired,
    authLabel: authLabel,
    splitTabLine: splitTabLine,
    parseResources: parseResources,
    parseAccounts: parseAccounts,
    findAuthUrl: findAuthUrl,
    resourcesAfterRun: resourcesAfterRun,
    accountsAfterRun: accountsAfterRun,
    parseExitNodes: parseExitNodes,
    exitNodesAfterRun: exitNodesAfterRun
  }
}
