import QtQuick
import Quickshell.Widgets
import qs.Common
import qs.DCommon.Widgets
import "input.js" as Input

// Adding wallpapers: a Wallhaven search (SFW, or Sketchy/NSFW with an API key). Picking one opens the
// controls; downloading puts the file in the folder and, if asked, uses and
// favorites it right away.
FocusScope {
    id: view

    required property var hub

    readonly property string api: "https://wallhaven.cc/api/v1"
    readonly property int detailW: 440

    property string query: ""
    property string categories: "111"
    // SFW, Sketchy, NSFW. Only sent with an API key; without one it's SFW.
    property string purity: String(hub.pluginData?.purity || "100")
    property string sorting: "toplist"
    property string atleast: "1920x1080"
    property int page: 1
    property int lastPage: 1
    property string seed: ""
    // Toplist's period: 1d, 3d, 1w, 1M, 3M, 6M or 1y.
    property string topRange: String(hub.pluginData?.topRange || "1M")
    property bool loading: false
    property string errorText: ""
    property int serial: 0
    property bool loaded: false

    // ── Themes ────────────────────────────────────────────────────────────
    // A theme is one Wallhaven tag. Wallhaven has no "any of these tags", so
    // the mix runs one search per tag, a few at a time.
    readonly property var themes: ["nature", "landscape", "mountains", "forest", "ocean", "autumn", "fog", "city", "architecture", "abstract"]
    // What rarely makes a good wallpaper. Names with spaces need the quotes.
    readonly property string themeExclude: '-anime -logo -text -watermark -"video game" -games -"PC gaming" -"Squid Game" -cartoon'
    readonly property int mixSize: 4
    // A tag from `themes`, "mix", or empty for a plain search.
    property string theme: String(hub.pluginData?.theme || "")
    property var mixOrder: []
    // Categories and sorting from before the theme, to go back to.
    property var beforeTheme: null

    ListModel {
        id: results
    }

    readonly property var selected: (grid.currentIndex >= 0 && grid.currentIndex < results.count) ? results.get(grid.currentIndex) : null
    readonly property bool selectedInLibrary: !!selected && !!hub.nameSet[selected.fileName]
    readonly property bool selectedBusy: !!selected && !!hub.downloading[selected.wid]
    readonly property bool selectedIsFavorite: !!selected && !!hub.favoriteSet[selected.fileName]

    // Details (tags, uploader) by wid, fetched when a result stays selected.
    property var details: ({})
    property var fetchingDetail: ({}) // wid -> true
    readonly property var detail: (selected && details[selected.wid]) || ({})

    // The preview: the selected wallpaper at full size, before downloading.
    property bool previewing: false
    property bool previewFill: false
    readonly property var previewSize: {
        const m = /^(\d+)x(\d+)$/.exec(selected ? selected.resolution : "");
        return m ? {
            w: Number(m[1]),
            h: Number(m[2])
        } : {
            w: 16,
            h: 9
        };
    }

    function focusGrid() {
        previewing = false;
        grid.forceActiveFocus();
    }

    function openPreview() {
        if (!selected)
            return;
        previewing = true;
        preview.forceActiveFocus();
    }

    function closePreview() {
        previewing = false;
        grid.forceActiveFocus();
    }

    function step(delta) {
        const i = Math.max(0, Math.min(results.count - 1, grid.currentIndex + delta));
        if (i !== grid.currentIndex) {
            grid.currentIndex = i;
            grid.positionViewAtIndex(i, GridView.Contain);
        }
    }

    // Enter, F and D do the same in the grid and in the preview.
    function act(key) {
        if (!selected)
            return false;
        if (key === Qt.Key_Return || key === Qt.Key_Enter) {
            if (selectedInLibrary)
                hub.apply(selected.fileName);
            else
                downloadSelected(true, false);
        } else if (key === Qt.Key_F) {
            if (selectedInLibrary)
                hub.toggleFavorite(selected.fileName);
            else
                downloadSelected(true, true);
        } else if (key === Qt.Key_D) {
            downloadSelected(false, false);
        } else {
            return false;
        }
        return true;
    }

    function enter() {
        if (loaded)
            return;
        if (theme !== "")
            applyTheme();
        search();
    }

    function applyTheme() {
        if (!beforeTheme)
            beforeTheme = {
                categories: categories,
                sorting: sorting
            };
        query = "";
        categories = "101";
        sorting = "random";
    }

    function clearTheme() {
        theme = "";
        hub.saveData("theme", "");
        if (beforeTheme) {
            categories = beforeTheme.categories;
            sorting = beforeTheme.sorting;
            beforeTheme = null;
        }
    }

    // Picking the active theme again turns it off.
    function pickTheme(name) {
        if (theme === name) {
            clearTheme();
        } else {
            theme = name;
            hub.saveData("theme", name);
            applyTheme();
        }
        search();
    }

    // A typed search replaces the theme.
    function searchFor(text) {
        query = text;
        if (theme !== "")
            clearTheme();
        search();
    }

    function url(pageNumber, tag) {
        const p = [];
        p.push("categories=" + categories);
        p.push("purity=" + (hub.apiKey ? purity : "100"));
        p.push("sorting=" + sorting);
        if (tag) {
            p.push("q=" + encodeURIComponent("+" + tag + " " + themeExclude));
            p.push("ratios=16x9,16x10,21x9,32x9");
        } else if (query.trim() !== "")
            p.push("q=" + encodeURIComponent(query.trim()));
        if (atleast !== "")
            p.push("atleast=" + atleast);
        if (sorting === "toplist")
            p.push("topRange=" + topRange);
        p.push("order=desc");
        p.push("page=" + pageNumber);
        if (sorting === "random" && seed !== "" && pageNumber > 1)
            p.push("seed=" + seed);
        return api + "/search?" + p.join("&");
    }

    // `dms dl` puts its error on stdout (see hub.fetch): "HTTP 429" is
    // Wallhaven's limit of 45 requests a minute.
    function explain(out) {
        const http = /HTTP (\d+)/.exec(String(out));
        if (http && http[1] === "429")
            return I18n.trFor("wallhavenCarousel", "Wallhaven is rate limiting searches. Wait a minute.");
        if (http && http[1] === "401")
            return I18n.trFor("wallhavenCarousel", "Wallhaven rejected the API key. Check it in the plugin settings.");
        if (http)
            return I18n.trFor("wallhavenCarousel", "Wallhaven answered with an error (HTTP %1).").arg(http[1]);
        return I18n.trFor("wallhavenCarousel", "No connection to Wallhaven.");
    }

    function search() {
        page = 1;
        lastPage = 1;
        seed = "";
        loaded = true;
        results.clear();
        grid.currentIndex = -1;
        if (theme === "mix")
            mixOrder = shuffled(themes);
        fetchPage(1);
    }

    function loadMore() {
        if (loading)
            return;
        if (results.count === 0 && errorText !== "")
            search();
        else if (page < lastPage)
            fetchPage(page + 1);
    }

    function shuffled(list) {
        const out = list.slice();
        for (let i = out.length - 1; i > 0; i--) {
            const j = Math.floor(Math.random() * (i + 1));
            [out[i], out[j]] = [out[j], out[i]];
        }
        return out;
    }

    // The searches behind one page of results. The mix walks through its
    // shuffled tags, and takes their next pages once it has used them all.
    function pageUrls(pageNumber) {
        if (theme !== "mix")
            return [url(pageNumber, theme)];
        const urls = [];
        const first = (pageNumber - 1) * mixSize;
        for (let i = first; i < first + mixSize; i++)
            urls.push(url(1 + Math.floor(i / mixOrder.length), mixOrder[i % mixOrder.length]));
        return urls;
    }

    function fetchPage(pageNumber) {
        const mine = ++serial;
        const urls = pageUrls(pageNumber);
        const answers = [];
        let left = urls.length;
        loading = true;
        errorText = "";
        // No id for Proc: under a shared one, a search still running would hand
        // its answer to the callback of the search that replaced it.
        urls.forEach((u, i) => Proc.runCommand("", hub.fetch(u), (out, code) => {
            if (mine !== view.serial)
                return;
            answers[i] = {
                out: out,
                code: code
            };
            left--;
            if (left === 0)
                view.receive(pageNumber, answers);
        }, 0, 40000, view));
    }

    function receive(pageNumber, answers) {
        loading = false;
        const pages = [];
        let failure = "";
        for (const a of answers) {
            const got = a.code === 0 ? parse(a.out) : {
                error: explain(a.out)
            };
            if (got.error)
                failure = failure || got.error;
            else
                pages.push(got);
        }
        const before = results.count;
        append(interleaved(pages.map(p => p.data)));
        // A mix shows what arrived even if some of its searches failed. With
        // nothing to show, say why and leave the page to be tried again.
        if (failure !== "" && results.count === before) {
            errorText = failure;
            return;
        }
        page = pageNumber;
        if (theme === "mix") {
            // Over once every tag has been asked and nothing new comes.
            const more = results.count > before || page * mixSize < mixOrder.length;
            lastPage = more ? page + 1 : page;
        } else {
            const meta = pages[0].meta || {};
            lastPage = meta.last_page || 1;
            seed = meta.seed || "";
        }
        if (pageNumber === 1 && results.count > 0)
            grid.currentIndex = 0;
    }

    function parse(text) {
        let js;
        try {
            js = JSON.parse(text);
        } catch (e) {
            return {
                error: I18n.trFor("wallhavenCarousel", "Wallhaven sent an answer that isn't JSON.")
            };
        }
        if (!js.data)
            return {
                error: js.error ? String(js.error) : I18n.trFor("wallhavenCarousel", "Wallhaven sent an unexpected answer.")
            };
        return js;
    }

    // One from each list in turn.
    function interleaved(lists) {
        const out = [];
        for (let i = 0; lists.some(l => i < l.length); i++) {
            for (const l of lists) {
                if (i < l.length)
                    out.push(l[i]);
            }
        }
        return out;
    }

    // Skips what is already there: a wallpaper can carry several of the tags.
    function append(items) {
        const seen = {};
        for (let i = 0; i < results.count; i++)
            seen[results.get(i).wid] = true;
        for (const it of items) {
            const wid = String(it.id);
            if (seen[wid])
                continue;
            seen[wid] = true;
            const ext = String(it.path).split(".").pop();
            results.append({
                wid: wid,
                thumb: String((it.thumbs && (it.thumbs.large || it.thumbs.small)) || it.path),
                // "large" is always cropped to 16:9; "original" keeps the shape.
                shape: String((it.thumbs && it.thumbs.original) || it.path),
                full: String(it.path),
                resolution: String(it.resolution || ""),
                size: Number(it.file_size || 0),
                category: String(it.category || ""),
                colors: (it.colors || []).join(","),
                views: Number(it.views || 0),
                favs: Number(it.favorites || 0),
                fileName: "wallhaven-" + it.id + "." + ext
            });
        }
    }

    // Waits for a pause: stepping through the results would use up the 45
    // requests a minute that searches need too.
    Timer {
        id: detailTimer
        interval: 400
        onTriggered: {
            if (view.selected)
                view.fetchDetail(view.selected.wid);
        }
    }

    function fetchDetail(wid) {
        if (details[wid] || fetchingDetail[wid])
            return;
        fetchingDetail[wid] = true;
        // No id for Proc, as in fetchPage: this answer belongs to this wid.
        Proc.runCommand("", hub.fetch(api + "/w/" + wid), (out, code) => {
            delete fetchingDetail[wid];
            if (code !== 0)
                return;
            try {
                const d = JSON.parse(out).data;
                view.details = Object.assign({}, view.details, {
                    [wid]: {
                        tags: (d.tags || []).map(t => t.name),
                        uploader: d.uploader ? d.uploader.username : ""
                    }
                });
            } catch (e) {}
        }, 0, 30000, view);
    }

    onSelectedChanged: {
        fullProgress = 0;
        detailTimer.restart();
        if (!selected && previewing)
            closePreview();
        prefetchAround();
    }

    onPreviewingChanged: prefetchAround()

    // ── Preview cache ─────────────────────────────────────────────────────
    // Originals stay on disk for 30 minutes after their last fetch or reuse.
    // At most three fetches run at once, including the selected wallpaper.
    readonly property int cacheMinutes: 30
    property var cachedFull: ({}) // wid -> time it was fetched
    property var fetchingFull: ({}) // wid -> true
    property var failedFull: ({}) // wid -> true, until the next try
    property var previewQueue: []
    property real fullProgress: 0

    function cachedPath(it) {
        return hub.previewDir + "/" + it.fileName;
    }

    // A few minutes short of the prune, so a file is never used as it goes.
    function isCached(wid) {
        const t = cachedFull[wid];
        return !!t && Date.now() - t < (cacheMinutes - 5) * 60000;
    }

    function fullSource(it) {
        return it && isCached(it.wid) ? "file://" + cachedPath(it) : "";
    }

    // The width the original is decoded at: what filling the screen takes, for
    // both modes, so switching doesn't decode again. The same for the picture
    // and the neighbors, so they share one decoded copy.
    function decodeWidth(resolution) {
        const m = /^(\d+)x(\d+)$/.exec(resolution || "");
        if (!m)
            return Math.round(preview.width * Screen.devicePixelRatio);
        const filled = Math.max(preview.width, preview.height * Number(m[1]) / Number(m[2]));
        return Math.min(Number(m[1]), Math.ceil(filled * Screen.devicePixelRatio));
    }

    function prefetchAround() {
        previewQueue = previewing && grid.currentIndex >= 0 ? [0, 1, -1].map(d => grid.currentIndex + d).filter(i => i >= 0 && i < results.count) : [];
        pumpPreviewQueue();
    }

    function pumpPreviewQueue() {
        while (previewQueue.length && Object.keys(fetchingFull).length < 3) {
            const i = previewQueue[0];
            previewQueue = previewQueue.slice(1);
            fetchFull(i);
        }
    }

    function fetchFull(i) {
        if (i < 0 || i >= results.count)
            return;
        const it = results.get(i);
        const wid = it.wid;
        if (isCached(wid) || fetchingFull[wid])
            return;
        fetchingFull = Object.assign({}, fetchingFull, {
            [wid]: true
        });
        if (failedFull[wid]) {
            const g = Object.assign({}, failedFull);
            delete g[wid];
            failedFull = g;
        }
        Proc.runCommand("wallhavenCarousel.preview." + wid, ["sh", hub.previewScript, cachedPath(it), it.full, hub.userAgent, String(cacheMinutes)], (out, code) => {
            const f = Object.assign({}, view.fetchingFull);
            delete f[wid];
            view.fetchingFull = f;
            if (code === 0)
                view.cachedFull = Object.assign({}, view.cachedFull, {
                    [wid]: Date.now()
                });
            else
                view.failedFull = Object.assign({}, view.failedFull, {
                    [wid]: true
                });
            view.pumpPreviewQueue();
        }, 0, 400000, view);
    }

    Timer {
        interval: 60000
        repeat: true
        running: view.previewing && view.visible
        onTriggered: view.prefetchAround()
    }

    readonly property bool selectedFetching: !!selected && !!fetchingFull[selected.wid]

    onSelectedFetchingChanged: fullProgress = 0

    // `dms dl` has no progress of its own: the .part file's size against the
    // size Wallhaven reported.
    Timer {
        interval: 250
        repeat: true
        running: view.previewing && view.selectedFetching
        onTriggered: {
            const wid = view.selected.wid;
            const size = view.selected.size;
            Proc.runCommand("wallhavenCarousel.previewProgress", ["sh", "-c", 'stat -c %s "$1.part" 2>/dev/null || echo 0', "sh", view.cachedPath(view.selected)], (out, code) => {
                if (view.selected && view.selected.wid === wid && size > 0)
                    view.fullProgress = Math.min(1, Number(String(out).trim()) / size);
            }, 0, 5000, view);
        }
    }

    function item() {
        return {
            wid: selected.wid,
            full: selected.full,
            fileName: selected.fileName
        };
    }

    function downloadSelected(thenApply, thenFavorite) {
        if (selected)
            hub.download(item(), thenApply, thenFavorite);
    }

    function megabytes(b) {
        return (b / 1048576).toFixed(1) + " MB";
    }

    function toggleCategory(i) {
        const c = categories.split("");
        c[i] = c[i] === "1" ? "0" : "1";
        if (c.join("") === "000")
            return;
        categories = c.join("");
        search();
    }

    function togglePurity(i) {
        const c = purity.split("");
        c[i] = c[i] === "1" ? "0" : "1";
        if (c.join("") === "000")
            return;
        purity = c.join("");
        hub.saveData("purity", purity);
        search();
    }

    // ── Header: back, search and filters ──────────────────────────────────
    Item {
        id: head
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: Theme.spacingL * 2
        // Grows when the filters wrap to a second line.
        height: Math.max(112, back.height + Theme.spacingL + filters.height)

        MouseArea {
            anchors.fill: parent
        }

        PillButton {
            id: back
            icon: "arrow_back"
            label: I18n.trFor("wallhavenCarousel", "Library")
            hint: "Esc"
            onClicked: view.leave()
        }

        StyledText {
            anchors.left: back.right
            anchors.leftMargin: Theme.spacingL
            anchors.verticalCenter: back.verticalCenter
            text: "Wallhaven"
            color: Theme.surfaceText
            font.pixelSize: Theme.fontSizeXLarge
            font.weight: Font.Bold
        }

        SearchPill {
            id: searchBox
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.verticalCenter: back.verticalCenter
            width: 420
            placeholder: I18n.trFor("wallhavenCarousel", "Search Wallhaven (Enter)")
            text: view.query
            onAccepted: {
                view.searchFor(text);
                grid.forceActiveFocus();
            }
            onEscaped: grid.forceActiveFocus()
        }

        Row {
            anchors.right: parent.right
            anchors.verticalCenter: back.verticalCenter
            spacing: Theme.spacingM

            PillButton {
                icon: "close"
                onClicked: view.hub.close()
            }
        }

        Flow {
            id: filters
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            spacing: Theme.spacingS

            Repeater {
                model: [
                    {
                        label: I18n.trFor("wallhavenCarousel", "Mix"),
                        v: "mix"
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "Nature"),
                        v: "nature"
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "Landscape"),
                        v: "landscape"
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "Mountains"),
                        v: "mountains"
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "Forest"),
                        v: "forest"
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "Ocean"),
                        v: "ocean"
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "Autumn"),
                        v: "autumn"
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "Fog"),
                        v: "fog"
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "City"),
                        v: "city"
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "Architecture"),
                        v: "architecture"
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "Abstract"),
                        v: "abstract"
                    }
                ]
                delegate: PillButton {
                    required property var modelData
                    implicitHeight: Theme.iconSize + Theme.spacingS
                    icon: modelData.v === "mix" ? "shuffle" : ""
                    label: modelData.label
                    active: view.theme === modelData.v
                    onClicked: view.pickTheme(modelData.v)
                }
            }

            // Full width, so the filters start on their own line.
            Item {
                width: filters.width
                height: 1
            }

            Repeater {
                model: [
                    {
                        label: I18n.trFor("wallhavenCarousel", "General"),
                        i: 0
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "Anime"),
                        i: 1
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "People"),
                        i: 2
                    }
                ]
                delegate: PillButton {
                    required property var modelData
                    implicitHeight: Theme.iconSize + Theme.spacingS
                    label: modelData.label
                    active: view.categories[modelData.i] === "1"
                    onClicked: view.toggleCategory(modelData.i)
                }
            }

            Item {
                width: Theme.spacingL
                height: 1
            }

            Repeater {
                model: [
                    {
                        label: I18n.trFor("wallhavenCarousel", "Toplist"),
                        v: "toplist"
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "Hot"),
                        v: "hot"
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "Latest"),
                        v: "date_added"
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "Most viewed"),
                        v: "views"
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "Most favorited"),
                        v: "favorites"
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "Relevance"),
                        v: "relevance"
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "Random"),
                        v: "random"
                    }
                ]
                delegate: PillButton {
                    required property var modelData
                    implicitHeight: Theme.iconSize + Theme.spacingS
                    label: modelData.label
                    active: view.sorting === modelData.v
                    onClicked: {
                        view.sorting = modelData.v;
                        view.search();
                    }
                }
            }

            Item {
                visible: !!view.hub.apiKey
                width: Theme.spacingL
                height: 1
            }

            Repeater {
                model: view.hub.apiKey ? [
                    {
                        label: "SFW",
                        i: 0
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "Sketchy"),
                        i: 1
                    },
                    {
                        label: "NSFW",
                        i: 2
                    }
                ] : []
                delegate: PillButton {
                    required property var modelData
                    implicitHeight: Theme.iconSize + Theme.spacingS
                    label: modelData.label
                    active: view.purity[modelData.i] === "1"
                    onClicked: view.togglePurity(modelData.i)
                }
            }

            Item {
                visible: view.sorting === "toplist"
                width: Theme.spacingL
                height: 1
            }

            Repeater {
                model: view.sorting === "toplist" ? [
                    {
                        label: I18n.trFor("wallhavenCarousel", "Day"),
                        v: "1d"
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "3 days"),
                        v: "3d"
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "Week"),
                        v: "1w"
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "Month"),
                        v: "1M"
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "3 months"),
                        v: "3M"
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "6 months"),
                        v: "6M"
                    },
                    {
                        label: I18n.trFor("wallhavenCarousel", "Year"),
                        v: "1y"
                    }
                ] : []
                delegate: PillButton {
                    required property var modelData
                    implicitHeight: Theme.iconSize + Theme.spacingS
                    label: modelData.label
                    active: view.topRange === modelData.v
                    onClicked: {
                        view.topRange = modelData.v;
                        view.hub.saveData("topRange", modelData.v);
                        view.search();
                    }
                }
            }

            Item {
                width: Theme.spacingL
                height: 1
            }

            Repeater {
                model: [
                    {
                        label: I18n.trFor("wallhavenCarousel", "Any size"),
                        v: ""
                    },
                    {
                        label: "1080p+",
                        v: "1920x1080"
                    },
                    {
                        label: "1440p+",
                        v: "2560x1440"
                    },
                    {
                        label: "4K+",
                        v: "3840x2160"
                    }
                ]
                delegate: PillButton {
                    required property var modelData
                    implicitHeight: Theme.iconSize + Theme.spacingS
                    label: modelData.label
                    active: view.atleast === modelData.v
                    onClicked: {
                        view.atleast = modelData.v;
                        view.search();
                    }
                }
            }
        }
    }

    // ── Results grid ──────────────────────────────────────────────────────
    DGridView {
        id: grid
        anchors.top: head.bottom
        anchors.topMargin: Theme.spacingL
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.spacingL * 2
        anchors.left: parent.left
        anchors.leftMargin: Theme.spacingL * 2
        anchors.right: detailPanel.left
        anchors.rightMargin: Theme.spacingXL
        clip: true
        focus: true
        model: results
        cacheBuffer: 600
        keyNavigationEnabled: true
        highlightMoveDuration: 0

        footer: Item {
            width: grid.width
            height: view.page < view.lastPage || view.errorText !== "" ? more.implicitHeight + Theme.spacingXL * 2 : Theme.spacingXL

            Column {
                id: more
                visible: view.page < view.lastPage || view.errorText !== ""
                anchors.centerIn: parent
                spacing: Theme.spacingS

                StyledText {
                    visible: view.errorText !== "" && results.count > 0
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: view.errorText
                    color: Theme.error
                    font.pixelSize: Theme.fontSizeSmall
                }
                PillButton {
                    anchors.horizontalCenter: parent.horizontalCenter
                    icon: view.errorText !== "" ? "refresh" : "expand_more"
                    label: view.loading ? I18n.trFor("wallhavenCarousel", "Loading…") : view.errorText !== "" ? I18n.trFor("wallhavenCarousel", "Try again") : I18n.trFor("wallhavenCarousel", "Load more")
                    hint: "PgDn"
                    busy: view.loading
                    onClicked: view.loadMore()
                }
            }
        }

        readonly property int cols: Math.max(1, Math.round(width / 230))
        cellWidth: Math.floor(width / cols)
        cellHeight: Math.round(cellWidth * 0.62)

        Keys.onPressed: event => {
            if (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
                return;
            event.accepted = true;
            const key = Input.latinKey(event);
            switch (key) {
            case Qt.Key_Return:
            case Qt.Key_Enter:
            case Qt.Key_F:
            case Qt.Key_D:
                view.act(key);
                break;
            case Qt.Key_Space:
                view.openPreview();
                break;
            case Qt.Key_PageDown:
                view.loadMore();
                break;
            case Qt.Key_Slash:
                searchBox.focusInput();
                break;
            case Qt.Key_Escape:
                view.leave();
                break;
            default:
                event.accepted = false;
            }
        }

        delegate: Item {
            id: cell

            required property int index
            required property string wid
            required property string thumb
            required property string resolution
            required property string fileName

            width: grid.cellWidth
            height: grid.cellHeight

            readonly property bool current: GridView.isCurrentItem
            readonly property bool inLibrary: !!view.hub.nameSet[fileName]
            readonly property bool busy: !!view.hub.downloading[wid]
            readonly property bool fav: !!view.hub.favoriteSet[fileName]

            ClippingRectangle {
                anchors.fill: parent
                anchors.margins: Theme.spacingXS
                radius: Theme.cornerRadius
                color: Theme.surfaceContainer
                border.width: cell.current ? 3 : 0
                border.color: Theme.primary

                Image {
                    anchors.fill: parent
                    source: cell.thumb
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    opacity: cell.busy ? 0.5 : 1
                }

                // Chips drawn on the picture stay dark with light text on every theme,
                // so they read over any wallpaper.
                Rectangle {
                    anchors.left: parent.left
                    anchors.bottom: parent.bottom
                    anchors.margins: Theme.spacingS
                    height: Theme.iconSize - 2
                    width: resLabel.implicitWidth + Theme.spacingL
                    radius: height / 2
                    color: Qt.rgba(0, 0, 0, 0.6)

                    StyledText {
                        id: resLabel
                        anchors.centerIn: parent
                        text: cell.resolution
                        color: "#F2F2F2"
                        font.pixelSize: Theme.fontSizeSmall
                    }
                }

                Row {
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: Theme.spacingS
                    spacing: Theme.spacingS

                    Rectangle {
                        visible: cell.fav
                        width: Theme.iconSize
                        height: Theme.iconSize
                        radius: height / 2
                        color: Theme.primary
                        DIcon {
                            anchors.centerIn: parent
                            name: "star"
                            filled: true
                            size: Theme.iconSizeSmall
                            color: Theme.onPrimary
                        }
                    }
                    Rectangle {
                        visible: cell.inLibrary || cell.busy
                        width: Theme.iconSize
                        height: Theme.iconSize
                        radius: height / 2
                        color: Qt.rgba(0, 0, 0, 0.6)
                        DIcon {
                            anchors.centerIn: parent
                            name: cell.busy ? "downloading" : "check_circle"
                            size: Theme.iconSize - 6
                            color: "#F2F2F2"
                        }
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        grid.currentIndex = cell.index;
                        grid.forceActiveFocus();
                    }
                    onDoubleClicked: {
                        grid.currentIndex = cell.index;
                        view.openPreview();
                    }
                }
            }
        }
    }

    StyledText {
        anchors.centerIn: grid
        visible: results.count === 0
        color: Theme.surfaceText
        opacity: 0.7
        font.pixelSize: Theme.fontSizeLarge
        horizontalAlignment: Text.AlignHCenter
        width: grid.width - Theme.spacingXL * 2
        wrapMode: Text.WordWrap
        text: view.errorText !== "" ? view.errorText : view.loading ? I18n.trFor("wallhavenCarousel", "Searching…") : I18n.trFor("wallhavenCarousel", "Nothing found.")
    }

    // ── Panel of the selected wallpaper ───────────────────────────────────
    Rectangle {
        id: detailPanel
        anchors.top: head.bottom
        anchors.topMargin: Theme.spacingL
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.spacingL * 2
        anchors.right: parent.right
        anchors.rightMargin: Theme.spacingL * 2
        width: view.detailW
        radius: Theme.cornerRadius
        color: Theme.withAlpha(Theme.surfaceText, 0.06)

        MouseArea {
            anchors.fill: parent
        }

        Column {
            visible: view.selected !== null
            anchors.fill: parent
            anchors.margins: Theme.spacingL
            spacing: Theme.spacingM

            ClippingRectangle {
                width: parent.width
                height: Math.round(width * 0.62)
                radius: Theme.cornerRadius
                color: Theme.surfaceContainer

                Image {
                    anchors.fill: parent
                    source: view.selected ? view.selected.thumb : ""
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                }

                // On the picture, so dark with light text on every theme.
                Rectangle {
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.margins: Theme.spacingM
                    width: Theme.iconSize + Theme.spacingM
                    height: Theme.iconSize + Theme.spacingM
                    radius: height / 2
                    color: Qt.rgba(0, 0, 0, 0.6)
                    opacity: thumbMouse.containsMouse ? 1 : 0.7

                    DIcon {
                        anchors.centerIn: parent
                        name: "open_in_full"
                        size: Theme.iconSize - 4
                        color: "#F2F2F2"
                    }
                }

                MouseArea {
                    id: thumbMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: view.openPreview()
                }
            }

            StyledText {
                width: parent.width
                text: view.selected ? view.selected.resolution + "  ·  " + view.megabytes(view.selected.size) + "  ·  " + view.selected.category : ""
                color: Theme.surfaceText
                font.pixelSize: Theme.fontSizeLarge
                font.weight: Font.Medium
            }

            StyledText {
                width: parent.width
                text: view.selected ? I18n.trFor("wallhavenCarousel", "%1 views  ·  %2 favorites on Wallhaven").arg(view.selected.views).arg(view.selected.favs) : ""
                color: Theme.surfaceText
                opacity: 0.6
                font.pixelSize: Theme.fontSizeSmall
            }

            Row {
                spacing: Theme.spacingS
                Repeater {
                    model: view.selected && view.selected.colors !== "" ? view.selected.colors.split(",") : []
                    delegate: Rectangle {
                        required property string modelData
                        width: Theme.iconSize - 2
                        height: Theme.iconSize - 2
                        radius: height / 2
                        color: modelData
                        border.width: 1
                        border.color: Theme.withAlpha(Theme.surfaceText, 0.25)
                    }
                }
            }

            Flow {
                width: parent.width
                spacing: Theme.spacingS
                Repeater {
                    model: (view.detail.tags || []).slice(0, 12)
                    delegate: Rectangle {
                        required property string modelData
                        height: Theme.iconSize
                        width: tagLabel.implicitWidth + Theme.spacingL
                        radius: height / 2
                        color: Theme.withAlpha(Theme.surfaceText, 0.10)
                        StyledText {
                            id: tagLabel
                            anchors.centerIn: parent
                            text: modelData
                            color: Theme.surfaceText
                            font.pixelSize: Theme.fontSizeSmall
                        }
                    }
                }
            }

            Item {
                width: 1
                height: Theme.spacingXS
            }

            PillButton {
                width: parent.width
                icon: "open_in_full"
                label: I18n.trFor("wallhavenCarousel", "View larger")
                hint: I18n.trFor("wallhavenCarousel", "Space")
                onClicked: view.openPreview()
            }

            // Not in the folder yet: download.
            Column {
                visible: !view.selectedInLibrary
                width: parent.width
                spacing: Theme.spacingM

                PillButton {
                    width: parent.width
                    icon: "download"
                    label: view.selectedBusy ? I18n.trFor("wallhavenCarousel", "Downloading…") : I18n.trFor("wallhavenCarousel", "Download and use")
                    hint: "Enter"
                    active: true
                    busy: view.selectedBusy
                    onClicked: view.downloadSelected(true, false)
                }
                PillButton {
                    width: parent.width
                    icon: "star"
                    label: I18n.trFor("wallhavenCarousel", "Download, use and favorite")
                    hint: "F"
                    busy: view.selectedBusy
                    onClicked: view.downloadSelected(true, true)
                }
                PillButton {
                    width: parent.width
                    icon: "download"
                    label: I18n.trFor("wallhavenCarousel", "Download only")
                    hint: "D"
                    busy: view.selectedBusy
                    onClicked: view.downloadSelected(false, false)
                }
            }

            // Already in the folder: use or favorite.
            Column {
                visible: view.selectedInLibrary
                width: parent.width
                spacing: Theme.spacingM

                StyledText {
                    text: I18n.trFor("wallhavenCarousel", "Already in your folder.")
                    color: Theme.surfaceText
                    opacity: 0.7
                    font.pixelSize: Theme.fontSizeMedium
                }
                PillButton {
                    width: parent.width
                    icon: "wallpaper"
                    label: I18n.trFor("wallhavenCarousel", "Use")
                    hint: "Enter"
                    active: true
                    onClicked: view.hub.apply(view.selected.fileName)
                }
                PillButton {
                    width: parent.width
                    icon: "star"
                    filledIcon: view.selectedIsFavorite
                    label: view.selectedIsFavorite ? I18n.trFor("wallhavenCarousel", "Unfavorite") : I18n.trFor("wallhavenCarousel", "Favorite")
                    hint: "F"
                    onClicked: view.hub.toggleFavorite(view.selected.fileName)
                }
            }
        }

        StyledText {
            anchors.centerIn: parent
            visible: view.selected === null
            text: I18n.trFor("wallhavenCarousel", "Pick a wallpaper")
            color: Theme.surfaceText
            opacity: 0.5
            font.pixelSize: Theme.fontSizeMedium
        }
    }

    // ── Preview ───────────────────────────────────────────────────────────
    // A small copy shows at once and the original fades in over it. The
    // original is decoded once, at the size that fills the screen; fit and fill
    // only resize the item, so switching never downloads it again.
    FocusScope {
        id: preview
        anchors.fill: parent
        visible: view.previewing
        z: 10

        Rectangle {
            anchors.fill: parent
            color: Theme.withAlpha(Theme.background, 0.97)
        }

        // A click outside the picture and the buttons closes.
        MouseArea {
            anchors.fill: parent
            onClicked: view.closePreview()
        }

        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            property real rest: 0
            onWheel: event => {
                const moved = Input.wheelSteps(rest, event);
                rest = moved.rest;
                view.step(moved.steps);
            }
        }

        Item {
            id: stage
            anchors.fill: parent
            anchors.topMargin: view.previewFill ? 0 : Theme.spacingL * 2
            anchors.leftMargin: view.previewFill ? 0 : Theme.spacingL * 2
            anchors.rightMargin: view.previewFill ? 0 : Theme.spacingL * 2
            anchors.bottomMargin: view.previewFill ? 0 : previewControls.height + Theme.spacingXL * 2
            clip: true

            Item {
                id: picture
                readonly property real aspect: view.previewSize.w / view.previewSize.h
                anchors.centerIn: parent
                width: view.previewFill ? Math.max(stage.width, stage.height * aspect) : Math.min(stage.width, stage.height * aspect)
                height: width / aspect

                Image {
                    anchors.fill: parent
                    source: view.previewing && view.selected ? view.selected.shape : ""
                    asynchronous: true
                    visible: full.status !== Image.Ready
                }

                // From the preview cache, once fetched; the small copy shows
                // until then.
                Image {
                    id: full
                    anchors.fill: parent
                    source: view.previewing ? view.fullSource(view.selected) : ""
                    sourceSize.width: view.decodeWidth(view.selected ? view.selected.resolution : "")
                    asynchronous: true
                    opacity: status === Image.Ready ? 1 : 0

                    Behavior on opacity {
                        NumberAnimation {
                            duration: 180
                        }
                    }
                }

                // The neighbors, decoded ahead out of sight: same source and
                // size as the picture would use, so it picks up their copy.
                Repeater {
                    model: view.previewing ? [-1, 1] : []
                    delegate: Image {
                        required property int modelData
                        readonly property int at: grid.currentIndex + modelData
                        readonly property var it: at >= 0 && at < results.count ? results.get(at) : null
                        visible: false
                        source: view.fullSource(it)
                        sourceSize.width: view.decodeWidth(it ? it.resolution : "")
                        asynchronous: true
                    }
                }

                // A click on the picture switches between fit and fill.
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: view.previewFill = !view.previewFill
                }
            }
        }

        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            height: Theme.spacingXS
            width: parent.width * view.fullProgress
            color: Theme.primary
            visible: view.selectedFetching
        }

        // In fill mode the picture runs under the controls; this keeps them
        // readable.
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 240
            visible: view.previewFill
            gradient: Gradient {
                GradientStop {
                    position: 0
                    color: "transparent"
                }
                GradientStop {
                    position: 1
                    color: Theme.withAlpha(Theme.background, 0.9)
                }
            }
        }

        Item {
            id: previewKeys
            focus: true

            Keys.onPressed: event => {
                if (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
                    return;
                event.accepted = true;
                const key = Input.latinKey(event);
                switch (key) {
                case Qt.Key_Left:
                case Qt.Key_H:
                    view.step(-1);
                    break;
                case Qt.Key_Right:
                case Qt.Key_L:
                    view.step(1);
                    break;
                case Qt.Key_PageDown:
                    view.loadMore();
                    break;
                case Qt.Key_Tab:
                    view.previewFill = !view.previewFill;
                    break;
                case Qt.Key_Space:
                case Qt.Key_Escape:
                    view.closePreview();
                    break;
                default:
                    event.accepted = view.act(key);
                }
            }
        }

        Column {
            id: previewControls
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.spacingXL
            spacing: Theme.spacingM

            StyledText {
                anchors.horizontalCenter: parent.horizontalCenter
                text: {
                    if (!view.selected)
                        return "";
                    const info = view.selected.resolution + "  ·  " + view.megabytes(view.selected.size) + "  ·  " + view.selected.category;
                    if (view.selectedFetching)
                        return info + "  ·  " + I18n.trFor("wallhavenCarousel", "loading the full size… %1%").arg(Math.round(view.fullProgress * 100));
                    if (full.status === Image.Error || view.failedFull[view.selected.wid])
                        return info + "  ·  " + I18n.trFor("wallhavenCarousel", "couldn't load the full size");
                    return info;
                }
                color: Theme.surfaceText
                font.pixelSize: Theme.fontSizeLarge
                font.weight: Font.Medium
            }

            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: Theme.spacingM

                PillButton {
                    visible: !view.selectedInLibrary
                    icon: "download"
                    label: view.selectedBusy ? I18n.trFor("wallhavenCarousel", "Downloading…") : I18n.trFor("wallhavenCarousel", "Download and use")
                    hint: "Enter"
                    active: true
                    busy: view.selectedBusy
                    onClicked: view.downloadSelected(true, false)
                }
                PillButton {
                    visible: !view.selectedInLibrary
                    icon: "star"
                    label: I18n.trFor("wallhavenCarousel", "Download, use and favorite")
                    hint: "F"
                    busy: view.selectedBusy
                    onClicked: view.downloadSelected(true, true)
                }
                PillButton {
                    visible: !view.selectedInLibrary
                    icon: "download"
                    label: I18n.trFor("wallhavenCarousel", "Download only")
                    hint: "D"
                    busy: view.selectedBusy
                    onClicked: view.downloadSelected(false, false)
                }
                PillButton {
                    visible: view.selectedInLibrary
                    icon: "wallpaper"
                    label: I18n.trFor("wallhavenCarousel", "Use")
                    hint: "Enter"
                    active: true
                    onClicked: view.hub.apply(view.selected.fileName)
                }
                PillButton {
                    visible: view.selectedInLibrary
                    icon: "star"
                    filledIcon: view.selectedIsFavorite
                    label: view.selectedIsFavorite ? I18n.trFor("wallhavenCarousel", "Unfavorite") : I18n.trFor("wallhavenCarousel", "Favorite")
                    hint: "F"
                    onClicked: view.hub.toggleFavorite(view.selected.fileName)
                }
                PillButton {
                    icon: view.previewFill ? "fit_screen" : "fullscreen"
                    label: I18n.trFor("wallhavenCarousel", "Fill the screen")
                    hint: "Tab"
                    active: view.previewFill
                    onClicked: view.previewFill = !view.previewFill
                }
                PillButton {
                    icon: "close"
                    hint: "Esc"
                    onClicked: view.closePreview()
                }
            }

            StyledText {
                anchors.horizontalCenter: parent.horizontalCenter
                text: I18n.trFor("wallhavenCarousel", "← → previous and next    Tab or a click on the picture: fit or fill    Esc close")
                color: Theme.surfaceText
                opacity: 0.45
                font.pixelSize: Theme.fontSizeSmall
            }
        }
    }
}
