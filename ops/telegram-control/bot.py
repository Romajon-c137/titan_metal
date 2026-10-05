"""Private Titan Metal maintenance bot. Python standard library only."""
import json
import os
from pathlib import Path
import secrets
import subprocess
import time
import urllib.request
import urllib.error

ROOT = Path(__file__).resolve().parent


class Bot:
    def __init__(self, api, action, owner, state_file):
        self.api, self.action, self.owner = api, action, int(owner)
        self.state_file = Path(state_file)
        self.offset = int(self.state_file.read_text()) if self.state_file.exists() else 0
        self.pending = None

    def save_offset(self, offset):
        self.offset = offset
        tmp = self.state_file.with_suffix(".tmp")
        tmp.write_text(str(offset))
        os.chmod(tmp, 0o600)
        tmp.replace(self.state_file)

    def send(self, text, **kwargs):
        return self.api("sendMessage", {"chat_id": self.owner, "text": text, **kwargs})

    def handle(self, update):
        # Acknowledge durably before an action so a crash never repeats a reset.
        self.save_offset(update["update_id"] + 1)
        callback = update.get("callback_query")
        msg = (callback or {}).get("message") or update.get("message") or {}
        sender = (callback or msg).get("from", {})
        if (sender.get("id") != self.owner or msg.get("chat", {}).get("id") != self.owner
                or msg.get("chat", {}).get("type") != "private"):
            return
        if callback:
            self.api("answerCallbackQuery", {"callback_query_id": callback["id"]})
            data = callback.get("data", "")
            pending = self.pending
            self.pending = None
            if data == "cancel":
                self.send("Отменено. Данные сохранены.")
                return
            if not pending or time.time() > pending["expires"] or data != pending["nonce"]:
                self.send("Подтверждение устарело. Запросите действие заново.")
                return
            mode = pending["mode"]
            self.send("Создаю резервную копию и очищаю CRM. Приложение временно недоступно." if mode == "clear" else "Включаю приём WhatsApp.")
            try:
                result = self.action(mode)
                print(json.dumps({"action": mode, "owner": self.owner, "time": time.time(), "success": True}), flush=True)
                self.send("Готово. Чаты, сообщения и заказы очищены. Старый WhatsApp отключён в CRM. После смены номера используйте /resume.\nРезервная копия: " + result.split("BACKUP=")[-1].strip() if mode == "clear" else "Приём WhatsApp включён. Перезапустите приложение.")
            except Exception as exc:
                print(json.dumps({"action": mode, "error_type": type(exc).__name__}), flush=True)
                self.send("Действие завершилось с ошибкой. Не повторяйте очистку до проверки серверного журнала.")
            return
        command = msg.get("text", "").split(" ")[0].split("@")[0]
        if command in ("/start", "/help"):
            self.send("Titan Metal — управление данными\n/status — количество чатов и заказов\n/clear — очистить CRM перед сменой WhatsApp (с подтверждением)\n/resume — включить WhatsApp после смены номера\n/cancel — отмена\nСотрудники, контакты, районы и настройки компании сохраняются. В самом WhatsApp переписки не удаляются.")
        elif command == "/cancel":
            self.pending = None
            self.send("Отменено. Данные сохранены.")
        elif command == "/status":
            self.send(self.action("status"))
        elif command in ("/clear", "/resume"):
            mode = "clear" if command == "/clear" else "resume"
            self.pending = {"mode": mode, "nonce": secrets.token_hex(16), "expires": time.time() + 120}
            text = ("Удалить ВСЕ чаты, сообщения, звонки, заказы, запросы и фотографии из Titan Metal? Перед удалением будет резервная копия. Приём старого WhatsApp будет остановлен. Сотрудники, контакты, районы и компания сохраняются.\n\n" + self.action("status")) if mode == "clear" else "Включить приём WhatsApp? Сначала смените подключённый номер в Green API. Иначе старые переписки могут появиться снова."
            self.send(text + "\nПодтверждение действует 2 минуты.", reply_markup={"inline_keyboard": [[{"text": "Да, очистить" if mode == "clear" else "Да, включить", "callback_data": self.pending["nonce"]}, {"text": "Отмена", "callback_data": "cancel"}]]})


def main():
    token = os.environ["TELEGRAM_BOT_TOKEN"]

    def api(method, payload):
        request = urllib.request.Request("https://api.telegram.org/bot" + token + "/" + method,
            data=json.dumps(payload).encode(), headers={"Content-Type": "application/json"})
        with urllib.request.urlopen(request, timeout=40) as response:
            result = json.load(response)
        if not result.get("ok"):
            raise RuntimeError("Telegram request failed")
        return result["result"]

    def action(mode):
        output = subprocess.run(["sh", str(ROOT / "action.sh"), mode], check=True,
            capture_output=True, text=True, timeout=600).stdout.strip()
        if mode == "status":
            data = json.loads(output.splitlines()[-1])
            return f"Чатов: {data['chats']}\nСообщений: {data['messages']}\nЗаказов: {data['orders']}\nПриём WhatsApp: {'включён' if data['whatsapp_active'] else 'остановлен'}"
        return output

    me = api("getMe", {})
    print("Bot ready: @" + me["username"], flush=True)
    if api("getWebhookInfo", {}).get("url"):
        raise RuntimeError("Bot already has a webhook; not replacing it")
    api("setMyCommands", {"commands": [
        {"command": "status", "description": "Чаты и заказы"},
        {"command": "clear", "description": "Очистить CRM перед сменой WhatsApp"},
        {"command": "resume", "description": "Включить новый WhatsApp"},
        {"command": "cancel", "description": "Отменить"}]})
    bot = Bot(api, action, os.environ["TELEGRAM_OWNER_ID"], ROOT / "offset")
    while True:
        try:
            for update in api("getUpdates", {"offset": bot.offset, "timeout": 25, "allowed_updates": ["message", "callback_query"]}):
                bot.handle(update)
        except Exception as exc:
            print("Bot retry: " + type(exc).__name__, flush=True)
            time.sleep(5)


if __name__ == "__main__":
    main()
