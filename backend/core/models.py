import random
from django.contrib.auth.models import AbstractUser
from django.db import models
from django.utils import timezone
from django.core.validators import RegexValidator
from django.core.validators import MaxValueValidator, MinValueValidator


class User(AbstractUser):
    """Custom user model for fieldwork authentication."""

    ROLE_CHOICES = (
        ('owner', 'Owner'),
        ('staff', 'Staff'),
    )

    role = models.CharField(max_length=10, choices=ROLE_CHOICES, default='staff')
    phone = models.CharField(
        max_length=15,
        blank=True,
        validators=[RegexValidator(r'^\+?1?\d{9,15}$', 'Enter a valid phone number.')],
        unique=True,
        null=True,
    )
    is_approved = models.BooleanField(default=True, help_text='Admin must approve new staff registrations')
    is_supervisor = models.BooleanField(default=False)
    supervisor = models.ForeignKey(
        'self',
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name='subordinates',
        limit_choices_to={'is_supervisor': True},
    )
    STAFF_TYPE_CHOICES = (
        ('regular', 'Regular'),
        ('contract', 'Contract'),
    )

    profile_picture = models.ImageField(upload_to='profiles/', blank=True, null=True)
    address = models.TextField(blank=True)
    date_of_joining = models.DateField(null=True, blank=True)
    bank_account = models.CharField(max_length=50, blank=True)
    base_salary = models.DecimalField(max_digits=10, decimal_places=2, default=0)
    salary_cycle_start_day = models.PositiveSmallIntegerField(
        default=1,
        validators=[MinValueValidator(1), MaxValueValidator(31)],
        help_text='Day of the month on which this staff member salary cycle starts',
    )
    employee_id = models.CharField(max_length=20, blank=True, help_text='Short staff code / employee ID')
    designation = models.CharField(max_length=100, blank=True)
    staff_type = models.CharField(max_length=20, choices=STAFF_TYPE_CHOICES, default='regular')
    shift = models.CharField(max_length=100, blank=True, default='Regular Shift')
    is_expense_enabled = models.BooleanField(default=True, help_text='Staff can submit expense claims')
    sample_request_day = models.CharField(max_length=15, default='Monday', help_text='Preferred weekly day for sample auto-request submission')
    last_sample_request_date = models.DateField(null=True, blank=True, help_text='Last date when weekly sample requisition was submitted')

    # Supervisor visibility controls (owner sets on supervisor accounts)
    sup_can_view_salary = models.BooleanField(default=False, help_text='Supervisor can view staff salary & base salary')
    sup_can_view_bank_account = models.BooleanField(default=False, help_text='Supervisor can view staff bank account')
    sup_can_view_attendance = models.BooleanField(default=True, help_text='Supervisor can view staff attendance')
    sup_can_view_expenses = models.BooleanField(default=True, help_text='Supervisor can view/manage staff expenses')
    sup_can_edit_profile = models.BooleanField(default=False, help_text='Supervisor can edit subordinate profile details')
    sup_can_view_samples = models.BooleanField(default=False, help_text='Supervisor can view sample requests of staff under them (read-only)')
    sup_can_approve_samples = models.BooleanField(default=True, help_text='Supervisor can approve staff sample requests')

    class Meta:
        ordering = ['first_name', 'last_name']

    def __str__(self):
        return f"{self.get_full_name()} ({self.role})"

    @property
    def is_owner(self):
        return self.role == 'owner'


class Hospital(models.Model):
    """Hospital entity."""
    name = models.CharField(max_length=255)
    address = models.TextField()
    contact = models.CharField(max_length=50, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)
    created_by = models.ForeignKey(User, on_delete=models.CASCADE)

    class Meta:
        ordering = ['name']

    def __str__(self):
        return self.name


