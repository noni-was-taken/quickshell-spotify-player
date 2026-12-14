# quickshell-spotify-player

A full-screen Spotify player for Hyprland and KDE Plasma 6 (Wayland), built with Quickshell. It shows the album on a spinning record, timed lyrics and your queue. The background is a slowly folding sheet of colour that swells with the bass, moves like fabric when you move the mouse, and takes its colours from the song's genre.

Search, playback and the queue use your Spotify account. The official Spotify app plays the audio, hidden on a special workspace. It starts when you first open the player and quits after 10 idle minutes.

## Requirements

- Spotify Premium
- Hyprland using its Lua config syntax (`hl.dsp...`), or KDE Plasma 6 on Wayland
- `quickshell`, `cava`, `python3`, `pactl`, and Qt 6 SVG support
- The Spotify desktop app: `spotify-launcher`, or any `spotify` command (snap, Flatpak alias, RPM)
- `qt6-shadertools`, only if you edit `assets/folds.frag` (rebuild with the command at the top of that file)

## Install

1. Clone this repo into your Quickshell config folder:

   ```sh
   git clone https://github.com/noni-was-taken/quickshell-spotify-player ~/.config/quickshell/music
   ```

2. Create an app at <https://developer.spotify.com/dashboard>. Add `http://127.0.0.1:8989/login` as the Redirect URI and tick **Web API**.

3. Save the app's Client ID (the Client Secret is not needed):

   ```sh
   mkdir -p ~/.config/music-app
   echo YOUR_CLIENT_ID > ~/.config/music-app/client_id
   ```

4. Log in, then open the link it prints:

   ```sh
   ~/.config/quickshell/music/spot login
   ```

5. Log in to the Spotify app once by running `spotify-launcher` (or `spotify`).

6. Add these to your Hyprland config:

   ```lua
   hl.exec_cmd("qs -c music -d")   -- in your autostart
   hl.bind("ALT + S", hl.dsp.exec_cmd("qs -c music ipc call music toggle"), { desc = "music player" })
   ```

   On KDE Plasma, add an autostart entry and a shortcut instead:

   ```sh
   printf '[Desktop Entry]\nType=Application\nName=Quickshell Music Player\nExec=qs -c music -d\n' \
     > ~/.config/autostart/quickshell-music.desktop
   printf '[Desktop Entry]\nType=Application\nName=Toggle Music Player\nExec=qs -c music ipc call music toggle\nNoDisplay=true\nX-KDE-GlobalAccel-CommandShortcut=true\n' \
     > ~/.local/share/applications/music-toggle.desktop
   ```

   Then bind "Toggle Music Player" to Alt+S in System Settings → Keyboard → Shortcuts → Add New → Application.

   KDE has no hidden workspace, so the player loads a short-lived KWin script that minimizes the Spotify window and keeps it out of the taskbar and Alt+Tab. The script unloads after a minute, so a Spotify you open yourself behaves normally. The overlay opens on the first screen.

## Keys

| Key | Action |
| --- | --- |
| Enter | Search |
| Up / Down, then Enter | Pick a result and play just that song, followed by a mix |
| Ctrl+Enter, or **From album** | Play the song inside its album |
| Shift+Enter, or the + button | Add a result to the queue |
| Space | Pause or play |
| Left / Right | Previous or next song |
| D, or the DJ button | Start Spotify's DJ |
| B | Next background |
| Shift+B | Browse all backgrounds |
| Escape | Close search or the browser, then close the player |

Closing the player keeps the music playing. While it is open, the screen won't lock or turn off from idling.

The mix after a single song is a few other songs by the same artist plus songs from your Liked Songs.

In **Up next**, click a song to play it now, or right-click to remove it. Spotify has no way for apps to remove a queued song, so a removed song is hidden and skipped when it comes up.

## Backgrounds

Press **B** for the next one, or **Shift+B** to browse them all.

In the browser:

| Key | Action |
| --- | --- |
| Arrows, then Enter | Pick and use a background |
| F, or the heart | Add to or remove from Favorites |
| C, or **In shuffle** | Take the category in or out of the shuffle |
| S, or **Shuffle on** | Turn the shuffle on or off |
| Escape | Close the browser |

With shuffle on, each open picks a different background from the chosen categories. With it off, the player opens with the last background you used. Your choices are saved in `~/.local/state/quickshell`.

**Color and light**, and **Space**, use the song's genre colours and react to the bass:

- **Silk**: folding sheets of colour that move like fabric under the mouse
- **Water**: halftone dots on a sheet of water. Moving the mouse sends ripples through the dots, and bass hits set off small quakes in random spots
- **Starfield**: white stars at three depths drifting through nebulae in the genre's colours
- **Lava lamp**: soft blobs that merge and split
- **Cosmic**: a glowing planet arc in the genre's colours, with stars, shooting stars and city lights on its dark side
- **Balance**: soft sweeps of grey light on black with one warm smear of colour, under heavy grain

**Pixel art** scenes move on their own:

- **Cloudy sky**: clouds drifting at three speeds
- **Twilight field**: a castle at dusk, a swaying tree and wandering lights
- **Forest**: trees in the wind, low fog and falling leaves
- **Night town**: lit windows, chimney smoke and twinkling stars
- **Ruins**: a campfire in an old archway, and something on the stairs behind it
- **Pixel beach**: a sunset with waves running up the sand, in the genre's colours

## Customize

Edit the top of `shell.qml`:

- `fontName`: the design uses Euclid Circular A, a commercial font that is not included. Without it, Qt uses a default font.
- `genres`: the colours for each genre.
- `lyricOffset`: shifts the lyrics if they run early or late.
- `beatAmount`: how strongly the background reacts to the bass.
- `fabricAmount`: how much the background reacts to the mouse. 0 turns it off.
- `quitAfterMinutes`: how long the hidden Spotify app stays open when idle.

## Data sources

- Lyrics: [LRCLIB](https://lrclib.net)
- Genres: [MusicBrainz](https://musicbrainz.org) artist tags, cached in `~/.cache/music-app`

Not affiliated with Spotify.
