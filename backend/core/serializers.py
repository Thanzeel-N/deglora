from django.db.models import Q
from django.db import transaction
from rest_framework import serializers
from django.contrib.auth import authenticate
from .models import (
    User, Hospital, Product, ProductVisualAid, Doctor, HospitalProduct,
    PunchSession, DoctorVisit, LocationLog,
    EndOfDayFormConfig, EndOfDayResponse,
    Attendance, ExpenseCategory, ExpenseClaim, ExpenseItem, MonthlySalary,
    PhoneOTP, DoctorPreferredProduct, ScheduledVisit, SampleRequest,
    StaffSampleInventory, SampleGivenItem, DoctorUpload, ProductNotification,
    LeaveApplication, GovtHoliday,
)


# ─── AUTH ────────────────────────────────────────────────────────────────────

class LoginSerializer(serializers.Serializer):
    username = serializers.CharField(error_messages={'required': 'Username, email, or phone number is required.'})
    password = serializers.CharField(write_only=True, error_messages={'required': 'Password is required.'})
    remember_me = serializers.BooleanField(required=False, default=False)

    def validate(self, data):
        raw_username = data.get('username', '').strip()
        password = data.get('password', '')

        if not raw_username or not password:
            raise serializers.ValidationError('Username and password are required.')

        # Flexible lookup: check username, email, or phone
        user_obj = User.objects.filter(
            Q(username__iexact=raw_username) |
            Q(email__iexact=raw_username) |
            Q(phone__iexact=raw_username)
        ).first()

        auth_username = user_obj.username if user_obj else raw_username
        user = authenticate(username=auth_username, password=password)

        if not user:
            raise serializers.ValidationError('Invalid credentials. Please check your username and password.')
        if not user.is_active:
            raise serializers.ValidationError('Account is disabled. Please contact admin support.')
        if not user.is_approved:
            raise serializers.ValidationError('Your account is pending admin approval.')

        data['user'] = user
        return data



class HandoverStaffSerializer(serializers.ModelSerializer):
    handover_sources = serializers.ListField(child=serializers.IntegerField(min_value=1),
        max_length=200, required=False, write_only=True)

    def validate_handover_sources(self, sources):
        from .field_history import managed_staff
        user = self.context['request'].user
        if not (user.is_owner or user.is_supervisor):
            raise serializers.ValidationError('Only owners and supervisors can set handover access.')
        if set(managed_staff(user).filter(pk__in=sources).values_list('pk', flat=True)) != set(sources):
            raise serializers.ValidationError('Choose previous staff under your management.')
        return sources


class UserSerializer(HandoverStaffSerializer):
    supervisor_name = serializers.SerializerMethodField()
    subordinates_count = serializers.SerializerMethodField()
    profile_picture_url = serializers.SerializerMethodField()
    full_name = serializers.SerializerMethodField()

    class Meta:
        model = User
        fields = [
            'id', 'username', 'email', 'first_name', 'last_name', 'full_name', 'handover_sources',
            'role', 'phone', 'is_supervisor', 'supervisor', 'supervisor_name',
            'subordinates_count', 'is_active', 'is_approved',
            'profile_picture', 'profile_picture_url', 'address',
            'date_of_joining', 'bank_account', 'base_salary', 'salary_cycle_start_day',
            'employee_id', 'designation', 'staff_type', 'shift',
            'is_expense_enabled', 'sample_request_day', 'last_sample_request_date',
            'sup_can_view_salary', 'sup_can_view_bank_account',
            'sup_can_view_attendance', 'sup_can_view_expenses',
            'sup_can_edit_profile', 'sup_can_view_samples', 'sup_can_approve_samples',
        ]
        read_only_fields = ['id']

    def get_full_name(self, obj):
        first = obj.first_name or ''
        last = obj.last_name or ''
        name = f"{first} {last}".strip()
        return name if name else obj.username

    @transaction.atomic
    def update(self, instance, validated_data):
        from .field_history import replace_handovers
        sources = validated_data.pop('handover_sources', None)
        # Check management before a payload can change team membership.
        if sources is not None:
            replace_handovers(self.context['request'].user, instance, sources)
        return super().update(instance, validated_data)

    def get_supervisor_name(self, obj):
        return obj.supervisor.get_full_name() if obj.supervisor else None

    def get_subordinates_count(self, obj):
        return obj.subordinates.count() if obj.is_supervisor else 0

    def get_profile_picture_url(self, obj):
        if obj.profile_picture:
            request = self.context.get('request')
            if request:
                return request.build_absolute_uri(obj.profile_picture.url)
            return obj.profile_picture.url
        return None


class StaffProfileUpdateSerializer(serializers.ModelSerializer):
    """Serializer for staff updating their own profile."""
    class Meta:
        model = User
        fields = ['first_name', 'last_name', 'phone', 'address', 'profile_picture',
                  'designation', 'shift', 'is_expense_enabled', 'sample_request_day']


