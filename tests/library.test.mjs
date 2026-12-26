import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import { test } from 'node:test';

// The production functions of one QML file, over a fake state.
function load(file, state) {
    const qml = readFileSync(new URL(`../${file}`, import.meta.url), 'utf8');
    vm.createContext(state);
    for (const [, name, args, body] of qml.matchAll(/^    function (\w+)\(([^)]*)\)[^{\n]*\{\n([\s\S]*?)^    \}/gm))
        vm.runInContext(`function ${name}(${args}) {\n${body}\n}`, state);
    return state;
}

const timer = () => ({ running: false, interval: 0, start() { this.running = true; }, restart() { this.running = true; } });

function hub(overrides = {}) {
    const calls = [];
    const shown = [];
    const saved = [];
    const names = ['alpha.jpg', 'beta.jpg', 'gamma.jpg'];
    const state = {
        calls, shown, saved, names, nameSet: Object.fromEntries(names.map(n => [n, true])),
        folder: '/walls', folderFound: true, _listed: '/walls', folderModel: { folder: 'file:///walls' },
        favorites: [], favoriteSet: {}, tags: {}, tagsUnsaved: false, tagQueue: [], tagBusy: false,
        overlayVisible: false, mode: 'library', apiKey: '', userAgent: 'test-agent', favoritesIntervalMin: 60, shuffledAt: 0,
        _shownPick: 0, _waiting: null, tagsRefused: {}, downloading: {}, downloadScript: '/plugin/download.sh', previewDir: '/cache/preview', _pick: 0, _seq: 0,
        tagNext: timer(), tagSave: timer(), scanTimer: timer(),
        pluginId: 'wallhavenCarousel', pluginData: {}, pluginService: { savePluginData: (id, key, value) => saved.push([key, value]) },
        Quickshell: { screens: [{ name: 'eDP-1' }, { name: 'HDMI-A-1' }], env: () => '/home/me' },
        SessionData: {
            perMonitorWallpaper: false, wallpaperPath: '/walls/alpha.jpg', wallpaperCyclingEnabled: false, monitors: {},
            setWallpaper(path) { shown.push(path); this.wallpaperPath = path; },
            setMonitorWallpaper(screen, path) { shown.push(`${screen} ${path}`); this.monitors[screen] = path; },
            getMonitorWallpaper(screen) { return this.monitors[screen] ?? this.wallpaperPath; },
        },
        DMSService: { capabilities: [] },
        ToastService: { showError: (...a) => calls.push(['toast', ...a]), showInfo() {} },
        I18n: { trFor: (_id, text) => ({ arg: () => text }) },
        Proc: { runCommand: (id, command, callback) => calls.push({ id, command, callback }) },
        downloaded() {},
        ...overrides,
    };
    state.root = state;
    Object.defineProperty(state, 'currentName', { get: () => state.baseName(state.SessionData.wallpaperPath) });
    return load('WallhavenCarousel.qml', state);
}
const item = wid => ({ wid, full: `https://w.wallhaven.cc/${wid}.jpg`, fileName: `wallhaven-${wid}.jpg` });
const path = wid => `/walls/wallhaven-${wid}.jpg`;

test('a slow download does not replace what was chosen after it', () => {
    const h = hub();
    h.download(item('big'), true, false);
    h.download(item('small'), true, false);
    h.calls[1].callback('', 0);
    h.calls[0].callback('', 0);
    assert.deepEqual(h.shown, [path('small')]);

    const picked = hub();
    picked.download(item('big'), true, true);
    picked.apply('gamma.jpg');
    picked.calls[0].callback('', 0);
    assert.deepEqual(picked.shown, ['/walls/gamma.jpg']);
    assert.deepEqual([...picked.favorites], ['wallhaven-big.jpg']);
});

