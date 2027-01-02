# QR pairing for Grimmory and KOReader

Pair KOReader with Grimmory using your phone and Grimmory's existing OpenID Connect client. You need an HTTPS issuer that publishes OIDC discovery metadata and supports authorization code sign-in with S256 PKCE. Your phone can use any compatible browser.

## Portainer

1. Merge the pairing service from [the Compose example](https://github.com/knd775/grimmory.koplugin/blob/main/companion/compose.yaml) into your existing stack. Substitute your hostnames and Traefik settings. Grimmory must be reachable as grimmory:6060 on the shared proxy network. The image is ghcr.io/knd775/grimmory-pair:v0.1.0-qr.
2. In the **existing Grimmory client** in your identity provider, add `https://books.example.org/pair/oauth2-callback` as an allowed redirect. Keep `https://books.example.org/oauth2-callback` too. Leave the Traefik and Shelfmark clients alone.
3. Confirm native OIDC sign-in works in Grimmory with your intended account. Check `https://books.example.org/pair/health` returns `{"ok":true}`. The companion reads the issuer, client ID and scopes from Grimmory, then discovers the authorization endpoint from the issuer. Optionally set `OIDC_ISSUER` to pin the expected issuer, including any tenant path. The old `POCKET_ID_ORIGIN` setting is accepted as a fallback. Restart the companion after changing provider settings.
4. Keep the relay at one replica. Only the path /pair/ goes to it. Requests to Grimmory's API go directly to Grimmory. Avoid recording callback query strings in access logs.

## KOReader

1. Back up existing KOReader settings, books and sidecars. Exit KOReader. If installed, move the old grimmory.koplugin folder outside the plugins directory. Unzip the plugin archive into KOReader's plugins directory so the file is plugins/grimmory.koplugin/main.lua. Restart KOReader.
2. Open Tools → Grimmory → Connection Settings. Enter `https://books.example.org`, leave username and password empty, and tap **Apply**. Skip the password test.
3. Choose **Pair with QR code**. Scan the QR on your phone, enter the six digits shown above the QR code, and sign in through your provider. Keep the reader awake on Wi-Fi with the QR visible. Wait for KOReader to confirm success. Use **Sync Everything Now** immediately, or verify the login with **Connection Settings → Test**.
4. Start with one test book. Avoid simultaneous offline progress edits.

## EPUB annotations

Pairing leaves annotation sync off. To enable it, open **Tools → Grimmory → Sync Configuration → Sync Annotations**. Use **Sync Open Book Now** to exchange highlights and notes for the current EPUB. **Sync Now** also retries pending changes for linked EPUBs, including existing highlights without a server ID.

Note, color and style edits keep the same Grimmory ID. Only explicit removals in KOReader request a server deletion. A failed transfer or conversion leaves local changes pending. After a successful sync, the plugin can detect conflicting edits against the last synced copy. If both devices edited a note, save both versions, make them agree and sync again. Grimmory cannot guard against another client writing during the same request.

Changing the selected text or range in place is unsupported. Save the note separately before restoring the original selection or creating a new highlight. Conflicts pause sync for that book. PDF annotations and standalone bookmarks stay local.

## Updates

Open **Tools → Grimmory → About Grimmory Sync → Check for Updates**. The updater checks this fork. Prerelease builds include newer prereleases and stable releases. Stable builds only consider stable releases. Restart KOReader after updating.

If you installed the first v0.1.0-qr build without the updater, replace it once with the rebuilt release. Pull the refreshed companion image when redeploying the same tag.

## Behavior and recovery

The relay holds pending sessions in RAM for four minutes. A one-time authorization code is available for at most 45 seconds after the phone callback. The reader holds the PKCE verifier and exchanges the code directly with Grimmory. Approve only a QR you started on your own device. Closing the QR stops polling. A cancelled session expires automatically.

The plugin persists Grimmory access and rotating refresh tokens in settings/grimmory-session.json with mode 0600. This is a plaintext session with your account permissions. Keep it private. Forget QR session clears the local file. It does not revoke a remote session or erase historical settings backups. If you lose the device, revoke the session on the server. If Grimmory rejects a refresh token, automatic refresh stops. Use **Pair with QR code** directly. You can sync as soon as pairing succeeds. Pairing again with the same server and account preserves your annotation setting. Forgetting the session first clears the account information needed to recognize it.

A rate limit pauses refresh attempts across restarts for the server’s Retry-After delay in seconds, or 15 minutes by default. **Connection Settings → Test** shows the remaining wait. Temporary network failures keep the session available for a later retry. Pair only the same account on an existing library.

For rollback, forget the session, restore the previous plugin and settings, remove the pairing service and remove only the additional OIDC redirect. Leave the book and database volumes intact.

## Developer checks

The relay uses Node 24 and its standard library. Run `node --test companion/test.mjs`. The standalone Dockerfile uses the same source. For the Lua harness, run `luajit ../companion/check.lua "$(mktemp -d)"` from grimmory.koplugin with dkjson, LuaFileSystem and KOReader Base's ffi/sha2.lua on the module path.

Tested with mock authorization responses and local Docker. Physical Move, live OIDC, Traefik and iPhone sign-in still need verification.
