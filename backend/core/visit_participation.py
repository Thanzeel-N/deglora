"""One visit, with separate credit and recency for its recorded participants."""
import json
from datetime import datetime, time, timedelta

from django.db.models import Case, Count, DateTimeField, Exists, F, Max, OuterRef, Q, Subquery, When
from django.utils import timezone
from rest_framework.exceptions import ValidationError

from .models import DoctorVisit, User


def meeting_roles(value):
    if value is None:
        return []
    if isinstance(value, str):
        try:
            value = json.loads(value) if value.strip() else []
        except (ValueError, TypeError):
            if value.strip().upper() in ('RM', 'ABM', 'MANAGER'):
                value = [value]
            else:
                raise ValidationError('Select valid meeting roles.')
    if isinstance(value, str):
        value = [value]
    if isinstance(value, list):
        value = [('ABM' if role.strip().upper() == 'MANAGER' else role.strip().upper())
                 if isinstance(role, str) else role for role in value]
    if not isinstance(value, list) or any(role not in ('RM', 'ABM') for role in value):
        raise ValidationError('Select valid meeting roles.')
    return list(dict.fromkeys(value))


def legacy_abm_selected(value):
    """Recognize explicit legacy ABM/Manager selections without substring guesses."""
    if isinstance(value, str):
        try:
            value = json.loads(value)
        except (ValueError, TypeError):
            value = [value]
    if isinstance(value, str):
        value = [value]
    return isinstance(value, list) and any(
        isinstance(role, str) and role.strip().upper() in ('ABM', 'MANAGER')
        for role in value)


def supervisor_for_visit(staff, roles, instance=None):
    if 'ABM' not in roles:
        return None
    # An unrelated edit must never move historical credit to a new manager.
    if instance is not None and 'ABM' in meeting_roles(instance.meeting_done_with):
        return instance.abm_supervisor_id
    return User.objects.filter(
        pk=staff.supervisor_id, is_supervisor=True, is_active=True,
    ).exclude(pk=staff.pk).values_list('pk', flat=True).first()


def participant_filter(staff_id, prefix=''):
    return Q(**{prefix + 'staff_id': staff_id}) | Q(**{prefix + 'abm_supervisor_id': staff_id})


def participant_doctor_filter(staff_id):
    return Q(pk__in=DoctorVisit.objects.filter(participant_filter(staff_id)).values('doctor_id'))


def doctor_recency(queryset, target=None, include_count=False):
    # Each recipient's reminder is reset only by their own participation.
    visit_filter = participant_filter(target.pk, 'visits__') if target else Q()
    annotations = {'last_visit_date': Max('visits__visit_time', filter=visit_filter)}
    if target is None:
        # Combined owner views must keep a doctor due until every active
        # assignee is up to date. A global MAX hides other recipients' dues.
        # This nested visit query references the outer Doctor and inner User.
        latest = DoctorVisit.objects.filter(
            doctor_id=OuterRef(OuterRef('pk')),
        ).filter(participant_filter(OuterRef('pk'))).order_by('-visit_time')
        assignees = User.objects.filter(role='staff', is_active=True).filter(
            Q(pk=OuterRef('created_by_id')) |
            Q(history_received__source_id=OuterRef('created_by_id'),
              history_received__revoked_at__isnull=True)
        ).annotate(own_last_visit=Subquery(latest.values('visit_time')[:1]))
        earliest = assignees.order_by(F('own_last_visit').asc(nulls_first=True))
        annotations['last_visit_date'] = Case(
            When(Exists(assignees), then=Subquery(earliest.values('own_last_visit')[:1])),
            # Doctors with no active staff assignment retain their history.
            default=Max('visits__visit_time'), output_field=DateTimeField(),
        )
    if include_count:
        annotations['visit_count'] = Count('visits', filter=visit_filter, distinct=True)
    return queryset.annotate(**annotations)


def due_filter(today):
    # All visits dated 15 or more local calendar days ago are due, regardless
    # of the visit's time of day. Compare timestamps without DB timezone casts.
    cutoff = timezone.make_aware(datetime.combine(today - timedelta(days=14), time.min))
    return Q(last_visit_date__lt=cutoff) | Q(last_visit_date__isnull=True)
