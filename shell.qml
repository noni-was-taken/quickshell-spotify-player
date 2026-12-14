// Spotify player overlay. Resident and hidden; the keybind toggles it. Design: "Spotify Player Design" in Figma, no-glass variant.
//   qs -c music                         start (autostart.lua does this)
//   qs -c music ipc call music toggle   open/close (Alt+S)
//   qs -c music ipc call music search "text"   open with the search already filled in (testing)
// Keys: Enter search, Space pause, Left/Right prev/next, D Spotify DJ, B next background, Shift+B background browser (favorites, shuffle), Escape close. In search: Up/Down + Enter plays, Shift+Enter or + adds to the queue, Escape goes back.
// Closing keeps the music playing (the hidden official Spotify app plays it; it starts on first open, quits after 10 idle minutes).
// Spotify and LRCLIB calls go through ./spot. assets/ holds the pre-rendered mesh, grain, vignette and record.
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import Quickshell.Hyprland

ShellRoot {
    id: root
    readonly property string dir: Quickshell.env("HOME") + "/.config/quickshell/music"
    readonly property string spot: dir + "/spot"
    readonly property string fontName: "Euclid Circular A"
    readonly property int lyricOffset: 0   // ms; raise if lyrics lag the audio, lower if they run ahead

    property bool shown: false
    property bool searching: false
    property var results: []
    property string resultsFor: ""
    property int selected: 0
    property string error: ""
    readonly property bool loading: searching && input.text.trim() !== "" && resultsFor !== input.text && !error
    property var now: ({})          // {uri,name,artist,album,art,ms,playing,pos,volume}
    property var queue: []
    property var removed: []        // Spotify has no "remove from queue" call: these are hidden here and skipped when they come up
    readonly property var upNext: queue.filter(t => !removed.includes(t.uri)).slice(0, 3)
    property real position: 0
    property var lyrics: []
    property bool synced: false
    property string lyricsFor: ""
    property string lyricsNote: ""
    property var bars: []
    property int volume: now.volume === undefined ? 0 : now.volume

    readonly property bool playing: now.playing === true
    readonly property int activeLine: {
        if (!synced) return -1;
        let i = 0;
        while (i + 1 < lyrics.length && lyrics[i + 1].t <= position + lyricOffset) i++;
        return i;
    }

    // Same order as GENRE_RULES in ./spot: base, three streak colours
    readonly property var genres: [
        ["#100a1a", "#a8406f", "#d79a92", "#4c3580"],   // pop
        ["#0b0a18", "#8e2a1c", "#c27a24", "#3a2a6a"],   // hip-hop / rap
        ["#0f0814", "#7a2a58", "#b98742", "#351a50"],   // r&b / soul
        ["#0c0a0c", "#8c2228", "#a84f2a", "#2e2a30"],   // rock
        ["#06070a", "#4c1214", "#67747e", "#1a1e26"],   // metal
        ["#060a18", "#1f8fa0", "#7fa63a", "#3a2a96"],   // electronic / dance
        ["#070d18", "#234a86", "#a9853e", "#155560"],   // jazz / blues
        ["#0d1216", "#5f7f98", "#bfb48f", "#4a6660"]    // classical / ambient
    ]
    property int genre: 1
    property string genreFor: ""
    property color c0: genres[genre][0]
    property color c1: genres[genre][1]
    property color c2: genres[genre][2]
    property color c3: genres[genre][3]
    Behavior on c0 { ColorAnimation { duration: 1200 } }
    Behavior on c1 { ColorAnimation { duration: 1200 } }
    Behavior on c2 { ColorAnimation { duration: 1200 } }
    Behavior on c3 { ColorAnimation { duration: 1200 } }
    function alpha(c, a) { return Qt.rgba(c.r, c.g, c.b, a); }

    Component {
        id: job
        Process {
            id: p
            property var done: null
            running: true
            stdout: StdioCollector {
                onStreamFinished: {
                    let v = null;
                    try { v = JSON.parse(text); } catch (e) { /* killed or empty */ }
                    if (v && v.error) root.error = v.error;
                    else if (v && p.done) { root.error = ""; p.done(v); }
                    p.destroy();
                }
            }
        }
    }
    function run(args, done) { job.createObject(root, { command: [spot].concat(args), done: done || null }); }

    property var openScreen: Quickshell.screens[0]      // chosen once on open, so moving the mouse to another monitor doesn't drag it along
    function open() { if (prefs.shuffle) shuffleBackground();
        openScreen = Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name) ?? Quickshell.screens[0]; idleMinutes = 0; run(["ensure"]); refresh(); shown = true; }
    function refresh() {
        run(["status"], s => {
            now = s; position = s.pos || 0; lastTick = Date.now();
            if (s.uri && removed.includes(s.uri)) { removed = removed.filter(u => u !== s.uri); control(["next"]); return; }
            if (s.uri && s.uri !== lyricsFor) { loadLyrics(s); loadQueue(); }
            const artist = (s.artist || "").split(",")[0];
            if (s.uri && artist && artist !== genreFor) {
                genreFor = artist;
                run(["genre", artist], g => { if (g.artist === genreFor) genre = g.genre; });
            }
        });
    }
    function loadQueue() {
        run(["queue"], q => { queue = q.items; removed = removed.filter(u => q.items.some(t => t.uri === u)); });
    }
    function loadLyrics(s) {
        lyricsFor = s.uri; lyrics = []; synced = false; lyricsNote = "Finding lyrics…";
        run(["lyrics", s.uri, s.artist, s.name, s.album, String(Math.round(s.ms / 1000))], l => {
            if (l.uri !== lyricsFor) return;
            lyrics = l.synced ? l.lines.filter(x => x.l.trim() !== "") : l.lines;
            synced = l.synced;
            lyricsNote = l.lines.length ? "" : "No lyrics found for this song";
        });
    }
    function control(args) { run(args, () => settle.restart()); }
    function search(q) {
        if (!q.trim()) { results = []; resultsFor = ""; return; }
        run(["search", q], r => { if (r.q === input.text) { results = r.items; resultsFor = r.q; selected = 0; } });
    }
    function openSearch() { searching = true; input.text = ""; results = []; resultsFor = ""; input.forceActiveFocus(); }
    function closeSearch() { searching = false; keys.forceActiveFocus(); }
    function play(i, fromAlbum) {       // just the song, or the song inside its album (the album keeps playing after it)
        if (!results[i]) return;
        run([fromAlbum ? "play" : "song", results[i].uri], () => settle.restart());
        closeSearch();
    }
    function startDj() { run(["dj"], () => settle.restart()); settle.restart(); }
    property string addedNote: ""
    function addToQueue(i) {
        const song = results[i];
        if (!song) return;
        run(["add", song.uri], () => {
            addedNote = "Added to queue: " + song.name;
            noteTimer.restart();
            loadQueue();
        });
    }
    function seek(ms) { position = ms; lastTick = Date.now(); control(["seek", String(Math.round(ms))]); }
    function setVolume(v) { volume = v; control(["volume", String(v)]); }
    function clock(ms) {
        const s = Math.floor((ms || 0) / 1000);
        return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0");
    }

    IpcHandler {
        target: "music"
        function toggle(): void { root.shown ? root.shown = false : root.open() }
        function open(): void { root.open() }
        function close(): void { root.shown = false }
        function style(i: int): void { root.setStyle(i) }
        function browse(): void { root.open(); root.openBrowser(); }
        function search(q: string): void { root.open(); root.openSearch(); input.text = q }
    }

    // Balance keeps its grey light; the smear runs through the genre's colours, lightened
    readonly property var balanceColors: [Qt.lighter(c1, 1.7), Qt.lighter(c1, 1.7), Qt.lighter(c2, 1.5), Qt.lighter(c3, 1.9)]
    property real lastTick: 0
    Timer {     // smooth position between polls
        running: root.shown && root.playing
        interval: 100; repeat: true
        onTriggered: { const t = Date.now(); root.position += t - root.lastTick; root.lastTick = t; }
    }
    Timer { running: root.shown || root.removed.length > 0; interval: 3000; repeat: true; onTriggered: root.refresh() }
    Timer { id: settle; interval: 500; onTriggered: root.refresh() }   // Spotify's state lags a command slightly
    Timer { id: noteTimer; interval: 3000; onTriggered: root.addedNote = "" }
    Timer { id: debounce; interval: 280; onTriggered: root.search(input.text) }

    // The Spotify app only runs on demand: quit it after this long closed + not playing.
    readonly property int quitAfterMinutes: 10
    property int idleMinutes: 0
    Timer {
        running: !root.shown
        interval: 60000; repeat: true
        onTriggered: root.run(["idle"], r => {
            if (!r.running || r.playing) { root.idleMinutes = 0; return; }
            if (++root.idleMinutes >= root.quitAfterMinutes) { root.idleMinutes = 0; root.run(["quit"]); }
        })
    }

    // Bass drives the background. Rises fairly quickly, falls slowly, so it swells instead of snapping on every kick.
    readonly property real beatAmount: 1    // raise for a stronger reaction, lower for calmer
    property real flow: 0
    property real energy: 0
    // Fabric: the folds near the pointer get dragged a little as it moves, then settle back. Not a follow effect.
    // Background looks, all driven by the same folds, colours, bass and mouse. B cycles them.
    readonly property var bgStyles: ["Silk", "Water", "Starfield", "Lava lamp", "Pixel beach", "Cosmic", "Balance", "Cloudy sky", "Night town", "Forest", "Ruins", "Twilight field"]
    // pixel-art backgrounds (bgStyle 7 and up), 480x270 art in assets/pixel: a still, a 32-frame strip of what moves,
    // and cloud layers drifting at the given speeds (art pixels a second)
    readonly property var pixelScenes: [
        { art: "sky", anim: false, clouds: [1, 1.8, 3] },
        { art: "town", anim: true, clouds: [1, 1.6] },
        { art: "forest", anim: true, clouds: [1.2, 0.8] },
        { art: "ruins", anim: true, clouds: [] },
        { art: "field", anim: true, clouds: [0.6, 0.9, 1.4] }
    ]
    readonly property var scene: pixelScenes[bgStyle - 7] || null
    readonly property string pixelPath: "file://" + dir + "/assets/pixel/"
    // Cosmic on the Spotify player follows the genre: its rim colours come from the genre palette
    readonly property var cosmicSpotify: [Qt.lighter(c1, 1.6), Qt.lighter(c2, 1.4), Qt.lighter(c3, 1.6), Qt.lighter(c1, 1.1)]
    property int bgStyle: 0
    property real seconds: 0
    property string styleNote: ""
    // the browser (Shift+B): every background by category. A new background needs a name here and a picture in assets/thumbs.
    readonly property var bgGroups: [
        { title: "Favorites", names: favorites },
        { title: "Color and light", names: ["Silk", "Water", "Lava lamp", "Balance"] },
        { title: "Space", names: ["Starfield", "Cosmic"] },
        { title: "Pixel art", names: ["Cloudy sky", "Twilight field", "Forest", "Night town", "Ruins", "Pixel beach"] }
    ]
    readonly property var favorites: Array.from(prefs.favorites).filter(n => bgStyles.includes(n))
    // Kept between restarts: favorites, whether opening shuffles, which categories it picks from, and the last background
    FileView {
        path: Quickshell.statePath("backgrounds.json")
        blockLoading: true; printErrors: false       // no file yet on the first run
        onLoaded: if (root.bgStyles.includes(prefs.last)) root.bgStyle = root.bgStyles.indexOf(prefs.last)
        onAdapterUpdated: writeAdapter()
        JsonAdapter {
            id: prefs
            property list<string> favorites: []
            property bool shuffle: true
            property list<string> shuffleFrom: ["Color and light", "Space", "Pixel art"]
            property string last: ""
        }
    }
    onBgStyleChanged: prefs.last = bgStyles[bgStyle]
    readonly property var shuffleGroups: bgGroups.filter(g => prefs.shuffleFrom.includes(g.title) && g.names.length)
    function shuffleBackground() {      // a random one from the chosen categories, not the one already showing; no category chosen = all of them
        const pool = shuffleGroups.length ? shuffleGroups.reduce((all, g) => all.concat(g.names), []) : bgStyles;
        const others = [...new Set(pool)].filter(n => n !== bgStyles[bgStyle]);
        if (others.length) bgStyle = bgStyles.indexOf(others[Math.floor(Math.random() * others.length)]);
    }
    function toggleFavorite(name) {
        const at = browseCards[browseAt];
        prefs.favorites = favorites.includes(name) ? favorites.filter(n => n !== name) : favorites.concat(name);
        const same = browseCards.findIndex(c => c.group === at.group && c.name === at.name);     // rows shift: stay on the same card
        browseAt = same >= 0 ? same : Math.min(browseAt, browseCards.length - 1);
    }
    function toggleCategory(title) {
        const on = prefs.shuffleFrom.includes(title);
        prefs.shuffleFrom = on ? Array.from(prefs.shuffleFrom).filter(t => t !== title) : Array.from(prefs.shuffleFrom).concat(title);
    }
    // every card with its place on the 6-wide grid, worked out the same way the browser's Flow wraps the categories
    readonly property var browseCards: {
        const cards = [];
        let row = 0, col = 0, tall = 0, y = 0;      // top and bottom: the part to scroll into view, heading included on a category's first line
        for (const g of bgGroups) {
            const wide = g.title === "Favorites" ? 6 : Math.min(6, g.names.length);
            if (col + wide > 6) { row += tall; y += 66 + tall * 206; col = 0; tall = 0; }
            g.names.forEach((name, i) => {
                const line = Math.floor(i / 6);
                cards.push({ group: g.title, name: name, row: row + line, col: col + i % 6, top: y + (line ? 46 + line * 206 : 0), bottom: y + 46 + (line + 1) * 206 });
            });
            tall = Math.max(tall, 1, Math.ceil(g.names.length / 6)); col += wide;
        }
        return cards;
    }
    property bool browsing: false
    property int browseAt: 0            // position in browseCards
    function openBrowser() { browseAt = Math.max(0, browseCards.findIndex(c => c.name === bgStyles[bgStyle])); browsing = true; browserKeys.mouseAt = null; browserKeys.forceActiveFocus(); browserKeys.reveal(); }
    function closeBrowser() { browsing = false; keys.forceActiveFocus(); }
    function pickBackground(name) { setStyle(bgStyles.indexOf(name)); closeBrowser(); }
    function nextStyle() { setStyle((bgStyle + 1) % bgStyles.length); }
    function setStyle(i) { bgStyle = i; styleNote = "Background: " + bgStyles[i]; styleTimer.restart(); }
    Timer { id: styleTimer; interval: 1500; onTriggered: root.styleNote = "" }
    readonly property real fabricAmount: 0.28  // raise for a stronger pull, 0 turns it off
    property vector2d pointer: Qt.vector2d(99, 99)      // far off-screen until the mouse is over the player
    property vector2d lag: Qt.vector2d(99, 99)
    property vector4d bassDrop: Qt.vector4d(0, 0, 0, 0)   // the jolt handed to the next simulation step
    property var pendingDrops: []
    property real quakeReadyAt: 0
    property var quakeBag: []
    function nextDrop() {      // called once per simulation step, so no jolt is missed between steps
        const i = pendingDrops.findIndex(d => d.at <= seconds);
        if (i < 0) { bassDrop = Qt.vector4d(0, 0, 0, 0); return; }
        const d = pendingDrops.splice(i, 1)[0];
        bassDrop = Qt.vector4d(d.x, d.y, 0.45, 0);
    }
    property real lastEnergy: 0
    property real slowEnergy: 0
    property real ripplePush: 0        // mouse speed, turned into a push on the water
    property vector2d lastPointer: Qt.vector2d(99, 99)
    property vector2d slowPointer: Qt.vector2d(99, 99)     // follows the mouse over a couple of seconds
    FrameAnimation {
        running: root.shown
        onTriggered: {
            const dt = Math.min(0.05, frameTime);
            const bass = root.playing && root.bars.length ? ((root.bars[0] || 0) + (root.bars[1] || 0) + (root.bars[2] || 0)) / 300 : 0;
            const target = Math.min(1, bass * root.beatAmount);
            root.energy += (target - root.energy) * (1 - Math.exp(-dt * (target > root.energy ? 5 : 1.6)));
            root.flow += dt * (0.24 + 0.3 * root.energy);
            root.seconds += dt;
            const moved = root.pointer.x > 90 || root.lastPointer.x > 90 ? 0 : Math.hypot(root.pointer.x - root.lastPointer.x, root.pointer.y - root.lastPointer.y);
            root.ripplePush = Math.min(moved * 2.0, 0.5);
            root.lastPointer = root.pointer;
            const a = win.width / win.height;
            // On a bass hit, a small "quake": 3 to 5 jolts close together in a random area, a moment apart
            root.slowEnergy += (root.energy - root.slowEnergy) * (1 - Math.exp(-dt * 1.5));
            // a hit = the bass jumping above its recent level (comparing frame to frame missed hits at 144 Hz)
            if (root.bgStyle === 1 && root.energy - root.slowEnergy > 0.08 && root.seconds > root.quakeReadyAt) {
                if (root.quakeBag.length === 0)       // deal the screen out in a 4x3 grid, shuffled, so quakes spread evenly
                    root.quakeBag = [...Array(12).keys()].sort(() => Math.random() - 0.5);
                const cell = root.quakeBag.pop();
                const cx = ((cell % 4 + Math.random()) / 4 - 0.5) * 1.8 * a, cy = ((Math.floor(cell / 4) + Math.random()) / 3 - 0.5) * 1.8;
                const n = 3 + Math.floor(Math.random() * 2);
                for (let i = 0; i < n; i++)
                    root.pendingDrops.push({ x: cx + (Math.random() - 0.5) * 0.45, y: cy + (Math.random() - 0.5) * 0.45, at: root.seconds + i * 0.07 });
                root.quakeReadyAt = root.seconds + 0.55;
            }
            root.lastEnergy = root.energy;
            const k = 1 - Math.exp(-dt * 3);         // how fast the fabric catches up with the pointer
            const ks = 1 - Math.exp(-dt * 0.8);
            root.slowPointer = Qt.vector2d(root.slowPointer.x + (root.pointer.x - root.slowPointer.x) * ks, root.slowPointer.y + (root.pointer.y - root.slowPointer.y) * ks);
            root.lag = Qt.vector2d(root.lag.x + (root.pointer.x - root.lag.x) * k, root.lag.y + (root.pointer.y - root.lag.y) * k);
        }
    }

    Process {
        running: root.shown && root.playing
        command: ["cava", "-p", root.dir + "/cava.conf"]
        stdout: SplitParser { onRead: data => root.bars = data.split(";").filter(v => v !== "").map(Number) }
        onRunningChanged: if (!running) root.bars = []
    }

    component Label: Text {
        font.family: root.fontName
        font.weight: Font.Medium
        color: "white"
        renderType: Text.NativeRendering
        style: root.scene ? Text.Outline : Text.Normal      // pixel clouds are near white and drift behind the text
        styleColor: "#90101828"
    }

    component SheetLabel: Label { style: Text.Normal }      // on the solid sheets, where no outline is needed

    component Pill: Rectangle {     // a switch: filled when on
        id: pill
        property bool on: false
        property string text: ""
        signal clicked()
        width: pillText.implicitWidth + 28; height: 32; radius: 16
        color: on ? "white" : "transparent"
        border.width: 1; border.color: on ? "white" : Qt.rgba(1, 1, 1, pillMouse.containsMouse ? 0.8 : 0.35)
        SheetLabel { id: pillText; anchors.centerIn: parent; text: pill.text; font.pixelSize: 14; color: pill.on ? "#08070c" : "white" }
        MouseArea { id: pillMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: pill.clicked() }
    }

    component IconButton: Item {
        id: btn
        required property string icon
        property int size: 24
        signal clicked()
        width: 40; height: 40
        Image { anchors.centerIn: parent; width: btn.size; height: btn.size; sourceSize: Qt.size(48, 48); source: "file://" + root.dir + "/assets/" + btn.icon + ".svg" }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { btn.clicked(); keys.forceActiveFocus(); } }
    }

    component Rail: Item {
        id: rail
        property real fraction: 0
        signal picked(real f)
        height: 20
        Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width; height: 3; color: Qt.rgba(1, 1, 1, 0.26) }
        Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width * Math.max(0, Math.min(1, rail.fraction)); height: 3; color: "white" }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: m => rail.picked(m.x / width) }
    }

    component SongRow: Item {
        id: sr
        required property var song
        property bool selected: false
        signal clicked()
        signal added()
        signal album()
        height: 72
        Rectangle { anchors.fill: parent; radius: 8; visible: sr.selected; color: Qt.tint("#08070c", root.alpha(root.c1, 0.7)) }
        ClippingRectangle {
            id: thumb
            x: 10; anchors.verticalCenter: parent.verticalCenter
            width: 52; height: 52; radius: 10; color: "#222"
            Image { anchors.fill: parent; source: sr.song.thumb || ""; asynchronous: true; fillMode: Image.PreserveAspectCrop }
        }
        Column {
            anchors { left: thumb.right; leftMargin: 14; right: parent.right; rightMargin: 170; verticalCenter: parent.verticalCenter }
            Label { width: parent.width; text: sr.song.name; font.pixelSize: 18; elide: Text.ElideRight }
            Label { width: parent.width; text: sr.song.artist + "  \u00B7  " + sr.song.album; font.pixelSize: 14; opacity: 0.72; elide: Text.ElideRight }
        }
        MouseArea { anchors.fill: parent; onClicked: sr.clicked() }
        Rectangle {     // play it inside its album
            anchors { right: parent.right; rightMargin: 60; verticalCenter: parent.verticalCenter }
            width: 100; height: 32; radius: 16; color: "transparent"
            border.width: 1; border.color: Qt.rgba(1, 1, 1, albumMouse.containsMouse ? 0.8 : 0.35)
            Label { anchors.centerIn: parent; text: "From album"; font.pixelSize: 13; opacity: albumMouse.containsMouse ? 1 : 0.75 }
            MouseArea { id: albumMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: sr.album() }
        }
        Item {      // add to queue
            anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
            width: 44; height: 44
            Label { anchors.centerIn: parent; text: "+"; font.pixelSize: 30; opacity: 0.85 }
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: sr.added() }
        }
    }

    PanelWindow {
        id: win
        visible: root.shown
        screen: root.openScreen
        anchors { top: true; bottom: true; left: true; right: true }
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: root.shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
        WlrLayershell.namespace: "music"
        color: root.c0
        onVisibleChanged: if (visible) { root.searching = false; root.browsing = false; keys.forceActiveFocus(); }

        IdleInhibitor { window: win; enabled: root.shown }     // no screen-off, lock or sleep from idling while the player is open

        // ---- background: silk folds that swell with the bass, then the filmed-monitor texture ----
        // Water: a small ripple simulation that feeds back into itself every frame.
        // Only exists while the player is open on that background: moving it between monitors crashes Qt.
        Loader {
            id: rippleLoader
            active: root.shown && root.bgStyle === 1
            sourceComponent: Item {
                property alias texture: ripples
                ShaderEffectSource {
                    id: ripples
                    sourceItem: rippleSim
                    recursive: true
                    live: false                         // stepped by the timer below, so ripple speed doesn't depend on the monitor's refresh rate
                    format: ShaderEffectSource.RGBA16F
                    textureSize: Qt.size(320, 180)
                    visible: false
                }
                Timer { interval: 16; running: true; repeat: true; onTriggered: { root.nextDrop(); ripples.scheduleUpdate(); } }   // about 60 simulation steps a second
                ShaderEffect {
                    id: rippleSim
                    x: -400; width: 320; height: 180     // parked off-screen: only the capture above reads it
                    fragmentShader: "file://" + root.dir + "/assets/ripples.frag.qsb"
                    property var src: ripples
                    property vector2d texel: Qt.vector2d(1 / 320, 1 / 180)
                    property real aspect: win.width / win.height
                    property vector2d mouse: root.pointer
                    property real push: root.ripplePush
                    property real tick: root.seconds
                    property vector4d drop: root.bassDrop
                }
            }
        }
        Rectangle { id: blank; width: 1; height: 1; color: "black"; visible: false; layer.enabled: true }   // stand-in texture when there is no simulation
        ShaderEffect {
            visible: !root.scene
            anchors.fill: parent
            fragmentShader: "file://" + root.dir + "/assets/folds.frag.qsb"
            property var water: rippleLoader.item ? rippleLoader.item.texture : blank
            property real flow: root.flow
            property real energy: root.energy
            property real aspect: win.width / win.height
            property vector2d mouse: root.pointer
            property real style: root.bgStyle
            property real clock: root.seconds
            property vector2d slowMouse: root.slowPointer
            property vector2d drag: {
                const dx = (root.pointer.x - root.lag.x) * root.fabricAmount, dy = (root.pointer.y - root.lag.y) * root.fabricAmount;
                const len = Math.hypot(dx, dy), cap = 0.11;
                return len > cap ? Qt.vector2d(dx * cap / len, dy * cap / len) : Qt.vector2d(dx, dy);
            }
            HoverHandler {
                onPointChanged: {
                    const a = win.width / win.height;
                    root.pointer = Qt.vector2d((point.position.x / win.width - 0.5) * a * 2, (point.position.y / win.height - 0.5) * 2);
                    if (root.slowPointer.x > 90) { root.slowPointer = root.pointer; root.lag = root.pointer; }   // first move after entering: start from here, don't glide in from off-screen
                }
                onHoveredChanged: {        // entering isn't a drag; leaving parks the pointer off-screen so nothing reacts to it
                    if (hovered) { root.lag = root.pointer; root.slowPointer = root.pointer; }
                    else root.pointer = root.lag = root.slowPointer = Qt.vector2d(99, 99);
                }
            }
            property color c0: root.bgStyle === 5 ? root.cosmicSpotify[0] : root.bgStyle === 6 ? root.balanceColors[0] : root.c0
            property color c1: root.bgStyle === 5 ? root.cosmicSpotify[1] : root.bgStyle === 6 ? root.balanceColors[1] : root.c1
            property color c2: root.bgStyle === 5 ? root.cosmicSpotify[2] : root.bgStyle === 6 ? root.balanceColors[2] : root.c2
            property color c3: root.bgStyle === 5 ? root.cosmicSpotify[3] : root.bgStyle === 6 ? root.balanceColors[3] : root.c3
            layer.enabled: true                     // drawn small and stretched: the look is soft, and it keeps the GPU cost low
            layer.textureSize: root.bgStyle >= 6 ? Qt.size(1920, 1080) : Qt.size(960, 540)   // full size where the backgrounds have thin lines
            layer.smooth: true
        }
        Item {      // pixel-art backgrounds: whole art pixels, scaled up to cover the screen
            id: pixels
            visible: root.scene !== null
            width: 480; height: 270; anchors.centerIn: parent; clip: true
            scale: Math.max(win.width / 480, win.height / 270)
            Image { source: root.scene ? root.pixelPath + root.scene.art + ".png" : ""; smooth: false }
            Item {  // the ruins' watcher: blinks, vanishes for a few seconds, comes back a step closer, then starts over at the top
                id: watcher
                readonly property bool on: root.shown && root.scene !== null && root.scene.art === "ruins"
                property int stage: 0
                property bool here: true
                property bool open: true
                readonly property string path: root.pixelPath + "watcher" + stage
                visible: on && here
                onOnChanged: { stage = 0; here = true; open = true; creep.interval = 14000; }
                Image { source: watcher.path + ".png"; smooth: false }
                Image { source: watcher.path + "-eyes.png"; smooth: false; visible: watcher.open }
                Timer { interval: 4000; running: watcher.visible; repeat: true
                    onTriggered: { watcher.open = !watcher.open; if (watcher.open) interval = 2000 + Math.random() * 5000; else interval = 150; } }
                Timer { id: creep; interval: 14000; running: watcher.on; repeat: true
                    onTriggered: {
                        if (!watcher.here) watcher.stage = (watcher.stage + 1) % 4;
                        watcher.here = !watcher.here;
                        interval = watcher.here ? 12000 + Math.random() * 12000 : 3000 + Math.random() * 3000;
                    } }
            }
            Image { source: root.scene && root.scene.anim ? root.pixelPath + root.scene.art + "-anim.png" : ""; smooth: false; y: -270 * (Math.floor(root.seconds * 10) % 32) }
            Repeater {
                model: root.scene ? root.scene.clouds.map((v, i) => ({ src: root.pixelPath + root.scene.art + "-cloud" + i + ".png", speed: v })) : []
                Image {
                    required property var modelData
                    source: modelData.src; smooth: false
                    width: 960; height: 270; fillMode: Image.TileHorizontally
                    x: Math.round(((root.seconds * modelData.speed) % 480) * pixels.scale) / pixels.scale - 480
                }
            }
        }
        Image { visible: root.bgStyle < 6; anchors.fill: parent; source: "file://" + root.dir + "/assets/mesh.png"; fillMode: Image.Tile; smooth: false; horizontalAlignment: Image.AlignLeft; verticalAlignment: Image.AlignTop }
        Image {     // film grain, jumped to a random spot 4 times a second so it shifts gently
            id: grain
            visible: root.bgStyle < 6      // Balance uses its own grain; pixel art stays clean
            x: -220; y: -220; width: parent.width + 220; height: parent.height + 220
            source: "file://" + root.dir + "/assets/grain.png"; fillMode: Image.Tile; opacity: 0.3
            horizontalAlignment: Image.AlignLeft; verticalAlignment: Image.AlignTop
            Timer {
                running: root.shown; interval: 250; repeat: true
                onTriggered: { grain.x = -Math.floor(Math.random() * 220); grain.y = -Math.floor(Math.random() * 220); }
            }
        }
        ShaderEffect {      // Balance's own slow, smooth grain, at full resolution
            anchors.fill: parent
            visible: root.bgStyle === 6      // Balance has heavy grain
            fragmentShader: "file://" + root.dir + "/assets/ytfilter.frag.qsb"
            property real clock: root.seconds
            property vector2d size: Qt.vector2d(width, height)
            property real grain: 0.14
            property real rate: 2      // Balance: slow and smooth
            property real lines: 0
            property real edge: 0
        }
        Image { visible: !root.scene; anchors.fill: parent; source: "file://" + root.dir + "/assets/vignette.png" }

        // ---- everything else is laid out at 1920x1080 and scaled to the screen ----
        Item {
            width: 1920; height: 1080
            anchors.centerIn: parent
            scale: Math.min(win.width / 1920, win.height / 1080)

            Item { id: keys; focus: true
                Keys.onReturnPressed: root.openSearch()
                Keys.onEnterPressed: root.openSearch()
                Keys.onEscapePressed: root.shown = false
                Keys.onSpacePressed: root.control(["toggle"])
                Keys.onLeftPressed: root.control(["prev"])
                Keys.onRightPressed: root.control(["next"])
                Keys.onPressed: e => { if (e.key === Qt.Key_D) root.startDj(); else if (e.key === Qt.Key_B) (e.modifiers & Qt.ShiftModifier) ? root.openBrowser() : root.nextStyle(); }
            }

            // left column: title, record, queue
            Column {
                x: 110; width: 440
                y: root.upNext.length > 0 ? 136 : 262        // no queue (DJ mode): centre the title and record vertically
                Behavior on y { NumberAnimation { duration: 400; easing.type: Easing.OutCubic } }
                Label { width: parent.width; horizontalAlignment: Text.AlignHCenter; text: root.now.name || "Nothing playing"; font.pixelSize: 44; font.weight: Font.DemiBold; elide: Text.ElideRight }
                Label { width: parent.width; topPadding: 6; horizontalAlignment: Text.AlignHCenter; text: root.now.artist || "Press Enter to search"; font.pixelSize: 22; opacity: 0.75; elide: Text.ElideRight }
                Item { width: 1; height: 36 }
                Item {
                    width: 400; height: 400
                    anchors.horizontalCenter: parent.horizontalCenter
                Item {
                    id: disc
                    anchors.fill: parent
                    RotationAnimator on rotation { from: 0; to: 360; duration: 8000; loops: Animation.Infinite; running: root.shown; paused: root.shown && !root.playing }
                    Image { anchors.fill: parent; source: "file://" + root.dir + "/assets/disc.png"; sourceSize: Qt.size(800, 800); smooth: true; mipmap: true }
                    ClippingRectangle {
                        anchors.centerIn: parent
                        width: 206; height: 206; radius: 103; color: "#141216"
                        Image { anchors.fill: parent; source: root.now.art || ""; sourceSize: Qt.size(412, 412); asynchronous: true; fillMode: Image.PreserveAspectCrop }
                    }
                    Rectangle { anchors.centerIn: parent; width: 12; height: 12; radius: 6; color: "#0b0a0c"; border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.35) }
                }
                    Image { anchors.fill: parent; source: "file://" + root.dir + "/assets/disc-light.png"; sourceSize: Qt.size(800, 800); smooth: true; mipmap: true }  // light stays put while the disc spins
                    // the record's own filter: a genre tint plus grid and grain, held still over the spinning disc
                    Rectangle { anchors.fill: parent; radius: 200; color: root.alpha(root.c1, 0.06) }
                    Image { anchors.fill: parent; source: "file://" + root.dir + "/assets/disc-filter.png"; sourceSize: Qt.size(800, 800); smooth: true; mipmap: true }
                }
                Item { width: 1; height: 34 }
                Label { visible: root.upNext.length > 0; text: "Up next"; font.pixelSize: 16; font.weight: Font.DemiBold; opacity: 0.75; bottomPadding: 6 }
                Repeater {
                    model: root.upNext
                    Item {
                        id: q
                        required property var modelData
                        width: 440; height: 60
                        ClippingRectangle {
                            id: qt
                            anchors.verticalCenter: parent.verticalCenter
                            width: 52; height: 52; radius: 10; color: "#222"
                            Image { anchors.fill: parent; source: q.modelData.thumb || ""; asynchronous: true; fillMode: Image.PreserveAspectCrop }
                        }
                        Column {
                            anchors { left: qt.right; leftMargin: 14; right: parent.right; verticalCenter: parent.verticalCenter }
                            Label { width: parent.width; text: q.modelData.name; font.pixelSize: 18; elide: Text.ElideRight }
                            Label { width: parent.width; text: q.modelData.artist; font.pixelSize: 14; opacity: 0.72; elide: Text.ElideRight }
                        }
                        MouseArea {     // left click plays it now, right click removes it
                            anchors.fill: parent
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            cursorShape: Qt.PointingHandCursor
                            onClicked: m => {
                                if (m.button === Qt.RightButton) root.removed = root.removed.concat(q.modelData.uri);
                                else root.control(["skip", String(root.queue.findIndex(t => t.uri === q.modelData.uri) + 1)]);
                            }
                        }
                    }
                }
            }

            // lyrics: one tall column that slides, so the centre line is always the focused one
            Item {
                x: 860; y: 200; width: 760; height: 680
                clip: true
                property real scrolled: 0       // plain (untimed) lyrics scroll with the wheel
                WheelHandler {
                    enabled: !root.synced
                    onWheel: e => parent.scrolled = Math.max(0, Math.min(Math.max(0, lyricColumn.height - 680), parent.scrolled - e.angleDelta.y))
                }
                Column {
                    id: lyricColumn
                    width: parent.width
                    readonly property Item focusLine: root.synced && lineRepeater.count > root.activeLine ? lineRepeater.itemAt(root.activeLine) : null
                    y: focusLine ? 340 - focusLine.y - focusLine.height / 2 : -parent.scrolled
                    Behavior on y { enabled: root.synced; NumberAnimation { duration: 700; easing.type: Easing.OutCubic } }
                    Repeater {
                        id: lineRepeater
                        model: root.lyrics
                        Item {
                            id: line
                            required property var modelData
                            required property int index
                            readonly property int distance: Math.abs(index - root.activeLine)
                            width: lyricColumn.width
                            height: words.height + 30
                            Label {
                                id: words
                                anchors.centerIn: parent
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                wrapMode: Text.Wrap
                                text: line.modelData.l || "♪"
                                font.pixelSize: root.synced ? 56 : 34
                                font.weight: Font.DemiBold
                                lineHeight: 71; lineHeightMode: Text.FixedHeight
                                opacity: !root.synced || line.distance === 0 ? 1 : line.distance === 1 ? 0.62 : 0
                                scale: !root.synced || line.distance === 0 ? 1 : 0.83
                                Behavior on opacity { NumberAnimation { duration: 500 } }
                                Behavior on scale { NumberAnimation { duration: 700; easing.type: Easing.OutCubic } }
                                layer.enabled: root.synced && line.distance === 1
                                layer.effect: MultiEffect { blurEnabled: true; blur: 0.5; blurMax: 16 }
                            }
                            MouseArea { anchors.fill: parent; enabled: root.synced; onClicked: root.seek(line.modelData.t) }
                        }
                    }
                }
                Label { anchors.centerIn: parent; visible: root.lyrics.length === 0; text: root.lyricsNote; font.pixelSize: 22; opacity: 0.7 }
            }

            Label { anchors { top: parent.top; topMargin: 40; horizontalCenter: parent.horizontalCenter }
                text: root.styleNote; font.pixelSize: 18; opacity: root.styleNote ? 0.85 : 0
                Behavior on opacity { NumberAnimation { duration: 250 } } }

            // flat media controls
            Row {
                anchors { bottom: parent.bottom; bottomMargin: 38; horizontalCenter: parent.horizontalCenter }
                spacing: 20
                IconButton { anchors.verticalCenter: parent.verticalCenter; icon: "back"; onClicked: root.control(["prev"]) }
                IconButton { anchors.verticalCenter: parent.verticalCenter; icon: root.playing ? "pause" : "play"; onClicked: root.control(["toggle"]) }
                IconButton { anchors.verticalCenter: parent.verticalCenter; icon: "next"; onClicked: root.control(["next"]) }
                Item {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 40; height: 40
                    Label { anchors.centerIn: parent; text: "DJ"; font.pixelSize: 16; font.weight: Font.DemiBold }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { root.startDj(); keys.forceActiveFocus(); } }
                }
                Label { anchors.verticalCenter: parent.verticalCenter; text: root.clock(root.position); font.pixelSize: 14; opacity: 0.72; font.features: ({ "tnum": 1 }) }
                Rail { anchors.verticalCenter: parent.verticalCenter; width: 300; fraction: root.now.ms ? root.position / root.now.ms : 0; onPicked: f => { if (root.now.ms) root.seek(f * root.now.ms); } }
                Label { anchors.verticalCenter: parent.verticalCenter; text: root.clock(root.now.ms); font.pixelSize: 14; opacity: 0.72; font.features: ({ "tnum": 1 }) }
                Image { anchors.verticalCenter: parent.verticalCenter; width: 24; height: 24; sourceSize: Qt.size(48, 48); source: "file://" + root.dir + "/assets/volume.svg" }
                Rail { anchors.verticalCenter: parent.verticalCenter; width: 90; fraction: root.volume / 100; onPicked: f => root.setVolume(Math.round(f * 100)) }
            }
            Label { anchors { bottom: parent.bottom; bottomMargin: 12; horizontalCenter: parent.horizontalCenter }
                visible: root.error !== ""; text: root.error; font.pixelSize: 14; color: "#ffb4a8" }

            // background browser: one card per background, 6 across, grouped by category
            Rectangle {
                id: browser
                anchors.fill: parent
                color: "#08070c"
                opacity: root.browsing ? 1 : 0
                visible: opacity > 0
                Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                MouseArea { anchors.fill: parent; onClicked: root.closeBrowser() }
                Item {
                    id: browserKeys
                    readonly property var card: root.browseCards[root.browseAt] || null
                    property var mouseAt: null
                    function moved(item, m) {       // true once the mouse really moves; cards appearing or scrolling under a resting mouse don't count
                        const p = item.mapToItem(browser, m.x, m.y), was = mouseAt;
                        mouseAt = p;
                        return was !== null && Math.abs(p.x - was.x) + Math.abs(p.y - was.y) > 1;
                    }
                    function step(d) { const i = root.browseAt + d; if (i >= 0 && i < root.browseCards.length) { root.browseAt = i; reveal(); } }
                    function line(d) {        // the nearest card in the next row that has any
                        const row = card.row + d, near = root.browseCards.map((c, i) => ({ i: i, row: c.row, off: Math.abs(c.col - card.col) })).filter(c => c.row === row).sort((a, b) => a.off - b.off);
                        if (near.length) { root.browseAt = near[0].i; reveal(); }
                    }
                    function reveal() {       // scroll just enough to show the selected row
                        if (!card) return;
                        shelf.contentY = Math.max(card.bottom - shelf.height, Math.min(card.top - 6, shelf.contentY), 0);
                    }
                    Keys.onLeftPressed: step(-1)
                    Keys.onRightPressed: step(1)
                    Keys.onUpPressed: line(-1)
                    Keys.onDownPressed: line(1)
                    Keys.onReturnPressed: root.pickBackground(card.name)
                    Keys.onEnterPressed: root.pickBackground(card.name)
                    Keys.onSpacePressed: root.pickBackground(card.name)
                    Keys.onEscapePressed: root.closeBrowser()
                    Keys.onPressed: e => {
                        if (e.key === Qt.Key_B) root.closeBrowser();
                        else if (e.key === Qt.Key_F) { root.toggleFavorite(card.name); reveal(); }
                        else if (e.key === Qt.Key_S) prefs.shuffle = !prefs.shuffle;
                        else if (e.key === Qt.Key_C && prefs.shuffle) root.toggleCategory(card.group);
                    }
                }
                Item {
                    x: 112; y: 56; width: 1696; height: 60
                    SheetLabel { anchors.verticalCenter: parent.verticalCenter; text: "Backgrounds"; font.pixelSize: 44; font.weight: Font.DemiBold }
                    Row {
                        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                        spacing: 18
                        SheetLabel { anchors.verticalCenter: parent.verticalCenter; font.pixelSize: 16; opacity: 0.75
                            text: !prefs.shuffle ? "Always opens with " + root.bgStyles[root.bgStyle]
                                : "Each open picks from " + (root.shuffleGroups.length ? root.shuffleGroups.map(g => g.title).join(", ") : "all backgrounds") }
                        Pill { anchors.verticalCenter: parent.verticalCenter; height: 40; radius: 20; on: prefs.shuffle; text: prefs.shuffle ? "Shuffle on" : "Shuffle off"; onClicked: prefs.shuffle = !prefs.shuffle }
                    }
                }
                Flickable {
                    id: shelf
                    x: 100; y: 148; width: 1720; height: 846; clip: true      // a little wider than the cards, so the white frame isn't cut
                    contentHeight: groups.height; boundsBehavior: Flickable.StopAtBounds
                    Behavior on contentY { enabled: !shelf.moving; NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                    Flow {
                        id: groups
                        x: 12; width: 1696; spacing: 20
                        Repeater {
                            model: root.bgGroups.length         // a count, so a new favorite doesn't rebuild every card
                            Item {
                                id: group
                                required property int index
                                readonly property string title: root.bgGroups[index].title
                                readonly property var names: root.bgGroups[index].names
                                readonly property bool isFavorites: index === 0
                                readonly property int lines: Math.max(1, Math.ceil(names.length / 6))
                                width: (isFavorites ? 6 : Math.min(6, names.length)) * 286 - 20; height: 46 + lines * 206
                                SheetLabel { y: 4; text: group.title; font.pixelSize: 22; opacity: 0.8 }
                                Pill { anchors.right: parent.right; visible: prefs.shuffle && group.names.length > 0
                                    on: prefs.shuffleFrom.includes(group.title); text: on ? "In shuffle" : "Not in shuffle"; onClicked: root.toggleCategory(group.title) }
                                Rectangle {     // holds the row open, so the first favorite doesn't push the cards out from under the mouse
                                    visible: group.names.length === 0
                                    y: 46; width: parent.width; height: 150; radius: 10; color: "transparent"; border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.14)
                                    SheetLabel { anchors.centerIn: parent; text: "No favorites yet. Click the heart on a background, or press F."; font.pixelSize: 18; opacity: 0.7 }
                                }
                                Flow {
                                    y: 46; width: parent.width; spacing: 20
                                    Repeater {
                                        model: group.names
                                        Item {
                                            id: card
                                            required property string modelData
                                            readonly property bool selected: browserKeys.card !== null && browserKeys.card.group === group.title && browserKeys.card.name === modelData
                                            readonly property bool favorite: root.favorites.includes(modelData)
                                            function select() { root.browseAt = root.browseCards.findIndex(c => c.group === group.title && c.name === modelData); }
                                            width: 266; height: 186
                                            Rectangle { visible: card.selected; x: -5; y: -5; width: 276; height: 160; radius: 14; color: "transparent"; border.width: 2; border.color: "white" }
                                            ClippingRectangle {
                                                width: 266; height: 150; radius: 10; color: "#222"
                                                Image { anchors.fill: parent; asynchronous: true; fillMode: Image.PreserveAspectCrop
                                                    source: "file://" + root.dir + "/assets/thumbs/" + card.modelData.toLowerCase().replace(/ /g, "-") + ".jpg" }
                                            }
                                            Rectangle { width: 266; height: 150; radius: 10; color: "transparent"; border.width: 1; border.color: Qt.rgba(1, 1, 1, 0.14) }     // dark previews keep an edge
                                            SheetLabel { y: 160; text: card.modelData; font.pixelSize: 18 }
                                            SheetLabel { y: 162; anchors.right: parent.right; visible: root.bgStyles[root.bgStyle] === card.modelData; text: "In use"; font.pixelSize: 15; opacity: 0.75 }
                                            MouseArea { anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                                onPositionChanged: m => { if (browserKeys.moved(this, m)) card.select(); }
                                                onClicked: root.pickBackground(card.modelData) }
                                            Rectangle {     // the heart: always there on favorites, on the rest only while selected
                                                anchors { right: parent.right; top: parent.top; margins: 8 }
                                                width: 40; height: 40; radius: 20; color: heartMouse.containsMouse ? "#d008070c" : "#9008070c"
                                                visible: card.favorite || card.selected
                                                Image { anchors.centerIn: parent; width: 20; height: 20; sourceSize: Qt.size(40, 40); source: "file://" + root.dir + "/assets/" + (card.favorite ? "heart-full" : "heart") + ".svg" }
                                                MouseArea { id: heartMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                                    onPositionChanged: m => { if (browserKeys.moved(this, m)) card.select(); }
                                                    onClicked: { card.select(); root.toggleFavorite(card.modelData); } }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                SheetLabel { x: 112; y: 1022; text: "Arrows  move     Enter  use it     F  favorite     C  category in shuffle     S  shuffle on or off     Esc  close"; font.pixelSize: 14; opacity: 0.6 }
            }

            // search: solid screen, no blur
            Rectangle {
                id: sheet
                anchors.fill: parent
                color: "#08070c"
                opacity: root.searching ? 1 : 0
                visible: opacity > 0
                Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                MouseArea { anchors.fill: parent; onClicked: input.forceActiveFocus() }
                Column {
                    x: 580; y: 300; width: 760; spacing: 20
                    Item {
                        width: parent.width; height: 86
                        TextInput {
                            id: input
                            anchors { left: parent.left; right: parent.right; top: parent.top }
                            color: "white"; selectionColor: root.c1
                            font.family: root.fontName; font.pixelSize: 56; font.weight: Font.Medium
                            clip: true
                            onTextChanged: debounce.restart()
                            Keys.onUpPressed: root.selected = Math.max(0, root.selected - 1)
                            Keys.onDownPressed: root.selected = Math.min(root.results.length - 1, root.selected + 1)
                            Keys.onReturnPressed: e => (e.modifiers & Qt.ShiftModifier) ? root.addToQueue(root.selected) : root.play(root.selected, e.modifiers & Qt.ControlModifier)
                            Keys.onEnterPressed: e => (e.modifiers & Qt.ShiftModifier) ? root.addToQueue(root.selected) : root.play(root.selected, e.modifiers & Qt.ControlModifier)
                            Keys.onEscapePressed: root.closeSearch()
                            Label { anchors.fill: parent; visible: !input.text; text: "Search Spotify"; font: input.font; opacity: 0.45 }
                        }
                        Label { anchors { right: parent.right; bottom: parent.bottom; bottomMargin: 10 } text: root.error || root.addedNote || (root.loading ? "Searching…" : ""); font.pixelSize: 16; opacity: 0.8 }
                        Rectangle { id: underline; anchors.bottom: parent.bottom; width: parent.width; height: 2; color: input.activeFocus ? "white" : Qt.rgba(1, 1, 1, 0.3)
                            opacity: root.loading ? 0.25 : 1; Behavior on opacity { NumberAnimation { duration: 200 } } }
                        Item {      // while searching: a glow in the song's colour runs along the underline, like a needle tracking a groove
                            anchors.bottom: parent.bottom; anchors.bottomMargin: -1; width: parent.width; height: 4; clip: true
                            opacity: root.loading ? 1 : 0; visible: opacity > 0
                            Behavior on opacity { NumberAnimation { duration: 200 } }
                            Rectangle {
                                id: sweep
                                width: 260; height: 4; radius: 2
                                gradient: Gradient { orientation: Gradient.Horizontal
                                    GradientStop { position: 0; color: "transparent" }
                                    GradientStop { position: 0.5; color: Qt.tint(Qt.lighter(root.c1, 1.8), "#80ffffff") }
                                    GradientStop { position: 1; color: "transparent" } }
                                NumberAnimation on x { from: -260; to: 760; duration: 1000; loops: Animation.Infinite; easing.type: Easing.InOutSine; running: root.loading }
                            }
                        }
                    }
                    ListView {
                        width: parent.width; height: 600
                        opacity: root.loading && root.results.length ? 0.4 : 1      // old results dim while new ones load
                        Behavior on opacity { NumberAnimation { duration: 200 } }
                        clip: true; spacing: 2
                        model: root.results
                        currentIndex: root.selected
                        delegate: SongRow {
                            required property var modelData
                            required property int index
                            width: ListView.view.width
                            song: modelData
                            selected: index === root.selected
                            onClicked: { root.selected = index; root.play(index); }
                            onAdded: root.addToQueue(index)
                            onAlbum: { root.selected = index; root.play(index, true); }
                        }
                        Label { visible: root.results.length === 0 && root.resultsFor !== "" && root.resultsFor === input.text; text: "No songs match that search."; font.pixelSize: 18; opacity: 0.7 }
                    }
                    Label { visible: root.results.length > 0; text: "Enter  just the song     Ctrl+Enter  from its album     Shift+Enter  add to queue"; font.pixelSize: 14; opacity: 0.5 }
                }
            }
        }
    }
}