class UserCreateSerializer(HandoverStaffSerializer):
    password = serializers.CharField(write_only=True, min_length=8)

    class Meta:
        model = User
        fields = [
            'id', 'username', 'email', 'password', 'first_name', 'last_name', 'handover_sources',
            'role', 'phone', 'is_supervisor', 'supervisor', 'address', 'is_expense_enabled',
            'employee_id', 'designation', 'staff_type', 'shift',
            'date_of_joining', 'bank_account', 'base_salary', 'salary_cycle_start_day',
            'sample_request_day', 'last_sample_request_date',
        ]

    @transaction.atomic
    def create(self, validated_data):
        from .field_history import replace_handovers
        sources = validated_data.pop('handover_sources', None)
        password = validated_data.pop('password')
        user = User(**validated_data)
        user.set_password(password)
        user.save()
        if sources is not None:
            replace_handovers(self.context['request'].user, user, sources)
        return user


# ─── HOSPITAL ────────────────────────────────────────────────────────────────
class HospitalSerializer(serializers.ModelSerializer):
    doctors_count = serializers.SerializerMethodField()
    products_count = serializers.SerializerMethodField()
    product_ids = serializers.ListField(
        child=serializers.IntegerField(), required=False, write_only=True
    )

    class Meta:
        model = Hospital
        fields = ['id', 'name', 'address', 'contact', 'doctors_count', 'products_count', 'product_ids', 'created_at', 'updated_at']

    def get_doctors_count(self, obj):
        return obj.doctors.count()

    def get_products_count(self, obj):
        return obj.hospital_products.count()

    def create(self, validated_data):
        product_ids = validated_data.pop('product_ids', [])
        hospital = super().create(validated_data)
        for pid in set(product_ids):
            HospitalProduct.objects.create(hospital=hospital, product_id=pid)
        return hospital

    def update(self, instance, validated_data):
        product_ids = validated_data.pop('product_ids', None)
        hospital = super().update(instance, validated_data)
        if product_ids is not None:
            HospitalProduct.objects.filter(hospital=hospital).delete()
            for pid in set(product_ids):
                HospitalProduct.objects.create(hospital=hospital, product_id=pid)
        return hospital


class HospitalDetailSerializer(serializers.ModelSerializer):
    doctors = serializers.SerializerMethodField()
    products = serializers.SerializerMethodField()

    class Meta:
        model = Hospital
        fields = ['id', 'name', 'address', 'contact', 'doctors', 'products', 'created_at', 'updated_at']

    def get_doctors(self, obj):
        from .field_history import doctor_product_staff_ids
        from .visit_participation import doctor_recency
        qs = obj.doctors.all()
        request = self.context.get('request')
        target = None
        if request and request.user and request.user.is_authenticated and request.user.role != 'owner':
            user = request.user
            target = user
            qs = qs.filter(created_by_id__in=doctor_product_staff_ids(user))
        qs = doctor_recency(qs, target)
        return DoctorListSerializer(qs, many=True, context=self.context).data

    def get_products(self, obj):
        product_ids = obj.hospital_products.values_list('product_id', flat=True)
        products = Product.objects.filter(id__in=product_ids)
        return ProductSerializer(products, many=True, context=self.context).data


# ─── PRODUCT ─────────────────────────────────────────────────────────────────

class ProductVisualAidSerializer(serializers.ModelSerializer):
    image_url = serializers.SerializerMethodField()

    class Meta:
        model = ProductVisualAid
        fields = ['id', 'image', 'image_url', 'caption', 'order', 'created_at']
        extra_kwargs = {'image': {'write_only': True}}

    def get_image_url(self, obj):
        request = self.context.get('request')
        if request:
            return request.build_absolute_uri(obj.image.url)
        return obj.image.url


class ProductSerializer(serializers.ModelSerializer):
    visual_aid_url = serializers.SerializerMethodField()
    visual_aids = serializers.SerializerMethodField()

    class Meta:
        model = Product
        fields = ['id', 'name', 'mrp', 'visual_aid', 'visual_aid_url', 'visual_aids', 'created_at', 'updated_at']

    def get_visual_aid_url(self, obj):
        if obj.visual_aid:
            request = self.context.get('request')
            if request:
                return request.build_absolute_uri(obj.visual_aid.url)
            return obj.visual_aid.url
        return None

    def get_visual_aids(self, obj):
        qs = obj.visual_aids.all()
        result = ProductVisualAidSerializer(qs, many=True, context=self.context).data
        # Fall back to legacy single visual_aid field so old products still show an image
        if not result and obj.visual_aid:
            request = self.context.get('request')
            url = request.build_absolute_uri(obj.visual_aid.url) if request else obj.visual_aid.url
            result = [{'id': None, 'image_url': url, 'caption': '', 'order': 0, 'created_at': None}]
        return result


# ─── DOCTOR ──────────────────────────────────────────────────────────────────

class DoctorAccessSerializer(serializers.ModelSerializer):
    can_edit = serializers.SerializerMethodField()
    is_active = serializers.SerializerMethodField()

    def get_is_active(self, obj):
        return getattr(obj, 'effective_is_active', obj.is_active)

    def get_can_edit(self, obj):
        from .field_history import visible_staff_ids
        user = self.context['request'].user
        if user.is_owner:
            return True
        if not hasattr(self, '_doctor_editors'):
            self._doctor_editors = set(visible_staff_ids(user))
        return obj.created_by_id in self._doctor_editors


