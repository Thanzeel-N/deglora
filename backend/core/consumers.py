from datetime import datetime
from urllib.parse import parse_qs

from channels.db import database_sync_to_async
from channels.generic.websocket import AsyncJsonWebsocketConsumer
from django.contrib.auth import get_user_model
from django.utils import timezone
from rest_framework_simplejwt.exceptions import TokenError
from rest_framework_simplejwt.tokens import AccessToken

from .models import LocationLog, PunchSession

User = get_user_model()


@database_sync_to_async
def _get_user_from_access_token(raw_token):
    try:
        token = AccessToken(raw_token)
    except TokenError:
        return None

    user_id = token.get("user_id")
    if not user_id:
        return None

    try:
        user = User.objects.get(pk=user_id, is_active=True)
    except User.DoesNotExist:
        return None

    if hasattr(user, "is_approved") and not user.is_approved:
        return None

    return user


@database_sync_to_async
def _can_view_staff(user, staff_id):
    if user.role == "owner":
        return True
    if user.id == staff_id:
        return True
    if user.is_supervisor:
        return user.subordinates.filter(id=staff_id).exists()
    return False


@database_sync_to_async
def _build_live_locations_for_user(user):
    """Build the same payload shape as GET /api/live-locations/."""
    from .views import build_live_staff_locations

    rows = build_live_staff_locations(user)
    return [
        {
            **row,
            "latitude": float(row["latitude"]),
            "longitude": float(row["longitude"]),
            "timestamp": row["timestamp"].isoformat() if row["timestamp"] else timezone.now().isoformat(),
        }
        for row in rows
    ]


@database_sync_to_async
def _save_staff_location(user, payload):
    """Persist a location update from a staff device and return timeline payload."""
    try:
        latitude = float(payload.get("latitude"))
        longitude = float(payload.get("longitude"))
    except (TypeError, ValueError):
        return None

    if not (-90 <= latitude <= 90 and -180 <= longitude <= 180):
        return None

    battery_level = payload.get("battery_level")
    if battery_level is not None:
        try:
            battery_level = int(battery_level)
        except (TypeError, ValueError):
            battery_level = None

    today = timezone.localdate()
    session = PunchSession.objects.filter(
        staff=user,
        punch_out_time__isnull=True,
    ).first()
    if not session:
        return None

    prev_log = LocationLog.objects.filter(punch_session=session).order_by("-timestamp").first()

    log = LocationLog.objects.create(
        staff=user,
        punch_session=session,
        latitude=latitude,
        longitude=longitude,
        battery_level=battery_level,
    )

    if battery_level is not None:
        session.battery_level = battery_level
        session.save(update_fields=["battery_level"])

    snapped_leg = None
    if prev_log:
        try:
            from .views import _osrm_route_path
            coords = [
                (float(prev_log.latitude), float(prev_log.longitude)),
                (latitude, longitude),
            ]
            routed = _osrm_route_path(coords)
            snapped_leg = routed if (routed and len(routed) >= 2) else [
                [float(prev_log.latitude), float(prev_log.longitude)],
                [latitude, longitude]
            ]
        except Exception:
            snapped_leg = [
                [float(prev_log.latitude), float(prev_log.longitude)],
                [latitude, longitude]
            ]

    return {
        "staff_id": user.id,
        "date": session.date.isoformat(),
        "last_location": {
            "latitude": latitude,
            "longitude": longitude,
            "timestamp": log.timestamp.isoformat(),
            "battery_level": battery_level,
            "snapped_leg": snapped_leg,
        },
    }


@database_sync_to_async
def _last_location_for_staff_date(staff_id, target_date):
    session = PunchSession.objects.filter(staff_id=staff_id, date=target_date).first()
    if not session:
        return None

    last_log = LocationLog.objects.filter(punch_session=session).order_by("-timestamp").first()
    if last_log:
        return {
            "latitude": float(last_log.latitude),
            "longitude": float(last_log.longitude),
            "timestamp": last_log.timestamp.isoformat(),
            "battery_level": last_log.battery_level,
        }

    if session.end_latitude is not None and session.end_longitude is not None:
        ts = session.punch_out_time or session.punch_in_time
        return {
            "latitude": float(session.end_latitude),
            "longitude": float(session.end_longitude),
            "timestamp": ts.isoformat() if ts else timezone.now().isoformat(),
            "battery_level": session.battery_level,
        }

    if session.start_latitude is not None and session.start_longitude is not None:
        ts = session.punch_in_time
        return {
            "latitude": float(session.start_latitude),
            "longitude": float(session.start_longitude),
            "timestamp": ts.isoformat() if ts else timezone.now().isoformat(),
            "battery_level": session.battery_level,
        }

    return None


