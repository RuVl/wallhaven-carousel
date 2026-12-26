import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Qt.labs.folderlistmodel
import qs.Common
import qs.Services
import qs.DCommon.Widgets
import qs.Modules.Plugins

// Wallhaven Carousel: a carousel of the wallpaper folder, with favorites,
// Trash, color and tag filters, Wallhaven downloads and a shuffle among
// favorites only. DMS still owns the wallpaper (SessionData); this only
// picks which one.
PluginComponent {
    id: root

    property var popoutService: null

    readonly property string userAgent: "wallhavenCarousel/1.2"
    readonly property string apiKey: String(pluginData?.apiKey ?? "").trim()

    // ── Folder ────────────────────────────────────────────────────────────
    // One folder: the plugin's own setting, else DMS's cycling folder, else
    // the folder of the current wallpaper.
    function stripFile(p) {
        return String(p ?? "").replace(/^file:\/\//, "");
    }

    function expandHome(p) {
        return p.replace(/^~(?=\/|$)/, Quickshell.env("HOME") || "~");
    }

    readonly property string folder: {
        const own = expandHome(stripFile(pluginData?.folder).trim());
        if (own)
            return own.replace(/\/+$/, "");
        const cycling = stripFile(SessionData.wallpaperCyclingFolderPath).trim();
        if (cycling)
            return cycling.replace(/\/+$/, "");
        const current = stripFile(SessionData.wallpaperPath);
        if (current && !current.startsWith("#") && current.lastIndexOf("/") > 0)
            return current.substring(0, current.lastIndexOf("/"));
        return stripFile(Paths.pictures);
    }

    readonly property string currentName: baseName(SessionData.wallpaperPath)

    // The file name of a wallpaper, empty for a plain color.
    function baseName(path) {
        const p = stripFile(path);
        return p.startsWith("#") ? "" : p.substring(p.lastIndexOf("/") + 1);
    }

    // The name of the wallpaper one monitor shows.
    function nameOn(screenName) {
        if (!SessionData.perMonitorWallpaper || !screenName)
            return currentName;
        return baseName(SessionData.getMonitorWallpaper(screenName));
    }

    // FolderListModel decodes its folder twice, so that a folder name with
    // #, ? or % has to be encoded twice.
    function modelUrl(path) {
        return "file://" + path.split("/").map(p => encodeURIComponent(encodeURIComponent(p))).join("/");
    }

    // ── Files in the folder ───────────────────────────────────────────────
    property var names: []
    property var nameSet: ({})

    FolderListModel {
        id: folderModel
        nameFilters: ["*.jpg", "*.jpeg", "*.png", "*.webp", "*.gif", "*.bmp", "*.jxl", "*.avif", "*.heif"]
        caseSensitive: false
        showDirs: false
        sortField: FolderListModel.Name
        onCountChanged: scanTimer.restart()
        onStatusChanged: scanTimer.restart()
    }

    // FolderListModel lists the shell's own working directory when it is given
    // a folder that doesn't exist, and doesn't notice when it appears.
    property bool folderFound: false
    property string _listed: ""
    onFolderChanged: {
        folderFound = false;
        checkFolder();
    }

    function checkFolder() {
        const path = folder;
        Proc.runCommand("", ["test", "-d", path], (out, code) => {
            if (path !== root.folder)
                return;
            // Proc gave up waiting: a slow disk, not a missing folder
            if (code === 124)
                return;
            const found = code === 0;
            // An empty list can also be a folder that went away and came back,
            // which the model no longer watches
            if (found && (_listed !== path || folderModel.count === 0)) {
                folderModel.folder = "";
                folderModel.folder = modelUrl(path);
            }
            _listed = found ? path : "";
            folderFound = found;
            scanTimer.restart();
        }, 0, 5000, root);
    }

    Timer {
        id: scanTimer
        interval: 60
        onTriggered: root.scan()
    }

    function scan() {
        const out = [];
        const set = {};
        for (let i = 0; folderFound && i < folderModel.count; i++) {
            const n = folderModel.get(i, "fileName");
            out.push(n);
            set[n] = true;
        }
        if (out.join("\n") === names.join("\n"))
            return;
        names = out;
        nameSet = set;
        analyzeTimer.restart();
        tagTimer.restart();
    }

    // ── Favorites ─────────────────────────────────────────────────────────
    // Stored by file name in plugin_settings.json: there is only one folder.
    property var favorites: []
    readonly property var favoriteSet: {
        const s = {};
        for (const n of favorites)
            s[n] = true;
        return s;
    }
    readonly property int favoriteCount: {
        let c = 0;
        for (const n of names)
            if (favoriteSet[n])
                c++;
        return c;
    }

    function loadFavorites() {
        const v = pluginData?.favorites;
        const arr = v ? Array.from(v) : [];
        if (JSON.stringify(arr) !== JSON.stringify(favorites))
            favorites = arr;
    }

    onPluginDataChanged: {
        loadFavorites();
        loadTags();
    }

    function saveFavorites(arr) {
        favorites = arr;
        pluginService?.savePluginData(pluginId, "favorites", arr);
    }

    function setFavorite(name, on) {
        const has = !!favoriteSet[name];
        if (on === has)
            return;
        saveFavorites(on ? favorites.concat([name]) : favorites.filter(n => n !== name));
    }

    function toggleFavorite(name) {
        setFavorite(name, !favoriteSet[name]);
    }

    // ── Colors and tags (for the filters) ─────────────────────────────────
    // Colors come from the image itself (colors.py, cached in ~/.local/state);
    // tags come from Wallhaven, only for what was downloaded from there.
    property var colors: ({})
    property bool analyzing: false
    property bool analyzeAgain: false
    readonly property string colorCache: stripFile(Paths.state) + "/wallhavenCarousel/colors.json"

    Timer {
        id: analyzeTimer
        interval: 2000
        onTriggered: root.analyzeColors()
    }

    function analyzeColors() {
        const dir = pluginService ? pluginService.getPluginPath(pluginId) : "";
        if (!dir || names.length === 0)
            return;
        if (analyzing) {
            analyzeAgain = true;
            return;
        }
        analyzing = true;
        analyzeAgain = false;
        Proc.runCommand("wallhavenCarousel.colors", ["nice", "-n", "10", "python3", dir + "/colors.py", folder, colorCache], (out, code) => {
            root.analyzing = false;
            if (code === 0) {
                try {
                    root.colors = JSON.parse(out);
                } catch (e) {
                    console.warn("wallhavenCarousel: colors.py returned something that is not JSON");
                }
            }
            if (root.analyzeAgain)
                analyzeTimer.restart();
        }, 0, 600000, root);
    }

    property var tags: ({})
    // Saving rewrites the whole settings file on the shell's main thread, so
    // tags fetched one after another are saved together.
    property bool tagsUnsaved: false

    Timer {
        id: tagSave
        interval: 30000
        onTriggered: root.saveTags()
    }

    function saveTags() {
        if (!tagsUnsaved)
            return;
        tagsUnsaved = false;
        saveData("tags", tags);
    }

    function loadTags() {
        if (tagsUnsaved)
            return;
        const v = pluginData?.tags;
        const t = v ? JSON.parse(JSON.stringify(v)) : {};
        if (JSON.stringify(t) !== JSON.stringify(tags))
            tags = t;
    }

    function setTags(name, list) {
        const t = Object.assign({}, tags);
        if (list === null)
            delete t[name];
        else
            t[name] = list;
        tags = t;
        tagsUnsaved = true;
        tagSave.start();
    }

    property var tagQueue: []
    property bool tagBusy: false
    property var tagsRefused: ({}) // name -> true, not asked again this session

    Timer {
        id: tagTimer
        interval: 3000
        onTriggered: root.queueTags()
    }

    Timer {
        id: tagNext
        onTriggered: root.nextTag()
    }

    // `dms dl` with its errors on stdout, the only stream Proc hands back,
    // so "HTTP 429" tells a rate limit from a dropped connection. With an API
    // key, it goes along as X-API-Key (Sketchy/NSFW results and details).
    function fetch(url) {
        if (apiKey)
            return ["sh", "-c", 'exec dms dl --connect-timeout 10 --timeout 30 --user-agent "$1" -H "X-API-Key: $3" "$2" 2>&1', "sh", userAgent, url, apiKey];
        return ["sh", "-c", 'exec dms dl --connect-timeout 10 --timeout 30 --user-agent "$1" "$2" 2>&1', "sh", userAgent, url];
    }

    // The name wallhaven-<id>.<ext> says where it came from; fetch the
    // missing tags.
    function queueTags() {
        const q = [];
        for (const n of names) {
            const m = /^wallhaven-([a-z0-9]+)\./i.exec(n);
            if (m && tags[n] === undefined && !tagsRefused[n])
                q.push({
                    name: n,
                    wid: m[1]
                });
        }
        tagQueue = q;
        // Unless it is waiting its turn already
        if (!tagNext.running)
            nextTag();
    }

    function nextTag() {
        if (tagBusy || tagQueue.length === 0)
            return;
        // Searching has the first claim on Wallhaven's 45 requests a minute
        if (overlayVisible && mode === "discover") {
            waitForTag(60000);
            return;
        }
        tagBusy = true;
        const it = tagQueue[0];
        tagQueue = tagQueue.slice(1);
        Proc.runCommand("wallhavenCarousel.tags", fetch("https://wallhaven.cc/api/v1/w/" + it.wid), (out, code) => {
            root.tagBusy = false;
            const http = /HTTP (\d+)/.exec(String(out));
            if (code === 0) {
                try {
                    root.setTags(it.name, JSON.parse(out).data.tags.map(t => t.name).slice(0, 12));
                } catch (e) {}
            } else if (http && http[1] === "404") {
                // Deleted on Wallhaven: don't ask again
                root.setTags(it.name, []);
            } else if (!http || http[1] === "429") {
                // Offline or over the limit: the same one again, later
                root.tagQueue = [it].concat(root.tagQueue);
                root.waitForTag(http ? 60000 : 300000);
                return;
            } else {
                // Such as 401, for NSFW without an API key
                root.tagsRefused[it.name] = true;
            }
            root.waitForTag(1500);
        }, 0, 40000, root);
    }

    function waitForTag(ms) {
        tagNext.interval = ms;
        tagNext.restart();
    }

    // ── Apply, delete ─────────────────────────────────────────────────────
    // Counts choices of a wallpaper, so that a finished download is applied
    // only if nothing else was chosen in the meantime.
    property int _pick: 0
    // The last choice that was shown, and the newest finished download that
    // had to give way to a later choice: it is used if that one fails.
    property int _shownPick: 0
    property var _waiting: null

    // The user chose this one.
    function apply(name, screenName) {
        _shownPick = ++_pick;
        show(name, screenName);
    }

    // The latest choice could not be downloaded: back to the one before.
    function dropPick() {
        const pending = Object.values(downloading).filter(r => r.pick > _shownPick);
        const finished = _waiting && _waiting.pick > _shownPick ? _waiting : null;
        const newest = Math.max(0, ...pending.map(r => r.pick));
        if (finished && finished.pick > newest)
            apply(finished.name);
        else if (newest > 0)
            _pick = newest;
    }

    function show(name, screenName) {
        const path = folder + "/" + name;
        if (SessionData.perMonitorWallpaper) {
            if (screenName) {
                SessionData.setMonitorWallpaper(screenName, path);
            } else {
                for (const s of Quickshell.screens)
                    SessionData.setMonitorWallpaper(s.name, path);
            }
        } else {
            SessionData.setWallpaper(path);
        }
        restartDmsCycle();
    }

    property int _seq: 0

    // Puts `replacement` wherever `name` is the wallpaper in use.
    function replaceInUse(name, replacement) {
        if (!SessionData.perMonitorWallpaper) {
            if (name === currentName)
                show(replacement);
            return;
        }
        for (const s of Quickshell.screens)
            if (nameOn(s.name) === name)
                show(replacement, s.name);
    }

    // Goes to the Trash, never deleted for good. If it was the wallpaper in
    // use, `replacement` takes its place first.
    function deleteWallpaper(name, replacement) {
        if (replacement)
            replaceInUse(name, replacement);
        Proc.runCommand("wallhavenCarousel.trash." + (++_seq), ["sh", "-c", 'exec dms trash put "$1" 2>&1', "sh", folder + "/" + name], (out, code) => {
            if (code !== 0) {
                ToastService?.showError(I18n.trFor("wallhavenCarousel", "Couldn't move it to the Trash"), String(out));
                return;
            }
            setFavorite(name, false);
            if (tags[name] !== undefined)
                setTags(name, null);
            scanTimer.restart();
            ToastService?.showInfo(I18n.trFor("wallhavenCarousel", "Moved to the Trash: %1").arg(name));
        }, 0, 15000, root);
    }

    // ── Countdown of DMS's own wallpaper cycling ──────────────────────────
    // The DMS server keeps the schedule; this only reads its deadline
    // (wallpaper.getState). Picking a wallpaper by hand restarts the
    // interval: the server only resets the deadline when the schedule
    // changes, so cycling is turned off and back on with the same config.
    property real nextCycleAt: 0
    property real nowMs: Date.now()

    readonly property bool dmsCycleShown: SessionData.wallpaperCyclingEnabled && !SessionData.perMonitorWallpaper && nextCycleAt > 0
    readonly property string cycleCountdown: {
        if (!dmsCycleShown)
            return "";
        const seconds = Math.max(0, Math.ceil((nextCycleAt - nowMs) / 1000));
        const hours = Math.floor(seconds / 3600);
        const tail = String(Math.floor(seconds / 60) % 60).padStart(2, "0") + ":" + String(seconds % 60).padStart(2, "0");
        return I18n.trFor("wallhavenCarousel", "next change in %1").arg((hours ? hours + ":" : "") + tail);
    }

    function setNextCycle(iso) {
        nowMs = Date.now();
        nextCycleAt = iso ? Date.parse(iso) : 0;
    }

    function refreshDmsCycle() {
        if (!DMSService.capabilities.includes("wallpaper"))
            return;
        DMSService.sendRequest("wallpaper.getState", null, response => setNextCycle(response.result?.nextRotation));
    }

    function restartDmsCycle() {
        if (!SessionData.wallpaperCyclingEnabled || !DMSService.capabilities.includes("wallpaper"))
            return;
        const off = WallpaperCyclingService.buildServerConfig();
        off.global.enabled = false;
        DMSService.sendRequest("wallpaper.setConfig", {
            "config": off
        }, () => {
            WallpaperCyclingService.pushConfigToServer();
            refreshDmsCycle();
        });
    }

    Connections {
        target: DMSService
        function onWallpaperCycleUpdate(data) {
            root.setNextCycle(data?.nextRotation);
        }
    }

    Connections {
        target: SessionData
        function onWallpaperCyclingEnabledChanged() {
            root.refreshDmsCycle();
        }
        function onWallpaperCyclingIntervalChanged() {
            root.refreshDmsCycle();
        }
    }

    Timer {
        interval: 1000
        running: root.overlayVisible && root.dmsCycleShown
        repeat: true
        onTriggered: root.nowMs = Date.now()
    }

    onOverlayVisibleChanged: {
        if (overlayVisible)
            refreshDmsCycle();
    }

    // ── Shuffle among favorites only ──────────────────────────────────────
    // DMS's timer cycles through every file in the folder. While this one is
    // on, DMS's is off (and comes back as it was when this is turned off).
    readonly property bool favoritesRandom: !!pluginData?.favoritesRandom
    readonly property bool wideSelected: pluginData?.wideSelected ?? true
    readonly property bool roundedCorners: pluginData?.roundedCorners ?? true
    readonly property int favoritesIntervalMin: parseInt(pluginData?.favoritesInterval) || 60
    property bool _changingCycling: false

    function saveData(key, value) {
        pluginService?.savePluginData(pluginId, key, value);
    }

    function setDmsCycling(on) {
        _changingCycling = true;
        SessionData.setWallpaperCyclingEnabled(on);
        _changingCycling = false;
    }

    // Another favorite than the one in use, or an empty string.
    function randomFavorite() {
        const pool = favorites.filter(n => nameSet[n] && n !== currentName);
        return pool.length === 0 ? "" : pool[Math.floor(Math.random() * pool.length)];
    }

    function pickRandomFavorite() {
        const name = randomFavorite();
        if (name)
            apply(name);
        return name !== "";
    }

    function setFavoritesRandom(on) {
        if (on === favoritesRandom)
            return;
        if (on) {
            if (favoriteCount === 0) {
                ToastService?.showInfo(I18n.trFor("wallhavenCarousel", "Mark a few favorites first (F key)"));
                return;
            }
            if (SessionData.wallpaperCyclingEnabled) {
                saveData("restoreCycling", true);
                setDmsCycling(false);
            }
            saveData("favoritesRandom", true);
            pickRandomFavorite();
            ToastService?.showInfo(I18n.trFor("wallhavenCarousel", "Favorites shuffle on"));
        } else {
            saveData("favoritesRandom", false);
            if (pluginData?.restoreCycling) {
                saveData("restoreCycling", false);
                setDmsCycling(true);
            }
            ToastService?.showInfo(I18n.trFor("wallhavenCarousel", "Favorites shuffle off"));
        }
    }

    // If DMS's cycling is turned on from elsewhere, it wins: this turns off.
    Connections {
        target: SessionData
        function onWallpaperCyclingEnabledChanged() {
            if (root._changingCycling || !root.favoritesRandom || !SessionData.wallpaperCyclingEnabled)
                return;
            root.saveData("restoreCycling", false);
            root.saveData("favoritesRandom", false);
        }
    }

    // Measured by the clock: a timer of the whole interval would start over
    // after every lock.
    property real shuffledAt: Date.now()
    onFavoritesRandomChanged: shuffledAt = Date.now()

    function shuffleIfDue(now) {
        // The clock was set back
        if (now < shuffledAt)
            shuffledAt = now;
        if (now - shuffledAt < favoritesIntervalMin * 60000)
            return;
        shuffledAt = now;
        // Not `apply`: the user may be waiting for a download to be applied
        const name = randomFavorite();
        if (name)
            show(name);
    }

    Timer {
        interval: 20000
        running: root.favoritesRandom && !SessionService.locked
        repeat: true
        onTriggered: root.shuffleIfDue(Date.now())
    }

    // ── Wallhaven downloads ───────────────────────────────────────────────
    // Originals fetched for the full-size preview, kept 30 minutes (see
    // DiscoverView.fetchFull); a download reuses them instead of fetching again.
    readonly property string previewDir: stripFile(Paths.cache) + "/wallhavenCarousel/preview"
    readonly property string previewScript: pluginService ? pluginService.getPluginPath(pluginId) + "/preview-cache.sh" : ""
    readonly property string downloadScript: pluginService ? pluginService.getPluginPath(pluginId) + "/download.sh" : ""

    // wid -> { pick, favorite }: what to do with the file once it is here.
    // `pick` is the choice it belongs to (see _pick), 0 to only download.
    property var downloading: ({})

    signal downloaded(string name)

    // item: { wid, full, fileName }
    function download(item, thenApply, thenFavorite) {
        const name = item.fileName;
        const request = downloading[item.wid] || {
            pick: 0,
            favorite: false
        };
        if (thenApply)
            request.pick = ++_pick;
        if (thenFavorite)
            request.favorite = true;
        const finish = () => {
            if (request.favorite)
                setFavorite(name, true);
            if (request.pick > 0 && request.pick === _pick)
                apply(name);
            else if (request.pick > Math.max(_shownPick, _waiting ? _waiting.pick : 0))
                _waiting = {
                    pick: request.pick,
                    name: name
                };
            downloaded(name);
        };
        if (nameSet[name]) {
            finish();
            return;
        }
        // Already on its way: it now also does what was asked for here
        if (downloading[item.wid])
            return;
        downloading = Object.assign({}, downloading, {
            [item.wid]: request
        });
        const dest = folder + "/" + name;
        // Its time limit ends before the one of Proc, which would kill it.
        Proc.runCommand("wallhavenCarousel.download." + item.wid, ["sh", downloadScript, dest, item.full, userAgent, "570", previewDir + "/" + name], (out, code) => {
            const d = Object.assign({}, root.downloading);
            delete d[item.wid];
            root.downloading = d;
            if (code !== 0) {
                if (request.pick > 0 && request.pick === _pick)
                    dropPick();
                ToastService?.showError(I18n.trFor("wallhavenCarousel", "Download failed"), item.full);
                return;
            }
            // Also finds a folder that the download has just created
            checkFolder();
            finish();
        }, 0, 600000, root);
    }

    // ── Overlay ───────────────────────────────────────────────────────────
    property string mode: "library"
    readonly property bool overlayVisible: overlay.visible

    function open(m) {
        mode = m || "library";
        const s = CompositorService.getFocusedScreen();
        if (s)
            overlay.screen = s;
        checkFolder();
        library.reset();
        overlay.visible = true;
        Qt.callLater(focusMode);
    }

    function close() {
        // Or the full-size picture stays decoded, and keeps being refreshed
        discover.previewing = false;
        overlay.visible = false;
    }

    function toggle() {
        if (overlay.visible)
            close();
        else
            open("library");
    }

    function showLibrary() {
        mode = "library";
        Qt.callLater(focusMode);
    }

    function showDiscover() {
        mode = "discover";
        discover.enter();
        Qt.callLater(focusMode);
    }

    function focusMode() {
        if (mode === "discover")
            discover.focusGrid();
        else
            library.focusList();
    }

    IpcHandler {
        target: "wallhavenCarousel"

        function toggle(): string {
            root.toggle();
            return overlay.visible ? "opened" : "closed";
        }
        function open(): string {
            if (!overlay.visible)
                root.open("library");
            return "opened";
        }
        function discover(): string {
            if (!overlay.visible)
                root.open("discover");
            root.showDiscover();
            return "opened";
        }
        function close(): string {
            root.close();
            return "closed";
        }
        // Marks or unmarks the wallpaper in use.
        function favorite(): string {
            const name = root.nameOn(CompositorService.getFocusedScreen()?.name);
            if (!name || !root.nameSet[name])
                return "no-current";
            root.toggleFavorite(name);
            return root.favoriteSet[name] ? "favorited" : "unfavorited";
        }
        // Switches now to a random favorite.
        function random(): string {
            return root.pickRandomFavorite() ? "changed" : "no-favorites";
        }
        // on, off or toggle.
        function favoritesRandom(mode: string): string {
            const on = mode === "toggle" ? !root.favoritesRandom : mode === "on";
            root.setFavoritesRandom(on);
            return root.favoritesRandom ? "on" : "off";
        }
    }

    PanelWindow {
        id: overlay
        visible: false
        color: "transparent"

        WlrLayershell.namespace: "dms:plugins:wallhavenCarousel"
        WlrLayershell.layer: WlrLayershell.Overlay
        WlrLayershell.exclusiveZone: -1
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

        anchors {
            top: true
            left: true
            right: true
            bottom: true
        }

        // The backdrop: the theme's background, nearly opaque.
        Rectangle {
            anchors.fill: parent
            color: Theme.withAlpha(Theme.background, 0.94)
            opacity: overlay.visible ? 1 : 0
            Behavior on opacity {
                NumberAnimation {
                    duration: 150
                }
            }
        }

        // A click outside everything closes.
        MouseArea {
            anchors.fill: parent
            onClicked: root.close()
        }

        LibraryView {
            id: library
            anchors.fill: parent
            hub: root
            visible: root.mode === "library"
            screenName: overlay.screen ? overlay.screen.name : ""
        }

        DiscoverView {
            id: discover
            anchors.fill: parent
            hub: root
            visible: root.mode === "discover"
        }
    }

    Component.onDestruction: saveTags()

    Component.onCompleted: {
        loadFavorites();
        loadTags();
        checkFolder();
        console.info("wallhavenCarousel: ready (dms ipc call wallhavenCarousel toggle)");
    }
}