class DoctorListSerializer(DoctorAccessSerializer):
    hospital_name = serializers.CharField(source='hospital.name', read_only=True)
    created_by_name = serializers.SerializerMethodField()
    last_visit = serializers.SerializerMethodField()
    days_since_last_visit = serializers.SerializerMethodField()
    is_overdue = serializers.SerializerMethodField()
    is_handed_over = serializers.SerializerMethodField()

    class Meta:
        model = Doctor
        fields = [
            'id', 'name', 'hospital', 'hospital_name', 'specialization',
            'is_active', 'created_by', 'created_by_name', 'created_at', 'can_edit',
            'last_visit', 'days_since_last_visit', 'is_overdue', 'is_handed_over',
        ]

    def get_created_by_name(self, obj):
        return obj.created_by.get_full_name() if obj.created_by else None

    def get_last_visit(self, obj):
        if hasattr(obj, 'last_visit_date'):
            return obj.last_visit_date
        from .visit_participation import doctor_recency
        request = self.context.get('request')
        user = request.user if request else None
        target = user if user and not user.is_owner else None
        return doctor_recency(Doctor.objects.filter(pk=obj.pk), target).values_list(
            'last_visit_date', flat=True).first()

    def get_days_since_last_visit(self, obj):
        last = self.get_last_visit(obj)
        if not last:
            return None
        from django.utils import timezone
        today = timezone.localdate()
        if getattr(last, 'tzinfo', None):
            vdate = timezone.localdate(last)
        else:
            vdate = last.date() if hasattr(last, 'date') else last
        return (today - vdate).days

    def get_is_overdue(self, obj):
        days = self.get_days_since_last_visit(obj)
        return days is None or days >= 15

    def get_is_handed_over(self, obj):
        request = self.context.get('request')
        if not request or not request.user.is_authenticated:
            return False
        if obj.created_by_id == request.user.id:
            return False
        if not hasattr(self, '_handed_over_sources'):
            from .field_history import handed_over_staff_ids
            self._handed_over_sources = set(handed_over_staff_ids(request.user))
        return obj.created_by_id in self._handed_over_sources


class DoctorDetailSerializer(DoctorAccessSerializer):
    hospital_name = serializers.CharField(source='hospital.name', read_only=True)
    preferred_products = serializers.SerializerMethodField()
    can_edit_products = serializers.SerializerMethodField()
    activation_options = serializers.SerializerMethodField()

    def get_activation_options(self, obj):
        from .doctor_status import status_options
        return status_options(obj, self.context['request'].user)

    class Meta:
        model = Doctor
        fields = [
            'id', 'name', 'hospital', 'hospital_name', 'specialization', 'is_active',
            'preferred_products', 'created_at', 'updated_at', 'can_edit', 'can_edit_products', 'activation_options',
        ]

    def get_can_edit_products(self, obj):
        from .field_history import doctor_product_staff_ids
        user = self.context['request'].user
        return user.is_owner or obj.created_by_id in doctor_product_staff_ids(user)

    def get_preferred_products(self, obj):
        from .doctor_portfolios import product_rows
        through_qs = product_rows(self.context['request'], obj).select_related('product', 'added_by')
        result = []
        for dpp in through_qs:
            product_data = ProductSerializer(dpp.product, context=self.context).data
            product_data['added_at'] = dpp.added_at
            product_data['added_by'] = dpp.added_by.get_full_name() if dpp.added_by else None
            result.append(product_data)
        return result


class DoctorCreateUpdateSerializer(serializers.ModelSerializer):
    hospital_name = serializers.CharField(required=False, allow_blank=True, max_length=255, write_only=True)
    def validate_is_active(self, value):
        if self.instance and value != self.instance.is_active:
            from .models import StaffHandover, StaffDoctorPortfolio
            if (StaffHandover.objects.filter(source_id=self.instance.created_by_id, revoked_at__isnull=True).exists()
                    or StaffDoctorPortfolio.objects.filter(doctor=self.instance, is_active__isnull=False).exists()):
                raise serializers.ValidationError('Use the doctor status selector to choose staff.')
        return value

    staff_id = serializers.PrimaryKeyRelatedField(
        queryset=User.objects.filter(role='staff'), required=False, write_only=True,
    )
    preferred_product_ids = serializers.PrimaryKeyRelatedField(
        many=True, queryset=Product.objects.all(), source='preferred_products', required=False
    )

    class Meta:
        model = Doctor
        fields = ['id', 'name', 'hospital', 'hospital_name', 'specialization', 'is_active', 'preferred_product_ids', 'staff_id']

    def _set_hospital_name(self, validated_data):
        if 'hospital_name' not in validated_data:
            return
        name = validated_data.pop('hospital_name').strip()
        if not name:
            validated_data['hospital'] = None
            return
        if self.instance and self.instance.hospital and self.instance.hospital.name == name:
            validated_data['hospital'] = self.instance.hospital
            return
        owner = (self.instance.created_by if self.instance else
                 validated_data.get('created_by', self.context['request'].user))
        hospital = Hospital.objects.filter(created_by=owner, name=name).order_by('pk').first()
        validated_data['hospital'] = hospital or Hospital.objects.create(
            name=name, address='', created_by=owner)

    def create(self, validated_data):
        self._set_hospital_name(validated_data)
        return super().create(validated_data)

    def update(self, instance, validated_data):
        self._set_hospital_name(validated_data)
        return super().update(instance, validated_data)

    def validate_staff_id(self, staff):
        user = self.context['request'].user
        if self.instance is not None:
            raise serializers.ValidationError('Staff assignment is only available when adding a doctor.')
        if not user.is_supervisor or staff.supervisor_id != user.pk:
            raise serializers.ValidationError('You can only assign doctors to staff directly under you.')
        return staff

    def to_internal_value(self, data):
        if 'preferred_product_ids' in data:
            if hasattr(data, 'getlist'):
                vals = data.getlist('preferred_product_ids')
                if any(str(v).strip() == '' for v in vals):
                    if not hasattr(data, '_mutable') or not data._mutable:
                        data = data.copy()
                    data.setlist('preferred_product_ids', [v for v in vals if str(v).strip() and str(v).strip().isdigit()])
            else:
                vals = data.get('preferred_product_ids')
                if isinstance(vals, (list, tuple)):
                    data = dict(data)
                    data['preferred_product_ids'] = [v for v in vals if str(v).strip() and str(v).strip().isdigit()]
                elif str(vals).strip() == '':
                    data = dict(data)
                    data['preferred_product_ids'] = []
        return super().to_internal_value(data)


