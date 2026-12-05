"""Prescribing reports and explicitly scoped, read-only staff handovers."""
from django.db import IntegrityError, transaction
from django.db.models import Q, Max
from django.utils import timezone
from rest_framework import serializers, viewsets
from rest_framework.decorators import action
from rest_framework.exceptions import PermissionDenied, ValidationError
from rest_framework.permissions import IsAuthenticated
from rest_framework.pagination import PageNumberPagination
from rest_framework.response import Response

from .models import (User, Doctor, DoctorPrescribing, StaffHandover,
                     DoctorVisit, SampleGivenItem, SampleRequest)


def managed_staff(user):
    qs = User.objects.filter(role='staff')
    if user.is_owner:
        return qs
    if user.is_supervisor:
        return qs.filter(supervisor=user).exclude(pk=user.pk)
    return qs.none()


def visible_staff_ids(user):
    return list(managed_staff(user).values_list('pk', flat=True)) + [user.pk]


def handed_over_staff_ids(user):
    return StaffHandover.objects.filter(recipient=user, revoked_at__isnull=True).values_list('source_id', flat=True)


def doctor_product_staff_ids(user):
    """Doctor owners whose product lists this user may maintain, including handovers."""
    team_ids = visible_staff_ids(user)
    sources = StaffHandover.objects.filter(
        recipient_id__in=team_ids, revoked_at__isnull=True,
    ).values_list('source_id', flat=True)
    return set(team_ids) | set(sources)


def can_report_doctor(user, doctor):
    return (user.is_owner or doctor.created_by_id in visible_staff_ids(user) or
            handed_over_staff_ids(user).filter(source_id=doctor.created_by_id).exists())


@transaction.atomic
def replace_handovers(user, recipient, sources):
    """Save the toggle/selection as one audited change; retain unchanged grants."""
    allowed = managed_staff(user)
    recipient = User.objects.select_for_update().get(pk=recipient.pk)
    selected = set(sources)
    if not allowed.filter(pk=recipient.pk).exists():
        raise PermissionDenied('You can only manage handover for staff under your management.')
    current = list(StaffHandover.objects.filter(recipient=recipient, revoked_at__isnull=True))
    all_ids = selected | {grant.source_id for grant in current}
    if recipient.pk in selected or set(allowed.filter(pk__in=all_ids).values_list('pk', flat=True)) != all_ids:
        raise ValidationError({'handover_sources': 'Choose previous staff under your management, excluding the recipient.'})
    if selected and not recipient.is_active:
        raise ValidationError({'handover_sources': 'The receiving staff member must be active.'})
    now = timezone.now()
    for grant in current:
        if grant.source_id not in selected:
            grant.revoked_at, grant.revoked_by = now, user
            grant.save(update_fields=['revoked_at', 'revoked_by'])
    existing = {grant.source_id for grant in current}
    for source in selected - existing:
        StaffHandover.objects.create(source_id=source, recipient=recipient, granted_by=user)
        initialize_handover_products(source, recipient.pk)


def initialize_handover_products(source_id, recipient_id):
    from .doctor_portfolios import ensure_portfolio
    for doctor in Doctor.objects.filter(created_by_id=source_id):
        ensure_portfolio(recipient_id, doctor)


class HistoryPagination(PageNumberPagination):
    page_size = 100


class PrescribingSerializer(serializers.ModelSerializer):
    doctor_name = serializers.CharField(source='doctor.name', read_only=True)
    hospital_name = serializers.CharField(source='doctor.hospital.name', read_only=True)
    product_name = serializers.CharField(source='product.name', read_only=True)
    staff_name = serializers.CharField(source='recorded_by.get_full_name', read_only=True)
    can_edit = serializers.SerializerMethodField()

    def get_can_edit(self, obj):
        request = self.context.get('request')
        if not request:
            return False
        if request.user.is_owner:
            return True
        if not hasattr(self, '_editable_staff_ids'):
            self._editable_staff_ids = set(visible_staff_ids(request.user))
        return obj.recorded_by_id in self._editable_staff_ids

    class Meta:
        model = DoctorPrescribing
        fields = ['id', 'doctor', 'doctor_name', 'hospital_name', 'product', 'product_name',
                  'recorded_by', 'staff_name', 'reported_on', 'notes', 'is_active', 'created_at', 'updated_at', 'can_edit']
        read_only_fields = ['recorded_by', 'created_at', 'updated_at']

    def validate(self, attrs):
        user = self.context['request'].user
        doctor = attrs.get('doctor', getattr(self.instance, 'doctor', None))
        if not can_report_doctor(user, doctor):
            raise PermissionDenied('You cannot record prescribing for this doctor.')
        if self.instance and (doctor.pk != self.instance.doctor_id or
                             attrs.get('product', self.instance.product).pk != self.instance.product_id):
            raise ValidationError('Doctor and product cannot be changed on an existing record.')
        if attrs.get('reported_on', timezone.localdate()) > timezone.localdate():
            raise ValidationError({'reported_on': 'Cannot be in the future.'})
        return attrs


