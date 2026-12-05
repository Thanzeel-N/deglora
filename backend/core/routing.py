from django.urls import re_path

from .consumers import LiveMapConsumer, TimelineConsumer, VisitsConsumer

websocket_urlpatterns = [
    re_path(r"^ws/live-map/$", LiveMapConsumer.as_asgi()),
    re_path(r"^ws/visits/$", VisitsConsumer.as_asgi()),
    re_path(
        r"^ws/timeline/(?P<staff_id>\d+)/(?P<date_str>\d{4}-\d{2}-\d{2})/$",
        TimelineConsumer.as_asgi(),
    ),
]
