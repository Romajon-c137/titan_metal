import json,urllib.request
from pathlib import Path
cfg=dict(line.split("=",1) for line in Path("/opt/crm/telegram-control/secrets.env").read_text().splitlines())
def call(method,payload):
 req=urllib.request.Request("https://api.telegram.org/bot"+cfg["TELEGRAM_BOT_TOKEN"]+"/"+method,data=json.dumps(payload).encode(),headers={"Content-Type":"application/json"})
 with urllib.request.urlopen(req,timeout=30) as response:
  result=json.load(response)
 assert result.get("ok"),"Telegram API action failed"
 return result["result"]
print({"old_webhook_removed":call("deleteWebhook",{"drop_pending_updates":False})})
call("sendMessage",{"chat_id":int(cfg["TELEGRAM_OWNER_ID"]),"text":"""Titan Metal: бот подключён.
/status — состояние CRM
/clear — очистка чатов, заказов и фотографий с подтверждением и резервной копией
/resume — включить WhatsApp после смены номера
/cancel — отмена

Рабочие данные пока НЕ удалены. Сотрудники, контакты и настройки компании сохраняются. Переписки в самом WhatsApp не удаляются."""})
print({"ready_message_sent":True})