class PrescribingViewSet(viewsets.ModelViewSet):
    permission_classes = [IsAuthenticated]
    serializer_class = PrescribingSerializer
    pagination_class = HistoryPagination
    http_method_names = ['get', 'post', 'patch', 'delete', 'head', 'options']

    def get_queryset(self):
        qs = DoctorPrescribing.objects.select_related('doctor__hospital', 'product', 'recorded_by')
        if not self.request.user.is_owner:
            ids = visible_staff_ids(self.request.user)
            if self.action in ('list', 'retrieve'):
                sources = handed_over_staff_ids(self.request.user)
                qs = qs.filter(Q(recorded_by_id__in=ids) | Q(doctor__created_by_id__in=ids) |
                               Q(recorded_by_id__in=sources, doctor__created_by_id__in=sources))
            else:
                qs = qs.filter(recorded_by_id__in=ids)
        staff_id = self.request.query_params.get('staff_id')
        if staff_id:
            if not staff_id.isdigit():
                raise ValidationError({'staff_id': 'Expected an ID.'})
            qs = qs.filter(recorded_by_id=staff_id)
        for field in ('doctor', 'product'):
            value = self.request.query_params.get(field)
            if value:
                if not value.isdigit():
                    raise ValidationError({field: 'Expected an ID.'})
                qs = qs.filter(**{field + '_id': value})
        return qs

    def perform_create(self, serializer):
        try:
            with transaction.atomic():
                serializer.save(recorded_by=self.request.user)
        except IntegrityError:
            raise ValidationError('This product is already recorded for this doctor. Update its status instead.')


class HandoverSerializer(serializers.ModelSerializer):
    source_name = serializers.CharField(source='source.get_full_name', read_only=True)
    recipient_name = serializers.CharField(source='recipient.get_full_name', read_only=True)
    granted_by_name = serializers.CharField(source='granted_by.get_full_name', read_only=True)

    class Meta:
        model = StaffHandover
        fields = ['id', 'source', 'source_name', 'recipient', 'recipient_name',
                  'granted_by', 'granted_by_name', 'granted_at', 'revoked_at', 'revoked_by']
        read_only_fields = ['granted_by', 'granted_at', 'revoked_at', 'revoked_by']

    def validate(self, attrs):
        allowed = managed_staff(self.context['request'].user)
        if attrs['source'] == attrs['recipient']:
            raise ValidationError('Choose two different staff members.')
        if not allowed.filter(pk=attrs['source'].pk).exists() or not allowed.filter(pk=attrs['recipient'].pk).exists():
            raise PermissionDenied('Both staff members must be under your management.')
        if not attrs['recipient'].is_active:
            raise ValidationError('The receiving staff member must be active.')
        return attrs


