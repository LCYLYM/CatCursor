"""Source contract regression checks; NOT a WindowServer integration test."""
from pathlib import Path
import unittest

root=Path(__file__).resolve().parents[1]
class RegistrationContract(unittest.TestCase):
    def test_named_readback(self):
        source=(root/'Sources/CCNativeEngine.m').read_text()
        self.assertIn('if(original&&[identifier hasPrefix:@"com.apple.cursor."])',source)
        self.assertIn('_api.setNamed(_api.connection(),(char*)name.UTF8String,&activateSeed)',source)
        self.assertIn('attempt<3',source)
        self.assertIn('expected=[',source)
        self.assertIn('actual=[',source)
    def test_full_remains_independent(self):
        source=(root/'Sources/CCNativeEngine.m').read_text()
        self.assertIn('role[@"variants"][mode]',source)
        self.assertNotIn('mode=@"compatible"',source)
        self.assertIn('@"smooth"',source)
    def test_rollback_not_disabled(self):
        source=(root/'Sources/CCNativeEngine.m').read_text()
        self.assertIn('if(!metadataEqual(entry,check))',source)
        self.assertIn('cc_apply_transaction',source)
        self.assertIn('cc_restore_transaction',source)
if __name__=='__main__': unittest.main()
