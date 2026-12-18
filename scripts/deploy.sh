#!/bin/bash
# Builds everything in the org. Safe to run again: each step updates or skips what is there.
# Usage: scripts/deploy.sh [org-alias]   (default alias: primeshine)
set -euo pipefail
cd "$(dirname "$0")/.."
ORG="${1:-primeshine}"
SF="${SF:-sf}"
SRC=force-app/main/default
BUNDLE=PrimeShine_Booking_Agent
AGENT_FILE="$SRC/aiAuthoringBundles/$BUNDLE/$BUNDLE.agent"
step() { printf '\n== %s\n' "$1"; }

# Assign a permission set, but skip it when the user already has it.
assign() { # permission set, username
  local count
  count=$("$SF" data query -o "$ORG" --json -q "SELECT Id FROM PermissionSetAssignment WHERE PermissionSet.Name = '$1' AND Assignee.Username = '$2'" \
    | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["totalSize"])')
  if [ "$count" = "0" ]; then "$SF" org assign permset -o "$ORG" -n "$1" -b "$2"; else echo "$2 already has $1"; fi
}

# Salesforce freezes users whose traffic comes through a VPN, so stop before touching the org.
if scutil --nc list 2>/dev/null | grep -q '(Connected)'; then
  echo "A VPN is connected. Turn it off first, or Salesforce may freeze your account." >&2
  exit 1
fi

step "1. Turn on Einstein, then Agentforce"
"$SF" project deploy start -o "$ORG" -d org-setup/main/default/settings/EinsteinGpt.settings-meta.xml
"$SF" project deploy start -o "$ORG" -d org-setup/main/default/settings/AgentPlatform.settings-meta.xml

step "2. Deploy the data model, permissions and Apex"
"$SF" project deploy start -o "$ORG" \
  -d "$SRC/standardValueSets" -d "$SRC/objects" -d "$SRC/customPermissions" \
  -d "$SRC/layouts" -d "$SRC/tabs" -d "$SRC/classes" -d "$SRC/permissionsets"

step "3. Give the owner (you) the owner permission set"
ME=$("$SF" org display -o "$ORG" --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["username"])')
assign PrimeShine_Owner "$ME"

step "4. Run the Apex tests"
mkdir -p evidence/apex
"$SF" apex run test -o "$ORG" -n PrimeShineAgentActionsTest -c -r human -w 10 -d evidence/apex

step "5. Load the sample data"
"$SF" apex run -o "$ORG" -f scripts/seed-data.apex > evidence/apex/seed-log.txt
grep -E 'USER_DEBUG' evidence/apex/seed-log.txt

step "6. Agent user"
# The agent user belongs to one org. If the one in the script is not in this org, create one.
AGENT_USER=$(sed -n 's/.*default_agent_user: "\(.*\)"/\1/p' "$AGENT_FILE")
FOUND=$("$SF" data query -o "$ORG" --json -q "SELECT Id FROM User WHERE Username = '$AGENT_USER'" \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["totalSize"])')
if [ "$FOUND" = "0" ]; then
  AGENT_USER=$("$SF" org create agent-user -o "$ORG" --first-name PrimeShine --last-name Agent --json \
    | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"]["username"])')
  sed -i '' "s/default_agent_user: \".*\"/default_agent_user: \"$AGENT_USER\"/" "$AGENT_FILE"
fi
echo "Agent user: $AGENT_USER"
assign PrimeShine_Agent_Access "$AGENT_USER"

step "7. Check the Agent Script compiles"
"$SF" agent validate authoring-bundle -o "$ORG" -n "$BUNDLE"

echo; echo "Done. Next: python3 scripts/run_eval.py --run first"