test('when the latest choice fails to download, the one before it is used', () => {
    for (const failsFirst of [true, false]) {
        const h = hub();
        h.download(item('a'), true, false);
        h.download(item('b'), true, false);
        const [a, b] = h.calls;
        for (const step of failsFirst ? [() => b.callback('', 1), () => a.callback('', 0)] : [() => a.callback('', 0), () => b.callback('', 1)])
            step();
        assert.deepEqual(h.shown, [path('a')]);
    }
    const h = hub();
    h.download(item('a'), true, false);
    h.apply('gamma.jpg');
    h.download(item('b'), true, false);
    h.calls[0].callback('', 0);
    h.calls[1].callback('', 1);
    assert.deepEqual(h.shown, ['/walls/gamma.jpg']);
});

test('a key pressed during a download counts once it ends', () => {
    const h = hub();
    h.download(item('a'), false, false);
    h.download(item('a'), true, true);
    assert.equal(h.calls.length, 1);
    h.calls[0].callback('', 0);
    assert.deepEqual(h.shown, [path('a')]);
    assert.deepEqual([...h.favorites], ['wallhaven-a.jpg']);
    assert.deepEqual(Object.keys(h.downloading), []);
});

test('a shuffle in between does not cancel the download that was asked for', () => {
    const h = hub({ favorites: ['beta.jpg'] });
    h.download(item('a'), true, false);
    h.shuffleIfDue(3600000);
    h.calls[0].callback('', 0);
    assert.deepEqual(h.shown, ['/walls/beta.jpg', path('a')]);
});

test('the shuffle goes by the clock', () => {
    const h = hub({ favorites: ['beta.jpg', 'gamma.jpg'], shuffledAt: 1000 });
    h.shuffleIfDue(1000 + 3599999);
    assert.equal(h.shown.length, 0);
    h.shuffleIfDue(1000 + 3600000);
    h.shuffleIfDue(1000 + 3620000);
    assert.equal(h.shown.length, 1);
    h.shuffleIfDue(5000); // the clock was set back
    h.shuffleIfDue(5000 + 3600000);
    assert.equal(h.shown.length, 2);
});

test('deleting replaces the wallpaper only where it is in use', () => {
    const one = hub();
    one.deleteWallpaper('beta.jpg', 'gamma.jpg');
    assert.deepEqual(one.shown, []);
    one.deleteWallpaper('alpha.jpg', 'beta.jpg');
    assert.deepEqual(one.shown, ['/walls/beta.jpg']);

    const two = hub();
    two.SessionData.perMonitorWallpaper = true;
    two.SessionData.monitors = { 'eDP-1': '/walls/beta.jpg', 'HDMI-A-1': '/walls/gamma.jpg' };
    two.deleteWallpaper('alpha.jpg', 'gamma.jpg');
    assert.deepEqual(two.shown, []);
    two.deleteWallpaper('beta.jpg', 'gamma.jpg');
    assert.deepEqual(two.shown, ['eDP-1 /walls/gamma.jpg']);
});

test('tags: a rate limit or no connection waits and keeps the file, a deleted one is not asked for again', () => {
    const h = hub({ names: ['wallhaven-a.jpg', 'wallhaven-b.jpg', 'plain.jpg'] });
    h.queueTags();
    assert.equal(h.calls.length, 1);
    h.calls[0].callback('HTTP 429', 1);
    assert.equal(h.tagNext.interval, 60000);
    assert.deepEqual([...h.tagQueue.map(t => t.wid)], ['a', 'b']);
    h.queueTags(); // another file appeared meanwhile
    assert.equal(h.calls.length, 1);
    h.nextTag();
    h.calls[1].callback('dial tcp: no route to host', 1);
    assert.equal(h.tagNext.interval, 300000);
    h.nextTag();
    h.calls[2].callback('HTTP 404', 1);
    assert.deepEqual([...h.tags['wallhaven-a.jpg']], []);
    h.nextTag();
    h.calls[3].callback(JSON.stringify({ data: { tags: [{ name: 'sea' }] } }), 0);
    assert.deepEqual([...h.tags['wallhaven-b.jpg']], ['sea']);
    h.queueTags();
    assert.equal(h.tagQueue.length, 0);

    const refused = hub({ names: ['wallhaven-nsfw.jpg'] });
    refused.queueTags();
    refused.calls[0].callback('HTTP 401', 1);
    refused.tagNext.running = false;
    refused.queueTags();
    assert.equal(refused.calls.length, 1);
    assert.equal(refused.tags['wallhaven-nsfw.jpg'], undefined);
});

