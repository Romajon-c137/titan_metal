"""ASGI: HTTP + WebSocket. WS-роут будет добавлен в фазе 3."""
import os

from channels.routing import ProtocolTypeRouter
from django.core.asgi import get_asgi_application

os.environ.setdefault("DJANGO_SETTINGS_MODULE", "config.settings.prod")
django_asgi_app = get_asgi_application()

application = ProtocolTypeRouter(
    {
        "http": django_asgi_app,
        # "websocket": URLRouter([...])  # в T-3.1
    }
)