# ─── HOSPITAL PRODUCT ────────────────────────────────────────────────────────

class HospitalProductSerializer(serializers.ModelSerializer):
    product_detail = ProductSerializer(source='product', read_only=True)

    class Meta:
        model = HospitalProduct
        fields = ['id', 'hospital', 'product', 'product_detail']


# ─── PUNCH SESSION ───────────────────────────────────────────────────────────

class PunchInSerializer(serializers.Serializer):
    client_id = serializers.CharField(max_length=64, required=False)
    captured_at = serializers.DateTimeField(required=False)
    latitude = serializers.FloatField(required=False, allow_null=True)
    longitude = serializers.FloatField(required=False, allow_null=True)
    device_brand = serializers.CharField(required=False, allow_blank=True, default='')
    device_model = serializers.CharField(required=False, allow_blank=True, default='')
    battery_level = serializers.IntegerField(required=False, allow_null=True)


class PunchOutSerializer(serializers.Serializer):
    punch_session = serializers.IntegerField(required=False, min_value=1)
    session_client_id = serializers.CharField(max_length=64, required=False)
    captured_at = serializers.DateTimeField(required=False)
    latitude = serializers.FloatField(required=False, allow_null=True)
    longitude = serializers.FloatField(required=False, allow_null=True)
    battery_level = serializers.IntegerField(required=False, allow_null=True)


class PunchSessionSerializer(serializers.ModelSerializer):
    staff_name = serializers.CharField(source='staff.get_full_name', read_only=True)
    visits_count = serializers.SerializerMethodField()

    class Meta:
        model = PunchSession
        fields = [
            'id', 'client_id', 'staff', 'staff_name', 'date', 'punch_in_time', 'punch_out_time',
            'start_latitude', 'start_longitude', 'end_latitude', 'end_longitude',
            'is_closed', 'visits_count', 'device_brand', 'device_model', 'battery_level',
            'created_at',
        ]

    def get_visits_count(self, obj):
        return obj.visits.count()


# ─── DOCTOR VISIT ────────────────────────────────────────────────────────────

class DoctorVisitSerializer(serializers.ModelSerializer):
    abm_supervisor_name = serializers.CharField(source='abm_supervisor.get_full_name', read_only=True, default=None)
    can_edit = serializers.SerializerMethodField()
    doctor_name = serializers.CharField(source='doctor.name', read_only=True)
    hospital_name = serializers.CharField(source='doctor.hospital.name', read_only=True)
    product_name = serializers.CharField(source='product_promoted.name', read_only=True, default=None)
    staff_name = serializers.CharField(source='staff.get_full_name', read_only=True)
    product_visual_aid = serializers.SerializerMethodField()
    products_shown_detail = serializers.SerializerMethodField()
    samples_given_detail = serializers.SerializerMethodField()
    sample_requests_detail = serializers.SerializerMethodField()

    class Meta:
        model = DoctorVisit
        fields = [
            'id', 'punch_session', 'staff', 'staff_name', 'doctor', 'doctor_name', 'hospital_name',
            'product_promoted', 'product_name', 'product_visual_aid',
            'products_shown', 'products_shown_detail',
            'visit_time', 'notes', 'image_proof',
            'latitude', 'longitude', 'location_name',
            'activated_asked', 'sample_asked', 'sample_given', 'meeting_done_with',
            'samples_given_detail', 'sample_requests_detail',
            'created_at', 'abm_supervisor', 'abm_supervisor_name', 'can_edit',
        ]
        read_only_fields = ['staff', 'punch_session', 'abm_supervisor']

    def get_can_edit(self, obj):
        request = self.context.get('request')
        if not request:
            return False
        user = request.user
        return (user.is_owner or obj.staff_id == user.pk or
                (user.is_supervisor and obj.staff.supervisor_id == user.pk))

    def validate_meeting_done_with(self, value):
        from .visit_participation import meeting_roles
        return meeting_roles(value)

    def get_product_visual_aid(self, obj):
        if obj.product_promoted and obj.product_promoted.visual_aid:
            request = self.context.get('request')
            if request:
                return request.build_absolute_uri(obj.product_promoted.visual_aid.url)
            return obj.product_promoted.visual_aid.url
        return None

    def get_products_shown_detail(self, obj):
        return ProductSerializer(obj.products_shown.all(), many=True, context=self.context).data

    def get_samples_given_detail(self, obj):
        from .serializers import SampleGivenItemSerializer
        return SampleGivenItemSerializer(obj.samples_given.all(), many=True).data

    def get_sample_requests_detail(self, obj):
        items = obj.sample_requests.all()
        return [{'id': r.id, 'product': r.product_id, 'product_name': r.product.name,
                 'quantity_requested': r.quantity_requested, 'status': r.status} for r in items]


