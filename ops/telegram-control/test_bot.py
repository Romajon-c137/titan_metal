import tempfile
import unittest
from unittest.mock import Mock, patch
from pathlib import Path
from bot import Bot


class Tests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.api = Mock()
        self.action = Mock(return_value="Чатов: 12")
        self.bot = Bot(self.api, self.action, 123, Path(self.dir.name) / "offset")

    def command(self, text, user=123, chat=123, kind="private", uid=1):
        self.bot.handle({"update_id": uid, "message": {"from": {"id": user}, "chat": {"id": chat, "type": kind}, "text": text}})

    def callback(self, data, user=123, uid=2):
        self.bot.handle({"update_id": uid, "callback_query": {"id": "x", "from": {"id": user}, "data": data, "message": {"chat": {"id":123,"type":"private"}}}})

    def test_unauthorized_and_group_cannot_execute_or_read(self):
        self.command("/clear", user=999)
        self.command("/status", chat=-10, kind="group")
        self.callback("cancel", user=999)
        self.action.assert_not_called()
        self.api.assert_not_called()

    def test_clear_requires_confirmation_and_only_runs_once(self):
        self.command("/clear")
        self.action.assert_called_once_with("status")
        nonce=self.bot.pending["nonce"]
        self.action.return_value="BACKUP=/backup/test"
        self.callback(nonce)
        self.callback(nonce, uid=3)
        self.assertEqual(self.action.call_args_list.count(unittest.mock.call("clear")), 1)

    def test_expired_wrong_confirmation_and_cancel_do_not_clear(self):
        self.command("/clear")
        nonce=self.bot.pending["nonce"]
        self.bot.pending["expires"]=0
        self.callback(nonce)
        self.command("/clear", uid=3)
        self.callback("wrong", uid=4)
        self.command("/clear", uid=5)
        self.callback("cancel", uid=6)
        self.assertFalse(any(c.args == ("clear",) for c in self.action.call_args_list))

    def test_restart_drops_pending_and_preserves_offset(self):
        self.command("/clear", uid=70)
        replacement=Bot(self.api,self.action,123,self.bot.state_file)
        self.assertEqual(replacement.offset,71)
        self.assertIsNone(replacement.pending)

    def test_resume_requires_confirmation(self):
        self.command("/resume")
        self.action.assert_not_called()
        self.callback(self.bot.pending["nonce"])
        self.action.assert_called_once_with("resume")


if __name__ == "__main__":
    unittest.main()
