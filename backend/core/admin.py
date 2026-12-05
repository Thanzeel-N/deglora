from django.contrib import admin
from django.contrib.auth.admin import UserAdmin as BaseUserAdmin
from .models import (
    User, Hospital, Product, ProductVisualAid, Doctor, HospitalProduct,
    PunchSession, DoctorVisit, LocationLog,
    EndOfDayFormConfig, EndOfDayResponse,
    Attendance, ExpenseCategory, ExpenseClaim, ExpenseItem, MonthlySalary,
    PhoneOTP, ScheduledVisit, SampleRequest,
    StaffSampleInventory, SampleGivenItem, GovtHoliday,
)


@admin.register(User)
class UserAdmin(BaseUserAdmin):
    list_display = ('username', 'email', 'first_name', 'last_name', 'role', 'phone', 'is_supervisor', 'is_approved', 'supervisor')
    list_filter = ('role', 'is_supervisor', 'is_active', 'is_approved')
    actions = ['approve_selected']
    fieldsets = BaseUserAdmin.fieldsets + (
        ('fieldwork', {'fields': ('role', 'phone', 'is_supervisor', 'supervisor', 'is_approved',
                                  'profile_picture', 'address', 'date_of_joining',
                                  'bank_account', 'base_salary')}),
    )

    def approve_selected(self, request, queryset):
        queryset.update(is_approved=True)
    approve_selected.short_description = 'Approve selected staff'


@admin.register(Hospital)
class HospitalAdmin(admin.ModelAdmin):
    list_display = ('name', 'contact', 'created_at')
    search_fields = ('name', 'address')


class ProductVisualAidInline(admin.TabularInline):
    model = ProductVisualAid
    extra = 1
    fields = ('image', 'caption', 'order')


@admin.register(Product)
class ProductAdmin(admin.ModelAdmin):
    list_display = ('name', 'visual_aid_count', 'created_at')
    search_fields = ('name',)
    inlines = [ProductVisualAidInline]

    def visual_aid_count(self, obj):
        return obj.visual_aids.count()
    visual_aid_count.short_description = 'Visual Aids'


@admin.register(Doctor)
class DoctorAdmin(admin.ModelAdmin):
    list_display = ('name', 'hospital', 'specialization')
    list_filter = ('hospital', 'specialization')
    search_fields = ('name',)


@admin.register(HospitalProduct)
class HospitalProductAdmin(admin.ModelAdmin):
    list_display = ('hospital', 'product')


@admin.register(PunchSession)
class PunchSessionAdmin(admin.ModelAdmin):
    list_display = ('staff', 'date', 'punch_in_time', 'punch_out_time', 'is_closed')
    list_filter = ('date', 'is_closed')


@admin.register(DoctorVisit)
class DoctorVisitAdmin(admin.ModelAdmin):
    list_display = ('staff', 'doctor', 'product_promoted', 'visit_time')
    list_filter = ('visit_time',)


@admin.register(LocationLog)
class LocationLogAdmin(admin.ModelAdmin):
    list_display = ('staff', 'latitude', 'longitude', 'timestamp')
    list_filter = ('staff', 'timestamp')


@admin.register(EndOfDayFormConfig)
class EndOfDayFormConfigAdmin(admin.ModelAdmin):
    list_display = ('label', 'field_type', 'is_required', 'order', 'is_active')
    list_filter = ('field_type', 'is_active')


@admin.register(EndOfDayResponse)
class EndOfDayResponseAdmin(admin.ModelAdmin):
    list_display = ('staff', 'punch_session', 'submitted_at')


@admin.register(Attendance)
class AttendanceAdmin(admin.ModelAdmin):
    list_display = ('staff', 'date', 'status', 'total_hours', 'approved_by')
    list_filter = ('status', 'date')


class ExpenseItemInline(admin.TabularInline):
    model = ExpenseItem
    extra = 0


@admin.register(ExpenseCategory)
class ExpenseCategoryAdmin(admin.ModelAdmin):
    list_display = ('name', 'calculation_type', 'rate', 'max_amount', 'is_active')
    list_filter = ('calculation_type', 'is_active')


@admin.register(ExpenseClaim)
class ExpenseClaimAdmin(admin.ModelAdmin):
    list_display = ('staff', 'date', 'total_amount', 'status')
    list_filter = ('status', 'date')
    inlines = [ExpenseItemInline]


@admin.register(MonthlySalary)
class MonthlySalaryAdmin(admin.ModelAdmin):
    list_display = ('staff', 'month', 'year', 'present_days', 'net_salary', 'status')
    list_filter = ('status', 'year', 'month')


@admin.register(PhoneOTP)
class PhoneOTPAdmin(admin.ModelAdmin):
    list_display = ('phone', 'otp', 'is_verified', 'created_at')
    list_filter = ('is_verified',)
    search_fields = ('phone',)




@admin.register(ScheduledVisit)
class ScheduledVisitAdmin(admin.ModelAdmin):
    list_display = ('staff', 'doctor', 'scheduled_date', 'scheduled_time', 'is_completed')
    list_filter = ('scheduled_date', 'is_completed')


@admin.register(SampleRequest)
class SampleRequestAdmin(admin.ModelAdmin):
    list_display = ('staff', 'doctor', 'product', 'quantity_requested', 'quantity_given', 'status', 'created_at')
    list_filter = ('status', 'product', 'created_at')
    search_fields = ('staff__first_name', 'staff__last_name', 'doctor__name', 'product__name')
    readonly_fields = ('created_at', 'updated_at')


@admin.register(StaffSampleInventory)
class StaffSampleInventoryAdmin(admin.ModelAdmin):
    list_display = ('staff', 'product', 'quantity', 'total_given', 'updated_at')
    list_filter = ('product', 'staff')
    search_fields = ('staff__first_name', 'staff__last_name', 'product__name')


@admin.register(SampleGivenItem)
class SampleGivenItemAdmin(admin.ModelAdmin):
    list_display = ('staff', 'product', 'quantity', 'visit', 'created_at')
    list_filter = ('product', 'staff', 'created_at')
    search_fields = ('staff__first_name', 'staff__last_name', 'product__name')


@admin.register(GovtHoliday)
class GovtHolidayAdmin(admin.ModelAdmin):
    list_display = ('holiday_date', 'name', 'notify_day_before', 'notification_sent', 'created_by')
    list_filter = ('notify_day_before', 'notification_sent', 'holiday_date')
    search_fields = ('name', 'description')