class DoctorVisitReportSerializer(DoctorVisitSerializer):
    """Small list payload; full visit details are fetched when opening a visit."""
    class Meta(DoctorVisitSerializer.Meta):
        fields = ['id', 'staff', 'staff_name', 'doctor', 'doctor_name', 'hospital_name',
                  'visit_time', 'notes', 'activated_asked', 'sample_asked', 'sample_given',
                  'meeting_done_with', 'abm_supervisor', 'abm_supervisor_name', 'can_edit']


class DoctorVisitCreateSerializer(serializers.ModelSerializer):
    def validate_location_name(self, value):
        from .visit_locations import place_label
        if value.strip() and not place_label(value):
            raise serializers.ValidationError('Provide a place name, not GPS coordinates or an error message.')
        return place_label(value)

    client_id = serializers.CharField(max_length=64, required=False)
    punch_session = serializers.IntegerField(required=False, min_value=1, write_only=True)
    session_client_id = serializers.CharField(max_length=64, required=False, write_only=True)
    latitude = serializers.FloatField(required=False, allow_null=True)
    longitude = serializers.FloatField(required=False, allow_null=True)
    meeting_done_with = serializers.CharField(required=False, allow_blank=True)
    products_shown_ids = serializers.PrimaryKeyRelatedField(
        many=True, queryset=Product.objects.all(), required=False, write_only=True,
    )
    sample_asked_items = serializers.JSONField(required=False, write_only=True)
    sample_given_items = serializers.JSONField(required=False, write_only=True)
    activated_asked = serializers.BooleanField(required=False, allow_null=True)
    sample_asked = serializers.BooleanField(required=False, allow_null=True)
    sample_given = serializers.BooleanField(required=False, allow_null=True)

    class Meta:
        model = DoctorVisit
        fields = [
            'client_id', 'punch_session', 'session_client_id',
            'doctor', 'product_promoted', 'products_shown_ids',
            'visit_time', 'notes', 'image_proof', 'latitude', 'longitude', 'location_name',
            'activated_asked', 'sample_asked', 'sample_given', 'meeting_done_with',
            'sample_asked_items', 'sample_given_items',
        ]
        validators = []  # staff-scoped idempotency is handled atomically by the view.

    def validate_meeting_done_with(self, value):
        from .visit_participation import meeting_roles
        return meeting_roles(value)

    def validate_doctor(self, doctor):
        from .field_history import can_report_doctor
        if not can_report_doctor(self.context['request'].user, doctor):
            raise serializers.ValidationError('You do not have access to report on this doctor.')
        return doctor

    def to_internal_value(self, data):
        # Sanitize empty strings sent via multipart/form-data for relational fields
        if 'products_shown_ids' in data:
            if hasattr(data, 'getlist'):
                vals = data.getlist('products_shown_ids')
                if any(str(v).strip() == '' for v in vals):
                    if not hasattr(data, '_mutable') or not data._mutable:
                        data = data.copy()
                    data.setlist('products_shown_ids', [v for v in vals if str(v).strip() and str(v).strip().isdigit()])
            else:
                vals = data.get('products_shown_ids')
                if isinstance(vals, (list, tuple)):
                    data = dict(data)
                    data['products_shown_ids'] = [v for v in vals if str(v).strip() and str(v).strip().isdigit()]
                elif str(vals).strip() == '':
                    data = dict(data)
                    data['products_shown_ids'] = []

        if 'product_promoted' in data and str(data.get('product_promoted')).strip() == '':
            if hasattr(data, '_mutable') and not data._mutable:
                data = data.copy()
            if hasattr(data, '__setitem__'):
                data['product_promoted'] = None

        return super().to_internal_value(data)

    def create(self, validated_data):
        # Pop M2M field and sample items — the view handles these after creation
        validated_data.pop('products_shown_ids', None)
        validated_data.pop('sample_asked_items', None)
        validated_data.pop('sample_given_items', None)
        return super().create(validated_data)

    def update(self, instance, validated_data):
        from decimal import Decimal
        # A name resolved from old coordinates must not survive a GPS correction.
        if 'location_name' not in validated_data:
            for key in ('latitude', 'longitude'):
                if key in validated_data:
                    value = validated_data[key]
                    value = Decimal(str(value)) if value is not None else None
                    if value != getattr(instance, key):
                        validated_data['location_name'] = ''
                        break
        for field in ('client_id', 'punch_session', 'session_client_id'):
            validated_data.pop(field, None)
        validated_data.pop('products_shown_ids', None)
        validated_data.pop('sample_asked_items', None)
        validated_data.pop('sample_given_items', None)
        return super().update(instance, validated_data)


# ─── LOCATION LOG ────────────────────────────────────────────────────────────