class _JWTQueryAuthConsumer(AsyncJsonWebsocketConsumer):
    async def _authenticate(self):
        query_string = self.scope.get("query_string", b"").decode()
        query = parse_qs(query_string)
        token = (query.get("token") or [None])[0]
        if not token:
            return None
        return await _get_user_from_access_token(token)


class LiveMapConsumer(_JWTQueryAuthConsumer):
    group_name = "live_map"

    async def connect(self):
        self.user = await self._authenticate()
        if not self.user:
            await self.close(code=4401)
            return

        await self.channel_layer.group_add(self.group_name, self.channel_name)
        await self.accept()
        await self._send_live_map_snapshot()

    async def disconnect(self, close_code):
        await self.channel_layer.group_discard(self.group_name, self.channel_name)

    async def receive_json(self, content, **kwargs):
        if "latitude" not in content or "longitude" not in content:
            return

        # Staff/supervisor devices may stream location updates while punched in.
        timeline_payload = await _save_staff_location(self.user, content)
        if not timeline_payload:
            return

        await self.channel_layer.group_send(
            self.group_name,
            {"type": "live_map.refresh"},
        )

        await self.channel_layer.group_send(
            f"timeline_{timeline_payload['staff_id']}_{timeline_payload['date']}",
            {
                "type": "timeline.location",
                "payload": {"last_location": timeline_payload["last_location"]},
            },
        )

    async def _send_live_map_snapshot(self):
        snapshot = await _build_live_locations_for_user(self.user)
        await self.send_json(snapshot)

    async def live_map_refresh(self, event):
        await self._send_live_map_snapshot()

@database_sync_to_async
def _fetch_timeline_snapshot(staff_id, date_str):
    from .views import _build_timeline_data
    return _build_timeline_data(staff_id, date_str, request=None)


@database_sync_to_async
def _fetch_timeline_snapshot(staff_id, date_str):
    from .views import _build_timeline_data
    return _build_timeline_data(staff_id, date_str, request=None)


class TimelineConsumer(_JWTQueryAuthConsumer):
    async def connect(self):
        self.user = await self._authenticate()
        if not self.user:
            await self.close(code=4401)
            return

        kwargs = self.scope.get("url_route", {}).get("kwargs", {})
        try:
            self.staff_id = int(kwargs.get("staff_id"))
            self.date_str = kwargs.get("date_str")
            self.target_date = datetime.strptime(self.date_str, "%Y-%m-%d").date()
        except (TypeError, ValueError):
            await self.close(code=4400)
            return

        allowed = await _can_view_staff(self.user, self.staff_id)
        if not allowed:
            await self.close(code=4403)
            return

        self.group_name = f"timeline_{self.staff_id}_{self.date_str}"
        await self.channel_layer.group_add(self.group_name, self.channel_name)
        await self.accept()

        # Send an initial full timeline snapshot so screens can render instantly.
        snapshot = await _fetch_timeline_snapshot(self.staff_id, self.date_str)
        if snapshot:
            snapshot["event_type"] = "update"
            await self.send_json(snapshot)
        else:
            last_location = await _last_location_for_staff_date(self.staff_id, self.target_date)
            if last_location:
                await self.send_json(
                    {
                        "event_type": "location",
                        "payload": {"last_location": last_location},
                    }
                )

    async def disconnect(self, close_code):
        if hasattr(self, "group_name"):
            await self.channel_layer.group_discard(self.group_name, self.channel_name)

    async def receive_json(self, content, **kwargs):
        # Read-only channel from server to client for now.
        return

    async def timeline_location(self, event):
        payload = event.get("payload", {})
        await self.send_json(
            {
                "event_type": "location",
                "payload": payload,
            }
        )

    async def timeline_update(self, event):
        payload = event.get("payload", {})
        if isinstance(payload, dict):
            payload["event_type"] = "update"
            await self.send_json(payload)
        else:
            await self.send_json({"event_type": "update", "data": payload})


class VisitsConsumer(_JWTQueryAuthConsumer):
    group_name = "visits_updates"

    async def connect(self):
        self.user = await self._authenticate()
        if not self.user:
            await self.close(code=4401)
            return

        await self.channel_layer.group_add(self.group_name, self.channel_name)
        await self.accept()

    async def disconnect(self, close_code):
        if hasattr(self, "group_name"):
            await self.channel_layer.group_discard(self.group_name, self.channel_name)

    async def visits_refresh(self, event):
        await self.send_json(
            {
                "event_type": "refresh",
                "payload": event.get("payload", {}),
            }
        )

