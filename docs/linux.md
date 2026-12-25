# Linux and Steam Deck setup

Extract the Linux x64 archive into a fresh user-owned directory outside Steam. Keep the bundle intact. On a desktop distribution with GTK 3, GStreamer plugins and UMU already installed, launch `./vnvault`.

## Prepare a Steam Deck

In Desktop Mode, open a terminal in the extracted directory. Use your normal account. The first command needs internet access on its first run.

```sh
./vnvault-deck --setup
./vnvault-deck --check
./vnvault-deck
```

Setup uses the Deck's local package index to find matching GStreamer VA-API and libav plugins, UMU and its Python dependencies. It downloads the selected packages over HTTPS, checks their SHA-256 digests and SteamOS signatures, and stages just the needed files inside this bundle. It leaves the system image, installed packages, shell profile and Steam files alone.

Both checks print the UMU version and decode a 1280×800 test frame through `avdec_h264` and `vah264dec`. Look for both decoder confirmations. These checks run offline once setup succeeds. A separate network connection may be needed for UMU to fetch a missing Steam Linux Runtime or Proton version when you first launch a game.

If package versions, signatures or playback checks fail, keep the existing bundle. Check the installed SteamOS update and retry in a fresh extraction. After a SteamOS update, rerun `--check` before playing. Avoid copying `.deck-runtime` between devices or operating system versions.

Launch the app from `vnvault-deck` so it can find the private tools. Check your library connection first. Add **only that launcher** as a non-Steam shortcut, with the extracted directory as the working directory. Leave Steam's compatibility override off for this native Linux launcher. Map the directional pad, confirm and back to arrows, Enter and Escape in Steam Input. For a standard gamepad profile, use [native navigation](../apps/vnvault/README.md#playing) and remove duplicate keyboard mappings. Test in Gaming Mode with the controller.

## Choose a streaming decoder

For WebSocket streams, start with hardware decoding. If a page takes time to appear after advancing dialogue, try **Use software decoding** in Settings and reconnect to the same scene. This setting changes how the Deck decodes the remote video. It does not change how the host runs the game.

On the tested SteamOS 3.9.10 Deck, the VA-API decoder (`vah264dec`) held a single H.264 test frame until it received another frame. The software decoder (`avdec_h264`) returned the first frame on its own. The setup checks end the input stream after the test frame, which lets both decoders finish.

In a live Selkies 2.3.1 test with a synthetic scene, each screen change produced several video frames. VA-API showed the initial image and all three changes, including the final image after transmission went idle. For a live comparison use the [Linux streaming probe](../tool/package-desktop.md#linux-streaming-probe) and leave the screen still after each page change. WebRTC chooses its own decoder.

## Choose a runner

Start with UMU and a GE-Proton version already available to your user. Select the Proton directory in settings. The default `GE-Proton` selector can download a runtime. To pin a version for consistent offline operation, choose its full path. See the [UMU launch options](https://github.com/Open-Wine-Components/umu-launcher#how-to-use) for runner behavior. Wine is a separate option. The local and hosted launchers build arguments from the same profile. Each game needs its own writable prefix. Keep a private title's files, prefix and saves on the mounted volume.

Use the same locale, game version, patches and save paths on every device. Run one game to completion of its initialization before configuring extra dependencies. Close the game before inspecting or changing its prefix. Back up the prefix first.

## Check Japanese text and video

The Linux bundle includes `prepare-prefix.sh`. Run it against an initialized, dedicated prefix using the canonical absolute path. The check reports available launchers, the Japanese UTF-8 locale and fontconfig coverage. Local prefixes live under the active profile's `prefixes/<library-id>` directory.

```sh
./prepare-prefix.sh /absolute/game-prefix --check
```

On SteamOS you can include the bundle's private UMU in that check with `PATH="$PWD/.deck-runtime/bin:$PATH" ./prepare-prefix.sh /absolute/game-prefix --check`. The assignment lasts for that command only.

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