class LocationLogSerializer(serializers.ModelSerializer):
    class Meta:
        model = LocationLog
        fields = ['id', 'staff', 'punch_session', 'latitude', 'longitude', 'timestamp', 'related_visit', 'battery_level']
        read_only_fields = ['staff']


class LocationLogCreateSerializer(serializers.ModelSerializer):
    punch_session = serializers.IntegerField(required=False, min_value=1, write_only=True)
    session_client_id = serializers.CharField(max_length=64, required=False, write_only=True)
    timestamp = serializers.DateTimeField(required=False)
    client_id = serializers.CharField(max_length=64, required=False)
    latitude = serializers.FloatField(min_value=-90, max_value=90)
    longitude = serializers.FloatField(min_value=-180, max_value=180)
    accuracy = serializers.FloatField(required=False, allow_null=True, min_value=0)
    speed = serializers.FloatField(required=False, allow_null=True, min_value=0)
    class Meta:
        model = LocationLog
        fields = ['latitude', 'longitude', 'related_visit', 'battery_level',
                  'timestamp', 'client_id', 'accuracy', 'speed', 'punch_session', 'session_client_id']
        validators = []


# ─── END OF DAY ──────────────────────────────────────────────────────────────

class EndOfDayFormConfigSerializer(serializers.ModelSerializer):
    class Meta:
        model = EndOfDayFormConfig
        fields = ['id', 'label', 'field_type', 'is_required', 'options', 'order', 'is_active']


class EndOfDayResponseSerializer(serializers.ModelSerializer):
    class Meta:
        model = EndOfDayResponse
        fields = ['id', 'punch_session', 'staff', 'responses', 'submitted_at']
        read_only_fields = ['staff', 'submitted_at']


# ─── TIMELINE ────────────────────────────────────────────────────────────────

class TimelineEntrySerializer(serializers.Serializer):
    end_time = serializers.DateTimeField(required=False)
    duration_seconds = serializers.IntegerField(required=False)
    end_latitude = serializers.FloatField(required=False, allow_null=True)
    end_longitude = serializers.FloatField(required=False, allow_null=True)
    time = serializers.DateTimeField()
    type = serializers.CharField()  # 'punch_in', 'visit', 'punch_out'
    doctor_name = serializers.CharField(required=False, allow_null=True)
    hospital_name = serializers.CharField(required=False, allow_null=True)
    product_name = serializers.CharField(required=False, allow_null=True)
    product_visual_aid = serializers.CharField(required=False, allow_null=True)
    products_shown = serializers.ListField(required=False, default=list)
    visit_id = serializers.IntegerField(required=False, allow_null=True)
    notes = serializers.CharField(required=False, allow_blank=True)
    latitude = serializers.DecimalField(max_digits=10, decimal_places=7, required=False, allow_null=True)
    longitude = serializers.DecimalField(max_digits=10, decimal_places=7, required=False, allow_null=True)
    activated_asked = serializers.BooleanField(required=False, allow_null=True)
    sample_asked = serializers.BooleanField(required=False, allow_null=True)
    sample_given = serializers.BooleanField(required=False, allow_null=True)
    meeting_done_with = serializers.ListField(required=False, default=list)


# ─── MAP TIMELINE ────────────────────────────────────────────────────────────

class MapTimelineSerializer(serializers.Serializer):
    punch_in = serializers.DictField(required=False)
    punch_out = serializers.DictField(required=False)
    visits = DoctorVisitSerializer(many=True, required=False)
    path = LocationLogSerializer(many=True, required=False)


# ─── ATTENDANCE ──────────────────────────────────────────────────────────────

class AttendanceSerializer(serializers.ModelSerializer):
    staff_name = serializers.CharField(source='staff.get_full_name', read_only=True)
    auto_punch_out = serializers.SerializerMethodField()

    def get_auto_punch_out(self, obj):
        return 'auto-closed' in (obj.remarks or '').lower()

    class Meta:
        model = Attendance
        fields = [
            'id', 'staff', 'staff_name', 'punch_session', 'date',
            'punch_in_time', 'punch_out_time', 'total_hours',
            'attendance_type', 'status', 'approved_by', 'remarks', 'auto_punch_out', 'created_at',
        ]
        read_only_fields = ['staff', 'punch_session', 'date', 'punch_in_time',
                            'punch_out_time', 'total_hours', 'created_at']


# ─── EXPENSE ─────────────────────────────────────────────────────────────────

class ExpenseCategorySerializer(serializers.ModelSerializer):
    class Meta:
        model = ExpenseCategory
        fields = [
            'id', 'name', 'calculation_type', 'rate', 'max_amount',
            'is_active', 'order', 'created_at',
        ]


class ExpenseItemSerializer(serializers.ModelSerializer):
    category_name = serializers.CharField(source='category.name', read_only=True)
    calculation_type = serializers.CharField(source='category.calculation_type', read_only=True)

    class Meta:
        model = ExpenseItem
        fields = [
            'id', 'category', 'category_name', 'calculation_type',
            'description', 'quantity', 'calculated_amount', 'receipt_image',
        ]


