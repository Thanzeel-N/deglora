"""Daily shift cutoff, shared by API requests and the scheduled sweep."""
from datetime import datetime, time, timedelta
from decimal import Decimal

from django.db import transaction
from django.utils import timezone

from .models import Attendance, PunchSession, User

AUTO_CLOSE_REMARK = 'Auto-closed: staff did not punch out before midnight'


def shift_midnight(session):
    return timezone.make_aware(
        datetime.combine(session.date + timedelta(days=1), time.min),
        timezone.get_default_timezone(),
    )


def close_stale_shifts(staff_ids=None, now=None):
    """Idempotently close yesterday's shifts at midnight, never at sweep time."""
    now = now or timezone.now()
    today = timezone.localtime(now, timezone.get_default_timezone()).date()
    stale = PunchSession.objects.filter(date__lt=today, punch_out_time__isnull=True)
    if staff_ids is not None:
        stale = stale.filter(staff_id__in=staff_ids)
    owners = list(stale.order_by('staff_id').values_list('staff_id', flat=True).distinct())
    closed = 0
    for owner in owners:
        with transaction.atomic():
            # Match the punch-in/out lock so a sweep cannot overwrite a manual out.
            User.objects.select_for_update().get(pk=owner)
            for session in stale.filter(staff_id=owner):
                end = shift_midnight(session)
                if end < session.punch_in_time:
                    continue
                session.punch_out_time = end
                session.is_closed = True
                session.save(update_fields=['punch_out_time', 'is_closed'])
                Attendance.objects.update_or_create(
                    staff_id=owner, date=session.date,
                    defaults={
                        'punch_session': session,
                        'punch_in_time': session.punch_in_time,
                        'punch_out_time': end,
                        'total_hours': Decimal(str(round(
                            (end - session.punch_in_time).total_seconds() / 3600, 2))),
                        'attendance_type': 'present',
                        'status': 'pending',
                        'remarks': AUTO_CLOSE_REMARK,
                    },
                )
                closed += 1
    return closed
