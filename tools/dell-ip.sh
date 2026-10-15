#!/usr/bin/env bash
# Print the tailnet IPv4 of the newest online dell3420* node (ephemeral boots
# get new names, and an old node can still show as online for a while).
tailscale status --json | python3 -c '
import json,sys
d=json.load(sys.stdin)
c=[p for p in d.get("Peer",{}).values() if p.get("HostName","").startswith("dell3420") and p.get("Online")]
c.sort(key=lambda p: p.get("Created",""))
if c: print(c[-1]["TailscaleIPs"][0])'
