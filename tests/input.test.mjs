import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import { test } from 'node:test';

const Qt = { Key_A: 0x41, Key_Z: 0x5a, Key_Period: 0x2e, NoScrollPhase: 0 };
const input = vm.createContext({ Qt });
vm.runInContext(readFileSync(new URL('../input.js', import.meta.url), 'utf8').replace('.pragma library', ''), input);

const key = (key, nativeScanCode) => String.fromCharCode(input.latinKey({ key, nativeScanCode }));

test('shortcuts follow the physical key in a Russian layout', () => {
    // key codes as Qt reports them with the ru layout
    const typed = { F: [0x410, 41], D: [0x412, 40], H: [0x420, 43], L: [0x414, 46], C: [0x421, 54], R: [0x41a, 27], A: [0x424, 38], T: [0x415, 28], Y: [0x41d, 29], N: [0x422, 57], ',': [0x411, 59], '.': [0x42e, 60], '/': [0x2e, 61] };
    for (const [latin, [code, scan]] of Object.entries(typed))
        assert.equal(key(code, scan), latin);
});

test('Latin layouts and special keys are left alone', () => {
    assert.equal(key(0x46, 41), 'F');
    assert.equal(key(0x41, 24), 'A'); // AZERTY: A sits where QWERTY has Q
    assert.equal(key(0x2e, 60), '.');
    assert.equal(key(0x2e, 61), '.'); // Turkish: the period is on the slash key
    assert.equal(input.latinKey({ key: 0x01000000, nativeScanCode: 9 }), 0x01000000); // Escape
    assert.equal(input.latinKey({ key: 0x44a, nativeScanCode: 0 }), 0x44a);
});

function scroll(events) {
    let rest = 0, total = 0;
    for (const e of events) {
        const r = input.wheelSteps(rest, { phase: 0, pixelDelta: { x: 0, y: 0 }, angleDelta: { x: 0, y: 0 }, ...e });
        rest = r.rest;
        total += r.steps;
    }
    return total;
}
const angle = (y, x = 0) => ({ angleDelta: { x, y } });
const finger = y => ({ phase: 2, pixelDelta: { x: 0, y }, angleDelta: { x: 0, y: y * 3 } });

test('one notch is one card, whether it comes whole or in pieces', () => {
    assert.equal(scroll([angle(-120)]), 1);
    assert.equal(scroll([angle(120)]), -1);
    assert.equal(scroll(Array(8).fill(angle(-15))), 1);
    assert.equal(scroll([angle(0, -120)]), 1);
    assert.equal(scroll([angle(0)]), 0);
});

test('a touchpad steps once per 40 px, and turning back starts over', () => {
    assert.equal(scroll(Array(20).fill(finger(-4))), 2);
    assert.equal(scroll([finger(-39), finger(39)]), 0);
    assert.equal(scroll([finger(-39), finger(40)]), -1);
});
