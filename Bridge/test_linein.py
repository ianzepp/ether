"""Test routing and restoration without opening any hardware."""
import importlib.util
from pathlib import Path
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("linein", Path(__file__).with_name("linein.py"))
reader = importlib.util.module_from_spec(spec)
with patch("ctypes.CDLL"):
    spec.loader.exec_module(reader)


class MixerControl:
    def __init__(self, initial):
        self.state = initial
        self.names = ["Rear Mic", "Front Mic", "Line"]
        self.writes = []

    def read(self):
        return self.state

    def write(self, value):
        self.writes.append(value)
        self.state = value


class Routing(unittest.TestCase):
    def setUp(self):
        self.controls = tuple(MixerControl(v) for v in [(0,), (0, 0), (0, 0), (1,)])

    def test_no_jack_no_change(self):
        self.controls[3].state = (0,)
        with self.assertRaises(RuntimeError):
            with reader.route(*self.controls):
                self.fail("should not start with the jack unplugged")
        self.assertFalse(any(c.writes for c in self.controls))

    def test_switch_and_restore(self):
        src, switch, volume, jack = self.controls
        with reader.route(*self.controls):
            self.assertEqual(src.state, (2,))
            self.assertEqual(switch.state, (1, 1))
            self.assertEqual(volume.state, (23, 23))
        self.assertEqual(src.state, (0,))
        self.assertEqual(switch.state, (0, 0))
        self.assertEqual(volume.state, (0, 0))

    def test_capture_stops_on_route_change(self):
        src, switch, volume, jack = self.controls
        with self.assertRaises(RuntimeError):
            with reader.route(*self.controls):
                src.state = (1,)
                reader.verify(src, jack)
        self.assertEqual((src.state, switch.state, volume.state), ((0,), (0, 0), (0, 0)))

    def test_restore_on_cancellation(self):
        src, switch, volume, jack = self.controls
        src.state, switch.state, volume.state = (1,), (0, 1), (2, 3)
        with self.assertRaises(SystemExit):
            with reader.route(*self.controls):
                reader.stop()
        self.assertEqual((src.state, switch.state, volume.state), ((1,), (0, 1), (2, 3)))


if __name__ == "__main__":
    unittest.main()
