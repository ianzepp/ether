"""Offline checks only. No serial hardware required."""
import unittest
from unittest.mock import patch
import reader


class QueryTests(unittest.TestCase):
    def test_allowlist(self):
        with patch.object(reader.os, "write") as send:
            for command in [b"", b"FAKE\r", b"GSI\rFAKE\r", b"GSI,", b"VER,anything\r"]:
                with self.assertRaises(ValueError):
                    reader.query(99, command)
            send.assert_not_called()

    def test_reads_full_xml_across_packets(self):
        parts = [b"GSI,<XML>,\r", b'<ScannerInfo Mode="Demo">\r',
                 b"<Property/>\r</Scanner", b"Info>\r"]
        with patch.object(reader.os, "write", return_value=4) as send, \
             patch.object(reader.select, "select", return_value=([99], [], [])), \
             patch.object(reader.os, "read", side_effect=parts):
            self.assertEqual(reader.query(99, b"GSI\r"), '<ScannerInfo Mode="Demo">\r<Property/>\r</ScannerInfo>')
            send.assert_called_once_with(99, b"GSI\r")

    def test_unsupported_status(self):
        with patch.object(reader.os, "write", return_value=4), \
             patch.object(reader.select, "select", return_value=([99], [], [])), \
             patch.object(reader.os, "read", return_value=b"GSI,ERR\r"):
            with self.assertRaises(RuntimeError):
                reader.query(99, b"GSI\r")

    def test_close_on_eof(self):
        with patch.object(reader, "locate", return_value="example"), \
             patch.object(reader, "serial") as port, \
             patch.object(reader, "query", side_effect=["SDS100","Version 1.0","<ScannerInfo/>"]) as query, \
             patch.object(reader.select, "select", return_value=([0], [], [])), \
             patch.object(reader.os, "read", return_value=b""), patch("builtins.print"):
            reader.read_session()
            port.return_value.__exit__.assert_called_once()
            self.assertEqual([q.args[1] for q in query.call_args_list], [b"MDL\r", b"VER\r", b"GSI\r"])


if __name__ == "__main__":
    unittest.main()
