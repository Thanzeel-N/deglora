"""Independent activation for the original staff member and active handovers."""
from django.db.models import BooleanField, F, OuterRef, Subquery, Q
from django.db.models.functions import Coalesce
from .models import StaffDoctorPortfolio, StaffHandover, User
from .field_history import visible_staff_ids


def with_doctor_status(qs, staff_id=None):
    target = staff_id if staff_id is not None else OuterRef('created_by_id')
    statuses = StaffDoctorPortfolio.objects.filter(
        doctor_id=OuterRef('pk'), staff_id=target).values('is_active')[:1]
    return qs.annotate(effective_is_active=Coalesce(
        Subquery(statuses), F('is_active'), output_field=BooleanField()))


def status_options(doctor, actor):
    recipients = StaffHandover.objects.filter(
        source_id=doctor.created_by_id, revoked_at__isnull=True,
    ).values('recipient_id')
    staff = User.objects.filter(Q(pk=doctor.created_by_id) | Q(pk__in=recipients))
    if not actor.is_owner:
        staff = staff.filter(pk__in=visible_staff_ids(actor))
    overrides = dict(StaffDoctorPortfolio.objects.filter(
        doctor=doctor, staff__in=staff).values_list('staff_id', 'is_active'))
    return [{'id': person.pk, 'name': person.get_full_name() or person.username,
             'is_active': doctor.is_active if overrides.get(person.pk) is None else overrides[person.pk],
             'is_original': person.pk == doctor.created_by_id}
            for person in staff.order_by('first_name', 'username', 'pk')]