class ExpenseClaimSerializer(serializers.ModelSerializer):
    staff_name = serializers.CharField(source='staff.get_full_name', read_only=True)
    items = ExpenseItemSerializer(many=True, read_only=True)

    class Meta:
        model = ExpenseClaim
        fields = [
            'id', 'staff', 'staff_name', 'date', 'status', 'total_amount',
            'approved_by', 'remarks', 'items', 'created_at', 'updated_at',
        ]
        read_only_fields = ['staff', 'total_amount', 'created_at', 'updated_at']


class ExpenseClaimCreateSerializer(serializers.Serializer):
    """Create expense claim with items in one request."""
    date = serializers.DateField()
    remarks = serializers.CharField(required=False, allow_blank=True)
    items = serializers.ListField(child=serializers.DictField())

    def validate_items(self, value):
        if not value:
            raise serializers.ValidationError('At least one expense item is required.')
        return value


# ─── SALARY ──────────────────────────────────────────────────────────────────

class MonthlySalarySerializer(serializers.ModelSerializer):
    staff_name = serializers.CharField(source='staff.get_full_name', read_only=True)

    class Meta:
        model = MonthlySalary
        fields = [
            'id', 'staff', 'staff_name', 'month', 'year', 'period_start', 'period_end',
            'working_days', 'present_days', 'total_hours',
            'base_salary', 'calculated_salary', 'total_expenses',
            'deductions', 'net_salary', 'status',
            'created_at', 'updated_at',
        ]
        read_only_fields = ['created_at', 'updated_at']


# ─── LIVE LOCATION ───────────────────────────────────────────────────────────

class LiveStaffLocationSerializer(serializers.Serializer):
    """For owner map showing all active staff locations."""
    staff_id = serializers.IntegerField()
    staff_name = serializers.CharField()
    latitude = serializers.DecimalField(max_digits=10, decimal_places=7)
    longitude = serializers.DecimalField(max_digits=10, decimal_places=7)
    timestamp = serializers.DateTimeField()
    visits_today = serializers.IntegerField()
    is_active = serializers.BooleanField(default=True)
    device_brand = serializers.CharField(default='')
    device_model = serializers.CharField(default='')
    battery_level = serializers.IntegerField(allow_null=True, default=None)
    activity_type = serializers.CharField(default='idle', help_text='walk | drive | idle')


class DoctorUploadSerializer(serializers.ModelSerializer):
    uploaded_by_name = serializers.SerializerMethodField()

    class Meta:
        model = DoctorUpload
        fields = ['id', 'uploaded_by', 'uploaded_by_name', 'original_filename', 'rows_imported', 'created_at']
        read_only_fields = ['id', 'uploaded_by', 'rows_imported', 'created_at']

    def get_uploaded_by_name(self, obj):
        return obj.uploaded_by.get_full_name() if obj.uploaded_by else ''




# ─── SCHEDULED VISIT ─────────────────────────────────────────────────────────

class ScheduledVisitSerializer(serializers.ModelSerializer):
    doctor_name = serializers.CharField(source='doctor.name', read_only=True)
    hospital_name = serializers.CharField(source='doctor.hospital.name', read_only=True)
    staff_name = serializers.CharField(source='staff.get_full_name', read_only=True)

    class Meta:
        model = ScheduledVisit
        fields = [
            'id', 'staff', 'staff_name', 'doctor', 'doctor_name', 'hospital_name',
            'scheduled_date', 'scheduled_time', 'notes', 'is_completed',
            'latitude', 'longitude', 'created_at',
        ]
        read_only_fields = ['created_at']
        extra_kwargs = {'staff': {'required': False}}


# ─── SAMPLE REQUESTS ─────────────────────────────────────────────────────────

class SampleRequestSerializer(serializers.ModelSerializer):
    """Full detail serializer — used for list/retrieve by staff, supervisor, and owner."""
    staff_name = serializers.CharField(source='staff.get_full_name', read_only=True)
    doctor_name = serializers.SerializerMethodField()
    hospital_name = serializers.SerializerMethodField()
    product_name = serializers.CharField(source='product.name', read_only=True)
    product_visual_aid = serializers.SerializerMethodField()
    approved_by_name = serializers.SerializerMethodField()
    supervisor_approved_by_name = serializers.SerializerMethodField()
    status_display = serializers.CharField(source='get_status_display', read_only=True)
    visit_time = serializers.SerializerMethodField()

    class Meta:
        model = SampleRequest
        fields = [
            'id', 'visit', 'visit_time',
            'staff', 'staff_name',
            'doctor', 'doctor_name', 'hospital_name',
            'product', 'product_name', 'product_visual_aid',
            'quantity_requested', 'quantity_given',
            'request_type', 'status', 'status_display', 'notes', 'owner_remarks',
            'supervisor_approved_by', 'supervisor_approved_by_name',
            'supervisor_remarks', 'supervisor_approved_at',
            'approved_by', 'approved_by_name',
            'created_at', 'updated_at',
        ]
        read_only_fields = [
            'staff', 'doctor', 'product', 'visit',
            'quantity_given', 'status', 'owner_remarks', 'approved_by',
            'supervisor_approved_by', 'supervisor_remarks', 'supervisor_approved_at',
            'created_at', 'updated_at',
        ]

    def get_doctor_name(self, obj):
        return obj.doctor.name if obj.doctor else None

    def get_hospital_name(self, obj):
        return obj.doctor.hospital.name if obj.doctor and obj.doctor.hospital else None

    def get_visit_time(self, obj):
        return obj.visit.visit_time if obj.visit else None

    def get_product_visual_aid(self, obj):
        if obj.product.visual_aid:
            request = self.context.get('request')
            if request:
                return request.build_absolute_uri(obj.product.visual_aid.url)
            return obj.product.visual_aid.url
        return None

    def get_approved_by_name(self, obj):
        return obj.approved_by.get_full_name() if obj.approved_by else None

    def get_supervisor_approved_by_name(self, obj):
        return obj.supervisor_approved_by.get_full_name() if obj.supervisor_approved_by else None


