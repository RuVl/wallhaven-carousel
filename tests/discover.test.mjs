import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import { test } from 'node:test';

const qml = readFileSync(new URL('../DiscoverView.qml', import.meta.url), 'utf8');

// Exercise the production functions with a fake model and process runner.
function discovery(overrides = {}) {
    const calls = [];
    const data = Array.from({ length: 12 }, (_, i) => ({ wid: String(i), fileName: `wallhaven-${i}.jpg`, full: `https://w.wallhaven.cc/${i}.jpg` }));
    const state = {
        hub: { apiKey: '', previewDir: '/cache/preview', previewScript: '/plugin/preview-cache.sh', userAgent: 'test-agent' },
        api: 'https://wallhaven.cc/api/v1', query: '', categories: '111', purity: '111', sorting: 'toplist', topRange: '1M', atleast: '', seed: '',
        previewing: true, grid: { currentIndex: 0 }, results: { count: data.length, get: i => data[i] },
        cachedFull: {}, fetchingFull: {}, failedFull: {}, previewQueue: [], cacheMinutes: 30,
        Proc: { runCommand: (...args) => calls.push(args) },
        I18n: { trFor: (_id, text) => text },
        ...overrides,
    };
    state.view = state;
    vm.createContext(state);
    for (const match of qml.matchAll(/^    function (\w+)\(([^)]*)\) \{\n([\s\S]*?)^    \}/gm)) {
        vm.runInContext(`function ${match[1]}(${match[2]}) {\n${match[3]}\n}`, state);
    }
    return { state, calls };
}

test('no key keeps SFW; all seven toplist periods reach the API URL', () => {
    const { state } = discovery();
    for (const period of ['1d', '3d', '1w', '1M', '3M', '6M', '1y']) {
        state.topRange = period;
        const url = new URL(state.url(1));
        assert.equal(url.searchParams.get('purity'), '100');
        assert.equal(url.searchParams.get('topRange'), period);
        assert.equal(url.searchParams.has('apikey'), false);
    }
    state.hub.apiKey = 'fake-test-key';
    state.purity = '010';
    assert.equal(new URL(state.url(2)).searchParams.get('purity'), '010');
    assert.equal(state.explain('HTTP 401'), 'Wallhaven rejected the API key. Check it in the plugin settings.');
});

test('fast navigation keeps at most three active downloads and replaces queued neighbors', () => {
    const { state, calls } = discovery();
    state.prefetchAround();
    assert.equal(calls.length, 2);
    state.grid.currentIndex = 3;
    state.prefetchAround();
    assert.equal(calls.length, 3);
    state.grid.currentIndex = 9;
    state.prefetchAround();
    assert.equal(calls.length, 3);
    assert.equal(Object.keys(state.fetchingFull).length, 3);
    calls[0][2]('', 0);
    assert.equal(calls.length, 4);
    assert.equal(calls[3][0], 'wallhavenCarousel.preview.9');
    assert.equal(Object.keys(state.fetchingFull).length, 3);
    state.previewing = false;
    state.prefetchAround();
    calls[1][2]('', 0);
    assert.equal(calls.length, 4);
});

test('failed previews are not cached and can be retried', () => {
    const { state, calls } = discovery({ previewing: false });
    state.fetchFull(2);
    calls[0][2]('', 1);
    assert.equal(state.failedFull['2'], true);
    assert.equal(state.cachedFull['2'], undefined);
    assert.equal(state.fetchingFull['2'], undefined);
    state.fetchFull(2);
    assert.equal(state.failedFull['2'], undefined);
    calls[1][2]('', 0);
    assert.equal(state.isCached('2'), true);
    assert.equal(state.fullSource(state.results.get(2)), 'file:///cache/preview/wallhaven-2.jpg');
});

// A results model that really stores rows, for the search functions.
function searching(overrides = {}) {
    const rows = [];
    const saved = {};
    const list = (name) => JSON.parse(new RegExp(`property var ${name}: (\\[.*\\])`).exec(qml)[1]);
    const made = discovery({
        previewing: false, theme: '', themes: list('themes'), mixSize: 4, mixOrder: [], beforeTheme: null, serial: 0, page: 1, lastPage: 1, loading: false, errorText: '', loaded: false,
        themeExclude: /themeExclude: '(.*)'/.exec(qml)[1],
        results: { get count() { return rows.length; }, get: i => rows[i], append: r => rows.push(r), clear: () => { rows.length = 0; } },
        ...overrides,
    });
    made.state.hub.saveData = (key, value) => { saved[key] = value; };
    return { ...made, rows, saved };
}
const answer = (ids, meta = {}) => JSON.stringify({ data: ids.map(id => ({ id, path: `https://w.wallhaven.cc/${id}.jpg` })), meta });
const params = call => new URL(call[1].at(-1)).searchParams;
const fetchCommand = { fetch: url => ['fetch', url] };

test('a theme searches its tag at random and is remembered; a typed search replaces it', () => {
    const { state, calls, saved } = searching();
    Object.assign(state.hub, fetchCommand);
    state.pickTheme('forest');
    assert.equal(saved.theme, 'forest');
    assert.equal(calls.length, 1);
    assert.match(params(calls[0]).get('q'), /^\+forest -anime .*-"video game"/);
    assert.equal(params(calls[0]).get('sorting'), 'random');
    assert.equal(params(calls[0]).get('categories'), '101');
    state.searchFor('red car');
    assert.equal(saved.theme, '');
    assert.equal(params(calls[1]).get('q'), 'red car');
    assert.equal(params(calls[1]).has('ratios'), false);
    assert.equal(params(calls[1]).get('sorting'), 'toplist');
    assert.equal(params(calls[1]).get('categories'), '111');
});

