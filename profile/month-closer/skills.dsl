skill "workspace" {
  policy: "Read in/ only. Write out/outcome.json only. One home.write per turn."
  allowed_tools: ["home.list", "home.read", "home.write"]
}

skill "a2a_peers" {
  policy: "Call specialists by peerId from in/peers.json. send_task text only. Never pass a URL. Unknown ids are rejected by the bridge."
  allowed_tools: [
    "a2a-peers.list_peers",
    "a2a-peers.send_task",
    "a2a-peers.get_task"
  ]
}
