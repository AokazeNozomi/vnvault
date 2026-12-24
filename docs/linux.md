# Linux and Steam Deck setup

Add the launcher as a single non-Steam shortcut. Keep the extracted bundle intact. Start in Desktop Mode and verify the executable can reach the server before testing Gaming Mode. Map the directional pad, confirm and back to arrows, Enter and Escape in Steam Input. Leave any existing Steam game directories and manifests alone.

## Choose a runner

Start with UMU and a GE-Proton version already available to your user. Select the Proton directory in settings. The default `GE-Proton` selector can download a runtime. To pin a version for consistent offline operation, choose its full path. See the [UMU launch options](https://github.com/Open-Wine-Components/umu-launcher#how-to-use) for runner behavior. Wine is a separate option. The local and hosted launchers build arguments from the same profile. Each game needs its own writable prefix. Keep a private title's files, prefix and saves on the mounted volume.

Use the same locale, game version, patches and save paths on every device. Run one game to completion of its initialization before configuring extra dependencies. Close the game before inspecting or changing its prefix. Back up the prefix first.

## Check Japanese text and video

The Linux bundle includes `prepare-prefix.sh`. Run it against an initialized, dedicated prefix using the canonical absolute path. The check reports available launchers, the Japanese UTF-8 locale and fontconfig coverage. Local prefixes live under the active profile's `prefixes/<library-id>` directory.

```sh
./prepare-prefix.sh /absolute/game-prefix --check
```

For missing Japanese text, enable the game's Japanese locale setting and check that the runner sees the locale. Install a suitable font that you have permission to use. The helper accepts a local font file and refuses to overwrite an existing font.

```sh
./prepare-prefix.sh /absolute/game-prefix --font /absolute/fonts/Japanese.ttf
```

For missing movies, first test the game under the chosen runner. A working GStreamer stream only tests the remote player's decoder. The game itself can need different codecs. For a dedicated Wine prefix, select a specific Winetricks verb only after checking the title's requirements. The helper accepts `quartz`, `lavfilters` and `wmp9`. Winetricks can download components and show license prompts. Use the matching Proton tooling for Proton prefixes.

```sh
./prepare-prefix.sh /absolute/game-prefix --wine-verb quartz
```

Test one change at a time. Try disabling DXVK for titles with missing text layers. Keep Gamescope optional, especially inside Gaming Mode. The [Visual Novel Wiki setup guide](https://www.vnwiki.xyz/steam-deck/setup-guide) covers fonts and prefixes. The [community guide](https://www.reddit.com/r/visualnovels/comments/1qrj8of/the_ultimate_guide_for_running_visual_novels_on/) covers title-specific video and drawing problems for Flatpak launchers. A Flatpak's locale and filesystem permissions can differ from a native launch.

## Verify a title

Check the opening movie, voice playback, text, controller focus, load and save, and exit. For hosted play also test suspend, reconnect, input ownership and exit after an interrupted network connection. A stopped launcher process alone cannot prove that every child process has stopped. Use a disposable profile before trusting any game with private data.
