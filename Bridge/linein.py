"""Ether's transient audio reader for the blue rear jack on Hub's ALC1220."""
import contextlib
import ctypes as c
import errno
import os
from pathlib import Path
import select
import signal
import sys
import time

P, I, U, L, S = c.c_void_p, c.c_int, c.c_uint, c.c_long, c.c_char_p
alsa = c.CDLL("libasound.so.2")


def bind(name, result, *args):
    fn = getattr(alsa, "snd_" + name)
    fn.argtypes, fn.restype = args, result
    return fn


strerror = bind("strerror", S, I)


def check(code, what):
    if code < 0:
        raise RuntimeError(what + ": " + strerror(code).decode())


def allocate(stack, kind):
    ptr = P()
    check(bind(kind + "_malloc", I, c.POINTER(P))(c.byref(ptr)), kind)
    stack.callback(bind(kind + "_free", None, P), ptr)
    return ptr


class Control:
    # ALSA enum, switch or integer volume on the primary capture path.
    def __init__(self, stack, card, name, interface=2):
        self.name = name
        self.card = card
        info = self.info = allocate(stack, "ctl_elem_info")
        value = self.value = allocate(stack, "ctl_elem_value")
        for obj, element in (("info", info), ("value", value)):
            bind("ctl_elem_" + obj + "_set_interface", None, P, I)(element, interface)
            bind("ctl_elem_" + obj + "_set_name", None, P, S)(element, name.encode())
        check(bind("ctl_elem_info", I, P, P)(card, info), name)
        kind = bind("ctl_elem_info_get_type", I, P)(info)
        self.count = bind("ctl_elem_info_get_count", U, P)(info)
        label, fmt = {1: ("boolean", I), 2: ("integer", L), 3: ("enumerated", U)}[kind]
        self.get = bind("ctl_elem_value_get_" + label, fmt, P, U)
        self.set = bind("ctl_elem_value_set_" + label, None, P, U, fmt)
        self.read_value = bind("ctl_elem_read", I, P, P)
        self.names = []
        if kind == 3:
            for index in range(bind("ctl_elem_info_get_items", U, P)(info)):
                bind("ctl_elem_info_set_item", None, P, U)(info, index)
                check(bind("ctl_elem_info", I, P, P)(card, info), name)
                self.names.append(bind("ctl_elem_info_get_item_name", S, P)(info).decode())

    def read(self):
        check(self.read_value(self.card, self.value), self.name)
        return tuple(self.get(self.value, i) for i in range(self.count))

    def write(self, values):
        if len(values) != self.count:
            raise RuntimeError("Unexpected mixer layout.")
        for i, v in enumerate(values):
            self.set(self.value, i, v)
        check(bind("ctl_elem_write", I, P, P)(self.card, self.value), self.name)
        if self.read() != values:
            raise RuntimeError("Could not verify " + self.name)


@contextlib.contextmanager
def mixer():
    if (Path("/proc/asound/card0/id").read_text().strip() != "PCH"
            or "ALC1220 Analog" not in Path("/proc/asound/card0/pcm0c/info").read_text()):
        raise RuntimeError("The expected Hub onboard audio device is unavailable.")
    for node in ["/dev/snd/controlC0", "/dev/snd/pcmC0D0c"]:
        if not os.access(node, os.R_OK | os.W_OK):
            raise RuntimeError("Hub requires sound permissions for " + node + ". See Ether README.")
    with contextlib.ExitStack() as stack:
        card = P()
        check(bind("ctl_open", I, c.POINTER(P), S, I)(c.byref(card), b"hw:PCH", 0), "Hub mixer")
        stack.callback(bind("ctl_close", I, P), card)
        yield (Control(stack, card, "Input Source"), Control(stack, card, "Capture Switch"),
               Control(stack, card, "Capture Volume"), Control(stack, card, "Line Jack", 0))


def verify(source, jack):
    if jack.read() != (1,):
        raise RuntimeError("No cable detected at the blue rear Line In on Hub.")
    if source.read() != (source.names.index("Line"),):
        raise RuntimeError("The input changed. Hub audio has stopped.")


@contextlib.contextmanager
def route(source, switch, volume, jack):
    if jack.read() != (1,) or "Line" not in source.names:
        raise RuntimeError("Connect the scanner to Hub’s blue rear Line In.")
    old_source, old_switch, old_volume = source.read(), switch.read(), volume.read()
    off, on = (0, 0), (1, 1)
    line = (source.names.index("Line"),)
    try:
        switch.write(off)
        source.write(line)
        verify(source, jack)
        # ALC1220 capture gain index 23 is 0 dB (codec offset 0x17).
        volume.write((23, 23))
        switch.write(on)
        verify(source, jack)
        yield
    finally:
        switch.write(off)
        volume.write(old_volume)
        source.write(old_source)
        switch.write(old_switch)


@contextlib.contextmanager
def capture():
    # Opening PCM does not start the ADC. Reserve it before any mixer changes,
    # then start reading only after verifying the hardware source.
    with mixer() as controls:
        device = P()
        check(bind("pcm_open", I, c.POINTER(P), S, I, I)(c.byref(device), b"plughw:PCH,0", 1, 1),
              "Hub capture device")
        try:
            with route(*controls):
                # S16_LE, interleaved, mono, 16 kHz, ALSA resampling, 120 ms buffer.
                check(bind("pcm_set_params", I, P, I, I, U, U, I, U)(
                    device, 2, 3, 1, 16000, 1, 120000), "16 kHz input")
                check(bind("pcm_start", I, P)(device), "Start ADC")
                try:
                    yield blocks(device, controls)
                finally:
                    bind("pcm_drop", I, P)(device)
        finally:
            bind("pcm_close", I, P)(device)


def blocks(device, controls):
    source, switch, _, jack = controls
    read = bind("pcm_readi", L, P, P, c.c_ulong)
    wait = bind("pcm_wait", I, P, I)
    buffer = (c.c_short * 800)()
    while True:
        verify(source, jack)
        if switch.read() != (1, 1):
            raise RuntimeError("Hub line capture was muted.")
        count = read(device, buffer, 800)
        if count == -errno.EAGAIN:
            check(wait(device, 400), "Capture wait")
            yield b""
            continue
        check(count, "Capture")
        verify(source, jack)
        yield bytes(buffer)[:count * 2]


def stream():
    last_ping = last_frame = time.monotonic()
    # Raw little-endian PCM is sent on stdout. SSH forwards diagnostics separately.
    # Never block forever on a receiver that has stopped consuming the pipe.
    os.set_blocking(1, False)
    with capture() as packets:
        for payload in packets:
            now = time.monotonic()
            if now - last_ping > 12:
                break
            if select.select([0], [], [], 0)[0]:
                ping = os.read(0, 1024)
                if not ping or ping.strip(b"\n"):
                    break
                last_ping = now
            if now - last_frame > 2.5:
                raise RuntimeError("Hub audio timed out.")
            if payload:
                last_frame = now
                while payload:
                    if not select.select([], [1], [], 0.25)[1]:
                        raise RuntimeError("Audio receiver stalled.")
                    payload = payload[os.write(1, payload):]


def stop(*_):
    raise SystemExit


if __name__ == "__main__":
    for sig in [signal.SIGHUP, signal.SIGTERM, signal.SIGINT]:
        signal.signal(sig, stop)
    try:
        stream()
    except (OSError, ValueError, RuntimeError) as exc:
        sys.exit(str(exc))
