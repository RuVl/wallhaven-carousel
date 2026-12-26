import QtQuick
import QtQuick.Effects
import Quickshell.Widgets
import qs.Common
import qs.DCommon.Widgets
import "input.js" as Input

// The library: the folder's wallpapers in a skewed carousel.
FocusScope {
    id: view

    required property var hub
    property string screenName: ""

    readonly property int cardW: 250
    // Shrinks when the filter bar takes height, so the big card never
    // covers the footer.
    readonly property int cardH: Math.max(220, Math.min(380, Math.floor(list.height / 1.25)))
    readonly property real skew: -0.28
    readonly property real skewPad: Math.abs(skew) * cardH / 2
    // Every card holds the whole wallpaper at 16:9; the slanted frame shows
    // a slice of it, and (on by default) the selected card opens up to show
    // all of it.
    readonly property int imgW: Math.round(cardH * 16 / 9)
    readonly property bool wide: hub.wideSelected
    readonly property int bigW: wide ? imgW - 2 * Math.round(skewPad) : cardW
    // Card scale: at rest, selected, and the extra a hovered card gets.
    readonly property real restScale: 0.84
    readonly property real pickScale: 1.12
    readonly property real hoverScale: 0.11
    // Follows DMS's shape setting (Material "large" corners), off in settings.
    readonly property real cardRadius: hub.roundedCorners ? Theme.cornerRadiusL : 0

    property string searchText: ""
    property bool searching: false
    property bool favoritesOnly: false
    property bool filtersOpen: false
    property string colorFilter: ""
    property string tagFilter: ""
    readonly property bool anyFilter: favoritesOnly || colorFilter !== "" || tagFilter !== "" || searchText.trim() !== ""
    property string confirmName: ""
    property string pendingSelect: ""
    property var entries: []
    readonly property var current: (list.currentIndex >= 0 && list.currentIndex < entries.length) ? entries[list.currentIndex] : null
    // The filter's own colors: each dot shows the color it filters by.
    readonly property var colorDefs: [
        {
            key: "red",
            label: I18n.trFor("wallhavenCarousel", "red"),
            hex: "#E5484D"
        },
        {
            key: "orange",
            label: I18n.trFor("wallhavenCarousel", "orange"),
            hex: "#F76B15"
        },
        {
            key: "yellow",
            label: I18n.trFor("wallhavenCarousel", "yellow"),
            hex: "#FFC53D"
        },
        {
            key: "green",
            label: I18n.trFor("wallhavenCarousel", "green"),
            hex: "#30A46C"
        },
        {
            key: "teal",
            label: I18n.trFor("wallhavenCarousel", "teal"),
            hex: "#12A594"
        },
        {
            key: "blue",
            label: I18n.trFor("wallhavenCarousel", "blue"),
            hex: "#3E63DD"
        },
        {
            key: "purple",
            label: I18n.trFor("wallhavenCarousel", "purple"),
            hex: "#8E4EC6"
        },
        {
            key: "pink",
            label: I18n.trFor("wallhavenCarousel", "pink"),
            hex: "#E93D82"
        },
        {
            key: "dark",
            label: I18n.trFor("wallhavenCarousel", "dark"),
            hex: "#1C1C1F"
        },
        {
            key: "light",
            label: I18n.trFor("wallhavenCarousel", "light"),
            hex: "#F0F0F0"
        },
        {
            key: "gray",
            label: I18n.trFor("wallhavenCarousel", "gray"),
            hex: "#8B8D98"
        }
    ]

    readonly property var colorCounts: {
        const c = {};
        for (const n of hub.names)
            for (const k of (hub.colors[n] || []))
                c[k] = (c[k] || 0) + 1;
        return c;
    }

    readonly property var topTags: {
        const c = {};
        for (const n of hub.names)
            for (const t of (hub.tags[n] || []))
                c[t] = (c[t] || 0) + 1;
        return Object.keys(c).sort((a, b) => c[b] - c[a] || a.localeCompare(b)).slice(0, 8).map(t => ({
                    tag: t,
                    count: c[t]
                }));
    }

    // Steps through "no filter" and the options, to filter from the keyboard.
    function cycle(options, current, step) {
        const i = options.indexOf(current);
        return options[(i + step + options.length) % options.length];
    }

    function cycleColor(step) {
        filtersOpen = true;
        colorFilter = cycle([""].concat(colorDefs.map(c => c.key)), colorFilter, step);
    }

    function cycleTag() {
        filtersOpen = true;
        tagFilter = cycle([""].concat(topTags.map(t => t.tag)), tagFilter, 1);
    }

    function clearFilters() {
        colorFilter = "";
        tagFilter = "";
        favoritesOnly = false;
    }

    // The wallpaper in use on this monitor.
    readonly property string inUseName: hub.nameOn(screenName)
    readonly property bool currentIsFavorite: !!current && !!hub.favoriteSet[current.name]

    function focusList() {
        list.forceActiveFocus();
    }

    // On open: no filters, with the wallpaper in use in the center.
    function reset() {
        searching = false;
        searchText = "";
        searchBox.text = "";
        confirmName = "";
        clearFilters();
        filtersOpen = false;
        // One from another folder never shows up here, so don't wait for it
        pendingSelect = hub.names.length === 0 || hub.nameSet[inUseName] ? inUseName : "";
        rebuild();
    }

    // Puts `out` in `entries` and says how it changed: "removed" (one item
    // gone, a delete, so the carousel keeps its position), "same" or "reset".
    function sync(out) {
        if (out.length === entries.length - 1) {
            let i = 0;
            while (i < out.length && out[i].name === entries[i].name)
                i++;
            let rest = true;
            for (let j = i; j < out.length; j++) {
                if (out[j].name !== entries[j + 1].name) {
                    rest = false;
                    break;
                }
            }
            if (rest) {
                entries = out;
                return "removed";
            }
        }
        if (out.length === entries.length && out.every((e, i) => e.name === entries[i].name))
            return "same";
        entries = out;
        return "reset";
    }

    function rebuild() {
        const keep = pendingSelect || (current ? current.name : "");
        const previous = Math.max(list.currentIndex, 0);
        const q = searchText.trim().toLowerCase();
        const out = [];
        for (const n of hub.names) {
            if (favoritesOnly && !hub.favoriteSet[n])
                continue;
            const nTags = hub.tags[n] || [];
            if (colorFilter && (hub.colors[n] || []).indexOf(colorFilter) < 0)
                continue;
            if (tagFilter && nTags.indexOf(tagFilter) < 0)
                continue;
            if (q && n.toLowerCase().indexOf(q) < 0 && !nTags.some(t => t.toLowerCase().indexOf(q) >= 0))
                continue;
            out.push({
                name: n
            });
        }
        const how = sync(out);
        let idx = out.findIndex(e => e.name === keep);
        if (idx >= 0) {
            pendingSelect = "";
        } else if (how !== "same") {
            idx = Math.min(previous, out.length - 1);
        } else {
            return;
        }
        if (idx !== list.currentIndex)
            list.currentIndex = idx;
        if (idx >= 0)
            list.positionViewAtIndex(idx, ListView.Center);
    }

    onSearchTextChanged: rebuild()
    onFavoritesOnlyChanged: rebuild()
    onColorFilterChanged: rebuild()
    onTagFilterChanged: rebuild()

    Connections {
        target: view.hub
        function onNamesChanged() {
            view.rebuild();
        }
        function onFavoritesChanged() {
            if (view.favoritesOnly)
                view.rebuild();
        }
        function onColorsChanged() {
            if (view.colorFilter)
                view.rebuild();
        }
        function onTagsChanged() {
            if (view.tagFilter || view.searchText)
                view.rebuild();
        }
        function onDownloaded(name) {
            view.pendingSelect = name;
            view.rebuild();
        }
    }

    // The wallpaper next to `name`: among those shown, or in the whole folder
    // if a filter leaves it alone.
    function neighbour(name) {
        for (const names of [entries.map(e => e.name), hub.names]) {
            const i = names.indexOf(name);
            if (i >= 0 && names.length > 1)
                return names[i + 1 < names.length ? i + 1 : i - 1];
        }
        return "";
    }

    function applyCurrent() {
        if (!current)
            return;
        hub.apply(current.name, screenName);
        hub.close();
    }

    function startDelete() {
        if (current)
            confirmName = current.name;
    }

    function confirmDelete() {
        const name = confirmName;
        confirmName = "";
        hub.deleteWallpaper(name, neighbour(name));
    }

    function openSearch() {
        searching = true;
        searchBox.focusInput();
    }

    function closeSearch() {
        searching = false;
        searchText = "";
        searchBox.text = "";
        list.forceActiveFocus();
    }

    // ── Top bar ───────────────────────────────────────────────────────────
    Item {
        id: topBar
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: Theme.spacingL * 2
        height: 64

        MouseArea {
            anchors.fill: parent
        }

        Column {
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.spacingXXS

            StyledText {
                text: I18n.trFor("wallhavenCarousel", "Wallpapers")
                color: Theme.surfaceText
                font.pixelSize: Theme.fontSizeXLarge
                font.weight: Font.Bold
            }
            StyledText {
                text: {
                    const parts = [view.anyFilter ? I18n.trFor("wallhavenCarousel", "%1 of %2 in the folder").arg(view.entries.length).arg(view.hub.names.length) : I18n.trFor("wallhavenCarousel", "%1 in the folder").arg(view.hub.names.length), I18n.trFor("wallhavenCarousel", "%1 favorites").arg(view.hub.favoriteCount)];
                    if (view.hub.cycleCountdown)
                        parts.push(view.hub.cycleCountdown);
                    return parts.join(" · ");
                }
                color: Theme.surfaceText
                opacity: 0.6
                font.pixelSize: Theme.fontSizeSmall
            }
        }

        SearchPill {
            id: searchBox
            visible: view.searching
            width: 320
            anchors.centerIn: parent
            placeholder: I18n.trFor("wallhavenCarousel", "Filter by name or tag")
            onTextChanged: view.searchText = text
            onAccepted: list.forceActiveFocus()
            onEscaped: view.closeSearch()
        }

        Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.spacingM

            PillButton {
                icon: "search"
                active: view.searching
                onClicked: view.searching ? view.closeSearch() : view.openSearch()
            }
            PillButton {
                icon: "palette"
                label: I18n.trFor("wallhavenCarousel", "Filters")
                hint: "C"
                active: view.filtersOpen || view.colorFilter !== "" || view.tagFilter !== ""
                onClicked: {
                    view.filtersOpen = !view.filtersOpen;
                    list.forceActiveFocus();
                }
            }
            PillButton {
                icon: "star"
                filledIcon: true
                label: I18n.trFor("wallhavenCarousel", "Favorites only")
                active: view.favoritesOnly
                onClicked: {
                    view.favoritesOnly = !view.favoritesOnly;
                    list.forceActiveFocus();
                }
            }
            PillButton {
                icon: "shuffle"
                label: view.hub.favoritesRandom ? I18n.trFor("wallhavenCarousel", "Favorites shuffle: on") : I18n.trFor("wallhavenCarousel", "Favorites shuffle")
                active: view.hub.favoritesRandom
                onClicked: {
                    view.hub.setFavoritesRandom(!view.hub.favoritesRandom);
                    list.forceActiveFocus();
                }
            }
            PillButton {
                icon: "add_photo_alternate"
                label: I18n.trFor("wallhavenCarousel", "Add")
                hint: "A"
                onClicked: view.hub.showDiscover()
            }
            PillButton {
                icon: "close"
                onClicked: view.hub.close()
            }
        }
    }

    // ── Filters: color and tag ────────────────────────────────────────────
    Item {
        id: filterBar
        anchors.top: topBar.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: Theme.spacingL * 2
        anchors.rightMargin: Theme.spacingL * 2
        height: view.filtersOpen ? filterFlow.implicitHeight + Theme.spacingM : 0
        clip: true

        Behavior on height {
            NumberAnimation {
                duration: 150
            }
        }

        MouseArea {
            anchors.fill: parent
        }

        Flow {
            id: filterFlow
            width: parent.width
            spacing: Theme.spacingS

            Repeater {
                model: view.colorDefs
                delegate: Rectangle {
                    id: dot
                    required property var modelData
                    readonly property int count: view.colorCounts[modelData.key] || 0
                    readonly property bool picked: view.colorFilter === modelData.key
                    width: Theme.iconSize + Theme.spacingS
                    height: Theme.iconSize + Theme.spacingS
                    radius: height / 2
                    color: modelData.hex
                    opacity: count === 0 && !picked ? 0.25 : 1
                    border.width: picked ? 3 : 1
                    border.color: picked ? Theme.surfaceText : Theme.withAlpha(Theme.surfaceText, 0.3)
                    scale: dotMouse.containsMouse || picked ? 1.12 : 1

                    Behavior on scale {
                        NumberAnimation {
                            duration: 120
                        }
                    }

                    MouseArea {
                        id: dotMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            view.colorFilter = dot.picked ? "" : dot.modelData.key;
                            list.forceActiveFocus();
                        }
                    }
                }
            }

            StyledText {
                height: Theme.iconSize + Theme.spacingS
                verticalAlignment: Text.AlignVCenter
                leftPadding: Theme.spacingXS
                rightPadding: Theme.spacingM
                color: Theme.surfaceText
                opacity: 0.7
                font.pixelSize: Theme.fontSizeSmall
                text: {
                    if (view.colorFilter) {
                        const d = view.colorDefs.find(c => c.key === view.colorFilter);
                        return d.label + " · " + (view.colorCounts[d.key] || 0);
                    }
                    return view.hub.analyzing ? I18n.trFor("wallhavenCarousel", "analyzing colors…") : Object.keys(view.hub.colors).length === 0 ? "" : I18n.trFor("wallhavenCarousel", "color");
                }
            }

            Repeater {
                model: view.topTags
                delegate: PillButton {
                    required property var modelData
                    implicitHeight: Theme.iconSize + Theme.spacingS
                    label: modelData.tag
                    hint: String(modelData.count)
                    active: view.tagFilter === modelData.tag
                    onClicked: {
                        view.tagFilter = view.tagFilter === modelData.tag ? "" : modelData.tag;
                        list.forceActiveFocus();
                    }
                }
            }

            StyledText {
                visible: view.topTags.length === 0
                height: Theme.iconSize + Theme.spacingS
                verticalAlignment: Text.AlignVCenter
                leftPadding: Theme.spacingM
                color: Theme.surfaceText
                opacity: 0.45
                font.pixelSize: Theme.fontSizeSmall
                text: I18n.trFor("wallhavenCarousel", "Tags show up for wallpapers from Wallhaven.")
            }

            PillButton {
                visible: view.colorFilter !== "" || view.tagFilter !== ""
                implicitHeight: Theme.iconSize + Theme.spacingS
                icon: "close"
                label: I18n.trFor("wallhavenCarousel", "Clear")
                onClicked: {
                    view.colorFilter = "";
                    view.tagFilter = "";
                    list.forceActiveFocus();
                }
            }
        }
    }

    // ── Carousel ──────────────────────────────────────────────────────────
    FocusScope {
        id: list
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: filterBar.bottom
        anchors.bottom: bottomBar.top
        focus: true

        property int currentIndex: -1
        readonly property int count: view.entries.length
        readonly property real spacing: Theme.spacingS
        readonly property real step: view.cardW + spacing
        readonly property real grow: view.bigW - view.cardW

        // One animated position drives the row's scroll and every card's
        // size together, so the resizing and the movement stay in step.
        property real pos: 0
        Behavior on pos {
            id: posBehavior
            NumberAnimation {
                duration: 320
                easing.type: Easing.OutCubic
            }
        }
        onCurrentIndexChanged: pos = Math.max(currentIndex, 0)
        onCountChanged: {
            if (currentIndex >= count)
                currentIndex = count - 1;
            else if (currentIndex < 0 && count > 0)
                currentIndex = 0;
        }

        function incrementCurrentIndex() {
            if (currentIndex < count - 1)
                currentIndex++;
        }
        function decrementCurrentIndex() {
            if (currentIndex > 0)
                currentIndex--;
        }
        // Jumps there without animating (opening, filtering).
        function positionViewAtIndex(i, mode) {
            posBehavior.enabled = false;
            pos = Math.max(i, 0);
            posBehavior.enabled = true;
        }

        // 0..1: how far card i is opened up (1 = the full 16:9 card).
        function growth(i) {
            return Math.max(0, 1 - Math.abs(i - pos));
        }
        // Left edge of card i: the slices before it, plus whatever part of
        // the big card lies before it, shifted so the point between the two
        // cards being morphed sits at the centre.
        function cardX(i) {
            const f = Math.floor(pos), t = pos - f;
            const before = i <= f ? 0 : (i === f + 1 ? grow * (1 - t) : grow);
            const cf = f * step + (view.cardW + grow * (1 - t)) / 2;
            const cn = (f + 1) * step + grow * (1 - t) + (view.cardW + grow * t) / 2;
            return width / 2 - (cf + (cn - cf) * t) + i * step + before;
        }

        Keys.onPressed: event => {
            if (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
                return;
            const key = Input.latinKey(event);
            if (view.confirmName !== "") {
                if (key === Qt.Key_Return || key === Qt.Key_Enter || key === Qt.Key_Y)
                    view.confirmDelete();
                else if (key === Qt.Key_Escape || key === Qt.Key_N)
                    view.confirmName = "";
                event.accepted = true;
                return;
            }
            event.accepted = true;
            switch (key) {
            case Qt.Key_Left:
            case Qt.Key_H:
                list.decrementCurrentIndex();
                break;
            case Qt.Key_Right:
            case Qt.Key_L:
                list.incrementCurrentIndex();
                break;
            case Qt.Key_PageUp:
                list.currentIndex = Math.max(0, list.currentIndex - 5);
                break;
            case Qt.Key_PageDown:
                list.currentIndex = Math.min(list.count - 1, list.currentIndex + 5);
                break;
            case Qt.Key_Home:
                list.currentIndex = 0;
                break;
            case Qt.Key_End:
                list.currentIndex = list.count - 1;
                break;
            case Qt.Key_Return:
            case Qt.Key_Enter:
                view.applyCurrent();
                break;
            case Qt.Key_F:
                if (view.current)
                    view.hub.toggleFavorite(view.current.name);
                break;
            case Qt.Key_Delete:
            case Qt.Key_D:
                view.startDelete();
                break;
            case Qt.Key_Slash:
                view.openSearch();
                break;
            case Qt.Key_Tab:
                view.favoritesOnly = !view.favoritesOnly;
                break;
            case Qt.Key_R:
                view.hub.setFavoritesRandom(!view.hub.favoritesRandom);
                break;
            case Qt.Key_C:
                view.filtersOpen = !view.filtersOpen;
                break;
            case Qt.Key_Comma:
                view.cycleColor(-1);
                break;
            case Qt.Key_Period:
                view.cycleColor(1);
                break;
            case Qt.Key_T:
                view.cycleTag();
                break;
            case Qt.Key_A:
                view.hub.showDiscover();
                break;
            case Qt.Key_Escape:
                if (view.searchText !== "" || view.searching)
                    view.closeSearch();
                else if (view.anyFilter)
                    view.clearFilters();
                else
                    view.hub.close();
                break;
            default:
                event.accepted = false;
            }
        }

        // Only enough cards to cover the screen, plus a margin, exist. They
        // work like a ring: card k shows the entry in the window around
        // `pos` whose index is k modulo `slots`, so when the row moves by one,
        // only the card leaving one edge turns into the one entering the
        // other. The cost doesn't grow with the folder.
        readonly property int slots: Math.ceil(width / step) + 6
        readonly property int base: Math.round(pos) - Math.floor(slots / 2)

        Repeater {
            model: list.slots

            delegate: Item {
                id: card

                required property int index
                readonly property int idx: list.base + ((index - list.base) % list.slots + list.slots) % list.slots
                readonly property string fileName: idx >= 0 && idx < view.entries.length ? view.entries[idx].name : ""

                readonly property bool isCurrent: idx === list.currentIndex
                readonly property real g: list.growth(idx)
                readonly property real dist: Math.abs(idx - list.pos)
                readonly property bool isFavorite: !!view.hub.favoriteSet[fileName]
                readonly property bool inUse: fileName !== "" && fileName === view.inUseName

                // Grows to 16:9 when selected, shrinks back to a slice when left.
                readonly property real cardWidth: view.cardW + list.grow * g
                property real hover: mouse.containsMouse ? 1 : 0
                Behavior on hover {
                    NumberAnimation {
                        duration: 200
                        easing.type: Easing.OutCubic
                    }
                }

                x: list.cardX(idx)
                z: g
                width: cardWidth
                height: list.height
                // Visible beyond the edges of the screen too: CachingImage saves
                // the thumbnail once, when the picture is loaded, and only of a
                // visible item. Cards load a few steps before they come into view.
                // Not before DMS 2.2 (no cacheOpaque): it saves them as PNG, and
                // that would freeze the shell on every step.
                visible: fileName !== "" && ("cacheOpaque" in thumb || mouse.pressed || (x + width > -view.cardW && x < list.width + view.cardW))

                Item {
                    id: shape
                    width: card.cardWidth
                    height: view.cardH
                    anchors.centerIn: parent
                    scale: view.restScale + (view.pickScale - view.restScale) * card.g + view.hoverScale * card.hover * (1 - card.g)
                    opacity: Math.min(1, Math.max(0.3, 0.8 - card.dist * 0.12) + 0.2 * card.g + 0.15 * card.hover)

                    // Cuts the parallelogram: the rectangle is skewed, and its
                    // content skewed back so the picture stands upright.
                    transform: Matrix4x4 {
                        matrix: Qt.matrix4x4(1, view.skew, 0, -view.skew * view.cardH / 2, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1)
                    }

                    // Rounded corners: the card is masked by a rounded rectangle
                    // before the skew, so the corners slant with the card.
                    Item {
                        id: cardMask
                        anchors.fill: parent
                        visible: false
                        layer.enabled: view.cardRadius > 0

                        Rectangle {
                            anchors.fill: parent
                            radius: view.cardRadius
                            color: "black"
                        }
                    }

                    Item {
                        anchors.fill: parent
                        clip: true
                        layer.enabled: view.cardRadius > 0
                        layer.smooth: true
                        layer.effect: MultiEffect {
                            maskEnabled: true
                            maskSource: cardMask
                            maskThresholdMin: 0.5
                            maskSpreadAtMin: 1
                        }

                        Item {
                            id: upright
                            x: -view.skewPad
                            width: card.cardWidth + 2 * view.skewPad
                            height: view.cardH

                            transform: Matrix4x4 {
                                matrix: Qt.matrix4x4(1, -view.skew, 0, view.skew * view.cardH / 2, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1)
                            }

                            Rectangle {
                                anchors.fill: parent
                                color: Theme.surfaceContainer
                            }

                            // DMS's thumbnail cache (~/.cache/DankMaterialShell/imagecache):
                            // the full image is decoded once, then a small copy loads from
                            // then on. Its own size keeps it apart from DMS's
                            // picker, which caches a different crop at 1024.
                            // Fixed at full 16:9 and centred, so widening the card
                            // reveals more of the picture instead of rescaling it.
                            // The cache saves what this item shows, so it keeps the
                            // whole wallpaper (1280 also keeps it apart from the
                            // old slice-shaped 768 crops).
                            CachingImage {
                                id: thumb
                                x: (parent.width - width) / 2
                                width: view.imgW
                                height: view.cardH
                                imagePath: card.fileName ? view.hub.folder + "/" + card.fileName : ""
                                maxCacheSize: 1280
                                fillMode: Image.PreserveAspectCrop
                                animate: false
                                // Encoding a PNG this size blocks the whole shell for
                                // a few hundred ms per card; a JPEG takes a few. The
                                // property is new in DMS 2.2, so it is not bound here:
                                // that would stop the plugin from loading on 2.0 and 2.1.
                                Component.onCompleted: {
                                    if ("cacheOpaque" in thumb)
                                        thumb.cacheOpaque = true;
                                }
                            }

                            // The star and the "in use" chip sit on the picture: dark with light
                            // text on every theme, so they read over any wallpaper.
                            Rectangle {
                                id: star
                                x: view.skewPad + card.cardWidth + Math.abs(view.skew) * (view.cardH / 2 - y - height) - width - Theme.spacingS
                                y: Theme.spacingS
                                width: Theme.iconSize + Theme.spacingS
                                height: Theme.iconSize + Theme.spacingS
                                radius: height / 2
                                color: card.isFavorite ? Theme.primary : Qt.rgba(0, 0, 0, 0.45)
                                visible: card.isFavorite || card.isCurrent || mouse.containsMouse

                                DIcon {
                                    anchors.centerIn: parent
                                    name: "star"
                                    size: Theme.iconSize - 4
                                    filled: card.isFavorite
                                    color: card.isFavorite ? Theme.onPrimary : "#F2F2F2"
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: view.hub.toggleFavorite(card.fileName)
                                }
                            }

                            Rectangle {
                                x: view.skewPad + Math.abs(view.skew) * (view.cardH / 2 - y) + Theme.spacingS
                                y: Theme.spacingS
                                height: Theme.iconSize
                                width: inUseLabel.implicitWidth + Theme.spacingL
                                radius: height / 2
                                color: Qt.rgba(0, 0, 0, 0.55)
                                visible: card.inUse

                                StyledText {
                                    id: inUseLabel
                                    anchors.centerIn: parent
                                    text: I18n.trFor("wallhavenCarousel", "in use")
                                    color: "#F2F2F2"
                                    font.pixelSize: Theme.fontSizeSmall
                                }
                            }
                        }

                        Rectangle {
                            anchors.fill: parent
                            color: "transparent"
                            radius: view.cardRadius
                            border.width: card.isCurrent ? 3 : 0
                            border.color: Theme.primary
                        }
                    }

                    MouseArea {
                        id: mouse
                        anchors.fill: parent
                        z: -1
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor

                        // Dragging steps one card per card width; a drag is
                        // not a click. Measured in the row's coordinates,
                        // since this card moves while it is dragged.
                        property real startX: 0
                        property real used: 0
                        property bool dragged: false
                        onPressed: m => {
                            startX = mapToItem(list, m.x, m.y).x;
                            used = 0;
                            dragged = false;
                        }
                        onPositionChanged: m => {
                            if (!pressed)
                                return;
                            const dx = mapToItem(list, m.x, m.y).x - startX - used;
                            if (!dragged && Math.abs(dx) < Qt.styleHints.startDragDistance)
                                return;
                            dragged = true;
                            const n = Math.trunc(dx / list.step);
                            if (n === 0)
                                return;
                            used += n * list.step;
                            list.currentIndex = Math.max(0, Math.min(list.count - 1, list.currentIndex - n));
                        }
                        onClicked: {
                            if (dragged)
                                return;
                            if (card.isCurrent)
                                view.applyCurrent();
                            else
                                list.currentIndex = card.idx;
                        }
                    }
                }
            }
        }
    }

    // This layer above the cards steps the carousel on the wheel. Clicks
    // and hover pass through to the cards.
    Item {
        anchors.fill: list

        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            property real rest: 0
            onWheel: event => {
                const moved = Input.wheelSteps(rest, event);
                rest = moved.rest;
                if (moved.steps !== 0 && list.count > 0)
                    list.currentIndex = Math.max(0, Math.min(list.count - 1, list.currentIndex + moved.steps));
            }
        }
    }

    StyledText {
        anchors.centerIn: list
        visible: view.entries.length === 0
        color: Theme.surfaceText
        opacity: 0.7
        font.pixelSize: Theme.fontSizeLarge
        text: !view.hub.folderFound ? I18n.trFor("wallhavenCarousel", "The folder doesn't exist: %1").arg(view.hub.folder) : view.favoritesOnly && view.colorFilter === "" && view.tagFilter === "" ? I18n.trFor("wallhavenCarousel", "No favorites yet. Press F on a wallpaper.") : view.anyFilter ? I18n.trFor("wallhavenCarousel", "Nothing matches these filters.") : I18n.trFor("wallhavenCarousel", "The folder is empty. Press A to download from Wallhaven.")
    }

    // ── Bottom bar ────────────────────────────────────────────────────────
    Item {
        id: bottomBar
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: Theme.spacingL * 2
        height: 150

        MouseArea {
            anchors.fill: parent
        }

        Column {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            spacing: Theme.spacingS

            StyledText {
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.min(implicitWidth, bottomBar.width - 64)
                elide: Text.ElideRight
                horizontalAlignment: Text.AlignHCenter
                text: view.confirmName !== "" ? I18n.trFor("wallhavenCarousel", "Move \"%1\" to the Trash?").arg(view.confirmName) : (view.current ? view.current.name : "")
                color: Theme.surfaceText
                font.pixelSize: Theme.fontSizeXLarge
                font.weight: Font.Medium
            }

            StyledText {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: view.current !== null
                text: I18n.trFor("wallhavenCarousel", "%1 of %2").arg(list.currentIndex + 1).arg(list.count) + (view.currentIsFavorite ? " · " + I18n.trFor("wallhavenCarousel", "favorite") : "") + (view.current && view.current.name === view.inUseName ? " · " + I18n.trFor("wallhavenCarousel", "in use") : "")
                color: Theme.surfaceText
                opacity: 0.6
                font.pixelSize: Theme.fontSizeMedium
            }

            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: Theme.spacingM
                topPadding: Theme.spacingS

                PillButton {
                    visible: view.confirmName === "" && view.current !== null
                    icon: "wallpaper"
                    label: I18n.trFor("wallhavenCarousel", "Use")
                    hint: "Enter"
                    active: true
                    onClicked: view.applyCurrent()
                }
                PillButton {
                    visible: view.confirmName === "" && view.current !== null
                    icon: "star"
                    filledIcon: view.currentIsFavorite
                    label: view.currentIsFavorite ? I18n.trFor("wallhavenCarousel", "Unfavorite") : I18n.trFor("wallhavenCarousel", "Favorite")
                    hint: "F"
                    onClicked: view.hub.toggleFavorite(view.current.name)
                }
                PillButton {
                    visible: view.confirmName === "" && view.current !== null
                    icon: "delete"
                    label: I18n.trFor("wallhavenCarousel", "Delete")
                    hint: "Del"
                    danger: true
                    onClicked: view.startDelete()
                }
                PillButton {
                    visible: view.confirmName !== ""
                    icon: "delete"
                    label: I18n.trFor("wallhavenCarousel", "Move to the Trash")
                    hint: "Enter"
                    danger: true
                    onClicked: view.confirmDelete()
                }
                PillButton {
                    visible: view.confirmName !== ""
                    label: I18n.trFor("wallhavenCarousel", "Cancel")
                    hint: "Esc"
                    onClicked: view.confirmName = ""
                }
            }
        }

        StyledText {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            text: I18n.trFor("wallhavenCarousel", "← → browse    Enter use    F favorite    Del delete    / search    C filters (, . color  T tag)    Tab favorites only    R favorites shuffle    A add    Esc close")
            color: Theme.surfaceText
            opacity: 0.4
            font.pixelSize: Theme.fontSizeSmall
        }
    }
}