class SampleRequestCreateSerializer(serializers.ModelSerializer):
    """Staff creates a sample request — visit is optional (standalone request from sample page)."""
    request_type = serializers.ChoiceField(
        choices=['owner_request', 'doctor_asked'],
        default='owner_request',
        required=False,
    )

    class Meta:
        model = SampleRequest
        fields = ['visit', 'doctor', 'product', 'quantity_requested', 'notes', 'request_type']
        extra_kwargs = {
            'visit': {'required': False, 'allow_null': True},
            'doctor': {'required': False, 'allow_null': True},
        }

    def validate(self, data):
        visit = data.get('visit')
        request = self.context['request']
        if visit and visit.staff != request.user:
            raise serializers.ValidationError('You can only request samples for your own visits.')
        return data

    def create(self, validated_data):
        visit = validated_data.get('visit')
        request = self.context['request']
        validated_data['staff'] = request.user
        if visit:
            validated_data['doctor'] = visit.doctor
        return super().create(validated_data)


class SampleRequestActionSerializer(serializers.Serializer):
    """Owner/Supervisor approves/rejects/fulfills a sample request and sets quantity given."""
    action = serializers.ChoiceField(choices=['supervisor_approve', 'approve', 'reject', 'fulfill'])
    quantity_given = serializers.IntegerField(min_value=0, required=False, default=0)
    owner_remarks = serializers.CharField(required=False, allow_blank=True, default='')


class SampleSummarySerializer(serializers.Serializer):
    """Aggregated summary for the owner: product-level and doctor-level breakdowns."""
    product_id = serializers.IntegerField()
    product_name = serializers.CharField()
    total_requested = serializers.IntegerField()
    total_given = serializers.IntegerField()
    pending_count = serializers.IntegerField()
    doctor_breakdown = serializers.ListField(child=serializers.DictField())


class StaffSampleInventorySerializer(serializers.ModelSerializer):
    staff_name = serializers.CharField(source='staff.get_full_name', read_only=True)
    product_name = serializers.CharField(source='product.name', read_only=True)

    class Meta:
        model = StaffSampleInventory
        fields = ['id', 'staff', 'staff_name', 'product', 'product_name',
                  'quantity', 'total_given', 'updated_at']
        read_only_fields = ['id', 'total_given', 'updated_at']


class SampleGivenItemSerializer(serializers.ModelSerializer):
    product_name = serializers.CharField(source='product.name', read_only=True)
    staff_name = serializers.CharField(source='staff.get_full_name', read_only=True)
    doctor_name = serializers.SerializerMethodField()
    visit_time = serializers.SerializerMethodField()

    class Meta:
        model = SampleGivenItem
        fields = ['id', 'visit', 'visit_time', 'doctor', 'doctor_name', 'staff', 'staff_name', 'product', 'product_name', 'quantity', 'created_at']
        read_only_fields = ['id', 'staff', 'staff_name', 'created_at']

    def get_doctor_name(self, obj):
        if obj.doctor:
            return obj.doctor.name
        if obj.visit and obj.visit.doctor:
            return obj.visit.doctor.name
        return None

    def get_visit_time(self, obj):
        return obj.visit.visit_time if obj.visit else None


class ProductNotificationSerializer(serializers.ModelSerializer):
    notification_type_display = serializers.CharField(source='get_notification_type_display', read_only=True)

    class Meta:
        model = ProductNotification
        fields = [
            'id', 'product', 'product_name', 'notification_type',
            'notification_type_display', 'message', 'created_at'
        ]


class GovtHolidaySerializer(serializers.ModelSerializer):
    created_by_name = serializers.CharField(source='created_by.get_full_name', read_only=True)

    class Meta:
        model = GovtHoliday
        fields = [
            'id', 'name', 'holiday_date', 'description',
            'notify_day_before', 'notification_sent',
            'created_by', 'created_by_name', 'created_at', 'updated_at',
        ]
        read_only_fields = ['notification_sent', 'created_by', 'created_by_name', 'created_at', 'updated_at']


# ─── LEAVE APPLICATION ───────────────────────────────────────────────────────

class LeaveApplicationSerializer(serializers.ModelSerializer):
    staff_name = serializers.CharField(source='staff.get_full_name', read_only=True)
    approved_by_name = serializers.CharField(source='approved_by.get_full_name', read_only=True, allow_null=True)

    class Meta:
        model = LeaveApplication
        fields = [
            'id', 'staff', 'staff_name', 'leave_date', 'reason',
            'status', 'approved_by', 'approved_by_name', 'remarks',
            'applied_at', 'updated_at',
        ]
        read_only_fields = ['staff', 'status', 'approved_by', 'remarks', 'applied_at', 'updated_at']