test('tags are saved together, and settings reloaded in between do not undo them', () => {
    const h = hub();
    h.setTags('a.jpg', ['sea']);
    h.setTags('b.jpg', ['sky']);
    assert.equal(h.saved.length, 0);
    assert.equal(h.tagSave.running, true);
    h.pluginData = { tags: {} };
    h.loadTags();
    assert.deepEqual(Object.keys(h.tags), ['a.jpg', 'b.jpg']);
    h.saveTags();
    h.saveTags();
    assert.equal(h.saved.length, 1);
    assert.deepEqual(Object.keys(h.saved[0][1]), ['a.jpg', 'b.jpg']);
});

test('tags wait while the user is searching', () => {
    const h = hub({ names: ['wallhaven-a.jpg'], overlayVisible: true, mode: 'discover' });
    h.queueTags();
    assert.equal(h.calls.length, 0);
    assert.equal(h.tagNext.running, true);
});

test('a missing folder is empty, and is listed once it appears', () => {
    const files = ['one.jpg'];
    const h = hub({ folder: '/later', _listed: '', folderFound: false, analyzeTimer: timer(), tagTimer: timer(), folderModel: { folder: '', count: 1, get: i => files[i] } });
    h.checkFolder();
    h.calls[0].callback('', 1);
    h.scan();
    assert.deepEqual([...h.names], []);
    h.checkFolder();
    h.calls[1].callback('', 0);
    assert.equal(h.folderModel.folder, 'file:///later');
    h.scan();
    assert.deepEqual([...h.names], ['one.jpg']);
    // A slow disk is not a missing folder
    h.checkFolder();
    h.calls[2].callback('', 124);
    assert.equal(h.folderFound, true);
    // Removed and created again: the model has to be given the folder anew
    h.folderModel.count = 0;
    let given = 0;
    Object.defineProperty(h.folderModel, 'folder', { set: () => { given++; } });
    h.checkFolder();
    h.calls[3].callback('', 0);
    assert.equal(given, 2);
});

test('a folder name can hold characters that mean something in a URL', () => {
    const h = hub({ folder: '/my walls/50%25 #1?', _listed: '' });
    h.checkFolder();
    h.calls[0].callback('', 0);
    // As Qt reads it: decoded to a path, which is taken for a URL once more
    const once = decodeURIComponent(new URL(h.folderModel.folder).pathname);
    assert.equal(decodeURIComponent(new URL(once, 'file:///').pathname), h.folder);
});

function library(names, shown) {
    return load('LibraryView.qml', { hub: { names }, entries: shown.map(name => ({ name })) });
}

test('the replacement is next to the deleted wallpaper, wherever the selection is', () => {
    const names = ['alpha.jpg', 'beta.jpg', 'gamma.jpg'];
    assert.equal(library(names, names).neighbour('alpha.jpg'), 'beta.jpg');
    assert.equal(library(names, names).neighbour('gamma.jpg'), 'beta.jpg');
    assert.equal(library(names, ['alpha.jpg', 'gamma.jpg']).neighbour('alpha.jpg'), 'gamma.jpg');
    assert.equal(library(names, ['beta.jpg']).neighbour('beta.jpg'), 'gamma.jpg');
    assert.equal(library(['alpha.jpg'], ['alpha.jpg']).neighbour('alpha.jpg'), '');
});