test('a remembered theme is applied on opening, and picking it again turns it off', () => {
    const { state, calls, saved } = searching({ theme: 'city' });
    Object.assign(state.hub, fetchCommand);
    state.enter();
    assert.match(params(calls[0]).get('q'), /^\+city /);
    assert.equal(params(calls[0]).get('sorting'), 'random');
    state.pickTheme('city');
    assert.equal(saved.theme, '');
    assert.equal(params(calls[1]).has('q'), false);
    assert.equal(params(calls[1]).get('sorting'), 'toplist');
});

test('switching between themes still goes back to the filters from before', () => {
    const { state } = searching();
    Object.assign(state.hub, fetchCommand);
    state.pickTheme('forest');
    state.pickTheme('mix');
    state.pickTheme('mix');
    assert.equal(state.sorting, 'toplist');
    assert.equal(state.categories, '111');
});

test('a mix with nothing to show reports its failures, and goes on past empty themes', () => {
    const { state, calls, rows } = searching();
    Object.assign(state.hub, fetchCommand);
    state.pickTheme('mix');
    for (const [i, call] of calls.entries())
        call[2](i === 0 ? answer([]) : 'HTTP 429', i === 0 ? 0 : 1);
    assert.match(state.errorText, /rate limiting/);
    state.loadMore();
    assert.equal(calls.length, 8);
    for (const call of calls.slice(4))
        call[2](answer([]), 0);
    assert.equal(state.errorText, '');
    assert.equal(state.lastPage, 2);
    state.loadMore();
    assert.equal(params(calls[8]).get('q').split(' ')[0].slice(1), state.mixOrder[4]);
    for (const call of calls.slice(8))
        call[2](answer(['late']), 0);
    assert.deepEqual(rows.map(r => r.wid), ['late']);
});

test('the mix interleaves different tags, drops repeats and goes through every theme', () => {
    const { state, calls, rows } = searching();
    Object.assign(state.hub, fetchCommand);
    state.pickTheme('mix');
    assert.equal(calls.length, 4);
    calls[1][2](answer(['b1', 'shared']), 0);
    calls[3][2]('HTTP 429', 1);
    calls[0][2](answer(['a1', 'a2']), 0);
    assert.equal(rows.length, 0);
    calls[2][2](answer(['shared']), 0);
    assert.deepEqual(rows.map(r => r.wid), ['a1', 'b1', 'shared', 'a2']);
    assert.equal(state.errorText, '');
    assert.equal(state.grid.currentIndex, 0);

    for (const page of [2, 3]) {
        state.loadMore();
        for (const [i, call] of calls.slice(-4).entries())
            call[2](answer([`p${page}-${i}`]), 0);
    }
    const asked = calls.map(c => params(c).get('q').split(' ')[0].slice(1));
    assert.deepEqual([...asked.slice(0, 10)].sort(), [...state.themes].sort());
    assert.deepEqual(calls.map(c => params(c).get('page')), [...Array(10).fill('1'), '2', '2']);
    assert.equal(state.lastPage, 4);
});

test('answers of a replaced search are ignored, and a failed one can be retried', () => {
    const { state, calls, rows } = searching();
    Object.assign(state.hub, fetchCommand);
    state.pickTheme('mix');
    state.pickTheme('ocean');
    for (const call of calls.slice(0, 4))
        call[2](answer(['old']), 0);
    assert.equal(rows.length, 0);
    assert.equal(state.loading, true);
    calls[4][2]('HTTP 429', 1);
    assert.match(state.errorText, /rate limiting/);
    state.loadMore();
    assert.equal(calls.length, 6);
    calls[5][2](answer(['new'], { last_page: 3, seed: 'abc' }), 0);
    assert.deepEqual(rows.map(r => r.wid), ['new']);
    state.loadMore();
    assert.equal(params(calls[6]).get('seed'), 'abc');
    assert.equal(params(calls[6]).get('page'), '2');
});

test('every theme has a button', () => {
    const buttons = [...qml.matchAll(/v: "(\w+)"/g)].map(m => m[1]);
    for (const theme of ['mix', ...searching().state.themes])
        assert.ok(buttons.includes(theme), theme);
});

test('tags belong to the wallpaper they were asked for, and are asked for once', () => {
    const { state, calls } = discovery({ details: {}, fetchingDetail: {}, previewing: false });
    Object.assign(state.hub, fetchCommand);
    const tagged = name => JSON.stringify({ data: { tags: [{ name }] } });
    state.fetchDetail('1');
    state.fetchDetail('2');
    state.fetchDetail('1');
    assert.equal(calls.length, 2);
    calls[0][2](tagged('first'), 0);
    calls[1][2](tagged('second'), 0);
    assert.deepEqual([...state.details['1'].tags], ['first']);
    assert.deepEqual([...state.details['2'].tags], ['second']);
    state.fetchDetail('1');
    assert.equal(calls.length, 2);
    assert.deepEqual(calls.map(c => c[0]), ['', '']);
    state.fetchDetail('3');
    calls[2][2]('HTTP 429', 1);
    state.fetchDetail('3');
    assert.equal(calls.length, 4);
});

test('the original is decoded at the size that fills the screen', () => {
    const { state } = discovery({ preview: { width: 1920, height: 1080 }, Screen: { devicePixelRatio: 1 } });
    assert.equal(state.decodeWidth('3840x2160'), 1920);
    assert.equal(state.decodeWidth('5120x1440'), 3840);
    assert.equal(state.decodeWidth('2160x3840'), 1920);
    assert.equal(state.decodeWidth('1280x720'), 1280);
    state.Screen.devicePixelRatio = 2;
    assert.equal(state.decodeWidth('7680x4320'), 3840);
});
