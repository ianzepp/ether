"""Transient Linux USB reader. stdout is line-delimited JSON for Ether."""
import contextlib
import fcntl
import json
import os
from pathlib import Path
import select
import signal
import sys
import termios
import time
import tty


def locate():
    found = []
    secondary = False
    for entry in Path("/sys/class/tty").glob("ttyACM*"):
        for parent in (entry / "device").resolve().parents:
            if not (parent / "idVendor").is_file():
                continue
            if (parent / "idVendor").read_text().strip() == "1965":
                product = (parent / "idProduct").read_text().strip().lower()
                if product == "001a":
                    found.append("/dev/" + entry.name)
                if product == "0019":
                    secondary = True
            break
    if not found and secondary:
        raise RuntimeError("Only the secondary port is present. Use Mini-USB and select Serial Port.")
    if len(found) != 1:
        raise RuntimeError("Connect one SDS100 to Hub in Serial Port mode.")
    return found[0]


@contextlib.contextmanager
def serial(path):
    try:
        fd = os.open(path, os.O_RDWR | os.O_NONBLOCK | os.O_NOCTTY)
    except PermissionError:
        raise RuntimeError("Serial permission needed on Hub for " + path + ". Recheck the device ACL.")
    try:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise RuntimeError("Another reader has the scanner open.")
        if os.fstat(fd).st_rdev != os.stat(locate()).st_rdev:
            raise RuntimeError("Device changed while opening.")
        if select.select([fd], [], [], 0.12)[0]:
            raise RuntimeError("Serial port is already streaming.")
        saved = termios.tcgetattr(fd)
        try:
            tty.setraw(fd, termios.TCSANOW)
            options = termios.tcgetattr(fd)
            options[4] = options[5] = termios.B115200
            termios.tcsetattr(fd, termios.TCSANOW, options)
            yield fd
        finally:
            termios.tcsetattr(fd, termios.TCSANOW, saved)
    finally:
        os.close(fd)


def query(fd, request):
    # No passthrough. User interface input never becomes a serial command.
    if request not in (b"MDL\r", b"VER\r", b"GSI\r"):
        raise ValueError("Unsupported query")
    if os.write(fd, request) != len(request):
        raise RuntimeError("Short serial write")
    deadline = time.monotonic() + 1.8
    frame = bytearray()
    while len(frame) < 65536:
        remaining = deadline - time.monotonic()
        if remaining <= 0 or not select.select([fd], [], [], remaining)[0]:
            raise RuntimeError("No complete response from the scanner.")
        data = os.read(fd, 4096)
        if not data:
            raise RuntimeError("Scanner disconnected.")
        frame.extend(data)
        if not frame.endswith(b"\r"):
            continue
        if not frame.startswith(request[:3] + b","):
            raise RuntimeError("Unexpected serial response.")
        if request == b"GSI\r":
            if not frame.startswith(b"GSI,<XML>,\r"):
                raise RuntimeError("Status unavailable. Return the scanner to its scan screen.")
            # Every line ends in CR, including lines split across USB packets.
            if not frame.endswith(b"</ScannerInfo>\r"):
                continue
            return frame[11:-1].decode("utf-8", errors="replace")
        return frame[4:-1].decode("ascii")
    raise RuntimeError("Oversized scanner response.")


def read_session():
    path = locate()
    with serial(path) as fd:
        if query(fd, b"MDL\r") != "SDS100":
            raise RuntimeError("Unexpected scanner model.")
        version = query(fd, b"VER\r").removeprefix("Version ")
        print(json.dumps({"port": path, "firmware": version}), flush=True)
        # The parent sends newline keepalives. EOF or 15 seconds of silence
        # releases the device even if the client goes away mid-session.
        last_ping = time.monotonic()
        while time.monotonic() - last_ping < 15:
            start = time.monotonic()
            xml = query(fd, b"GSI\r")
            print(json.dumps({"xml": xml}), flush=True)
            while (delay := start + 0.4 - time.monotonic()) > 0:
                if not select.select([0], [], [], delay)[0]:
                    break
                ping = os.read(0, 1024)
                if not ping or ping.strip(b"\n"):
                    return
                last_ping = time.monotonic()


def stop(*_):
    raise SystemExit


if __name__ == "__main__":
    signal.signal(signal.SIGHUP, stop)
    signal.signal(signal.SIGTERM, stop)
    try:
        read_session()
    except (OSError, RuntimeError, termios.error, UnicodeError) as error:
        sys.exit(str(error))
