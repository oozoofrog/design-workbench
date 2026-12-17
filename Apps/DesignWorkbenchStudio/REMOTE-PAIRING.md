# Pair Design Studio from outside the Mac's network

Keep the Studio host running on the Mac. Its Swiftail node and the requesting phone's Studio node must be on the same tailnet. The approving iPhone or iPad must already be trusted in RemoteSudo. The Mac app needs its Developer ID signature for remote enrollment. For local packaging set `STUDIO_SIGN_IDENTITY` to the signing identity when running `Tools/package-preview.sh`.

To request setup and deliver the link in one command, run `bash Tools/pair-via-remotesudo.sh` from this directory after registering the provider. It waits up to 140 seconds for the owner to approve. If a window is already open, use the separate delivery command in step 3.

## First device

1. Run `design-workbench pairing request-setup`. This asks the Mac app to contact RemoteSudo. The command queues a request and does not grant permission.
2. On your paired iPhone or iPad, review the Mac and the request to enable Design Studio pairing approvals. Approving saves that device's ID and public key fingerprint. Each pairing still requires separate confirmation. Existing pins cannot be replaced through this flow.
3. Check `design-workbench pairing status`. When the listener and a request window are active, run `remote-sudo auth invite --provider design-studio --json` to send the request through the paired RemoteSudo inbox. Use the registered provider described below.
4. In RemoteSudo for iOS (build 65), select **승인하고 Design Studio 열기** or approve from the notification. If the notification action is more than 45 seconds old, review the request again in the app. Once this device commits the acknowledgement, RemoteSudo opens Design Studio in the foreground. If the app does not open, go to **승인 → 받은 초대** to retry or copy the address into the pairing sheet. Received links are kept in memory until expiry, manual lock, or process exit. Request a fresh invitation if the old one has expired. Confirm the Mac in Design Studio, sign into the same tailnet if prompted, and request pairing. Enter the six digits shown by Design Studio directly in RemoteSudo on the approving device. Check the requester and Mac name before confirming. Return to Design Studio to complete the claim.
5. Verify the paired device in Studio. A paired device can view all projects, edit canvases, and submit review decisions. Remove a device through the Mac pairing sheet.

The owner setting persists. A request window lasts ten minutes. Use `design-workbench pairing remote-open` to issue another window and `design-workbench pairing cancel` to close it. These commands do not enroll a device. The invitation contains only the public request address. The private pairing offer travels inside the authenticated connection.

## Registered invitation providers

The signed RemoteSudo CLI and its MCP server accept only the name of a preconfigured provider. Use a private, user-owned directory `~/Library/Application Support/kc-secret/PairingProviders` (0700) and user-owned JSON files (0600). Substitute absolute local paths. For `design-studio.json` use

```json
{
  "service": "Design Studio",
  "route": "design-workbench://remote-pair",
  "port": 4749,
  "invitation": "<home>/Library/Application Support/design-workbench/remote-pair/status.json"
}
```

For a developer Cydeck live-view request, register `cydeck.json` with service `Cydeck`, route `design-workbench://cydeck-live`, port 4751, and `<home>/Library/Application Support/design-workbench/cydeck-relay/invite.json`. Use `swift Tools/cydeck-live.swift send`. The phone must be routed to the Mac's tailnet. This five-minute invitation starts a separate key exchange. Compare the six digits on both screens before approving live control. Return to Design Studio promptly after approval. Starting with iOS build 17, the viewer waits for the app and its scene to become active before opening the local connection. This wait uses the 30-second connection deadline and may end sooner if iOS suspends the app. Approval is limited to one view for up to fifteen minutes. Moving to the background during an active view ends sharing. Use `swift Tools/cydeck-live.swift stop` to end it earlier.
