#!/bin/bash
# Run only when the owner asks to send an invitation. No approval secrets on stdout.
set -eu
studio="$HOME/.local/bin/design-workbench"
broker="$HOME/.local/bin/remote-sudo"
state="$HOME/Library/Application Support/design-workbench/remote-pair/status.json"
field() { /usr/bin/plutil -extract "$1" raw -o - "$state" 2>/dev/null; }
[[ -x "$studio" && -x "$broker" && -f "$state" && "$(field nodeState)" == running ]] || {
    echo "Start the signed Studio host and connect its Swiftail node." >&2
    exit 1
}
if field remotePairing.window.windowID >/dev/null; then
    echo "A request window is already active. Check the current invitation before requesting another." >&2
    exit 1
fi
"$studio" pairing request-setup
for ((attempt=0; attempt<140; attempt++)); do
    if [[ "$(field remotePairing.remoteApprovalEnabled)" == true &&
          "$(field remotePairing.listening)" == true &&
          "$(field remotePairing.window.requestCount)" == 0 ]]; then
        exec "$broker" auth invite --provider design-studio --json
    fi
    sleep 1
done
echo "No approved request window opened. No invitation sent." >&2
exit 1
