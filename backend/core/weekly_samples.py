from datetime import timedelta
from django.utils import timezone
from django.db.models import Sum
from .models import ProductNotification, User, SampleRequest, StaffSampleInventory


def period_start(user, today=None):
    today = today or timezone.localdate()
    days = ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday']
    day = (user.sample_request_day or 'Monday').strip().lower()
    weekday = days.index(day) if day in days else 0
    return today - timedelta(days=(today.weekday() - weekday) % 7)


def weekly_draft_items(user):
    """Request only unmet demand, after stock and outstanding replenishments."""
    stock = dict(StaffSampleInventory.objects.filter(staff=user)
                 .values_list('product_id', 'quantity'))
    incoming = {
        row['product_id']: row['quantity']
        for row in SampleRequest.objects.filter(
            staff=user, request_type='owner_request',
            status__in=['pending', 'pending_supervisor', 'supervisor_approved'],
        ).values('product_id').annotate(quantity=Sum('quantity_requested'))
    }
    products = {}
    requests = SampleRequest.objects.filter(
        staff=user, request_type='doctor_asked', status='pending', doctor__isnull=False,
    ).select_related('product', 'doctor', 'doctor__hospital').order_by('product__name', 'pk')
    for request in requests:
        remaining = max(0, request.quantity_requested - request.quantity_given)
        if not remaining:
            continue
        item = products.setdefault(request.product_id, {
            'product_id': request.product_id, 'product_name': request.product.name,
            'total_requested': 0, 'current_stock': stock.get(request.product_id, 0),
            'pending_quantity': incoming.get(request.product_id, 0), 'doctors': [],
        })
        item['total_requested'] += remaining
        hospital = f' ({request.doctor.hospital.name})' if request.doctor.hospital else ''
        item['doctors'].append(f'Dr. {request.doctor.name}{hospital}: {remaining}')
    result = []
    for item in products.values():
        item['quantity_requested'] = max(0, item['total_requested'] -
                                         item['current_stock'] - item['pending_quantity'])
        item['doctor_breakdown'] = ', '.join(item.pop('doctors'))
        if item['quantity_requested']:
            result.append(item)
    return result


def notify_reviewers(sample_request, supervisor=None):
    recipients = [supervisor] if supervisor else User.objects.filter(role='owner', is_active=True)
    for recipient in recipients:
        ProductNotification.objects.create(
            product=sample_request.product, product_name=sample_request.product.name,
            recipient=recipient, notification_type='sample_request_submitted',
            message=f'Sample request from {sample_request.staff.get_full_name() or sample_request.staff.username}: '
                    f'{sample_request.product.name} (Qty: {sample_request.quantity_requested})',
        )