class Product(models.Model):
    """Pharmaceutical product."""
    name = models.CharField(max_length=255)
    mrp = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    visual_aid = models.ImageField(upload_to='products/visual_aids/', blank=True, null=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self._original_mrp = self.mrp

    def save(self, *args, **kwargs):
        is_new = self.pk is None
        mrp_changed = not is_new and self.mrp != self._original_mrp

        # Auto-convert uploaded PNG/JPG visual_aid to WebP without quality loss
        if self.visual_aid and self.visual_aid.name.lower().endswith(('.png', '.jpg', '.jpeg')):
            from core.utils import convert_image_field_to_webp
            new_name, new_file = convert_image_field_to_webp(self.visual_aid)
            if new_file:
                self.visual_aid.save(new_name, new_file, save=False)

        super().save(*args, **kwargs)
        if mrp_changed:
            from core.models import ProductNotification
            ProductNotification.objects.create(
                product=self,
                product_name=self.name,
                notification_type='mrp_changed',
                message=f"MRP for {self.name} changed to ₹{self.mrp}"
            )
        self._original_mrp = self.mrp

    class Meta:
        ordering = ['name']

    def __str__(self):
        return self.name


class ProductVisualAid(models.Model):
    """Multiple visual aids per product."""
    product = models.ForeignKey(Product, on_delete=models.CASCADE, related_name='visual_aids')
    image = models.ImageField(upload_to='products/visual_aids/')
    caption = models.CharField(max_length=255, blank=True)
    order = models.PositiveIntegerField(default=0)
    created_at = models.DateTimeField(auto_now_add=True)

    def save(self, *args, **kwargs):
        # Auto-convert uploaded PNG/JPG image to WebP without quality loss
        if self.image and self.image.name.lower().endswith(('.png', '.jpg', '.jpeg')):
            from core.utils import convert_image_field_to_webp
            new_name, new_file = convert_image_field_to_webp(self.image)
            if new_file:
                self.image.save(new_name, new_file, save=False)

        super().save(*args, **kwargs)

    class Meta:
        ordering = ['order', 'created_at']

    def __str__(self):
        return f"Visual Aid for {self.product.name} ({self.id})"


class Doctor(models.Model):
    """Doctor entity belonging to a Hospital."""
    name = models.CharField(max_length=255)
    hospital = models.ForeignKey(Hospital, on_delete=models.SET_NULL, related_name='doctors', null=True, blank=True)
    specialization = models.CharField(max_length=255, blank=True)
    preferred_products = models.ManyToManyField(
        Product, blank=True, related_name='preferred_by_doctors',
        through='DoctorPreferredProduct',
    )
    created_by = models.ForeignKey(
        'User', on_delete=models.SET_NULL, null=True, blank=True,
        related_name='created_doctors',
    )
    doctor_upload = models.ForeignKey(
        'DoctorUpload', null=True, blank=True, on_delete=models.SET_NULL,
        related_name='imported_doctors',
    )
    is_active = models.BooleanField(default=True, db_index=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['name']

    def __str__(self):
        return f"Dr. {self.name} ({self.hospital.name})" if self.hospital else f"Dr. {self.name}"


class DoctorPreferredProduct(models.Model):
    """Through model to track when a product was added to a doctor's preferred list."""
    doctor = models.ForeignKey(Doctor, on_delete=models.CASCADE)
    product = models.ForeignKey(Product, on_delete=models.CASCADE)
    added_at = models.DateTimeField(auto_now_add=True)
    added_by = models.ForeignKey(
        'User', on_delete=models.SET_NULL, null=True, blank=True,
        related_name='product_assignments',
    )

    class Meta:
        unique_together = ('doctor', 'product')
        ordering = ['-added_at']

    def __str__(self):
        return f"Dr. {self.doctor.name} ← {self.product.name} ({self.added_at})"


class StaffDoctorPortfolio(models.Model):
    """An independent product list, including an intentionally empty list."""
    staff = models.ForeignKey(User, on_delete=models.CASCADE)
    doctor = models.ForeignKey(Doctor, on_delete=models.CASCADE)
    # None inherits the original doctor's status; handover recipients can differ.
    is_active = models.BooleanField(null=True, default=None)

    class Meta:
        constraints = [models.UniqueConstraint(fields=['staff', 'doctor'], name='unique_staff_doctor_portfolio')]


class StaffDoctorProduct(models.Model):
    portfolio = models.ForeignKey(StaffDoctorPortfolio, on_delete=models.CASCADE, related_name='products')
    product = models.ForeignKey(Product, on_delete=models.CASCADE)
    added_at = models.DateTimeField(default=timezone.now)
    added_by = models.ForeignKey(User, null=True, on_delete=models.SET_NULL)

    class Meta:
        constraints = [models.UniqueConstraint(fields=['portfolio', 'product'], name='unique_portfolio_product')]


class DoctorPrescribing(models.Model):
    """Staff-reported products prescribed by a doctor (not patient prescriptions)."""
    doctor = models.ForeignKey(Doctor, on_delete=models.CASCADE, related_name='prescribing')
    product = models.ForeignKey(Product, on_delete=models.PROTECT)
    recorded_by = models.ForeignKey(User, on_delete=models.PROTECT)
    reported_on = models.DateField(default=timezone.localdate)
    notes = models.TextField(blank=True, max_length=2000)
    is_active = models.BooleanField(default=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['-reported_on', '-id']
        constraints = [models.UniqueConstraint(fields=['doctor', 'product', 'recorded_by'], name='unique_doctor_product_reporter')]


class StaffHandover(models.Model):
    """Revocable access to field history; never transfers ownership."""
    source = models.ForeignKey(User, on_delete=models.PROTECT, related_name='history_shared')
    recipient = models.ForeignKey(User, on_delete=models.PROTECT, related_name='history_received')
    granted_by = models.ForeignKey(User, on_delete=models.PROTECT, related_name='handovers_granted')
    granted_at = models.DateTimeField(auto_now_add=True)
    revoked_at = models.DateTimeField(null=True, blank=True)
    revoked_by = models.ForeignKey(User, null=True, blank=True, on_delete=models.PROTECT, related_name='handovers_revoked')

    class Meta:
        ordering = ['-granted_at', '-id']
        constraints = [
            models.UniqueConstraint(fields=['source', 'recipient'], condition=models.Q(revoked_at__isnull=True), name='unique_active_staff_handover'),
            models.CheckConstraint(check=~models.Q(source=models.F('recipient')), name='handover_different_staff'),
        ]


class HospitalProduct(models.Model):
    """Products used by a Hospital."""
    hospital = models.ForeignKey(Hospital, on_delete=models.CASCADE, related_name='hospital_products')
    product = models.ForeignKey(Product, on_delete=models.CASCADE, related_name='used_in_hospitals')

    class Meta:
        unique_together = ('hospital', 'product')

    def __str__(self):
        return f"{self.hospital.name} - {self.product.name}"


class PunchSession(models.Model):
    """Daily punch in/out session for staff."""
    staff = models.ForeignKey(User, on_delete=models.CASCADE, related_name='punch_sessions')
    client_id = models.CharField(max_length=64, null=True, blank=True)
    date = models.DateField()
    punch_in_time = models.DateTimeField()
    punch_out_time = models.DateTimeField(null=True, blank=True)
    start_latitude = models.DecimalField(max_digits=10, decimal_places=7, null=True, blank=True)
    start_longitude = models.DecimalField(max_digits=10, decimal_places=7, null=True, blank=True)
    end_latitude = models.DecimalField(max_digits=10, decimal_places=7, null=True, blank=True)
    end_longitude = models.DecimalField(max_digits=10, decimal_places=7, null=True, blank=True)
    is_closed = models.BooleanField(default=False)
    device_brand = models.CharField(max_length=50, blank=True, default='')
    device_model = models.CharField(max_length=100, blank=True, default='')
    battery_level = models.IntegerField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['-date', '-punch_in_time']
        unique_together = ('staff', 'date')
        indexes = [
            models.Index(fields=['date', 'punch_out_time'], name='session_date_out_idx'),
            models.Index(fields=['punch_out_time'], name='session_punch_out_idx'),
        ]
        constraints = [models.UniqueConstraint(fields=['staff', 'client_id'], name='unique_staff_punch_client')]

    def __str__(self):
        return f"{self.staff.get_full_name()} - {self.date}"


class DoctorVisit(models.Model):
    """A doctor visit logged by staff during a punch session."""
    punch_session = models.ForeignKey(PunchSession, on_delete=models.CASCADE, related_name='visits')
    staff = models.ForeignKey(User, on_delete=models.CASCADE, related_name='visits')
    client_id = models.CharField(max_length=64, null=True, blank=True)
    doctor = models.ForeignKey(Doctor, on_delete=models.CASCADE, related_name='visits')
    product_promoted = models.ForeignKey(
        Product, on_delete=models.SET_NULL, null=True, blank=True, related_name='promotions'
    )
    products_shown = models.ManyToManyField(
        Product, blank=True, related_name='shown_in_visits',
    )
    visit_time = models.DateTimeField()
    notes = models.TextField(blank=True)
    image_proof = models.ImageField(upload_to='visit_proofs/', blank=True, null=True)
    latitude = models.DecimalField(max_digits=10, decimal_places=7, null=True, blank=True)
    longitude = models.DecimalField(max_digits=10, decimal_places=7, null=True, blank=True)
    location_name = models.CharField(max_length=500, blank=True, default='')
    activated_asked = models.BooleanField(null=True, blank=True)
    sample_asked = models.BooleanField(null=True, blank=True)
    sample_given = models.BooleanField(null=True, blank=True)
    meeting_done_with = models.JSONField(default=list, blank=True)
    abm_supervisor = models.ForeignKey(
        User, on_delete=models.SET_NULL, null=True, blank=True,
        related_name='abm_joint_visits', editable=False,
    )
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['visit_time', 'id']
        indexes = [
            models.Index(fields=['visit_time', 'id'], name='visit_time_report_idx'),
            models.Index(fields=['staff', 'visit_time', 'id'], name='staff_visit_report_idx'),
            models.Index(fields=['abm_supervisor', 'visit_time'], name='abm_visit_report_idx'),
        ]
        constraints = [models.UniqueConstraint(fields=['staff', 'client_id'], name='unique_staff_visit_client')]

    def __str__(self):
        return f"{self.staff.get_full_name()} → Dr. {self.doctor.name} at {self.visit_time}"


class LocationLog(models.Model):
    """GPS location log for staff tracking."""
    staff = models.ForeignKey(User, on_delete=models.CASCADE, related_name='location_logs')
    punch_session = models.ForeignKey(
        PunchSession, on_delete=models.CASCADE, related_name='location_logs', null=True, blank=True
    )
    latitude = models.DecimalField(max_digits=10, decimal_places=7)
    longitude = models.DecimalField(max_digits=10, decimal_places=7)
    timestamp = models.DateTimeField(default=timezone.now)
    received_at = models.DateTimeField(auto_now_add=True, null=True)
    client_id = models.CharField(max_length=64, null=True, blank=True)
    accuracy = models.FloatField(null=True, blank=True)
    speed = models.FloatField(null=True, blank=True)
    related_visit = models.ForeignKey(
        DoctorVisit, on_delete=models.SET_NULL, null=True, blank=True, related_name='location_logs'
    )
    battery_level = models.IntegerField(null=True, blank=True)

    class Meta:
        ordering = ['timestamp', 'id']
        indexes = [
            models.Index(fields=['punch_session', 'timestamp'], name='loclog_session_ts_idx'),
            models.Index(fields=['staff', 'timestamp'], name='loclog_staff_ts_idx'),
        ]
        constraints = [models.UniqueConstraint(fields=['staff', 'client_id'], name='unique_staff_location_client')]

    def __str__(self):
        return f"{self.staff.get_full_name()} @ {self.timestamp}"


class EndOfDayFormConfig(models.Model):
    """Owner-configurable end-of-day form fields."""

    FIELD_TYPES = (
        ('text', 'Text'),
        ('number', 'Number'),
        ('textarea', 'Text Area'),
        ('select', 'Select'),
        ('checkbox', 'Checkbox'),
    )

    label = models.CharField(max_length=255)
    field_type = models.CharField(max_length=20, choices=FIELD_TYPES, default='text')
    is_required = models.BooleanField(default=True)
    options = models.JSONField(default=list, blank=True, help_text='Options for select fields (JSON array)')
    order = models.PositiveIntegerField(default=0)
    is_active = models.BooleanField(default=True)

    class Meta:
        ordering = ['order']

    def __str__(self):
        return self.label


class EndOfDayResponse(models.Model):
    """Staff response to the end-of-day form."""
    punch_session = models.OneToOneField(PunchSession, on_delete=models.CASCADE, related_name='eod_response')
    staff = models.ForeignKey(User, on_delete=models.CASCADE, related_name='eod_responses')
    responses = models.JSONField(default=dict)
    submitted_at = models.DateTimeField(auto_now_add=True)

    def __str__(self):
        return f"EOD - {self.staff.get_full_name()} - {self.punch_session.date}"


# ─── ATTENDANCE ──────────────────────────────────────────────────────────────

class Attendance(models.Model):
    """Daily attendance record derived from PunchSession, approvable by owner."""
    STATUS_CHOICES = (
        ('pending', 'Pending'),
        ('approved', 'Approved'),
        ('rejected', 'Rejected'),
    )

    TYPE_CHOICES = (
        ('present', 'Present'),
        ('absent', 'Absent'),
        ('leave', 'Leave'),
        ('half_day', 'Half Day'),
        ('weekend', 'Weekend'),
        ('holiday', 'Holiday'),
    )

    staff = models.ForeignKey(User, on_delete=models.CASCADE, related_name='attendances')
    punch_session = models.OneToOneField(PunchSession, on_delete=models.CASCADE, related_name='attendance', null=True, blank=True)
    date = models.DateField()
    punch_in_time = models.DateTimeField(null=True, blank=True)
    punch_out_time = models.DateTimeField(null=True, blank=True)
    total_hours = models.DecimalField(max_digits=5, decimal_places=2, default=0)
    attendance_type = models.CharField(max_length=10, choices=TYPE_CHOICES, default='present')
    status = models.CharField(max_length=10, choices=STATUS_CHOICES, default='pending')
    approved_by = models.ForeignKey(
        User, on_delete=models.SET_NULL, null=True, blank=True, related_name='approved_attendances'
    )
    remarks = models.TextField(blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['-date']
        indexes = [
            models.Index(fields=['status', 'date'], name='att_status_date_idx'),
        ]
        unique_together = ('staff', 'date')

    def __str__(self):
        return f"{self.staff.get_full_name()} - {self.date} ({self.status})"


# ─── EXPENSE TEMPLATE ────────────────────────────────────────────────────────

class ExpenseCategory(models.Model):
    """Owner-configurable expense category templates."""
    CALC_CHOICES = (
        ('fixed', 'Fixed Amount'),
        ('per_km', 'Per KM'),
        ('per_visit', 'Per Visit'),
        ('receipt', 'Receipt Based'),
    )

    name = models.CharField(max_length=100)
    calculation_type = models.CharField(max_length=20, choices=CALC_CHOICES, default='fixed')
    rate = models.DecimalField(max_digits=10, decimal_places=2, default=0,
                               help_text='Fixed amount, or rate per km/visit')
    max_amount = models.DecimalField(max_digits=10, decimal_places=2, default=0,
                                     help_text='Maximum claimable (0 = no limit)')
    is_active = models.BooleanField(default=True)
    order = models.PositiveIntegerField(default=0)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['order']
        verbose_name_plural = 'Expense categories'

    def __str__(self):
        return f"{self.name} ({self.get_calculation_type_display()})"


# ─── EXPENSE CLAIM ───────────────────────────────────────────────────────────

class ExpenseClaim(models.Model):
    """Staff expense claim request."""
    STATUS_CHOICES = (
        ('pending', 'Pending'),
        ('approved', 'Approved'),
        ('rejected', 'Rejected'),
    )

    staff = models.ForeignKey(User, on_delete=models.CASCADE, related_name='expense_claims')
    date = models.DateField()
    status = models.CharField(max_length=10, choices=STATUS_CHOICES, default='pending')
    total_amount = models.DecimalField(max_digits=10, decimal_places=2, default=0)
    approved_by = models.ForeignKey(
        User, on_delete=models.SET_NULL, null=True, blank=True, related_name='approved_expenses'
    )
    remarks = models.TextField(blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['-date']
        indexes = [
            models.Index(fields=['status', 'date'], name='expense_status_date_idx'),
            models.Index(fields=['staff', 'date'], name='expense_staff_date_idx'),
        ]

    def __str__(self):
        return f"{self.staff.get_full_name()} - {self.date} - ₹{self.total_amount}"


class ExpenseItem(models.Model):
    """Individual line item in an expense claim."""
    claim = models.ForeignKey(ExpenseClaim, on_delete=models.CASCADE, related_name='items')
    category = models.ForeignKey(ExpenseCategory, on_delete=models.CASCADE, related_name='expense_items')
    description = models.CharField(max_length=255, blank=True)
    quantity = models.DecimalField(max_digits=8, decimal_places=2, default=1,
                                   help_text='KMs / visit count / 1 for fixed')
    calculated_amount = models.DecimalField(max_digits=10, decimal_places=2, default=0)
    receipt_image = models.ImageField(upload_to='expense_receipts/', blank=True, null=True)

    class Meta:
        ordering = ['id']

    def __str__(self):
        return f"{self.category.name} - ₹{self.calculated_amount}"


# ─── SALARY ──────────────────────────────────────────────────────────────────

class MonthlySalary(models.Model):
    """Monthly salary record for staff."""
    STATUS_CHOICES = (
        ('draft', 'Draft'),
        ('finalized', 'Finalized'),
    )

    staff = models.ForeignKey(User, on_delete=models.CASCADE, related_name='salaries')
    month = models.PositiveIntegerField()  # 1-12
    year = models.PositiveIntegerField()
    period_start = models.DateField(null=True, blank=True)
    period_end = models.DateField(null=True, blank=True)
    working_days = models.PositiveIntegerField(default=0)
    present_days = models.PositiveIntegerField(default=0)
    total_hours = models.DecimalField(max_digits=7, decimal_places=2, default=0)
    base_salary = models.DecimalField(max_digits=10, decimal_places=2, default=0)
    calculated_salary = models.DecimalField(max_digits=10, decimal_places=2, default=0)
    total_expenses = models.DecimalField(max_digits=10, decimal_places=2, default=0)
    deductions = models.DecimalField(max_digits=10, decimal_places=2, default=0)
    net_salary = models.DecimalField(max_digits=10, decimal_places=2, default=0)
    status = models.CharField(max_length=10, choices=STATUS_CHOICES, default='draft')
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['-year', '-month']
        unique_together = ('staff', 'month', 'year')

    def __str__(self):
        return f"{self.staff.get_full_name()} - {self.month}/{self.year} - ₹{self.net_salary}"




class DoctorUpload(models.Model):
    """Tracks bulk doctor CSV uploads."""
    uploaded_by = models.ForeignKey(User, on_delete=models.CASCADE, related_name='doctor_uploads')
    file = models.FileField(upload_to='doctor_uploads/')
    original_filename = models.CharField(max_length=255)
    rows_imported = models.PositiveIntegerField(default=0)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['-created_at']

    def __str__(self):
        return f"{self.original_filename} ({self.rows_imported} rows)"


class PhoneOTP(models.Model):
    """OTP verification for phone-based login."""
    phone = models.CharField(max_length=15)
    otp = models.CharField(max_length=6)
    created_at = models.DateTimeField(auto_now_add=True)
    is_verified = models.BooleanField(default=False)

    class Meta:
        ordering = ['-created_at']

    def __str__(self):
        return f"OTP for {self.phone} - {self.otp}"

    @staticmethod
    def generate_otp():
        return str(random.randint(100000, 999999))


class SampleRequest(models.Model):
    """Sample request submitted by staff.
    request_type='owner_request': staff requests samples from owner to fill their own inventory.
    request_type='doctor_asked': doctor asked for a sample during a visit but staff had no stock.
    """

    STATUS_CHOICES = (
        ('pending', 'Pending'),
        ('pending_supervisor', 'Pending Supervisor Approval'),
        ('supervisor_approved', 'Approved by Supervisor'),
        ('approved', 'Approved'),
        ('rejected', 'Rejected'),
        ('fulfilled', 'Fulfilled'),
    )

    REQUEST_TYPE_CHOICES = (
        ('owner_request', 'Owner Request'),
        ('doctor_asked', 'Doctor Asked'),
    )

    request_type = models.CharField(
        max_length=20,
        choices=REQUEST_TYPE_CHOICES,
        default='owner_request',
        help_text="'owner_request': staff requests from owner; 'doctor_asked': doctor asked during visit but not given",
    )

    visit = models.ForeignKey(
        DoctorVisit, on_delete=models.CASCADE, related_name='sample_requests',
        null=True, blank=True,
        help_text='The doctor visit during which the sample was requested (optional)',
    )
    staff = models.ForeignKey(User, on_delete=models.CASCADE, related_name='sample_requests')
    doctor = models.ForeignKey(Doctor, on_delete=models.CASCADE, related_name='sample_requests',
        null=True, blank=True,
    )
    product = models.ForeignKey(
        Product, on_delete=models.CASCADE, related_name='sample_requests',
        help_text='The promoted product for which sample is requested',
    )
    quantity_requested = models.PositiveIntegerField(default=1)
    quantity_given = models.PositiveIntegerField(default=0, help_text='Actual count given by owner')
    status = models.CharField(max_length=25, choices=STATUS_CHOICES, default='pending')
    notes = models.TextField(blank=True, help_text='Staff notes when requesting')
    owner_remarks = models.TextField(blank=True, help_text='Owner remarks when approving/rejecting')
    supervisor_approved_by = models.ForeignKey(
        User, on_delete=models.SET_NULL, null=True, blank=True,
        related_name='supervisor_approved_sample_requests',
    )
    supervisor_remarks = models.TextField(blank=True, help_text='Supervisor remarks on first-stage approval')
    supervisor_approved_at = models.DateTimeField(null=True, blank=True)
    approved_by = models.ForeignKey(
        User, on_delete=models.SET_NULL, null=True, blank=True,
        related_name='approved_sample_requests',
    )
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['-created_at']
        indexes = [
            models.Index(fields=['status', 'created_at'], name='sample_status_created_idx'),
            models.Index(fields=['staff', 'created_at'], name='sample_staff_created_idx'),
        ]

    def __str__(self):
        return (
            f"{self.staff.get_full_name()} → Dr. {self.doctor.name} | "
            f"{self.product.name} x{self.quantity_requested} ({self.status})"
        )


class ScheduledVisit(models.Model):
    """A visit scheduled by staff for a specific doctor on a future date."""
    staff = models.ForeignKey(User, on_delete=models.CASCADE, related_name='scheduled_visits')
    doctor = models.ForeignKey(Doctor, on_delete=models.CASCADE, related_name='scheduled_visits')
    scheduled_date = models.DateField()
    scheduled_time = models.TimeField(null=True, blank=True)
    notes = models.TextField(blank=True)
    is_completed = models.BooleanField(default=False)
    latitude = models.FloatField(null=True, blank=True)
    longitude = models.FloatField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['scheduled_date', 'scheduled_time']

    def __str__(self):
        return f"{self.staff.get_full_name()} → Dr. {self.doctor.name} on {self.scheduled_date}"


class StaffSampleInventory(models.Model):
    """Tracks how many samples of each product a staff member currently has."""
    staff = models.ForeignKey(User, on_delete=models.CASCADE, related_name='sample_inventory')
    product = models.ForeignKey(Product, on_delete=models.CASCADE, related_name='staff_inventory')
    quantity = models.PositiveIntegerField(default=0, help_text='Current stock of samples for this product')
    total_given = models.PositiveIntegerField(default=0, help_text='Total samples given to doctors')
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        unique_together = ('staff', 'product')
        ordering = ['staff', 'product']

    def __str__(self):
        return f"{self.staff.get_full_name()} - {self.product.name}: {self.quantity} left, {self.total_given} given"


class SampleGivenItem(models.Model):
    """Tracks individual products given to a doctor, deducted from staff inventory.
    Can be given during a visit OR later via the asked list (visit may be null).
    """
    visit = models.ForeignKey(
        DoctorVisit, on_delete=models.CASCADE, related_name='samples_given',
        null=True, blank=True,
    )
    doctor = models.ForeignKey(
        Doctor, on_delete=models.SET_NULL, null=True, blank=True,
        related_name='received_samples',
    )
    staff = models.ForeignKey(User, on_delete=models.CASCADE, related_name='samples_given')
    product = models.ForeignKey(Product, on_delete=models.CASCADE, related_name='samples_given')
    quantity = models.PositiveIntegerField(default=1)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['-created_at']
        indexes = [
            models.Index(fields=['staff', 'created_at'], name='sample_given_staff_created_idx'),
        ]

    def __str__(self):
        doc = self.doctor.name if self.doctor else 'unknown doctor'
        return f"{self.staff.get_full_name()} gave {self.quantity}x {self.product.name} to Dr. {doc}"


class GovtHoliday(models.Model):
    """Owner-configured government/public holiday dates."""
    name = models.CharField(max_length=255)
    holiday_date = models.DateField(unique=True)
    description = models.TextField(blank=True)
    notify_day_before = models.BooleanField(default=True)
    notification_sent = models.BooleanField(default=False)
    created_by = models.ForeignKey(
        User,
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name='created_govt_holidays',
    )
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['holiday_date', 'name']

    def __str__(self):
        return f"{self.holiday_date} - {self.name}"


class ProductNotification(models.Model):
    """Tracks product-related changes for dashboard notifications."""
    NOTIFICATION_TYPES = (
        ('added', 'Product Added'),
        ('mrp_changed', 'MRP Changed'),
        ('visual_aid_changed', 'Visual Aid Changed'),
        ('deleted', 'Product Deleted'),
        ('holiday_alert', 'Holiday Alert'),
        ('sample_request_submitted', 'Sample Request Submitted'),
    )
    product_name = models.CharField(max_length=255)
    product = models.ForeignKey(Product, on_delete=models.SET_NULL, null=True, blank=True)
    recipient = models.ForeignKey(User, on_delete=models.CASCADE, null=True, blank=True, related_name='received_notifications')
    notification_type = models.CharField(max_length=30, choices=NOTIFICATION_TYPES)
    message = models.TextField()
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ['-created_at']

    def __str__(self):
        return f"{self.get_notification_type_display()}: {self.product_name}"


# ─── LEAVE APPLICATION ───────────────────────────────────────────────────────

class LeaveApplication(models.Model):
    """Staff leave request with date and reason, approvable by owner/supervisor."""
    STATUS_CHOICES = (
        ('pending', 'Pending'),
        ('approved', 'Approved'),
        ('rejected', 'Rejected'),
    )

    staff = models.ForeignKey(User, on_delete=models.CASCADE, related_name='leave_applications')
    leave_date = models.DateField(help_text='Date for which leave is requested')
    reason = models.TextField(help_text='Reason for leave')
    status = models.CharField(max_length=10, choices=STATUS_CHOICES, default='pending')
    approved_by = models.ForeignKey(
        User, on_delete=models.SET_NULL, null=True, blank=True, related_name='approved_leaves'
    )
    remarks = models.TextField(blank=True, help_text='Owner/supervisor remarks on approval/rejection')
    applied_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ['-applied_at']
        indexes = [
            models.Index(fields=['status', 'leave_date'], name='leave_status_date_idx'),
            models.Index(fields=['staff', 'leave_date'], name='leave_staff_date_idx'),
        ]

    def __str__(self):
        return f"{self.staff.get_full_name()} — {self.leave_date} ({self.status})"
