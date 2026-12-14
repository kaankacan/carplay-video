// Run with node --test Tests/car-video-focus.test.cjs. No requests, cookies or live media.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const vm = require('node:vm');

const file = readFileSync(join(__dirname, '../App/CarPlay/Browser/CarVideoFocus.swift'), 'utf8');
const source = file.split('private static let script = #"""')[1].split('"""#')[0]
    .replaceAll('__CARPLAYVIDEO_PLAY__', '"Play"').replaceAll('__CARPLAYVIDEO_TOKEN__', 'fixture').replaceAll('__CARPLAYVIDEO_FIXTURE__', '""');

function fixture({address = 'https://www.youtube.com/watch?v=abc', readyState = 'loading'} = {}) {
    const events = new Map(), messages = [], timers = new Map(), buttons = [];
    let sequence = 0, observer;
    const listen = (name, fn) => events.set(name, [...events.get(name) ?? [], fn]);
    const remove = (name, fn) => events.set(name, (events.get(name) ?? []).filter(f => f !== fn));
    class Element {
        constructor() {
            this.isConnected = true;
            this.attrs = {};
            this.style = {
                setProperty: (key, value) => this.attrs[key] = value,
                getPropertyValue: key => this.attrs[key],
                getPropertyPriority: () => 'important'
            };
        }
        closest() { return null; }
        getAttribute() { return null; }
        removeAttribute() { this.attrs = {}; }
        remove() { this.isConnected = false; }
        addEventListener(name, fn) { this[name] = fn; }
    }
    class HTMLVideoElement extends Element {
        paused = true;
        videoWidth = 1920;
        videoHeight = 1080;
        plays = 0;
        played = {length: 0};
        closest(selector) {
            if (selector.includes('#movie_player')) {
                return {matches: () => this.ad, querySelectorAll: () => []};
            }
            return null;
        }
        async play() { this.plays++; this.paused = false; }
    }
    const video = new HTMLVideoElement();
    const url = new URL(address);
    const doc = {
        readyState,
        visibilityState: 'hidden',
        body: {appendChild: node => buttons.push(node)},
        querySelector: selector => selector.includes('video') ? video : null,
        querySelectorAll: selector => selector.includes('video') ? [video] : [],
        createElement: () => new Element(),
        addEventListener: listen, removeEventListener: remove
    };
    const context = {
        document: doc, location: url, Element, HTMLElement: Element, HTMLVideoElement, URL,
        MutationObserver: class {
            constructor(handler) { observer = handler; }
            observe() {}
            disconnect() {}
        },
        addEventListener: listen, removeEventListener: remove, scrollTo() {},
        setTimeout: (callback, delay) => { timers.set(++sequence, {callback, delay}); return sequence; },
        clearTimeout: key => timers.delete(key),
        performance: {now: () => 300}, webkit: {messageHandlers: {
            carPlayVideoCarVideoFocus: {postMessage: value => messages.push(value)}
        }}
    };
    context.window = context;
    context.top = context;
    vm.runInNewContext(source, context);
    function send(name, event = {}) { for (const fn of events.get(name) ?? []) fn({type: name, ...event}); }
    function run(ms) {
        for (const [key, timer] of [...timers]) {
            if (timer.delay === ms && timers.delete(key)) timer.callback();
        }
    }
    function clickVideo(trusted = true) {
        const link = new Element();
        link.href = url.href;
        link.closest = query => query === 'a[href]' ? link : null;
        send('click', {isTrusted: trusted, target: link});
        run(0);
    }
    return { video, doc, timers, buttons, messages, url, send, run, clickVideo,
        focus: context.__carPlayVideoCarVideoFocus, mutate: records => observer(records) };
}

