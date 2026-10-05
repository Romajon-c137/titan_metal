import json,urllib.request,urllib.parse
from pathlib import Path
cfg=dict(line.split("=",1) for line in Path("/opt/crm/telegram-control/secrets.env").read_text().splitlines())
def call(method):
 with urllib.request.urlopen("https://api.telegram.org/bot"+cfg["TELEGRAM_BOT_TOKEN"]+"/"+method,timeout=20) as response:return json.load(response)["result"]
me=call("getMe");webhook=call("getWebhookInfo")
print({"username":me.get("username"),"webhook_host":urllib.parse.urlsplit(webhook.get("url","")).hostname,"pending_updates":webhook.get("pending_update_count")})
