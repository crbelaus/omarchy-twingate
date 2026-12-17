const { test } = require("node:test")
const assert = require("node:assert/strict")
const fs = require("node:fs")
const path = require("node:path")
const Model = require("../Model.js")

// Fixtures are real CLI output with names, addresses and accounts anonymized.
// Column padding, blank lines and trailing lines match what the CLI prints.
function fixture(name) {
  return fs.readFileSync(path.join(__dirname, "fixtures", name), "utf8")
}

const MAIN_RESOURCES = [
  { name: "*.example.com", address: "*.example.com" },
  { name: "api.example.org", address: "api.example.org" },
  { name: "metrics-db", address: "192.0.2.10" },
  { name: "production-network", address: "10.1.0.0/19" },
  { name: "staging-cluster-master", address: "172.16.4.16/28" }
]

test("splitTabLine trims the padding the CLI adds to each column", () => {
  assert.deepEqual(Model.splitTabLine("metrics-db   \t192.0.2.10 \t-    \tAuth expires in 2 days"),
    ["metrics-db", "192.0.2.10", "-", "Auth expires in 2 days"])
  assert.deepEqual(Model.splitTabLine(undefined), [""])
})

test("parseResources: connected, with background resources hidden", () => {
  const parsed = Model.parseResources(fixture("resources.txt"))
  assert.equal(parsed.connected, true)
  assert.equal(parsed.hiddenCount, 1)
  assert.deepEqual(parsed.resources.map(r => ({ name: r.name, address: r.address })), MAIN_RESOURCES)
  for (const r of parsed.resources) {
    assert.equal(r.alias, "-")
    assert.equal(r.authStatus, "Auth expires in 2 days")
  }
})

test("parseResources: an authenticated resource is not locked", () => {
  const parsed = Model.parseResources(fixture("resources.txt"))
  for (const r of parsed.resources) {
    assert.equal(r.locked, false, r.name)
    assert.equal(r.authLabel, "expires in 2 days", r.name)
  }
})

test("parseResources: only 'Not authenticated' locks a resource", () => {
  // The CLI's auth states are not captured output. The strings come from the
  // twingate binary; the layout matches the real table.
  const parsed = Model.parseResources(fixture("resources-auth-states.txt"))
  assert.deepEqual(parsed.resources.map(r => [r.name, r.locked, r.authLabel]), [
    ["expired.example.com", true, "not authenticated"],
    ["soon.example.com", false, "expires in under 1 minute"],
    ["minutes.example.com", false, "expires in 45 minutes"],
    ["hour.example.com", false, "expires in 1 hour"],
    ["days.example.com", false, "expires in 2 days"],
    ["week.example.com", false, "expires in over a week"],
    ["no-policy.example.com", false, ""]
  ])
})

test("isAuthRequired / authLabel: empty and placeholder values", () => {
  for (const v of ["", "-", " - ", null, undefined]) {
    assert.equal(Model.isAuthRequired(v), false)
    assert.equal(Model.authLabel(v), "")
  }
  assert.equal(Model.isAuthRequired("  Not authenticated "), true)
})

test("parseResources: --all lists main and background sections",
  { todo: "the BACKGROUND RESOURCES header row is parsed as a resource (the widget does not pass --all today)" }, () => {
    const parsed = Model.parseResources(fixture("resources-all.txt"))
    assert.equal(parsed.connected, true)
    assert.equal(parsed.hiddenCount, 0)
    assert.deepEqual(parsed.resources.map(r => r.name),
      [...MAIN_RESOURCES.map(r => r.name), "*.mail.example.net"])
  })

test("parseResources: disconnected", () => {
  assert.deepEqual(Model.parseResources(fixture("resources-disconnected.txt")),
    { connected: false, resources: [], hiddenCount: 0 })
})

test("parseResources: empty or missing output", () => {
  for (const raw of ["", "\n", null, undefined]) {
    assert.deepEqual(Model.parseResources(raw), { connected: false, resources: [], hiddenCount: 0 })
  }
})

test("parseResources: plural hidden-resources line", () => {
  const raw = fixture("resources.txt").replace(
    "1 background resource has been hidden",
    "3 background resources have been hidden")
  assert.equal(Model.parseResources(raw).hiddenCount, 3)
})

test("parseAccounts: one account", () => {
  assert.deepEqual(Model.parseAccounts(fixture("accounts.txt")),
    [{ email: "jane@example.com", network: "Acme", networkUrl: "acme.twingate.com" }])
})

test("parseAccounts: no accounts (empty output)", () => {
  assert.deepEqual(Model.parseAccounts(fixture("accounts-empty.txt")), [])
  assert.deepEqual(Model.parseAccounts(null), [])
})

test("resourcesAfterRun: a failed or timed-out run keeps the previous list", () => {
  for (const code of [1, 124, 137, 143]) {
    assert.equal(Model.resourcesAfterRun("", code), null, `exit ${code}`)
    // A partial table from a run that was cut off is not trusted either.
    assert.equal(Model.resourcesAfterRun(fixture("resources.txt"), code), null, `exit ${code}`)
  }
})

test("resourcesAfterRun: the disconnected message clears the list, whatever the exit code", () => {
  for (const code of [0, 1]) {
    assert.deepEqual(Model.resourcesAfterRun(fixture("resources-disconnected.txt"), code),
      { connected: false, resources: [], hiddenCount: 0 })
  }
})

