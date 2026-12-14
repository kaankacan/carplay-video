// Offline test of the actual isolated WebKit script, with a virtual clock.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const vm = require('node:vm');

const file = readFileSync(join(__dirname, '../App/CarPlay/Browser/CarBrowserMedia.swift'), 'utf8');
const script = file.split('private final class WindowMediaStart:')[1]
    .split('private static let source = #"""')[1].split('"""#')[0];

const probe = file.split('private static let progressCheck = #"""')[1].split('"""#')[0];

function fixture(address = 'https://www.youtube.com/watch?v=sample') {
    const messages = [], timers = new Map();
    let now = 0, serial = 0;
    function target() {
        const handlers = new Map();
        return {
            addEventListener(name, fn) { handlers.set(name, [...handlers.get(name) ?? [], fn]); },
            removeEventListener(name, fn) { handlers.set(name, (handlers.get(name) ?? []).filter(h => h !== fn)); },
            send(name, data = {}) { for (const fn of handlers.get(name) ?? []) fn({type: name, ...data}); }
        };
    }
    const player = {
        ad: null,
        matches(selector) { return !!this.ad && selector.split(', ').includes(this.ad); },
        contains(video) { return video.player === this; }
    };
    class HTMLMediaElement {
        paused = false;
        muted = false;
        volume = 1;
        play() { assert.fail('The observer must not start playback'); }
        pause() { assert.fail('The observer must not interrupt playback'); }
        load() { assert.fail('The observer must not reload the source'); }
    }
    class HTMLVideoElement extends HTMLMediaElement {
        player = player;
        isConnected = true;
        currentTime = 37;
        closest(selector) { return selector === '#movie_player' ? this.player : null; }
    }
    const video = new HTMLVideoElement();
    const location = new URL(address);
    location.reload = () => assert.fail('The observer must not reload the page');
    const document = {...target(), visibilityState: 'visible'};
    const context = vm.createContext({
        ...target(), document, location, URL, HTMLMediaElement, HTMLVideoElement,
        webkit: {messageHandlers: {carPlayVideoMediaStarted: {postMessage: msg => messages.push(msg)}}},
        setTimeout(fn, delay) { timers.set(++serial, {fn, at: now + delay}); return serial; },
        clearTimeout(id) { timers.delete(id); }
    });
    context.window = context.top = context;
    const inject = () => vm.runInContext(script, context);
    inject();
    function tick(ms) {
        const until = now + ms;
        for (;;) {
            const next = [...timers].filter(([, timer]) => timer.at <= until)
                .sort((a, b) => a[1].at - b[1].at)[0];
            if (!next) break;
            const [id, timer] = next;
            timers.delete(id);
            now = timer.at;
            timer.fn();
        }
        now = until;
    }
    const play = (element = video, isTrusted = true) => document.send('play', {target: element, isTrusted});
    return {messages, timers, video, player, location, document, context, tick, play, inject};
}

test('a trusted stationary YouTube video reports its stall once at eight seconds without reloading', () => {
    const f = fixture();
    f.inject(); // the same bridge may be attached again on the current document
    const url = f.location.href;
    f.play();
    f.tick(7999);
    assert.deepEqual(f.messages, ['start']);
    f.tick(1);
    assert.deepEqual(f.messages, ['start', 'stalled']);
    f.tick(60000);
    assert.equal(f.timers.size, 0);
    assert.deepEqual(f.messages, ['start', 'stalled']);
    assert.equal(f.location.href, url);
    assert.equal(f.video.currentTime, 37);
    assert.equal(f.video.paused, false);
});

test('the retry prompt clears only on real progress of that video, or when leaving it', () => {
    for (const cause of ['timeupdate', 'pause', 'ended', 'emptied', 'pagehide', 'yt-navigate-start']) {
        const f = fixture();
        f.play();
        f.tick(8000);
        const event = {target: f.video, isTrusted: true};
        f.document.send('timeupdate', event); // Repeated timestamp, still stuck.
        f.video.currentTime += 1;
        f.document.send('timeupdate', {...event, isTrusted: false});
        f.document.send('timeupdate', {...event, target: new f.context.HTMLVideoElement()});
        assert.deepEqual(f.messages, ['start', 'stalled']);
        if (cause === 'pagehide' || cause === 'yt-navigate-start') f.context.send(cause);
        else f.document.send(cause, event);
        f.document.send('timeupdate', event);
        f.tick(8000);
        assert.deepEqual(f.messages, ['start', 'stalled', 'cleared'], cause);
        assert.equal(f.timers.size, 0);
    }
});

test('replacement streams and repeated play events never retain a stale retry prompt', () => {
    const f = fixture();
    f.video.currentSrc = 'first';
    f.play();
    f.video.currentSrc = 'second';
    f.tick(8000);
    assert.deepEqual(f.messages, ['start']);
    f.play();
    f.tick(8000);
    f.play();
    f.video.currentTime += 3;
    f.tick(8000);
    assert.deepEqual(f.messages, ['start', 'start', 'stalled', 'cleared', 'start']);
    assert.equal(f.timers.size, 0);
});

test('no playback claim for a synthetic play, a paused video, or a non-media target', () => {
    const f = fixture();
    f.play(f.video, false);
    f.video.paused = true;
    f.play();
    f.play({});
    f.tick(8000);
    assert.deepEqual(f.messages, []);
    assert.equal(f.timers.size, 0);
});

