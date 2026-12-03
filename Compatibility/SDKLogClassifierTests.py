#!/usr/bin/env python3
"""Synthetic-only tests for the metadata-only .clog classifier."""

import importlib.util
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import zlib
from contextlib import redirect_stdout

sys.dont_write_bytecode = True
SCRIPT = Path(__file__).with_name("classify-sdk-logs.py")
SPEC = importlib.util.spec_from_file_location("sdk_log_classifier", SCRIPT)
CLASSIFIER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(CLASSIFIER)
SECRET = b"DO_NOT_PRINT_PRIVATE_TOKEN_OR_USER"


def deflate(data, complete=True):
    compressor = zlib.compressobj(wbits=-zlib.MAX_WBITS)
    return compressor.compress(data) + compressor.flush(zlib.Z_FINISH if complete else zlib.Z_SYNC_FLUSH)


class SDKLogClassifierTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix="SDKLogClassifierTests.")
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)

    def write(self, data, name="private-sentinel.clog"):
        path = self.root / name
        path.write_bytes(data)
        return path

    def test_strict_codes_and_chunk_boundaries(self):
        data = (b"User kicked out|code:1|ok\nUser kicked out|code:99999\n"
                b"User kicked out|code:00001|ok\nUser kicked out|code:0|skip\n"
                b"User kicked out|code:100000|skip\nUser kicked out|code:12user|skip\n"
                b"User kicked out|code:12_user|skip\nUser kicked out|code:+1|skip\n"
                b"User kicked out|code:-1|skip\nUser kicked out|code:1\xc3\xb1|skip\n"
                b"user kicked out|code:8|case-sensitive\n" + SECRET)
        counter = CLASSIFIER._KickCounter()
        for byte in data:
            counter.feed(bytes([byte]))
        counter.finish(True)
        self.assertEqual(counter.codes, {1: 2, 99999: 1})

    def test_private_sentinels_and_safe_pid(self):
        path = self.write(deflate(SECRET + b"\nUser kicked out|code:1|" + SECRET),
                          "LiteAV_C_20261202174000-70220.clog")
        result, success = CLASSIFIER.classify_file(path, 1)
        self.assertTrue(success)
        self.assertEqual(set(result), {"pid", "decoded", "capped", "eof", "codes"})
        self.assertEqual(result["pid"], 70220)
        self.assertEqual(result["codes"], {1: 1})
        self.assertTrue(result["eof"])
        self.assertNotIn(SECRET.decode(), json.dumps(result))
        self.assertNotIn(str(path), json.dumps(result))
        self.assertEqual(sorted(item.name for item in self.root.iterdir()), [path.name])

    def test_malformed_and_missing_inputs_never_print_errors(self):
        malformed = self.write(b"\xff\xff\xff" + SECRET)
        missing = self.root / (SECRET.decode() + ".clog")
        process = subprocess.run([sys.executable, str(SCRIPT), str(malformed), str(missing)], capture_output=True, text=True)
        self.assertEqual(process.returncode, 1)
        self.assertEqual(process.stderr, "")
        records = [json.loads(line) for line in process.stdout.splitlines()]
        self.assertEqual([record["index"] for record in records], [1, 2])
        self.assertTrue(all(record["codes"] == {} for record in records))
        self.assertNotIn(SECRET.decode(), process.stdout)
        self.assertNotIn(str(self.root), process.stdout)

    def test_unfinished_rotation_and_trailing_data(self):
        prefix = b"User kicked out|code:1|complete-field\n"
        path = self.write(deflate(prefix + SECRET + b"User kicked out|code:22", complete=False))
        result, success = CLASSIFIER.classify_file(path, 1)
        self.assertTrue(success)
        self.assertFalse(result["eof"])
        self.assertFalse(result["capped"])
        self.assertEqual(result["codes"], {1: 1})
        path.write_bytes(deflate(prefix) + SECRET + b"User kicked out|code:77|")
        result, success = CLASSIFIER.classify_file(path, 1)
        self.assertTrue(success)
        self.assertTrue(result["eof"])
        self.assertEqual(result["codes"], {1: 1})

    def test_eof_is_required_for_an_unterminated_code(self):
        raw = b"User kicked out|code:42"
        for complete in (True, False):
            path = self.write(deflate(raw, complete=complete))
            result, success = CLASSIFIER.classify_file(path, 1)
            self.assertTrue(success)
            self.assertEqual(result["codes"], {42: 1} if complete else {})

    def test_compressed_and_decoded_caps(self):
        path = self.write(deflate(bytes(range(256)) * 8))
        result, success = CLASSIFIER.classify_file(path, 1, compressed_limit=24, decoded_limit=4096)
        self.assertTrue(success)
        self.assertTrue(result["capped"])
        self.assertLessEqual(result["decoded"], 4096)
        prefix = b"User kicked out|code:1|\n"
        path.write_bytes(deflate(prefix + SECRET * 5000))
        result, success = CLASSIFIER.classify_file(path, 1, compressed_limit=8192, decoded_limit=4096)
        self.assertTrue(success)
        self.assertTrue(result["capped"])
        self.assertEqual(result["decoded"], 4096)
        self.assertFalse(result["eof"])
        self.assertEqual(result["codes"], {1: 1})

    def test_exact_decoded_limit_and_capped_numeric_tail(self):
        raw = b"synthetic-complete"
        path = self.write(deflate(raw))
        result, success = CLASSIFIER.classify_file(path, 1, decoded_limit=len(raw))
        self.assertTrue(success)
        self.assertFalse(result["capped"])
        self.assertTrue(result["eof"])
        raw = b"User kicked out|code:12345|"
        path.write_bytes(deflate(raw))
        result, success = CLASSIFIER.classify_file(path, 1, decoded_limit=len(raw) - 1)
        self.assertTrue(success)
        self.assertTrue(result["capped"])
        self.assertEqual(result["codes"], {})

    def test_unknown_names_and_directories_have_only_index(self):
        path = self.write(deflate(b"safe"), "LiteAV_C_20261202-9999999999.clog")
        result, _ = CLASSIFIER.classify_file(path, 7)
        self.assertEqual(result["index"], 7)
        self.assertNotIn("pid", result)
        output = io.StringIO()
        with redirect_stdout(output):
            status = CLASSIFIER.main([str(self.root)])
        self.assertEqual(status, 1)
        self.assertNotIn(str(self.root), output.getvalue())


if __name__ == "__main__":
    unittest.main()
