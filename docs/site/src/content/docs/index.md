---
title: VNVault
description: Run a library, manage saves and integrate a desktop client.
---

VNVault indexes unpacked visual novels and ships as one unified app across Windows, Linux, iOS/iPadOS, and Web. Native builds open local-first without requiring a server; connect optionally to sync builds and saves, play on a streaming host, or manage the server under **Settings → Server (Admin)** when signed in as an administrator.

A saved game and a running process have different lifetimes. Choose how you want to continue before moving to another device.

## Continue a game

- **Return to a live scene.** Reconnect to the original host while the game is still running. Powering down the host ends that session.
- **Switch devices after exiting.** Save in the game and let the client finish uploading. Follow [Save synchronization](/generated/saves/) to select an older revision or resolve a conflict.
- **Share a device.** Read [Private sessions and local play](/generated/privacy/) before storing anything sensitive. Test the mount and lock sequence with disposable data first.

## Integrate with the server

1. Use the [HTTP reference](/http/) for login (SSO device pairing, username and password, or scoped keys), health, byte-range downloads (`/api/v1/files/*`), and cached artwork (`/api/v1/artwork/*`). A browser session and a native API key use different authentication flows.
2. Follow the [download guide](/downloads/) to make [Serverpod calls](/generated/rpc/) with the [Dart client](/dart/). Match the client and server revision.
3. For a new provider, read the [extension guide](/generated/extensions/) and validate the repository against the [index schema](/index.schema.json).
4. Use the [administration API](/administration/) to review extensions and artwork, reconcile downloads or manage a hosted session.

The reference site is a separate static build. It can be served without connecting to a library or entering credentials.
