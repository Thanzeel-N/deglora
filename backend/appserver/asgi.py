import os

from django.core.asgi import get_asgi_application
from channels.routing import ProtocolTypeRouter, URLRouter

os.environ.setdefault('DJANGO_SETTINGS_MODULE', 'appserver.settings')

# Import Django ASGI app first so that models/settings are loaded before routing
django_asgi_app = get_asgi_application()

from core.routing import websocket_urlpatterns  # noqa: E402 – must come after app setup

application = ProtocolTypeRouter({
    'http': django_asgi_app,
    'websocket': URLRouter(websocket_urlpatterns),
})