test('YouTube controls use valid quoted labels inside the injected script', () => {
    assert.doesNotMatch(source, /String\(localized:/);
    for (const label of ['Full screen', 'Tam ekran', 'Play', 'Oynat']) {
        assert.ok(source.includes('button[aria-label="' + label + '"]'), label);
    }
    const f = fixture();
    f.video.paused = false;
    f.video.closest = query => query.includes('button[aria-label="Tam ekran"]') ? f.video : null;
    let prevented = false;
    f.send('click', {isTrusted: true, target: f.video, preventDefault() { prevented = true; },
        stopImmediatePropagation() {}});
    assert.equal(prevented, true);
    assert.equal(f.messages.at(-1)?.event, 'fullscreenIntent');
});

test('stalled watch link offers a real tap, never autoplay', () => {
    const f = fixture();
    f.clickVideo();
    f.run(2400);
    assert.equal(f.buttons.length, 1);
    assert.equal(f.video.plays, 0);
    f.buttons[0].click({isTrusted: true});
    assert.equal(f.video.plays, 1);
    assert.equal(f.buttons[0].isConnected, false);
});

test('a restored watch document can request a real tap without a link click', () => {
    const f = fixture();
    f.send('DOMContentLoaded');
    f.run(2400);
    assert.equal(f.buttons.length, 1);
    assert.match(f.buttons[0].textContent, /Play/);
    f.buttons[0].click({isTrusted: false});
    assert.equal(f.video.plays, 0);
    f.buttons[0].click({isTrusted: true});
    assert.equal(f.video.plays, 1);
    assert.equal(f.buttons[0].isConnected, false);
});

test('late player creation is bounded and a changed document cancels pending work', () => {
    for (const outcome of ['mounted', 'timeout', 'navigated']) {
        const f = fixture({readyState: 'complete'});
        f.video.isConnected = false;
        f.run(2400);
        assert.equal(f.buttons.length, 0);
        if (outcome === 'navigated') f.send('yt-navigate-start');
        if (outcome !== 'timeout') f.video.isConnected = true;
        for (let i = 0; i < 8; ++i) f.run(1000);
        assert.equal(f.buttons.length, Number(outcome === 'mounted'));
        assert.equal(f.video.plays, 0);
        f.run(12000);
        assert.equal(f.timers.size, 0);
    }
});

test('fresh watch recovery ignores stopped, previously played, ad, playing and unrelated pages', () => {
    for (const reason of ['pause', 'played', 'ad', 'playing', 'ended', 'error', 'pagehide', 'disposed']) {
        const f = fixture({readyState: 'complete'});
        if (reason === 'pause') f.send('pause', {isTrusted: true, target: f.video});
        if (reason === 'played') f.video.played.length = 1;
        if (reason === 'ad') f.video.ad = true;
        if (reason === 'playing') f.video.paused = false;
        if (reason === 'ended') f.video.ended = true;
        if (reason === 'error') f.video.error = {code: 4};
        if (reason === 'pagehide') f.send('pagehide');
        if (reason === 'disposed') f.focus.disposeAll();
        f.run(2400);
        assert.equal(f.buttons.length, 0, reason);
        assert.equal(f.video.plays, 0);
    }
    for (const address of ['https://www.youtube.com/', 'https://example.com/watch?v=abc', 'https://m.youtube.com/watch']) {
        const f = fixture({address, readyState: 'complete'});
        f.run(2400);
        assert.equal(f.buttons.length, 0);
    }
});

test('a stale prompt cannot start a new video or an ad', () => {
    for (const reason of ['changed', 'replaced', 'ad', 'paused', 'expired', 'disposed']) {
        const f = fixture({readyState: 'complete'});
        f.run(2400);
        const button = f.buttons[0];
        if (reason === 'changed') f.url.search = '?v=other';
        if (reason === 'replaced') f.doc.querySelector = () => null;
        if (reason === 'ad') f.video.ad = true;
        if (reason === 'paused') f.send('pause', {isTrusted: true, target: f.video});
        if (reason === 'expired') f.run(12000);
        if (reason === 'disposed') f.focus.disposeAll();
        button.click({isTrusted: true});
        assert.equal(f.video.plays, 0, reason);
        assert.equal(button.isConnected, false);
    }
});

test('a pause before DOM readiness and navigation before link dispatch cancel pending offers', () => {
    const f = fixture();
    f.send('pause', {isTrusted: true, target: f.video});
    f.send('DOMContentLoaded');
    f.run(2400);
    assert.equal(f.buttons.length, 0);
    const link = {href: f.url.href};
    f.video.closest = query => query === 'a[href]' ? link : null;
    f.send('click', {isTrusted: true, target: f.video});
    f.send('pagehide');
    f.run(0);
    f.run(2400);
    assert.equal(f.buttons.length, 0);
    assert.equal(f.timers.size, 0);
});

test('a rejected gesture offers another tap without replaying or outliving the document', async () => {
    for (const navigate of [false, true]) {
        const f = fixture({readyState: 'complete'});
        f.run(2400);
        f.video.play = () => { f.video.plays++; return Promise.reject(new Error('not ready')); };
        f.buttons[0].click({isTrusted: true});
        if (navigate) f.send('yt-navigate-start');
        await Promise.resolve();
        f.run(600);
        assert.equal(f.buttons.length, navigate ? 1 : 2);
        assert.equal(f.video.plays, 1);
    }
});

for (const reason of ['ad', 'playing', 'navigation', 'untrusted', 'different watch', 'disposed']) {
    test('skip the extra play button for ' + reason, () => {
        const f = fixture();
        f.clickVideo(reason !== 'untrusted');
        if (reason === 'ad') f.video.ad = true;
        if (reason === 'playing') f.video.paused = false;
        if (reason === 'navigation') f.send('yt-navigate-start');
        if (reason === 'different watch') f.url.search = '?v=xyz';
        if (reason === 'disposed') f.focus.disposeAll();
        f.run(2400);
        assert.equal(f.buttons.length, 0);
        assert.equal(f.video.plays, 0);
    });
}

test('projected player focus coalesces 1000 mutations and cancels pending layout on return', () => {
    const f = fixture();
    f.video.paused = false;
    assert.equal(f.focus.probe('first', 500000), 'youtube-focused');
    f.video.attrs.width = '12px';
    for (let n = 0; n < 1000; n++) f.mutate([{type: 'attributes', target: f.video}]);
    assert.equal(f.timers.size, 1);
    f.run(32);
    assert.equal(f.video.attrs.width, '100vw');
    f.video.attrs.width = '8px';
    f.mutate([{type: 'attributes', target: f.video}]);
    f.send('yt-navigate-start');
    assert.equal(f.timers.size, 0);
    assert.equal(f.messages.at(-1).event, 'released');
    assert.equal(f.video.attrs.width, undefined);
    assert.equal(f.video.paused, false);
});
