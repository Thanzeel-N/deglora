"""Product ownership for staff sharing a doctor through handover."""
from django.db import transaction
from django.shortcuts import get_object_or_404
from rest_framework.exceptions import PermissionDenied
from .models import DoctorPreferredProduct, StaffDoctorPortfolio, StaffDoctorProduct, User


@transaction.atomic
def ensure_portfolio(staff_id, doctor):
    # Serialize initialization, including empty lists, for simultaneous requests.
    User.objects.select_for_update().get(pk=staff_id)
    portfolio, created = StaffDoctorPortfolio.objects.get_or_create(staff_id=staff_id, doctor=doctor)
    if created:
        StaffDoctorProduct.objects.bulk_create([
            StaffDoctorProduct(portfolio=portfolio, product_id=p.product_id,
                               added_by_id=p.added_by_id, added_at=p.added_at)
            for p in DoctorPreferredProduct.objects.filter(doctor=doctor)
        ])
    return portfolio


def product_rows(request, doctor):
    from .field_history import handed_over_staff_ids, visible_staff_ids
    user = request.user
    target_id = request.query_params.get('staff_id') or request.query_params.get('created_by')
    if target_id:
        if not str(target_id).isdigit():
            raise PermissionDenied('Invalid staff selection.')
        target_id = int(target_id)
        if not user.is_owner and target_id not in visible_staff_ids(user):
            raise PermissionDenied('You cannot manage this staff member.')
        target = get_object_or_404(User, pk=target_id)
    else:
        target = user
    if handed_over_staff_ids(target).filter(source_id=doctor.created_by_id).exists():
        return ensure_portfolio(target.pk, doctor).products.all()
    if target_id and target.pk != doctor.created_by_id:
        # Joint-visit participants may view a doctor's original products.
        # A filtered read does not grant permission to edit that portfolio.
        from .models import DoctorVisit
        from .visit_participation import participant_filter
        if request.method != 'GET' or not DoctorVisit.objects.filter(
                doctor=doctor).filter(participant_filter(target.pk)).exists():
            raise PermissionDenied('This doctor is not assigned to the selected staff member.')
    return DoctorPreferredProduct.objects.filter(doctor=doctor)
