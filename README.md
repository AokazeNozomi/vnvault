<p align="center">
  <img src="./docs/images/hero-banner.jpg" alt="VNVault" width="800" />
</p>

<p align="center">
  <a href="https://github.com/AokazeNozomi/vnvault/actions/workflows/checks.yml"><img src="https://github.com/AokazeNozomi/vnvault/actions/workflows/checks.yml/badge.svg" alt="Workspace Checks" /></a>
  <a href="https://github.com/AokazeNozomi/vnvault/actions/workflows/desktop.yml"><img src="https://github.com/AokazeNozomi/vnvault/actions/workflows/desktop.yml/badge.svg" alt="Desktop Packages" /></a>
  <a href="https://github.com/AokazeNozomi/vnvault/actions/workflows/ios.yml"><img src="https://github.com/AokazeNozomi/vnvault/actions/workflows/ios.yml/badge.svg" alt="iOS Simulator" /></a>
  <a href="https://github.com/AokazeNozomi/vnvault/actions/workflows/docs.yml"><img src="https://github.com/AokazeNozomi/vnvault/actions/workflows/docs.yml/badge.svg" alt="Documentation" /></a>
  <a href="https://github.com/AokazeNozomi/vnvault/pkgs/container/vnvault"><img src="https://img.shields.io/badge/ghcr.io-vnvault-4f46e5?logo=docker&logoColor=white" alt="GHCR Image" /></a>
  <a href="./LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT License" /></a>
</p>

**VNVault** is an open source self-hosted visual novel library server and gamepad-first launcher. It works alongside **[VNDB](https://vndb.org)**, **[SteamGridDB](https://www.steamgriddb.com)**, and **[Selkies](https://github.com/selkies-project/selkies)** for metadata, artwork, and remote play.

## Current Features

- Index unpacked visual novel folders and nested episodes with verified game builds and patches.
- Enrich titles, characters, tags, releases, and cover art through sandboxed metadata extensions.
- Import owned store catalogs and stage verified downloads directly from the web console.
- Browse a Liquid Glass library interface built for Steam Deck controllers, desktop, and mobile.
- Install builds on demand, verify integrity, repair files, and roll back to earlier versions.
- Synchronize saves across devices with revision history and explicit conflict resolution.
- Resume running games from another device on a dedicated Linux streaming host.
- Separate standard and private libraries with encrypted local storage and quick lock controls.
- Use one unified VNVault app across Windows, Linux, iOS/iPadOS, and Web — local-first startup on native platforms, optional server connect, and built-in server administration settings when signed in as an administrator.

With more features on the way! Check out the [issue tracker](../../issues) to see what's been requested.

## Getting Started

Review [deploy/compose.yaml](./deploy/compose.yaml) and [deploy/.env.example](./deploy/.env.example), then follow the [deployment guide](./deploy/README.md) to start the server behind your HTTPS reverse proxy.

For the desktop and Steam Deck launcher, see the [launcher guide](./apps/vnvault/README.md) and [Linux setup](./docs/linux.md).

## Preview

<p align="center">
  <img src="./docs/images/preview.jpg" alt="VNVault library preview" />
</p>

## Documentation

Browse the [documentation site](./docs/site/README.md), [extension guide](./docs/extensions/README.md), [save synchronization](./docs/saves.md), [Linux setup](./docs/linux.md), and [privacy guide](./docs/privacy.md).

## Support

- Bug reports and feature requests can be submitted via [GitHub Issues](../../issues).

## Contributing

Contributions are welcome! To run checks locally:

```bash
flutter pub get --enforce-lockfile
dart analyze --fatal-infos
flutter test --no-pub
```

## License

VNVault is licensed under the [MIT License](./LICENSE).
