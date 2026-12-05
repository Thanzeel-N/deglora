"""Validation shared by live and delayed field-work uploads."""
from datetime import timedelta

from django.db.models import Q
from django.utils import timezone
from rest_framework.exceptions import ValidationError

from .models import PunchSession
from .shift_closing import close_stale_shifts, shift_midnight


def validate_capture_time(value):
    if value > timezone.now() + timedelta(minutes=2):
        raise ValidationError({'captured_at': 'Capture time is in the future. Check the device clock.'})
    return value


def session_for_event(user, captured_at, session_id=None, session_client_id=None):
    validate_capture_time(captured_at)
    close_stale_shifts([user.pk])
    sessions = PunchSession.objects.filter(staff=user)
    if session_id:
        sessions = sessions.filter(pk=session_id)
    if session_client_id:
        sessions = sessions.filter(client_id=session_client_id)
    sessions = sessions.filter(punch_in_time__lte=captured_at).filter(
        Q(punch_out_time__isnull=True) | Q(punch_out_time__gte=captured_at)
    )
    session = sessions.order_by('-punch_in_time').first()
    if session is None or captured_at >= shift_midnight(session):
        raise ValidationError({'punch_session': 'No owned shift covers this capture time. Sync the punch-in first.'})
    return session
