#!/usr/bin/env bash
# Print the tailnet IPv4 of the online dell3420* node (ephemeral boots get new names).
tailscale status --json | python3 -c '
import json,sys
d=json.load(sys.stdin)
for p in d.get("Peer",{}).values():
    if p.get("HostName","").startswith("dell3420") and p.get("Online"):
        print(p["TailscaleIPs"][0]); break'
