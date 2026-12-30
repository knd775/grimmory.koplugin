# QR pairing for Grimmory and KOReader

This experimental fork adds iPhone-assisted Pocket ID sign-in to upstream commit 312e04d. It was developed with Codex. The iPhone uses Safari. JustRead can keep its own login.

## Portainer

1. Merge the pairing service from [the Compose example](https://github.com/knd775/grimmory.koplugin/blob/main/companion/compose.yaml) into your existing stack. Substitute your hostnames and Traefik settings. Grimmory must be reachable as grimmory:6060 on the shared proxy network. The image is ghcr.io/knd775/grimmory-pair:v0.1.0-qr.
2. In the **existing Grimmory client** in Pocket ID, add `https://books.example.org/pair/oauth2-callback` as an allowed redirect. Keep `https://books.example.org/oauth2-callback` too. Leave the Traefik and Shelfmark clients alone.
3. Confirm native Pocket ID sign-in works in Grimmory with your intended account. Check `https://books.example.org/pair/health` returns `{"ok":true}`. The companion expects Pocket ID at `https://id.example.org`. It discovers the client ID and scopes via Grimmory's public settings on first pairing. Restart it after changing the OIDC client.
4. Keep the relay at one replica. Only the path /pair/ goes to it. Requests to Grimmory's API go directly to Grimmory. Avoid recording callback query strings in access logs.

## Move

1. Back up existing KOReader settings, books and sidecars. Exit KOReader. If installed, move the old grimmory.koplugin folder outside the plugins directory. Unzip the plugin archive into KOReader's plugins directory so the file is plugins/grimmory.koplugin/main.lua. Restart KOReader.
2. Open Tools → Grimmory → Connection Settings. Enter `https://books.example.org`, leave username and password empty, and tap **Apply**. Skip the password test.
3. Choose **Pair with QR code**. Scan the QR on your iPhone, enter the six digits from the Move's title bar, and sign in through Pocket ID. Keep the Move awake on Wi-Fi with the QR visible. Wait for KOReader to confirm success. Restart KOReader and use Connection Settings → Test to verify the persisted login.
4. Start with one disposable book. Annotation sync is switched off at pairing and its toggle is now honored. Leave it off because the upstream delete-and-recreate problem remains. Avoid simultaneous offline progress edits. The upstream updater menu is removed so a stock update cannot silently replace this build.

## Behavior and recovery

The relay holds pending sessions in RAM for four minutes. A one-time authorization code is available for at most 45 seconds after the phone callback. The reader holds the PKCE verifier and exchanges the code directly with Grimmory. Approve only a QR you started on your own device. Closing the QR stops polling. A cancelled session expires automatically.

The plugin persists Grimmory access and rotating refresh tokens in settings/grimmory-session.json with mode 0600. This is a plaintext session with your account permissions. Keep it private. Forget QR session clears the local file. It does not revoke a remote session or erase historical settings backups. If you lose the device, revoke the session on the server. If a refresh expires or is interrupted, pair again. Pair only the same account on an existing library.

For rollback, forget the session, restore the previous plugin and settings, remove the pairing service and remove only the additional Pocket ID redirect. Leave the book and database volumes intact.

## Developer checks

The relay uses Node 24 and its standard library. Run `node --test companion/test.mjs`. The standalone Dockerfile uses the same source. For the Lua harness, run `luajit ../companion/check.lua "$(mktemp -d)"` from grimmory.koplugin with dkjson, LuaFileSystem and KOReader Base's ffi/sha2.lua on the module path.

Tested with mock authorization responses and local Docker. Physical Move, live Pocket ID, Traefik and iPhone sign-in still need verification.