test('silent YouTube previews wait for an audible transition before requesting the route', () => {
    for (const address of ['https://www.youtube.com/', 'https://m.youtube.com/watch?v=sample']) {
        const f = fixture(address);
        f.video.muted = true;
        f.video.volume = 0;
        f.play();
        f.tick(9000);
        assert.deepEqual(f.messages, []);
        assert.equal(f.timers.size, 0);
        const volumeChanged = (isTrusted = true) => f.document.send('volumechange', {target: f.video, isTrusted});
        f.video.muted = false;
        volumeChanged();
        f.video.volume = 0.5;
        volumeChanged(false);
        assert.deepEqual(f.messages, []);
        volumeChanged();
        f.video.volume = 0.8;
        volumeChanged();
        assert.deepEqual(f.messages, ['start']);
        f.video.muted = true;
        f.tick(9000);
        assert.deepEqual(f.messages, ['start']);
    }
});

test('a stale preview or arbitrary volume change cannot reclaim the route', () => {
    for (const state of [{paused: true}, {isConnected: false}, {ended: true}]) {
        const f = fixture();
        f.video.muted = true;
        f.play();
        Object.assign(f.video, state, {muted: false});
        f.document.send('volumechange', {target: f.video, isTrusted: true});
        f.document.send('volumechange', {target: new f.context.HTMLVideoElement(), isTrusted: true});
        assert.deepEqual(f.messages, []);
        assert.equal(f.timers.size, 0);
    }
    const other = fixture('https://video.example/');
    other.video.muted = true;
    other.play();
    assert.deepEqual(other.messages, ['start'], 'Preserve behavior outside YouTube');
});

test('only top-level, non-ad YouTube watch videos get a startup timer', () => {
    for (const address of ['https://example.org/watch?v=a', 'https://notyoutube.com/watch?v=b',
        'https://www.youtube.com/shorts/a', 'https://m.youtube.com/watch']) {
        const f = fixture(address);
        f.play();
        assert.deepEqual(f.messages, ['start']);
        assert.equal(f.timers.size, 0, address);
    }
    for (const setup of [f => f.context.top = {}, f => f.player.ad = '.ad-showing',
        f => f.player.ad = '.ad-interrupting', f => f.video.player = null]) {
        const f = fixture();
        setup(f);
        f.play();
        assert.equal(f.timers.size, 0);
    }
    const f = fixture();
    f.play(new f.context.HTMLMediaElement());
    assert.equal(f.timers.size, 0);
});

test('progress, changed media, interrupted playback and navigation suppress delayed recovery', () => {
    const checks = {
        progress: f => f.video.currentTime += 1,
        rewind: f => f.video.currentTime -= 2,
        paused: f => f.video.paused = true,
        ended: f => f.video.ended = true,
        seeking: f => f.video.seeking = true,
        error: f => f.video.error = {code: 3},
        ad: f => f.player.ad = '.ad-interrupting',
        hidden: f => f.document.visibilityState = 'hidden',
        replaced: f => f.video.player = null,
        detached: f => f.video.isConnected = false,
        changedID: f => f.location.search = '?v=other',
        changedPage: f => f.location.pathname = '/results',
        pagehide: f => f.context.send('pagehide'),
        navigation: f => f.context.send('yt-navigate-start')
    };
    for (const [name, change] of Object.entries(checks)) {
        const f = fixture();
        f.play();
        f.tick(7999);
        change(f);
        f.tick(30000);
        assert.deepEqual(f.messages, ['start'], name);
        assert.equal(f.timers.size, 0, name);
    }
});

test('another play supersedes the previous deadline even if both videos are attached', () => {
    const f = fixture('https://m.youtube.com/watch?v=mobile');
    f.play();
    f.tick(7000);
    f.play(new f.context.HTMLVideoElement());
    assert.equal(f.timers.size, 1);
    f.tick(1000);
    assert.deepEqual(f.messages, ['start', 'start']);
    f.tick(7000);
    assert.deepEqual(f.messages, ['start', 'start', 'stalled']);
    assert.equal(f.timers.size, 0);
});

test('post-channel progress probe distinguishes movement from a stall without touching playback', async () => {
    for (const [name, change, expected] of [
        ['progress', v => v.currentTime += 2, true],
        ['stationary', () => {}, false],
        ['pause', v => v.paused = true, null],
        ['muted', v => v.muted = true, null],
        ['zero volume', v => v.volume = 0, null],
        ['ad', (_, f) => f.player.ad = '.ad-showing', null],
        ['replaced player', v => v.player = null, null],
        ['new source', v => v.currentSrc = 'other', null],
        ['new page', (_, f) => f.location.search = '?v=next', null],
        ['detached', v => v.isConnected = false, null],
        ['hidden', (_, f) => f.document.visibilityState = 'hidden', null]
    ]) {
        const f = fixture();
        Object.assign(f.video, {currentSrc: 'clip', clientWidth: 640, clientHeight: 360});
        const preview = Object.assign(new f.context.HTMLVideoElement(), {clientWidth: 100, clientHeight: 60});
        f.document.querySelectorAll = () => [preview, f.video];
        const result = vm.runInContext('(async () => {' + probe + '})()', f.context);
        change(f.video, f);
        f.tick(4000);
        assert.equal(await result, expected, name);
        assert.deepEqual(f.messages, []);
    }
});

test('YouTube progress ignores a larger muted preview and watches the main player', async () => {
    for (const watch of [true, false]) {
        const f = fixture(watch ? undefined : 'https://www.youtube.com/');
        const preview = Object.assign(new f.context.HTMLVideoElement(), {
            clientWidth: 960, clientHeight: 540, muted: true, player: null
        });
        Object.assign(f.video, {clientWidth: 640, clientHeight: 360});
        f.document.querySelectorAll = () => watch ? [preview, f.video] : [preview];
        const result = vm.runInContext('(async () => {' + probe + '})()', f.context);
        preview.currentTime += 2;
        f.tick(4000);
        assert.equal(await result, watch ? false : null);
    }
});