class HandoverViewSet(viewsets.GenericViewSet):
    permission_classes = [IsAuthenticated]
    serializer_class = HandoverSerializer
    pagination_class = HistoryPagination

    def get_queryset(self):
        user = self.request.user
        qs = StaffHandover.objects.select_related('source', 'recipient', 'granted_by')
        if user.is_owner:
            return qs
        managed = managed_staff(user)
        return qs.filter(Q(recipient=user, revoked_at__isnull=True) |
                         Q(source__in=managed, recipient__in=managed))

    def list(self, request):
        qs = self.get_queryset()
        recipient = request.query_params.get('recipient')
        if recipient:
            if not recipient.isdigit():
                raise ValidationError({'recipient': 'Expected an ID.'})
            qs = qs.filter(recipient_id=recipient)
        page = self.paginate_queryset(qs)
        return self.get_paginated_response(self.get_serializer(page, many=True).data)

    def create(self, request):
        if not (request.user.is_owner or request.user.is_supervisor):
            raise PermissionDenied('Only owners and supervisors can grant access.')
        serializer = self.get_serializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        try:
            with transaction.atomic():
                grant = serializer.save(granted_by=request.user)
                initialize_handover_products(grant.source_id, grant.recipient_id)
        except IntegrityError:
            raise ValidationError('An active handover already exists for these staff members.')
        return Response(serializer.data, status=201)

    @action(detail=False, methods=['get'])
    def staff_options(self, request):
        return Response([{'id': s.pk, 'name': s.get_full_name() or s.username, 'is_active': s.is_active}
                         for s in managed_staff(request.user)])

    @action(detail=False, methods=['post'])
    def configure(self, request):
        class Selection(serializers.Serializer):
            recipient = serializers.PrimaryKeyRelatedField(queryset=User.objects.filter(role='staff'))
            sources = serializers.ListField(child=serializers.IntegerField(min_value=1), max_length=200)
        data = Selection(data=request.data)
        data.is_valid(raise_exception=True)
        replace_handovers(request.user, data.validated_data['recipient'], data.validated_data['sources'])
        return Response({'detail': 'Work history handover saved.'})

    @action(detail=True, methods=['post'])
    def revoke(self, request, pk=None):
        grant = self.get_object()
        allowed = managed_staff(request.user)
        if not allowed.filter(pk=grant.source_id).exists() or not allowed.filter(pk=grant.recipient_id).exists():
            raise PermissionDenied('Only the owner or managing supervisor can revoke access.')
        if grant.revoked_at is None:
            grant.revoked_at = timezone.now()
            grant.revoked_by = request.user
            grant.save(update_fields=['revoked_at', 'revoked_by'])
        return Response(self.get_serializer(grant).data)

    @action(detail=True, methods=['get'])
    def history(self, request, pk=None):
        grant = self.get_object()
        if grant.revoked_at:
            raise PermissionDenied('This handover has been revoked.')
        source = grant.source_id
        kind = request.query_params.get('kind', 'doctors')
        # Explicit projections exclude coordinates, punch sessions, finances and personal profiles.
        if kind == 'doctors':
            qs = Doctor.objects.filter(created_by_id=source).select_related('hospital').prefetch_related('preferred_products').annotate(
                last_visit_date=Max('visits__visit_time', filter=Q(visits__staff_id=source))
            ).order_by('name', 'id')
            today = timezone.localdate()
            def render(d):
                days = (today - d.last_visit_date.date()).days if d.last_visit_date else None
                return {
                    'id': d.pk, 'name': d.name, 'hospital': d.hospital.name,
                    'specialization': d.specialization, 'is_active': d.is_active,
                    'preferred_products': [p.name for p in d.preferred_products.all()],
                    'last_visit': d.last_visit_date,
                    'days_since': days,
                    'is_overdue': days is None or days >= 15,
                }
        elif kind == 'prescribing':
            qs = DoctorPrescribing.objects.filter(recorded_by_id=source).select_related('doctor__hospital', 'product', 'recorded_by')
            render = lambda p: PrescribingSerializer(p).data
        elif kind == 'visits':
            qs = DoctorVisit.objects.filter(staff_id=source).select_related('doctor__hospital').prefetch_related('products_shown').order_by('-visit_time', '-id')
            render = lambda v: {'id': v.pk, 'doctor_name': v.doctor.name, 'hospital': v.doctor.hospital.name,
                                'visit_time': v.visit_time, 'notes': v.notes,
                                'products': [p.name for p in v.products_shown.all()],
                                'sample_asked': v.sample_asked, 'sample_given': v.sample_given}
        elif kind == 'samples':
            qs = SampleGivenItem.objects.filter(staff_id=source).select_related('doctor', 'visit__doctor', 'product').order_by('-created_at', '-id')
            render = lambda s: {'id': s.pk, 'doctor_name': s.doctor.name if s.doctor else (s.visit.doctor.name if s.visit else ''),
                                'product_name': s.product.name, 'quantity': s.quantity, 'created_at': s.created_at}
        elif kind == 'sample_requests':
            qs = SampleRequest.objects.filter(staff_id=source).select_related('doctor', 'product').order_by('-created_at', '-id')
            render = lambda s: {'id': s.pk, 'doctor_name': s.doctor.name if s.doctor else '',
                                'product_name': s.product.name, 'quantity_requested': s.quantity_requested,
                                'status': s.status, 'created_at': s.created_at}
        else:
            raise ValidationError({'kind': 'Unknown field history type.'})
        page = self.paginate_queryset(qs)
        response = self.get_paginated_response([render(item) for item in page])
        response['Cache-Control'] = 'no-store'
        return response
