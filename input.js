.pragma library

// Latin keys by physical position (xkb key codes), as on a US keyboard.
const ROWS = [[24, "QWERTYUIOP"], [38, "ASDFGHJKL"], [52, "ZXCVBNM,./"]];
const SLASH = 61;
let otherScript = false;

// Shortcuts are named by Latin letters. In a layout without them (Cyrillic,
// Greek) take the letter printed on the same key.
function latinKey(event) {
    const code = event.nativeScanCode;
    const foreign = event.key >= 0x80 && event.key <= 0xFFFF;
    if (event.key >= 0x370 && event.key <= 0xFFFF)
        otherScript = true;
    else if (event.key >= Qt.Key_A && event.key <= Qt.Key_Z)
        otherScript = false;
    // On a Russian keyboard the slash key types a period. So it does on a
    // Turkish one, where it is meant: the last letter typed tells them apart.
    if (!foreign && !(otherScript && event.key === Qt.Key_Period && code === SLASH))
        return event.key;
    for (const [first, keys] of ROWS)
        if (code >= first && code < first + keys.length)
            return keys.charCodeAt(code - first);
    return event.key;
}

const NOTCH = 120;
const TOUCHPAD_STEP = 40; // pixels

// How many cards a wheel event moves: a touchpad or a high-resolution wheel
// sends many small events for one step. `rest` is what earlier ones left over.
function wheelSteps(rest, event) {
    const touchpad = event.phase !== Qt.NoScrollPhase && (event.pixelDelta.x !== 0 || event.pixelDelta.y !== 0);
    const d = touchpad ? event.pixelDelta : event.angleDelta;
    const delta = Math.abs(d.x) > Math.abs(d.y) ? d.x : d.y;
    const step = touchpad ? TOUCHPAD_STEP : NOTCH;
    // Turning back starts over
    const sum = (rest * delta < 0 ? 0 : rest) + delta;
    const steps = Math.trunc(sum / step);
    return {
        steps: -steps,
        rest: sum - steps * step
    };
}
