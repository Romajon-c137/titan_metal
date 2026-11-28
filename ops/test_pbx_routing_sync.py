import importlib.util
import unittest
from pathlib import Path
from unittest.mock import patch

MODULE_PATH = Path(__file__).with_name("pbx-routing-sync.py")
SPEC = importlib.util.spec_from_file_location("pbx_routing_sync", MODULE_PATH)
sync = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(sync)


class RoutingSyncTests(unittest.TestCase):
    def test_add_transfer_and_remove_never_touch_unmanaged_manual_routes(self):
        operations = []
        with (
            patch.object(
                sync,
                "asterisk_database",
                side_effect=lambda *args: operations.append(args),
            ),
            patch.object(sync, "save_state"),
        ):
            sync.synchronize({"996550939366": "202"}, {})
            self.assertEqual(
                operations,
                [
                    ("del", "STICKY", "996550939366"),
                    ("put", "STICKY_MANUAL", "996550939366", "202"),
                ],
            )

            operations.clear()
            sync.synchronize(
                {"996550939366": "203"}, {"996550939366": "202"}
            )
            self.assertEqual(operations[-1], ("put", "STICKY_MANUAL", "996550939366", "203"))

            operations.clear()
            sync.synchronize({}, {"996550939366": "203"})
            self.assertEqual(
                operations,
                [
                    ("del", "STICKY_MANUAL", "996550939366"),
                    ("del", "STICKY", "996550939366"),
                ],
            )


if __name__ == "__main__":
    unittest.main()
