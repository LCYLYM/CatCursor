"""Source contract regression checks; NOT a WindowServer integration test."""
from pathlib import Path
import unittest

root = Path(__file__).resolve().parents[1]


class RegistrationContract(unittest.TestCase):
    def test_canonical_arrow_and_readback(self):
        source = (root / 'Sources/CCNativeEngine.m').read_text()
        self.assertIn('com.apple.coregraphics.ArrowS', source)
        self.assertIn('com.apple.coregraphics.IBeamS', source)
        self.assertIn('CGSRemoveRegisteredCursor', source)
        self.assertIn('CGSGetRegisteredCursorDataSize', source)
        self.assertIn('captureCore:0 identifier:@"com.apple.cursor.0"', source)
        self.assertIn('attempt<3', source)

    def test_modes_and_frame_guard(self):
        source = (root / 'Sources/CCNativeEngine.m').read_text()
        self.assertIn('role[@"variants"][mode]', source)
        self.assertIn('@"smooth"', source)
        self.assertIn('native-frame-limit', source)

    def test_rollback_not_disabled(self):
        source = (root / 'Sources/CCNativeEngine.m').read_text()
        self.assertIn('metadataEqual(entry,check)', source)
        self.assertIn('cc_apply_transaction', source)
        self.assertIn('cc_restore_transaction', source)


if __name__ == '__main__':
    unittest.main()