test("resourcesAfterRun: a successful run is parsed", () => {
  const parsed = Model.resourcesAfterRun(fixture("resources.txt"), 0)
  assert.equal(parsed.resources.length, MAIN_RESOURCES.length)
  assert.equal(parsed.hiddenCount, 1)
})

test("accountsAfterRun: keeps the previous list on failure, parses on success", () => {
  assert.equal(Model.accountsAfterRun("", 124), null)
  assert.equal(Model.accountsAfterRun(fixture("accounts.txt"), 1), null)
  assert.deepEqual(Model.accountsAfterRun(fixture("accounts-empty.txt"), 0), [])
  assert.equal(Model.accountsAfterRun(fixture("accounts.txt"), 0).length, 1)
})

test("findAuthUrl: takes the twingate.com sign-in link from account add output", () => {
  const out = "Visit the following URL to authenticate to your Twingate network:\nhttps://acme.twingate.com/auth/cli?token=abc123\n"
  assert.equal(Model.findAuthUrl(out), "https://acme.twingate.com/auth/cli?token=abc123")
  assert.equal(Model.findAuthUrl("(https://acme.us.twingate.com/x)."), "https://acme.us.twingate.com/x")
  assert.equal(Model.findAuthUrl("https://twingate.com/login"), "https://twingate.com/login")
})

test("findAuthUrl: skips links that are not on twingate.com", () => {
  assert.equal(Model.findAuthUrl("see https://docs.example.com/help then https://acme.twingate.com/auth"),
    "https://acme.twingate.com/auth")
  for (const bad of [
    "http://acme.twingate.com/auth",
    "https://twingate.com.evil.example/auth",
    "https://eviltwingate.com/auth",
    "https://acme.twingate.com@evil.example/auth",
    "https://evil.example/?next=https:acme.twingate.com",
    "no link here",
    ""
  ]) assert.equal(Model.findAuthUrl(bad), "", bad)
})

// exit-nodes.txt is real output. While routing is on the CLI prints "Routing
// all traffic through Twingate for …" and the TIME LEFT of the network in use;
// exit-nodes-routing.txt is built from those strings in the CLI binary.
test("parseExitNodes: networks listed, routing off", () => {
  const parsed = Model.parseExitNodes(fixture("exit-nodes.txt"))
  assert.deepEqual(parsed, {
    routing: false,
    activeName: "",
    nodes: [{ name: "Ghana", timeLeft: "", active: false }]
  })
})

test("parseExitNodes: routing through the network that has time left", () => {
  const parsed = Model.parseExitNodes(fixture("exit-nodes-routing.txt"))
  assert.equal(parsed.routing, true)
  assert.equal(parsed.activeName, "Ghana")
  assert.deepEqual(parsed.nodes, [
    { name: "Frankfurt", timeLeft: "", active: false },
    { name: "Ghana", timeLeft: "2 hours", active: true }
  ])
})

test("parseExitNodes: routing with no time left falls back to the last selection, then a lone network", () => {
  const raw = "Routing all traffic through Twingate for a while\n\nEXIT NETWORK NAME\tTIME LEFT\nFrankfurt\t--\nGhana\t--\n"
  assert.equal(Model.parseExitNodes(raw, "Frankfurt").activeName, "Frankfurt")
  assert.equal(Model.parseExitNodes(raw, "Gone").activeName, "")
  assert.equal(Model.parseExitNodes(raw).nodes.some(n => n.active), false)
  const lone = "Routing all traffic through Twingate\n\nEXIT NETWORK NAME\tTIME LEFT\nGhana\t--\n"
  assert.equal(Model.parseExitNodes(lone).activeName, "Ghana")
})

test("parseExitNodes: time left is ignored while routing is off", () => {
  const raw = "Non-Resource traffic currently isn't being routed through Twingate\n\nEXIT NETWORK NAME\tTIME LEFT\nGhana\t1 hour\n"
  const parsed = Model.parseExitNodes(raw, "Ghana")
  assert.equal(parsed.routing, false)
  assert.equal(parsed.activeName, "")
  assert.equal(parsed.nodes[0].active, false)
})

test("parseExitNodes: none available, disconnected or empty", () => {
  const empty = { routing: false, nodes: [], activeName: "" }
  assert.deepEqual(Model.parseExitNodes(fixture("exit-nodes-none.txt")), empty)
  assert.deepEqual(Model.parseExitNodes(fixture("resources-disconnected.txt")), empty)
  assert.deepEqual(Model.parseExitNodes(""), empty)
  assert.deepEqual(Model.parseExitNodes(undefined), empty)
})

test("parseExitNodes: markup-shaped names are kept as plain data", () => {
  const raw = "EXIT NETWORK NAME\tTIME LEFT\n<img src=\"https://example.invalid/x\">\t--\n"
  assert.equal(Model.parseExitNodes(raw).nodes[0].name, "<img src=\"https://example.invalid/x\">")
})

test("exitNodesAfterRun: keeps the previous list on failure, clears it when disconnected", () => {
  assert.equal(Model.exitNodesAfterRun(fixture("exit-nodes.txt"), 1), null)
  assert.equal(Model.exitNodesAfterRun("", 124), null)
  assert.deepEqual(Model.exitNodesAfterRun(fixture("resources-disconnected.txt"), 1),
    { routing: false, nodes: [], activeName: "" })
  assert.equal(Model.exitNodesAfterRun(fixture("exit-nodes-routing.txt"), 0).activeName, "Ghana")
})
